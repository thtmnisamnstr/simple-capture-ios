import AVFoundation
import Foundation
import Testing
import UIKit

@testable import SimpleCapture

/// docs/PLAN.md M7.4 in the simulator: the synthetic source stands in for the front camera and
/// microphone; the engine's demo project is the clip.
@Suite(.serialized) struct AddYourselfTests {
    static func workDir(_ name: String = #function) -> URL {
        let safe = name.filter { $0.isLetter || $0.isNumber }
        return TestEngine.paths.tmp.appendingPathComponent(
            "add-\(safe)-\(UUID().uuidString)", isDirectory: true)
    }

    static func makeDemo(title: String) async throws -> String {
        let item = try await TestEngine.client.appDecoded(
            "debug_make_demo", ["seconds": 2, "title": title], as: ProjectSummary.self)
        return item.dir
    }

    @Test func recorderWritesCameraAndMicInClipTime() async throws {
        let work = Self.workDir()
        defer { try? FileManager.default.removeItem(at: work) }
        let recorder = AddYourselfRecorder(source: AddYourselfSession.syntheticSource(), workDir: work)
        try await recorder.start()
        let t0 = HostTime.nowNs() + 300_000_000
        recorder.arm(t0HostNs: t0, durationNs: 1_000_000_000)
        try await Task.sleep(for: .milliseconds(1_600))
        let spec = try await recorder.finish(stopHostNs: HostTime.nowNs())

        #expect(spec.t0HostNs == t0)
        #expect(spec.device.id == "ios:synthetic")
        #expect(spec.tracks.map(\.kind) == [.camera, .mic])
        let cam = spec.tracks[0]
        #expect(
            cam.firstSampleRecNs >= 0 && cam.firstSampleRecNs < 40_000_000,
            "first frame \(cam.firstSampleRecNs)")
        // A loaded simulator's software HEVC encoder drops frames; written plus dropped is the
        // clock's one second at 30 fps.
        #expect(cam.frames > 0)
        #expect(
            abs(cam.frames + cam.dropped - 30) <= 2, "one second of 30 fps: \(cam.frames) + \(cam.dropped)")
        let mic = spec.tracks[1]
        #expect(
            mic.firstSampleRecNs >= 0 && mic.firstSampleRecNs < 150_000_000,
            "first sound \(mic.firstSampleRecNs)")
        #expect(mic.frames <= 48_000, "nothing after the clip's end: \(mic.frames)")
        #expect(mic.frames > 36_000, "most of one second of sound: \(mic.frames)")
        let video = try await CaptureTestSupport.videoInfo(URL(fileURLWithPath: cam.file))
        #expect(video.codec == "hvc1")
        #expect(video.width == 288 && video.height == 512)
        #expect(video.durationS <= 1.05, "camera file \(video.durationS) s")
        let audio = try await CaptureTestSupport.audioInfo(URL(fileURLWithPath: mic.file))
        #expect(audio.sampleRate == 48_000 && audio.channels == 1)
    }

    @Test @MainActor func addsCameraAndSecondMicToTheDemoProject() async throws {
        let dir = try await Self.makeDemo(title: "Add yourself")
        let clip = try AddYourselfClip.load(projectDir: dir)
        #expect(clip.videoURL.lastPathComponent == "screen-000.mov")
        #expect(clip.hasMicrophone)
        #expect(!clip.audioURLs.isEmpty)
        #expect(abs(clip.durationNs - 2_000_000_000) < 100_000_000)

        let work = Self.workDir()
        let session = AddYourselfSession(
            client: TestEngine.client, projectDir: dir, clip: clip,
            source: AddYourselfSession.syntheticSource(),
            workDir: work)
        try await session.start()
        #expect(session.t0HostNs != nil)
        #expect(session.player.isMuted == !AudioRoute.headphonesConnected)
        await session.waitForClipEnd()
        let summary = try await session.finish()
        #expect(summary.warnings.isEmpty, "\(summary.warnings)")
        #expect(!FileManager.default.fileExists(atPath: work.path), "the work folder is cleaned up")

        let project = try TestEngine.rawProject(dir: dir)
        let ids = project.trackIDs
        #expect(ids.contains("camera"))
        #expect(ids.contains("mic-2"), "a second microphone track: \(ids)")
        #expect(project.overlays.count == 1)
        #expect(project.audioMix["mic-2"] != nil)
        let camera = try #require(project.tracks.first { $0["id"] as? String == "camera" })
        let cameraFile = try #require(camera["file"] as? String)
        #expect(
            FileManager.default.fileExists(
                atPath: URL(fileURLWithPath: dir).appendingPathComponent(cameraFile).path))
        let item = try #require(try await TestEngine.libraryItem(dir: dir))
        #expect(item.has_camera)
        #expect(throws: AddYourselfClip.LoadError.alreadyHasCamera) {
            try AddYourselfClip.load(projectDir: dir)
        }
    }

    /// ADR-093: a take that can't be added is kept, and is added once the project is there again.
    @Test @MainActor func aTakeThatCannotBeAddedIsKeptAndFollowsTheProject() async throws {
        let dir = try await Self.makeDemo(title: "Add yourself kept")
        let clip = try AddYourselfClip.load(projectDir: dir)
        let work = Self.workDir()
        let session = AddYourselfSession(
            client: TestEngine.client, projectDir: dir, clip: clip,
            source: AddYourselfSession.syntheticSource(), workDir: work)
        try await session.start()
        try await Task.sleep(for: .milliseconds(1_200))
        let away = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.moveItem(atPath: dir, toPath: away.path)
        await #expect(throws: (any Error).self) { try await session.finish() }
        #expect(session.hasTake)
        #expect(FileManager.default.fileExists(atPath: work.appendingPathComponent("camera.mov").path))

        let renamed = URL(fileURLWithPath: dir).deletingLastPathComponent()
            .appendingPathComponent("2026-12-23 10.00.00 Renamed \(UUID().uuidString.prefix(4)).sc")
        try FileManager.default.moveItem(at: away, to: renamed)
        _ = try await session.add()
        #expect(URL(fileURLWithPath: session.projectDir).lastPathComponent == renamed.lastPathComponent)
        #expect(try TestEngine.rawProject(dir: session.projectDir).trackIDs.contains("camera"))
        #expect(!session.hasTake && !FileManager.default.fileExists(atPath: work.path))
    }

    /// iOS ADR-094: the app ended while recording. The files were never closed and `take.json` says
    /// so; the editor offers the recording and its length comes from the files.
    @Test @MainActor func aRecordingCutOffByACrashIsOfferedAndAdded() async throws {
        let dir = try await Self.makeDemo(title: "Add yourself crash")
        let running = Self.workDir()
        let session = AddYourselfSession(
            client: TestEngine.client, projectDir: dir, clip: try AddYourselfClip.load(projectDir: dir),
            source: AddYourselfSession.syntheticSource(), workDir: running)
        try await session.start()
        try await Task.sleep(for: .milliseconds(2_200))
        let left = KeptTake.newFolder(in: dir)
        try FileManager.default.createDirectory(
            at: left.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: running, to: left)
        await session.cancel()

        let kept = try #require(KeptTake.first(in: dir))
        #expect(!kept.note.finished)
        let spec = try #require(try await kept.ready().tracks)
        #expect(spec.tracks.allSatisfy { $0.file.hasPrefix(kept.folder.path) && $0.frames > 0 })
        _ = try await TestEngine.client.addTracks(dir: dir, specJSON: RecordingJSON.encode(spec))
        #expect(try TestEngine.rawProject(dir: dir).trackIDs.contains("camera"))
        kept.delete()
        #expect(KeptTake.first(in: dir) == nil)
    }

    /// Desktop ADR-106: a voice-over is the microphone alone, and one cut off by a crash is offered.
    @Test @MainActor func aVoiceOverRecordsOnlyTheMicrophone() async throws {
        let dir = try await Self.makeDemo(title: "Voice-over")
        let folder = KeptTake.newFolder(in: dir)
        let r = AddYourselfRecorder(
            source: AddYourselfSession.syntheticSource(), workDir: folder, voiceOnly: true)
        try await r.start()
        r.arm(t0HostNs: HostTime.nowNs() + 200_000_000, durationNs: 1_000_000_000)
        try await Task.sleep(for: .milliseconds(1_500))
        let spec = try await r.finish(stopHostNs: HostTime.nowNs())
        #expect(spec.tracks.map(\.kind) == [.mic])
        #expect(
            !FileManager.default.fileExists(
                atPath: folder.appendingPathComponent(AddYourselfRecorder.cameraFileName).path))

        let mic = try #require(spec.tracks.first)
        try KeptTake(
            folder: folder, note: .init(voice: VoiceSpec(mic: mic, atTlNs: 5), finished: false)
        ).save()
        let kept = try #require(KeptTake.first(in: dir))
        let ready = try #require(try await kept.ready().voice)
        #expect(ready.mic.frames > 0 && ready.atTlNs == 5)
        #expect(kept.message.contains("voice-over"))
        kept.delete()
    }

    @Test @MainActor func aTakeThatNeverStartedLeavesNothing() async throws {
        let dir = try await Self.makeDemo(title: "Take countdown")
        let folder = KeptTake.newFolder(in: dir)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent(AddYourselfRecorder.cameraFileName))
        #expect(KeptTake.first(in: dir) == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().path))
    }

    @Test @MainActor func aTakeThatIsNotAddedIsDeletedOnClose() async throws {
        let dir = try await Self.makeDemo(title: "Add yourself deleted")
        let work = Self.workDir()
        let session = AddYourselfSession(
            client: TestEngine.client, projectDir: dir, clip: try AddYourselfClip.load(projectDir: dir),
            source: AddYourselfSession.syntheticSource(), workDir: work)
        try await session.start()
        try await Task.sleep(for: .milliseconds(800))
        try FileManager.default.removeItem(atPath: dir)
        await #expect(throws: (any Error).self) { try await session.finish() }
        #expect(session.hasTake)
        await session.cancel()
        #expect(!session.hasTake && !FileManager.default.fileExists(atPath: work.path))
    }

    /// Cancel while the camera is still starting must not leave it running.
    @Test @MainActor func cancellingAStartEndsTheSource() async throws {
        let source = SlowSource()
        let recorder = AddYourselfRecorder(source: source, workDir: Self.workDir())
        let start = Task { try await recorder.start() }
        try await Task.sleep(for: .milliseconds(50))
        await recorder.cancel()
        await #expect(throws: (any Error).self) { try await start.value }
        #expect(!source.running)
    }

    @Test @MainActor func theLiveCameraStopsWhenCancelledWhileStarting() async throws {
        let source = SlowSource()
        let camera = LiveScreenCamera(
            camera: .front, workDir: Self.workDir(), makeSource: { source }, requestAccess: { true })
        let start = Task { try await camera.start() }
        try await Task.sleep(for: .milliseconds(50))
        await camera.cancel()
        await #expect(throws: (any Error).self) { try await start.value }
        #expect(!source.running && !camera.running)
    }

    @Test func aRefusedMicrophoneIsAnnouncedAndOneSwitchedOffIsNot() {
        let notice = AddYourselfSession.noSoundNotice(microphone:status:)
        #expect(notice(true, .authorized) == nil)
        #expect(notice(true, .denied)?.contains("Settings") == true)
        #expect(notice(true, .restricted) != nil)
        #expect(notice(false, .denied) == nil)
    }

    /// ADR-084: the camera runs while the bubble is placed, nothing is recorded before Start,
    /// and the placement becomes the overlay's first keyframe.
    @Test @MainActor func aPreparedTakeStartsWhereTheBubbleWasPlaced() async throws {
        let dir = try await Self.makeDemo(title: "Add yourself placed")
        let clip = try AddYourselfClip.load(projectDir: dir)
        let session = AddYourselfSession(
            client: TestEngine.client, projectDir: dir, clip: clip,
            source: AddYourselfSession.syntheticSource(), workDir: Self.workDir())
        try await session.prepare()
        try await Task.sleep(for: .milliseconds(400))
        #expect(session.t0HostNs == nil && session.recorder.elapsedNs == 0, "nothing recorded yet")
        session.placement = AddTracksPlacement(centerNorm: PointF(x: 0.2, y: 0.3), sizeNorm: 0.2)
        try await session.start()
        await session.waitForClipEnd()
        _ = try await session.finish()
        let project = try TestEngine.rawProject(dir: dir)
        let overlay = try #require(project.overlays.first as? [String: Any])
        let key = try #require((overlay["keyframes"] as? [[String: Any]])?.first)
        let c = try #require(key["center_norm"] as? [String: Double])
        #expect(abs((c["x"] ?? 0) - 0.2) < 1e-9 && abs((c["y"] ?? 0) - 0.3) < 1e-9, "\(c)")
        #expect(abs((key["size_norm"] as? Double ?? 0) - 0.2) < 1e-9)
    }

    /// ADR-084: the composing step's picture is the project's first frame, framed by the engine.
    @Test func theComposeStillIsTheProjectsFramedFirstFrame() async throws {
        let dir = try await Self.makeDemo(title: "Add yourself still")
        let data = try await TestEngine.client.app(
            "compose_still", ["name": URL(fileURLWithPath: dir).lastPathComponent])
        let reply = try JSONDecoder().decode(ComposeStill.Reply.self, from: data)
        defer { try? FileManager.default.removeItem(atPath: reply.path) }
        let image = try #require(UIImage(contentsOfFile: reply.path))
        #expect(Int(image.size.width * image.scale) == reply.canvas_px.w)
        #expect(max(reply.canvas_px.w, reply.canvas_px.h) == 1280)
        let screen = try #require(reply.screen)
        #expect(screen.w > 0 && screen.h > 0 && screen.x + screen.w <= reply.canvas_px.w)
    }

    @Test @MainActor func cancelLeavesTheProjectUnchanged() async throws {
        let dir = try await Self.makeDemo(title: "Add yourself cancel")
        let before = try TestEngine.rawProject(dir: dir)
        let clip = try AddYourselfClip.load(projectDir: dir)
        let work = Self.workDir()
        let session = AddYourselfSession(
            client: TestEngine.client, projectDir: dir, clip: clip,
            source: AddYourselfSession.syntheticSource(),
            workDir: work)
        try await session.start()
        try await Task.sleep(for: .milliseconds(600))
        await session.cancel()
        let after = try TestEngine.rawProject(dir: dir)
        #expect(after.trackIDs == before.trackIDs)
        #expect(!FileManager.default.fileExists(atPath: work.path))
        let item = try #require(try await TestEngine.libraryItem(dir: dir))
        #expect(!item.has_camera)
    }

    @Test func headphoneRule() {
        #expect(AudioRoute.isHeadphones([.headphones]))
        #expect(AudioRoute.isHeadphones([.bluetoothA2DP]))
        #expect(!AudioRoute.isHeadphones([.builtInSpeaker]))
        #expect(!AudioRoute.isHeadphones([.builtInReceiver]))
        #expect(!AudioRoute.isHeadphones([.airPlay]))
        #expect(!AudioRoute.isHeadphones([]))
        #expect(!AudioRoute.isHeadphones([.headphones, .builtInSpeaker]))
    }

    @Test func aMissingProjectIsUnreadable() {
        let missing = TestEngine.paths.projects.appendingPathComponent("missing-\(UUID().uuidString).sc").path
        #expect(throws: AddYourselfClip.LoadError.self) { try AddYourselfClip.load(projectDir: missing) }
    }
}

/// A synthetic source that takes a moment to prepare, as a camera does.
nonisolated final class SlowSource: CaptureSource, @unchecked Sendable {
    private let inner = AddYourselfSession.syntheticSource()
    private let lock = NSLock()
    private var on = false
    var running: Bool { lock.withLock { on } }
    var hardwareCost: Double { 0 }

    func prepare() async throws -> CaptureConfiguration {
        try await Task.sleep(for: .milliseconds(200))
        return try await inner.prepare()
    }
    func start(sink: any CaptureSink, queue: DispatchQueue) async throws {
        try await inner.start(sink: sink, queue: queue)
        lock.withLock { on = true }
    }
    func stop() async {
        await inner.stop()
        lock.withLock { on = false }
    }
}
