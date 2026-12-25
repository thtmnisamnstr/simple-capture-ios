import Foundation
import SCLink
import SCLinkProtocol

/// The "On your Mac" marker (docs/PLAN.md G.5 `done`): a dot file in the project folder, so the
/// link never sends it, that Rust's Library reports as `on_mac` (rust/sc-mobile/src/library.rs
/// `ON_MAC_MARKER`). It records the `rev` the Mac has; once the project changes, the provider
/// removes it the next time it hashes the project.
nonisolated enum OnMacMarker {
    static let name = ".on-mac.json"

    struct Contents: Codable, Equatable, Sendable {
        var v = 1
        var rev: String
        var at: Date
    }

    static func read(_ dir: URL) -> Contents? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder.link.decode(Contents.self, from: data)
    }

    static func exists(_ dir: URL) -> Bool {
        FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path)
    }

    static func write(_ dir: URL, rev: String, at: Date = Date()) throws {
        try JSONEncoder.link.encode(Contents(rev: rev, at: at))
            .write(to: dir.appendingPathComponent(name), options: [.atomic])
    }

    static func remove(_ dir: URL) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
    }
}

/// What the provider is doing, for the link screen's live status.
nonisolated enum ProviderActivity: Equatable, Sendable {
    /// A Mac asked for a project's file list (hashing may take a while).
    case preparing(title: String)
    /// A Mac is reading a project's files.
    case sending(title: String)
    /// A Mac reported `done`; the project now shows "On your Mac".
    case copied(title: String)
    /// "On your Mac" markers were added or removed: the Library should reload.
    case markersChanged
}

