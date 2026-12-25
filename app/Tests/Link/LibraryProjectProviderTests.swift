import Foundation
import SCLink
import SCLinkProtocol
import Testing

@testable import SimpleCapture

/// docs/PLAN.md M9.2: the link's view of the Library — states, file lists in G.5 transfer order,
/// the persisted hash cache, the poster JPEG and the "On your Mac" marker.
@Suite(.serialized)
struct LibraryProjectProviderTests {
    let root: URL
    let backend: LinkFakeBackend
    let a: URL
    let b: URL

    init() async throws {
        backend = LinkFakeBackend()
        root = try LinkFixtures.tempDir("link-provider")
        a = try LinkFixtures.project(in: root, folder: "2026-12-01 10.00.00 A.sc", id: "id-a")
        b = try LinkFixtures.project(in: root, folder: "2026-12-02 10.00.00 B.sc", id: "id-b")
        backend.set([
            LinkFixtures.item(a, title: "A", created: "2026-12-01T10:00:00+00:00"),
            LinkFixtures.item(b, title: "B", created: "2026-12-02T10:00:00+00:00"),
        ])
    }

    private func provider(
        cacheURL: URL? = nil, busy: Set<String> = [], log: ActivityLog? = nil
    ) -> (LibraryProjectProvider, LinkHashCache) {
        let cache = LinkHashCache(url: cacheURL)
        let p = LibraryProjectProvider(
            backend: backend, activity: FixedProjectActivity(dirs: busy), cache: cache,
            onActivity: { log?.add($0) })
        return (p, cache)
    }

