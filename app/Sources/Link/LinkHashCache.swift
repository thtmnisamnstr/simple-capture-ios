import Foundation
import SCLink
import SCLinkProtocol

/// SHA-256 of project files, cached by (path, size, modification time) as G.5 asks, and kept in
/// `<Application Support>/simple-capture/link/hashes.json` so a relaunch does not hash
/// gigabytes again. Paths are relative to the projects folder: the app container's absolute path
/// changes when the app is updated.
actor LinkHashCache {
    nonisolated struct Key: Hashable, Codable, Sendable {
        var path: String
        var size: Int64
        /// Nanoseconds since 1970, from `contentModificationDate`.
        var mtime_ns: Int64
    }

    private struct File: Codable {
        var v = 1
        var entries: [Entry]
    }

    private struct Entry: Codable {
        var key: Key
        var sha256: String
    }

    private let url: URL?
    private var hashes: [Key: String] = [:]
    private var dirty = false
    /// How many files were read to hash them (tests prove the cache is used).
    private(set) var hashedFiles = 0
    private let hasher: @Sendable (URL) throws -> String

    /// `url` nil keeps the cache in memory only.
    init(url: URL?, hasher: @escaping @Sendable (URL) throws -> String = { try FileHash.sha256(of: $0) }) {
        self.url = url
        self.hasher = hasher
        if let url, let data = try? Data(contentsOf: url),
            let file = try? JSONDecoder().decode(File.self, from: data), file.v == 1
        {
            for e in file.entries { hashes[e.key] = e.sha256 }
        }
    }

    nonisolated static func mtimeNs(_ date: Date?) -> Int64 {
        guard let date else { return 0 }
        return Int64((date.timeIntervalSince1970 * 1_000_000_000).rounded())
    }

    func cached(_ key: Key) -> String? { hashes[key] }

    /// The cached hash, or the file hashed now and remembered.
    func hash(_ key: Key, file: URL) throws -> String {
        if let h = hashes[key] { return h }
        let h = try hasher(file)
        hashedFiles += 1
        hashes[key] = h
        dirty = true
        return h
    }

    /// Keeps only the entries in `keep`: older versions of a file and deleted files go.
    func prune(keeping keep: Set<Key>) {
        let before = hashes.count
        hashes = hashes.filter { k, _ in keep.contains(k) }
        if hashes.count != before { dirty = true }
    }

    /// Drops every entry of the project folder `name`, so its files are hashed again (a push
    /// the other device refused with a cached hash, desktop ADR-091).
    func forget(folder name: String) {
        let before = hashes.count
        hashes = hashes.filter { k, _ in !k.path.hasPrefix(name + "/") }
        if hashes.count != before { dirty = true }
    }

    /// Hashes for pushing the project folder `folder` (desktop ADR-091 `PushHashes`): each file
    /// is looked up under the same key `LibraryProjectProvider` uses (the folder's name and the
    /// path in it, the size and the modification time read now), so a project hashed ahead of
    /// time is sent without reading it twice. A file not cached yet is hashed and remembered.
    nonisolated func pushHashes(folder: URL) -> PushHashes {
        let name = folder.standardizedFileURL.resolvingSymlinksInPath().lastPathComponent
        return PushHashes { [self] file, path, size in
            let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate
            let key = Key(path: "\(name)/\(path)", size: size, mtime_ns: Self.mtimeNs(modified))
            return try await self.hash(key, file: file)
        }
    }

    /// Writes the cache if anything changed.
    func save() {
        guard dirty, let url else { return }
        let file = File(
            entries: hashes.map { Entry(key: $0.key, sha256: $0.value) }.sorted { $0.key.path < $1.key.path })
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(file).write(to: url, options: [.atomic])
            dirty = false
        } catch {
            // A cache that cannot be written is only slower next launch.
        }
    }
}
