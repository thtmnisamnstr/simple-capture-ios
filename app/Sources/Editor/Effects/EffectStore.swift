import AVFoundation
import SwiftUI

/// What there is to choose from in the effect panels, and the pictures those show: this video with
/// each filter on it, the screen before any crop, the stickers. One per `EditorModel`, like
/// `PreviewEditSession`.
@Observable
final class EffectStore {
    /// One thumbnail of a lane, or a picture of the project.
    enum LookSource: Hashable {
        case lane(EditorMediaLoader.Lane, stepMs: Int, index: Int)
        case asset(String)
    }

    private(set) var lists = EffectLists()
    private(set) var stickers: [StickerGroup] = []
    /// `source` as it is and with each filter, in the order of `lists.filters`.
    private(set) var strip: (source: LookSource, cells: [UIImage])?
    private(set) var whole: (rec: Int64, image: UIImage)?
    private(set) var error: String?

    @ObservationIgnored private weak var model: EditorModel?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private let small = NSCache<NSString, UIImage>()
    @ObservationIgnored private var asked: LookSource?

    private init(model: EditorModel) { self.model = model }

    private static let stores = NSMapTable<EditorModel, EffectStore>.weakToStrongObjects()

    static func of(_ model: EditorModel) -> EffectStore {
        if let s = stores.object(forKey: model) { return s }
        let s = EffectStore(model: model)
        stores.setObject(s, forKey: model)
        return s
    }

    func loadLists() async {
        guard lists.filters.isEmpty, let model else { return }
        await trying { lists = try await model.request("effects", as: EffectLists.self) }
    }

    func loadStickers() async {
        guard stickers.isEmpty, let model else { return }
        await trying { stickers = try await model.request("stickers", as: [StickerGroup].self) }
    }

    /// The groups with only the stickers that every word of `text` finds.
    static func found(_ groups: [StickerGroup], _ text: String) -> [StickerGroup] {
        let words = text.lowercased().split(separator: " ")
        guard !words.isEmpty else { return groups }
        return groups.compactMap { g in
            let items = g.items.filter { s in
                let about = "\(s.name) \(s.words) \(s.id)".lowercased()
                return words.allSatisfy { about.contains($0) }
            }
            return items.isEmpty ? nil : StickerGroup(group: g.group, items: items)
        }
    }

    func sticker(_ id: String) async -> UIImage? {
        if let known = small.object(forKey: id as NSString) { return known }
        guard let img = await picture("sticker_picture", { try EngineArgs.effect(id: id) }) else {
            return nil
        }
        small.setObject(img, forKey: id as NSString)
        return img
    }

    /// A picture of the project's `assets/`, as a document names it.
    func asset(_ file: String) async -> UIImage? {
        if let known = small.object(forKey: file as NSString) { return known }
        guard let dir = model?.projectDir else { return nil }
        let url = URL(fileURLWithPath: dir).appendingPathComponent(file)
        guard let img = await Task.detached(operation: { EditorMediaLoader.decodeImage(at: url) }).value
        else { return nil }
        small.setObject(img, forKey: file as NSString)
        return img
    }

    func loadStrip(_ source: LookSource?) async {
        guard let source, source != asked, source != strip?.source else { return }
        asked = source
        defer { asked = nil }
        guard let img = await picture("looks_strip", { try EngineArgs.looksStrip(source) }),
            let sheet = img.cgImage, sheet.height > 0
        else { return }
        let side = sheet.height
        let cells = (0..<sheet.width / side).compactMap {
            sheet.cropping(to: CGRect(x: $0 * side, y: 0, width: side, height: side)).map {
                UIImage(cgImage: $0)
            }
        }
        strip = (source, cells)
    }

    func loadWhole(_ rec: Int64) async {
        guard whole?.rec != rec else { return }
        if let img = await picture("whole_screen", { try EngineJSON.args(["rec_ns": rec]) }) {
            whole = (rec, img)
        }
    }

    /// Plays the sound effect `id`, or stops it when it plays.
    func play(_ id: String) async {
        let again = playing == id
        stopSound()
        guard !again, let model else { return }
        playing = id
        await trying {
            let made = try await model.request(
                "effect_sound", argsJSON: try EngineArgs.effect(id: id), as: MadeFile.self)
            guard playing == id else { return }
            let p = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: made.path))
            player = p
            p.play()
            try? await Task.sleep(for: .seconds(p.duration))
            if player === p { stopSound() }
        }
        if player == nil, playing == id { playing = nil }
    }

    private(set) var playing: String?

    func stopSound() {
        player?.stop()
        player = nil
        playing = nil
    }

    private func picture(_ action: String, _ args: () throws -> String) async -> UIImage? {
        guard let model else { return nil }
        do {
            let reply = try await model.callAside(action, try args())
            let made = try EngineJSON.decode(MadeFile.self, from: reply)
            let url = URL(fileURLWithPath: made.path)
            return await Task.detached { EditorMediaLoader.decodeImage(at: url) }.value
        } catch {
            return nil
        }
    }

    private func trying(_ work: () async throws -> Void) async {
        do {
            try await work()
            error = nil
        } catch {
            self.error = EngineErrorText.of(error)
        }
    }
}
