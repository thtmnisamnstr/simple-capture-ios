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
    private(set) var recentStyles = RecentTextStyles.load()
    /// The bundled font families, from the session's `fonts` action.
    var fonts: [FontInfo] = []
    var fontsError: String?

    @ObservationIgnored let live: EditStream
    @ObservationIgnored private var fontsTask: Task<Void, Never>?

    private init(model: EditorModel) {
        live = EditStream(model: model)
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
        fontsTask = Task { [weak self] in
            do {
                let r = try await model.request("fonts", as: FontsResult.self)
                self?.fonts = r.bundled
                self?.fontsError = nil
            } catch {
                self?.fontsError = EngineErrorText.of(error)
            }
            self?.fontsTask = nil
        }
    }

    @ObservationIgnored private var sent: (any LaidOver)?

    /// A changed text (desktop `textChange`; its style is remembered for new text) or picture.
    func change<T: LaidOver>(_ item: T, coalesce: String? = nil) {
        if let text = item as? TextItem { lastStyle = text.style }
        sent = item
        live.push(item.upsert, coalesce: coalesce)
    }

    func remember(_ style: TextStyle) {
        RecentTextStyles.remember(style)
        recentStyles = RecentTextStyles.load()
    }

    /// The newest version of `item`: the one last sent while edits are still on their way, else
    /// the document's. Panel controls build each change on this, so a quick second change never
    /// undoes the first.
    func current<T: LaidOver>(_ item: T, in model: EditorModel) -> T? {
        if live.busy, let s = sent as? T, s.id == item.id { return s }
        return model.doc.flatMap { T.all($0).first { $0.id == item.id } }
    }
}

/// The fonts bundled with the app (`fonts/` in the bundle, the same files the engine draws
/// with), registered for this process so the panels' samples and the inline text field show the
/// real families. The editor does it as it opens: text that is drawn before keeps the system's font.
enum BundledFonts {
    private static var registered = false

    static func registerOnce() {
        guard !registered else { return }
        registered = true
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("fonts", isDirectory: true),
            let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return }
        // The call for a whole list goes on in the background.
        for url in files where ["ttf", "otf"].contains(url.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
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