    @Test func filesAreListedInTransferOrderWithoutLockThumbsOrDotPaths() async throws {
        let (p, _) = provider()
        let files = try await p.files(of: "id-a")
        #expect(
            files.map(\.path) == [
                "tracks/device_audio.mov", "tracks/screen-000.mov", "journal.jsonl", "project.json",
            ])
        for f in files {
            let url = a.appendingPathComponent(f.path)
            #expect(f.sha256 == (try FileHash.sha256(of: url)))
            #expect(f.bytes == Int64(try Data(contentsOf: url).count))
        }
        try OnMacMarker.write(a, rev: "x")
        #expect(try await p.files(of: "id-a").map(\.path).contains(OnMacMarker.name) == false)
        await #expect(throws: ProviderError.notFound) { try await p.files(of: "nope") }
    }

    @Test func revIsNullUntilHashedThenComesFromTheCache() async throws {
        let (p, cache) = provider()
        var list = try await p.projects()
        #expect(list.map(\.id) == ["id-b", "id-a"], "newest first")
        #expect(list.allSatisfy { $0.rev == nil && $0.state == .ready })
        #expect(list[1].title == "A")
        #expect(list[1].name == "2026-12-01 10.00.00 A.sc")
        #expect(list[1].durationNs == 6_000_000_000)

        #expect(await p.warm() == 2)
        let hashed = await cache.hashedFiles
        #expect(hashed == 8)
        list = try await p.projects()
        let files = try await p.files(of: "id-a")
        #expect(list[1].rev == Rev.compute(files))
        #expect(list[1].bytes == files.reduce(0) { $0 + $1.bytes })
        #expect(await cache.hashedFiles == hashed, "nothing hashed twice")
    }

    /// Desktop ADR-114: only a project whose last save says so carries the time of its change.
    @Test func theListSaysWhenAProjectWasLastChanged() async throws {
        let edit = ProjectEdit(at: 9, base: 4)
        backend.changed = ["2026-12-01 10.00.00 A.sc": edit]
        let list = try await provider().0.projects()
        #expect(list.map(\.edited) == [nil, edit])
    }

    /// The pointer and its pictures are parts of the project like any other (desktop ADR-116).
    @Test func thePointersFilesAreSent() async throws {
        try FileManager.default.createDirectory(
            at: a.appendingPathComponent("pointers"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: a.appendingPathComponent("cursor.jsonl"))
        try Data("png".utf8).write(to: a.appendingPathComponent("pointers/1.png"))
        let paths = try await provider().0.files(of: "id-a").map(\.path)
        #expect(paths.contains("cursor.jsonl") && paths.contains("pointers/1.png"))
        #expect(paths.last == "project.json")
    }

    @Test func theHashCacheSurvivesARelaunchAndNoticesChanges() async throws {
        let cacheURL = root.appendingPathComponent("data/link/hashes.json")
        let (first, firstCache) = provider(cacheURL: cacheURL)
        _ = try await first.files(of: "id-a")
        #expect(await firstCache.hashedFiles == 4)
        #expect(FileManager.default.fileExists(atPath: cacheURL.path))

        let (second, secondCache) = provider(cacheURL: cacheURL)
        _ = try await second.files(of: "id-a")
        #expect(await secondCache.hashedFiles == 0, "a relaunch reuses the saved hashes")

        let changed = LinkFixtures.bytes(30_002, seed: 9)
        try changed.write(to: a.appendingPathComponent("tracks/device_audio.mov"))
        let files = try await second.files(of: "id-a")
        #expect(await secondCache.hashedFiles == 1, "only the changed file is hashed again")
        #expect(files.first { $0.path == "tracks/device_audio.mov" }?.sha256 == FileHash.sha256(of: changed))
    }

    @Test func statesFollowTheRecorderTheEditorAndTheLock() async throws {
        let c = try LinkFixtures.project(in: root, folder: "2026-12-03 10.00.00 C.sc", id: "id-c")
        let d = try LinkFixtures.project(
            in: root, folder: "2026-12-04 10.00.00 D.sc", id: "id-d", extra: [".lock": Data("1 t".utf8)])
        backend.set([
            LinkFixtures.item(a, title: "A", created: "2026-12-01T10:00:00+00:00"),
            LinkFixtures.item(b, title: "B", state: .recording, created: "2026-12-02T10:00:00+00:00"),
            LinkFixtures.item(c, title: "C", created: "2026-12-03T10:00:00+00:00"),
            LinkFixtures.item(d, title: "D", created: "2026-12-04T10:00:00+00:00"),
        ])
        let (p, _) = provider(busy: [c.path])
        let states = Dictionary(uniqueKeysWithValues: try await p.projects().map { ($0.id, $0.state) })
        #expect(states == ["id-a": .ready, "id-b": .recording, "id-c": .busy, "id-d": .busy])
        for id in ["id-b", "id-c", "id-d"] {
            await #expect(throws: ProviderError.notReady) { try await p.files(of: id) }
        }
        #expect(try await p.poster(of: "id-b") == nil, "no poster while recording")
        #expect(try await p.files(of: "id-a").count == 4)
    }

    @Test func anUnreadableProjectIsNotOffered() async throws {
        var broken = LinkFixtures.item(b, title: "B", created: "2026-12-02T10:00:00+00:00")
        broken.unreadable = "This recording was made by a newer version of simple-capture."
        backend.set([LinkFixtures.item(a, title: "A", created: "2026-12-01T10:00:00+00:00"), broken])
        let (p, _) = provider()
        #expect(try await p.projects().map(\.id) == ["id-a"])
        await #expect(throws: ProviderError.notFound) { try await p.files(of: "id-b") }
    }

    @Test func onlyAddYourselfMakesAProjectBusy() async throws {
        let router = await AppRouter()
        let activity = await ProjectActivity(router: router)
        #expect(await activity.busyDirs().isEmpty)
        await router.openEditor(a.path)
        #expect(await activity.busyDirs().isEmpty, "Handoff copies the project open in the editor (ADR-066)")
        await router.present(.addYourself(projectDir: b.path))
        #expect(await activity.busyDirs() == [ProjectActivity.standard(b.path)])
        #expect(await activity.holdsScreenAwake)
        await router.showLibrary()
        #expect(await activity.busyDirs().isEmpty)
        #expect(await !activity.holdsScreenAwake)
    }

    @Test func thePosterIsAJPEGAtMost480PixelsWide() async throws {
        let (p, _) = provider()
        let jpeg = try #require(try await p.poster(of: "id-a"))
        let info = try #require(LinkFixtures.imageInfo(jpeg))
        #expect(info.type == "public.jpeg")
        #expect(info.width == 480)
        #expect(info.height == 270)
        let listed = try #require(try await p.projects().first { $0.id == "id-a" }?.poster)
        #expect(listed == PosterInfo(bytes: Int64(jpeg.count), sha256: FileHash.sha256(of: jpeg)))
        // Counted for id-a only: the list also draws the other folders' missing posters in the
        // background, at any moment.
        let folder = try #require(try await p.projects().first { $0.id == "id-a" }?.name)
        let calls = backend.posterCalls(for: folder)
        _ = try await p.poster(of: "id-a")
        #expect(backend.posterCalls(for: folder) == calls, "the PNG and the JPEG are cached")
    }

    /// A Mac asks for each file by itself; every request used to list the whole Library.
    @Test func theLibraryIsListedOnceForAWholeCopy() async throws {
        let (p, _) = provider()
        _ = try await p.projects()
        for file in try await p.files(of: "id-a") {
            await try p.openFile(project: "id-a", path: file.path, offset: 0).close()
        }
        _ = try await p.poster(of: "id-a")
        #expect(await p.title(of: "id-a") == "A")
        try await p.markDone(project: "id-a", rev: "r")
        #expect(backend.libraryCalls == 1)

        // Its state is asked each time, and a project saved or moved since is looked up again.
        let lock = a.appendingPathComponent(".lock")
        try Data("1 t".utf8).write(to: lock)
        await #expect(throws: ProviderError.notReady) { try await p.files(of: "id-a") }
        try FileManager.default.removeItem(at: lock)
        #expect(backend.libraryCalls == 1)
        let moved = root.appendingPathComponent("2026-12-01 10.00.00 Renamed.sc")
        try FileManager.default.moveItem(at: a, to: moved)
        backend.set([LinkFixtures.item(moved, title: "Renamed", created: "2026-12-01T10:00:00+00:00")])
        #expect(await p.title(of: "id-a") == "Renamed")
        #expect(backend.libraryCalls == 2)
        try Data(#"{"schema_version":1,"id":"id-new","title":"Renamed"}"#.utf8)
            .write(to: moved.appendingPathComponent("project.json"))
        await #expect(throws: ProviderError.notFound) { try await p.files(of: "id-a") }
        #expect(try await p.files(of: "id-new").count == 4)
    }

    @Test func aListReadsAPosterOnlyWhenItChanged() async throws {
        let (p, _) = provider()
        _ = try await p.poster(of: "id-a")
        let first = try #require(try await p.projects().first { $0.id == "id-a" }?.poster)
        let jpeg = a.appendingPathComponent(LinkPoster.cacheName)
        try FileManager.default.removeItem(at: jpeg)
        #expect(try await p.projects().first { $0.id == "id-a" }?.poster == first)
        #expect(!FileManager.default.fileExists(atPath: jpeg.path), "the poster was not read again")

        try LinkFixtures.png(width: 640, height: 640, to: a.appendingPathComponent("thumbs/poster-v1.png"))
        let next = try #require(try await p.projects().first { $0.id == "id-a" }?.poster)
        #expect(next != first)
        let served = try #require(try await p.poster(of: "id-a"))
        #expect(next.sha256 == FileHash.sha256(of: served))
    }

    /// A list never waits for a poster to be drawn (it ran past the request limit on a slow
    /// device); the poster is drawn in the background and the next list has it.
    @Test func aMissingPosterIsDrawnAfterTheListNotDuringIt() async throws {
        let (p, _) = provider()
        let first = try #require(try await p.projects().first { $0.id == "id-a" })
        #expect(first.poster == nil)
        var listed: PosterInfo?
        for _ in 0..<100 where listed == nil {
            try await Task.sleep(for: .milliseconds(50))
            listed = try await p.projects().first { $0.id == "id-a" }?.poster
        }
        #expect(listed != nil, "drawn in the background")
    }

    @Test func openFileReadsFromAnOffsetAndRefusesUnsentPaths() async throws {
        let (p, _) = provider()
        let reader = try await p.openFile(project: "id-a", path: "tracks/screen-000.mov", offset: 199_990)
        let tail = try await reader.read(upTo: 100)
        await reader.close()
        #expect(tail == LinkFixtures.bytes(200_000, seed: 1).suffix(10))
        for bad in ["../x", ".DS_Store", "tracks/.hidden", "thumbs/strip.png", "missing.mov", "/etc/hosts"] {
            await #expect(throws: ProviderError.notFound) {
                _ = try await p.openFile(project: "id-a", path: bad, offset: 0)
            }
        }
    }

    @Test func doneMarksTheProjectOnYourMacUntilItChanges() async throws {
        let log = ActivityLog()
        let (p, _) = provider(log: log)
        let rev = Rev.compute(try await p.files(of: "id-a"))
        try await p.markDone(project: "id-a", rev: rev)
        #expect(OnMacMarker.read(a)?.rev == rev)
        #expect(log.all.contains(.copied(title: "A")))
        #expect(log.all.contains(.markersChanged))
        #expect(
            FileManager.default.fileExists(atPath: a.appendingPathComponent("project.json").path),
            "never deletes")

        _ = await p.warm()
        #expect(OnMacMarker.exists(a), "unchanged: the marker stays")

        try Data(#"{"schema_version":1,"id":"id-a","title":"Edited"}"#.utf8)
            .write(to: a.appendingPathComponent("project.json"))
        let before = log.all.count
        _ = await p.warm()
        #expect(!OnMacMarker.exists(a), "the Mac's copy is older now")
        #expect(log.all.dropFirst(before).contains(.markersChanged))
    }
}
