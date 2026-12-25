import Foundation
import SCLinkProtocol

@testable import SimpleCapture

/// A Library over real folders in a temporary directory, without the engine.
final class LinkFakeBackend: LibraryBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [SimpleCapture.ProjectSummary] = []
    private var calls = 0
    private var callsByName: [String: Int] = [:]
    private var lists = 0
    private var revs: [String?] = []

    func set(_ items: [SimpleCapture.ProjectSummary]) { lock.withLock { self.items = items } }

    var posterCalls: Int { lock.withLock { calls } }

    /// Poster draws asked for one folder (listing draws other folders' posters in the background).
    func posterCalls(for name: String) -> Int { lock.withLock { callsByName[name, default: 0] } }

    var libraryCalls: Int { lock.withLock { lists } }

    func library() async throws -> Library {
        let items = lock.withLock {
            lists += 1
            return self.items
        }
        return Library(root: "/tmp", free_bytes: nil, items: items)
    }

    /// The `rev` each project was landed with.
    var landedRevs: [String?] { lock.withLock { revs } }

    func land(staged: String, deviceID: String?, rev: String?) async throws -> LibraryLandResult {
        lock.withLock { revs.append(rev) }
        return LibraryLandResult(dir: staged, name: "Landed.sc", already: false, fresh_id: false)
    }

    func landBack(staged: String, deviceID: String?, rev: String, busy: [String]) async throws
        -> LibraryLandBackResult
    {
        lock.withLock { revs.append(rev) }
        return LibraryLandBackResult(
            in_use: false, name: "Landed.sc", already: false, replaced: true, rev: rev)
    }

    var changed: [String: ProjectEdit] = [:]

    func edits() async throws -> [String: ProjectEdit] { changed }
    func rename(name: String, title: String) async throws -> String { "" }
    func trash(name: String) async throws {}

    /// Like the engine: draws `thumbs/poster-v1.png` (960×540 here) when it is missing.
    func poster(name: String) async throws -> String {
        let item = lock.withLock {
            calls += 1
            callsByName[name, default: 0] += 1
            return items.first { $0.folderName == name }
        }
        guard let item else { throw CocoaError(.fileNoSuchFile) }
        let png = URL(fileURLWithPath: item.dir).appendingPathComponent("thumbs/poster-v1.png")
        if !FileManager.default.fileExists(atPath: png.path) {
            try LinkFixtures.png(width: 960, height: 540, to: png)
        }
        return png.path
    }
}