/// The phone app's projects for the link server (docs/PLAN.md M9.2, G.5): the list comes from
/// the engine's Library JSON, files are read straight from the project folders, hashes come from
/// `LinkHashCache`. A project is `recording` while its take is being written, `busy` while the
/// editor or Add Yourself has it open or the engine holds its `.lock`, else `ready`.
actor LibraryProjectProvider: ProjectProvider {
    private let backend: any LibraryBackend
    private let activity: any ProjectActivitySource
    private let cache: LinkHashCache
    private let onActivity: @Sendable (ProviderActivity) -> Void
    /// Folders whose poster the engine is drawing for a later list.
    private var postersDrawing: Set<String> = []
    /// What the last list read, by the state of the file it was read from.
    private var folders: [String: Folder] = [:]
    private var ids: [LinkHashCache.Key: String] = [:]
    private var posters: [String: (drawn: LinkHashCache.Key, info: PosterInfo)] = [:]

    init(
        backend: any LibraryBackend, activity: any ProjectActivitySource, cache: LinkHashCache,
        onActivity: @escaping @Sendable (ProviderActivity) -> Void = { _ in }
    ) {
        self.backend = backend
        self.activity = activity
        self.cache = cache
        self.onActivity = onActivity
    }

    /// One project as the provider sees it.
    struct Folder: Sendable {
        var id: String
        var dir: URL
        var item: ProjectSummary
        var state: SCLinkProtocol.ProjectState
        /// Its `project.json` when it was listed.
        var file: LinkHashCache.Key
    }

    // MARK: ProjectProvider

    func projects() async throws -> [SCLinkProtocol.ProjectSummary] {
        var out: [SCLinkProtocol.ProjectSummary] = []
        var markersChanged = false
        let edits = (try? await backend.edits()) ?? [:]
        for f in try await list() {
            let files = try? ProjectFiles.scan(f.dir)
            var rev: String?
            if f.state == .ready, let files, let entries = await cache.known(files) {
                let r = Rev.compute(entries)
                rev = r
                markersChanged = clearStaleMarker(f.dir, rev: r) || markersChanged
            }
            // A missing poster is drawn in the background, never while the device waits for the
            // list: drawing several on a slow device ran past the 30 s request limit.
            let poster = f.state == .recording ? nil : posterInfo(f)
            if poster == nil, f.state == .ready {
                drawPosterLater(f.dir.lastPathComponent)
            }
            out.append(
                SCLinkProtocol.ProjectSummary(
                    id: f.id, name: f.dir.lastPathComponent, title: f.item.title,
                    createdAt: f.item.created_at,
                    durationNs: f.item.length_ns, bytes: files?.reduce(0) { $0 + $1.key.size } ?? 0, rev: rev,
                    state: f.state, poster: poster, edited: edits[f.dir.lastPathComponent]))
        }
        if markersChanged { onActivity(.markersChanged) }
        return out
    }

    func files(of project: String) async throws -> [FileEntry] {
        let f = try await folder(project)
        guard f.state == .ready else { throw ProviderError.notReady }
        onActivity(.preparing(title: f.item.title))
        let entries = try await cache.hashed(ProjectFiles.scan(f.dir))
        await cache.save()
        if clearStaleMarker(f.dir, rev: Rev.compute(entries)) { onActivity(.markersChanged) }
        return entries
    }

    func localFolder(of project: String) async -> URL? { try? await folder(project).dir }

    func openFile(project: String, path: String, offset: Int64) async throws -> any ProjectFileReader {
        let f = try await folder(project)
        guard LinkPath.isValid(path), LinkPath.isSent(path) else { throw ProviderError.notFound }
        let url = f.dir.appendingPathComponent(path)
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true else {
            throw ProviderError.notFound
        }
        onActivity(.sending(title: f.item.title))
        do {
            return try FileHandleReader(url: url, offset: offset)
        } catch {
            throw ProviderError.io(error.localizedDescription)
        }
    }

    func poster(of project: String) async throws -> Data? {
        let f = try await folder(project)
        guard f.state != .recording else { return nil }
        let png = Self.posterPNG(f)
        if !FileManager.default.fileExists(atPath: png.path) {
            guard f.state == .ready, (try? await backend.poster(name: f.dir.lastPathComponent)) != nil else {
                return nil
            }
        }
        return LinkPoster.jpeg(fromPNG: png, projectDir: f.dir)
    }

    func markDone(project: String, rev: String) async throws {
        let f = try await folder(project)
        do {
            try OnMacMarker.write(f.dir, rev: rev)
        } catch {
            throw ProviderError.io(error.localizedDescription)
        }
        onActivity(.copied(title: f.item.title))
        onActivity(.markersChanged)
    }

    // MARK: Hashing ahead of time

    /// Hashes every ready project's files that are not cached yet (G.5: "the phone hashes files
    /// when a take is finalized"), removes stale "On your Mac" markers, drops cache entries for
    /// files that are gone, and saves the cache. Returns how many projects now have a `rev`.
    @discardableResult
    func warm() async -> Int {
        guard let all = try? await list() else { return 0 }
        var keep = Set<LinkHashCache.Key>()
        var hashed = 0
        var markersChanged = false
        for f in all {
            guard let files = try? ProjectFiles.scan(f.dir) else { continue }
            keep.formUnion(files.map(\.key))
            guard f.state == .ready, let entries = try? await cache.hashed(files) else { continue }
            hashed += 1
            markersChanged = clearStaleMarker(f.dir, rev: Rev.compute(entries)) || markersChanged
        }
        await cache.prune(keeping: keep)
        await cache.save()
        if markersChanged { onActivity(.markersChanged) }
        return hashed
    }

    // MARK: Folders

    /// The Library's projects whose `project.json` loads and has an id, newest first.
    private func list() async throws -> [Folder] {
        let items: [ProjectSummary]
        do {
            items = try await backend.library().items
        } catch {
            throw ProviderError.io(EngineErrorText.of(error))
        }
        let busy = await activity.busyDirs()
        let out = LibraryOrder.newestFirst(items).compactMap { item -> Folder? in
            let dir = URL(fileURLWithPath: item.dir)
            guard item.unreadable == nil, let file = Self.projectFile(dir),
                let id = ids[file] ?? Self.projectID(dir)
            else { return nil }
            return Folder(
                id: id, dir: dir, item: item, state: Self.state(item, dir: dir, busy: busy), file: file)
        }
        folders = Dictionary(out.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        ids = Dictionary(out.map { ($0.file, $0.id) }, uniquingKeysWith: { first, _ in first })
        return out
    }

    /// The Library title of the project `id`, for "… is copying “<title>”" (desktop ADR-091).
    func title(of id: String) async -> String? { try? await folder(id).item.title }

    /// A Mac asks for every file by itself, so the Library is read again only when this project's
    /// `project.json` is not the one last listed.
    private func folder(_ id: String) async throws -> Folder {
        if var f = folders[id], f.item.state != .recording, Self.projectFile(f.dir) == f.file {
            f.state = Self.state(f.item, dir: f.dir, busy: await activity.busyDirs())
            return f
        }
        guard let f = try await list().first(where: { $0.id == id }) else { throw ProviderError.notFound }
        return f
    }

    private nonisolated static func projectFile(_ dir: URL) -> LinkHashCache.Key? {
        key(dir.appendingPathComponent(LinkPath.projectFile))
    }

    private nonisolated static func key(_ file: URL) -> LinkHashCache.Key? {
        guard let v = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
            let size = v.fileSize
        else { return nil }
        return .init(
            path: file.path, size: Int64(size), mtime_ns: LinkHashCache.mtimeNs(v.contentModificationDate))
    }

    nonisolated static func state(_ item: ProjectSummary, dir: URL, busy: Set<String>)
        -> SCLinkProtocol.ProjectState
    {
        if item.state == .recording { return .recording }
        if busy.contains(ProjectActivity.standard(dir.path)) { return .busy }
        if FileManager.default.fileExists(atPath: dir.appendingPathComponent(".lock").path) { return .busy }
        return .ready
    }

    private struct IDOnly: Decodable {
        var id: String
    }

    nonisolated static func projectID(_ dir: URL) -> String? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(LinkPath.projectFile)),
            let p = try? JSONDecoder().decode(IDOnly.self, from: data), !p.id.isEmpty
        else { return nil }
        return p.id
    }

    /// Removes the marker when the project no longer matches the `rev` the Mac copied. Returns
    /// whether it removed one.
    private nonisolated func clearStaleMarker(_ dir: URL, rev: String) -> Bool {
        guard let m = OnMacMarker.read(dir), m.rev != rev else { return false }
        OnMacMarker.remove(dir)
        return true
    }

    private func drawPosterLater(_ name: String) {
        guard postersDrawing.insert(name).inserted else { return }
        let backend = backend
        Task.detached(priority: .utility) { [weak self] in
            _ = try? await backend.poster(name: name)
            await self?.posterDrawn(name)
        }
    }

    private func posterDrawn(_ name: String) {
        postersDrawing.remove(name)
    }

    private nonisolated static func posterPNG(_ f: Folder) -> URL {
        f.dir.appendingPathComponent("thumbs/poster-v1.png")
    }

    /// Of a poster the engine already drew.
    private func posterInfo(_ f: Folder) -> PosterInfo? {
        let png = Self.posterPNG(f)
        guard let drawn = Self.key(png) else { return nil }
        if let known = posters[drawn.path], known.drawn == drawn { return known.info }
        guard let jpeg = LinkPoster.jpeg(fromPNG: png, projectDir: f.dir) else { return nil }
        let info = PosterInfo(bytes: Int64(jpeg.count), sha256: FileHash.sha256(of: jpeg))
        posters[drawn.path] = (drawn, info)
        return info
    }
}
