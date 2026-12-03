import Foundation
import UIKit

/// Library posters (docs/FFI.md `poster`): asks the engine for the PNG path, decodes it off the
/// main actor, and keeps the decoded image in memory. Emptied on a memory warning
/// (`.scDropImageCaches`, docs/PLAN.md D.6).
@MainActor
final class PosterCache {
    static let shared = PosterCache()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private var observer: (any NSObjectProtocol)?

    init(center: NotificationCenter = .default) {
        cache.countLimit = 120
        observer = center.addObserver(forName: .scDropImageCaches, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.removeAll() }
        }
    }

    /// The key changes when the picture can have changed: an edit (`modified_s`), recovery, or a
    /// new length (the desktop's `?v=state-duration`).
    nonisolated static func key(for item: ProjectSummary) -> String {
        "\(item.dir)#\(item.modified_s)#\(item.state.rawValue)#\(item.length_ns)"
    }

    func cached(_ item: ProjectSummary) -> UIImage? {
        cache.object(forKey: Self.key(for: item) as NSString)
    }

    /// The poster, or nil while the take is being written, when its project can't be read, or
    /// when no picture can be made.
    func poster(for item: ProjectSummary, backend: any LibraryBackend) async -> UIImage? {
        guard item.state != .recording, item.unreadable == nil else { return nil }
        let key = Self.key(for: item)
        if let image = cache.object(forKey: key as NSString) { return image }
        if let task = inFlight[key] { return await task.value }
        let name = item.folderName
        let fallback = URL(fileURLWithPath: item.dir).appendingPathComponent("thumbs/poster-v1.png").path
        let task = Task<UIImage?, Never> {
            // The engine renders or reuses the PNG; while the app is inactive it refuses, and the
            // file from an earlier render is used instead.
            let path = (try? await backend.poster(name: name)) ?? fallback
            return await Self.decode(path)
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image { cache.setObject(image, forKey: key as NSString) }
        return image
    }

    func removeAll() {
        cache.removeAllObjects()
    }

    /// Reads and decodes the PNG on a background thread so scrolling never waits for it.
    nonisolated static func decode(_ path: String) async -> UIImage? {
        await Task.detached(priority: .utility) {
            guard FileManager.default.fileExists(atPath: path), let image = UIImage(contentsOfFile: path)
            else {
                return nil
            }
            return image.preparingForDisplay() ?? image
        }.value
    }
}
