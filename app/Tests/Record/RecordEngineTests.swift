import Foundation
import Testing

@testable import SimpleCapture

/// docs/PLAN.md M2.6 and M2.7 through the real Rust engine: a take made on the Record screen's
/// model lands in the Library, and a take cut short by a crash is recovered at the next launch.
@MainActor
@Suite(.serialized) struct RecordEngineTests {
    static func paths(_ root: URL) throws -> AppPaths {
        let p = AppPaths(
            projects: root.appendingPathComponent("Documents", isDirectory: true),
            data: root.appendingPathComponent("data", isDirectory: true),
            tmp: root.appendingPathComponent("tmp", isDirectory: true),
            fonts: try #require(Bundle.main.resourceURL).appendingPathComponent("fonts", isDirectory: true))
        for d in [p.projects, p.data, p.tmp] {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return p
    }

    static func item(_ library: Library, folder: String) -> ProjectSummary? {
        library.items.first { $0.folderName == folder }
    }

    @Test func aTakeLandsInTheLibrary() async throws {
        let rig = try RecordRig()
        let paths = try Self.paths(rig.root)
        let client = try EngineClient(paths: paths, appVersion: "test")
        let m = rig.model(backend: EngineRecordingBackend(client: client))
        await m.appear()
        await m.record()
        #expect(m.phase == .recording)
        #expect(try await rig.wait { m.elapsedNs > 800_000_000 })
        m.togglePause()
        try await Task.sleep(for: .milliseconds(400))
        m.togglePause()
        #expect(try await rig.wait { m.elapsedNs > 1_400_000_000 })
        await m.stop()
        let dir = try #require(rig.done.first ?? nil)
        let folder = (dir as NSString).lastPathComponent
        #expect(folder.hasSuffix(" Recording.sc"))

        let library = try await client.appDecoded("library", as: Library.self)
        let item = try #require(Self.item(library, folder: folder))
        #expect(item.state == .finalized)
        let duration = try #require(item.duration_ns)
        #expect(
            duration > 1_000_000_000 && duration < 3_000_000_000, "the pause is not in the take: \(duration)")
        #expect(item.has_camera)
    }

    @Test func aTakeCutShortByACrashIsRecoveredAtTheNextLaunch() async throws {
        let rig = try RecordRig()
        let paths = try Self.paths(rig.root)
        let first = try EngineClient(paths: paths, appVersion: "test")
        var o = SyntheticCaptureSource.Options()
        o.mainWidth = 320
        o.mainHeight = 180
        o.cameraSize = (192, 112)
        let source = SyntheticCaptureSource(options: o)
        let recorder = Recorder(
            source: source, backend: EngineRecordingBackend(client: first),
            environment: RecorderEnvironment(
                thermalState: { .nominal }, freeBytes: { _ in 10_000_000_000 }, checkIntervalMs: 1000))
        try await recorder.start()
        let dir = try #require(recorder.projectDir)
        try await Task.sleep(for: .milliseconds(2_600))
        // The crash: samples stop and nothing is finalized or unlocked; the files hold the
        // fragments written so far (one per second).
        await source.stop()

        let relaunched = try EngineClient(paths: paths, appVersion: "test")
        let folder = (dir as NSString).lastPathComponent
        let library = try await relaunched.appDecoded("library", as: Library.self)
        let item = try #require(Self.item(library, folder: folder))
        #expect(item.state == .recovered, "the Library marks it Recovered")
        #expect((item.duration_ns ?? 0) >= 900_000_000, "at least one fragment survives")
        let report = try await relaunched.appDecoded("recovery_report", as: [RecoveryReport].self)
        let entry = try #require(report.first { ($0.dir as NSString).lastPathComponent == folder })
        #expect(entry.outcome == .recovered)
        _ = try await relaunched.openEditor(dir: item.dir)
        await relaunched.closeEditor()
    }
}
