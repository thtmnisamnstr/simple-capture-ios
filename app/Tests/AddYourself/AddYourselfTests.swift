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
