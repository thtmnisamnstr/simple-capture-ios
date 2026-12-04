import Foundation
import SCLink
import SCLinkProtocol
import Testing

@testable import SimpleCapture

/// iOS ADR-071: finished captures served as `cap-<session>` beside the Library (never listed),
/// `done` marking them merged, merged ones deleted 7 days later, and the bytes read reported.
@Suite struct CaptureProjectProviderTests {
    static let session = "0123456789abcdef"

    /// A Library with one project.
    struct Library: ProjectProvider {
        func projects() async throws -> [SCLinkProtocol.ProjectSummary] {
            [
                SCLinkProtocol.ProjectSummary(
                    id: "p1", name: "One.sc", title: "One", createdAt: "2026-12-01T00:00:00Z", durationNs: 1,
                    bytes: 1,
                    rev: nil, state: .ready, poster: nil)
            ]
        }
        func files(of project: String) async throws -> [FileEntry] {
            guard project == "p1" else { throw ProviderError.notFound }
            return [FileEntry(path: "project.json", bytes: 2, sha256: String(repeating: "0", count: 64))]
        }
        func openFile(project: String, path: String, offset: Int64) async throws -> any ProjectFileReader {
            throw ProviderError.notFound
        }
        func poster(of project: String) async throws -> Data? { Data([1]) }
        func markDone(project: String, rev: String) async throws {
            guard project == "p1" else { throw ProviderError.notFound }
        }
    }

    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var sendingValue: [Double] = []
        private var mergedValue: [String] = []
        func sent(_ f: Double) { lock.withLock { sendingValue.append(f) } }
        func merge(_ s: String) { lock.withLock { mergedValue.append(s) } }
        var sending: [Double] { lock.withLock { sendingValue } }
        var merged: [String] { lock.withLock { mergedValue } }
    }

    /// A finished capture folder as `CaptureFolderBackend` leaves it, plus the phone's record.
    static func capture(in root: URL, session: String = session, complete: Bool = true, created: Date) throws
    {
        let dir = root.appendingPathComponent(session)
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("tracks"), withIntermediateDirectories: true)
        try LinkFixtures.bytes(300_000, seed: 3).write(to: dir.appendingPathComponent("tracks/mic.mov"))
        try LinkFixtures.bytes(500_000, seed: 4).write(to: dir.appendingPathComponent("tracks/camera.mov"))
        if complete {
            try Data(#"{"v":1}"#.utf8).write(to: dir.appendingPathComponent("capture.json"))
        }
        try CaptureStore(root: root).write(
            CaptureRecordFile(session: session, mac_device_id: "mac-1", mac_name: "Mac", created_at: created))
    }

    @Test func capturesAreServedButNeverListed() async throws {
        let root = try LinkFixtures.tempDir("cap-provider")
        defer { try? FileManager.default.removeItem(at: root) }
        try Self.capture(in: root, created: Date())
        try Self.capture(in: root, session: "1111111122222222", complete: false, created: Date())
        let calls = Calls()
        let provider = CaptureProjectProvider(
            base: Library(), store: CaptureStore(root: root), onSending: { _, f in calls.sent(f) },
            onMerged: { calls.merge($0) })

        #expect(try await provider.projects().map(\.id) == ["p1"])
        #expect(try await provider.files(of: "p1").count == 1)
        #expect(try await provider.poster(of: "cap-\(Self.session)") == nil)

        let files = try await provider.files(of: "cap-\(Self.session)")
        #expect(files.map(\.path) == ["tracks/camera.mov", "tracks/mic.mov", "capture.json"])
        #expect(!files.contains { $0.path.hasPrefix(".") }, "the phone's record is never sent")
        let mic = root.appendingPathComponent("\(Self.session)/tracks/mic.mov")
        #expect(files[1].sha256 == (try FileHash.sha256(of: mic)) && files[1].bytes == 300_000)

        await #expect(throws: ProviderError.notReady) {
            _ = try await provider.files(of: "cap-1111111122222222")
        }
        await #expect(throws: ProviderError.notFound) {
            _ = try await provider.openFile(
                project: "cap-1111111122222222", path: "tracks/mic.mov", offset: 0)
        }

        // Reading every file reports the share of the capture read, up to all of it.
        var read = Data()
        for f in files {
            let reader = try await provider.openFile(project: "cap-\(Self.session)", path: f.path, offset: 0)
            while true {
                let chunk = try await reader.read(upTo: 64 * 1024)
                if chunk.isEmpty { break }
                if f.path == "tracks/mic.mov" { read.append(chunk) }
            }
            await reader.close()
        }
        #expect(read == (try Data(contentsOf: mic)))
        #expect(calls.sending.last == 1)
        #expect(calls.sending == calls.sending.sorted())

        try await provider.markDone(project: "p1", rev: "r")
        try await provider.markDone(project: "cap-\(Self.session)", rev: "r")
        #expect(calls.merged == [Self.session])
        #expect(CaptureStore(root: root).record(Self.session)?.merged == true)
        await #expect(throws: ProviderError.notFound) {
            try await provider.markDone(project: "cap-1111111122222222", rev: "r")
        }
    }

    @Test func mergedCapturesAreDeletedSevenDaysAfterDone() throws {
        let root = try LinkFixtures.tempDir("cap-store")
        defer { try? FileManager.default.removeItem(at: root) }
        let t0 = Date(timeIntervalSince1970: 2_000_000_000)
        try Self.capture(in: root, created: t0)
        try Self.capture(in: root, session: "2222222233333333", created: t0)
        let store = CaptureStore(root: root)
        #expect(store.markMerged(Self.session, at: t0))
        #expect(store.all().map(\.merged) == [false, true])
        #expect(store.removeExpired(now: t0 + 6 * 86_400).isEmpty)
        #expect(store.removeExpired(now: t0 + 7 * 86_400) == [Self.session])
        #expect(store.all().map(\.session) == ["2222222233333333"], "a capture not yet collected is kept")
        #expect(store.record("not-a-session") == nil)
    }
}
