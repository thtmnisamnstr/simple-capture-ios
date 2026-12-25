import CoreText
import Foundation
import Observation

/// What the text and blur tools share while an editor is open: the panels (in a sheet or the
/// inspector) and the preview overlay are separate views built from the same `EditorModel`, so
/// they meet here. One per `EditorModel`, made on first use and dropped with it.
@Observable
final class PreviewEditSession {
    /// The text item being typed on in the preview (desktop `editingText`).
    var editingTextID: String?
    /// The snapping guides shown while text is dragged (normalized x and y, or nil).
    var guideX: Double?
    var guideY: Double?
    /// True while the next drag on the preview draws a new blur box.
    var drawingBlur = false {
        didSet { if drawingBlur { drawing = nil } }
    }
    /// The suggested text to hide that is outlined on the preview.
    var looked: SensitiveText.Place?
    /// The shape the next drag on the preview draws.
    var drawing: AnnotationKind? {
        didSet {
            guard let drawing else { return }
            lastShape = drawing
            drawingBlur = false
        }
    }
    @ObservationIgnored private(set) var lastShape = AnnotationKind.arrow
    /// The color and thickness last used for each kind, for the next one.
    @ObservationIgnored var drawLooks: [AnnotationKind: DrawEdits.Look] = [:]

    func toggleDrawing(_ kind: AnnotationKind? = nil, model: EditorModel) {
        let next = kind ?? lastShape
        drawing = drawing == nil || (kind != nil && drawing != next) ? next : nil
        guard drawing != nil else { return }
        model.selection = model.selection.filter { $0.kind != .draw }
        if model.playing { Task { await model.pause() } }
    }
    /// The style of the last text change, used for the next new text (desktop `lastStyle`).
    var lastStyle: TextStyle?
    /// The bundled font families, from the session's `fonts` action.
    var fonts: [FontInfo] = []
    var fontsError: String?

    @ObservationIgnored let live: LiveEdit
    @ObservationIgnored private var fontsTask: Task<Void, Never>?

    private init(model: EditorModel) {
        live = LiveEdit(model: model)
    }

    private static let sessions = NSMapTable<EditorModel, PreviewEditSession>.weakToStrongObjects()

    static func of(_ model: EditorModel) -> PreviewEditSession {
        if let s = sessions.object(forKey: model) { return s }
        let s = PreviewEditSession(model: model)
        sessions.setObject(s, forKey: model)
        return s
    }

    /// Loads the font list once.
    func loadFonts(_ model: EditorModel) {
        guard fonts.isEmpty, fontsTask == nil else { return }
        BundledFonts.registerOnce()
        fontsTask = Task { [weak self] in
            do {
                let r = try await model.request("fonts", as: FontsResult.self)
                self?.fonts = r.bundled
                self?.fontsError = nil
            } catch {
                self?.fontsError = engineErrorText(error)
            }
            self?.fontsTask = nil
        }
    }

    @ObservationIgnored private var sent: TextItem?

    /// A text change (desktop `textChange`): sends it and remembers its style for new text.
    func change(_ item: TextItem, coalesce: String? = nil) {
        lastStyle = item.style
        sent = item
        live.send(.upsertText(item: item), coalesce: coalesce)
    }

    /// The newest version of text item `id`: the one last sent while edits are still on their
    /// way, else the document's. Panel controls build each change on this, so a quick second
    /// change never undoes the first.
    func current(_ id: String, in model: EditorModel) -> TextItem? {
        if live.busy, let s = sent, s.id == id { return s }
        return model.doc?.text.first { $0.id == id }
    }
}

/// Sends edits one at a time, in order, keeping only the newest of those that pile up while one
/// is in flight (the desktop sends drag edits once per animation frame). `end()` seals the run
/// after the last one, so a whole drag is one undo step.
@MainActor
final class LiveEdit {
    private weak var model: EditorModel?
    private var inFlight = false
    private var queue: [(op: EditOp, coalesce: String?)] = []
    private var sealAfter = false

    init(model: EditorModel) { self.model = model }

    /// True while an edit is being sent or waiting.
    var busy: Bool { inFlight || !queue.isEmpty }

    func send(_ op: EditOp, coalesce: String? = nil) {
        if let last = queue.last, let key = coalesce, last.coalesce == key {
            // A newer value of the same drag replaces the one still waiting.
            queue[queue.count - 1] = (op, coalesce)
        } else {
            queue.append((op, coalesce))
        }
        pump()
    }

    /// Ends a drag: seals the coalescing run once the last edit has gone.
    func end() {
        sealAfter = true
        pump()
    }

    private func pump() {
        guard !inFlight else { return }
        if !queue.isEmpty {
            let next = queue.removeFirst()
            inFlight = true
            Task {
                await model?.send(next.op, coalesce: next.coalesce)
                inFlight = false
                pump()
            }
        } else if sealAfter {
            sealAfter = false
            inFlight = true
            Task {
                await model?.seal()
                inFlight = false
                pump()
            }
        }
    }
}

/// The fonts bundled with the app (`fonts/` in the bundle, the same files the engine draws
/// with), registered for this process so the panel's presets and the inline text field show
/// the real families.
enum BundledFonts {
    private static var registered = false

    static func registerOnce() {
        guard !registered else { return }
        registered = true
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("fonts", isDirectory: true),
            let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return }
        let urls = files.filter { ["ttf", "otf"].contains($0.pathExtension.lowercased()) }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, false, nil)
    }
}

/// The last six text styles picked from a preset or used in a drag (desktop `recentStyles`,
/// kept in UserDefaults instead of localStorage).
enum RecentTextStyles {
    static let key = "sc.text.recent"

    static func load(_ defaults: UserDefaults = .standard) -> [TextStyle] {
        guard let data = defaults.data(forKey: key),
            let list = try? EngineJSON.decode([TextStyle].self, from: data)
        else { return [] }
        return Array(list.prefix(6))
    }

    static func remember(_ style: TextStyle, _ defaults: UserDefaults = .standard) {
        var list = load(defaults).filter { $0 != style }
        list.insert(style, at: 0)
        if let data = try? EngineJSON.encoder().encode(Array(list.prefix(6))) {
            defaults.set(data, forKey: key)
        }
    }
}
