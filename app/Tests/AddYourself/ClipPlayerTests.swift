import AVFoundation
import Foundation
import Testing

@testable import SimpleCapture

/// The Add Yourself player: a project's separate track files play as one clip from a host time.
@Suite(.serialized) struct ClipPlayerTests {
    @Test @MainActor func loadsSeparateTracksAndStartsAtAHostTime() async throws {
        let dir = TestEngine.paths.tmp.appendingPathComponent(
            "player-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let video = dir.appendingPathComponent("screen-000.mov")
        let sound = dir.appendingPathComponent("mic.mov")
        var v = TestClips.Options()
        v.audio = nil
        _ = try await TestClips.make(video, v)
        var a = TestClips.Options()
        a.audio = (48_000, 1)
        _ = try await TestClips.make(sound, a)
        let clip = AddYourselfClip(
            projectDir: dir, title: "Player", videoURL: video, audioURLs: [sound], durationNs: 1_000_000_000,
            hasCamera: false, hasMicrophone: true)

        let comp = try await ClipPlayer.composition(for: clip)
        #expect(comp.tracks(withMediaType: .video).count == 1)
        #expect(comp.tracks(withMediaType: .audio).count == 1)

        let player = ClipPlayer()
        let began = ContinuousClock.now
        try await player.load(clip)
        print("ClipPlayer ready after \(ContinuousClock.now - began)")
        player.isMuted = true
        let t = HostTime.nowNs() + 300_000_000
        player.start(atHostNs: t)
        try await Task.sleep(for: .milliseconds(700))
        #expect(player.player.rate == 1)
        #expect(player.player.currentTime().seconds > 0.1)
        player.stop()
    }

    @Test @MainActor func playsTheEngineDemoProject() async throws {
        let item = try await TestEngine.client.appDecoded(
            "debug_make_demo", ["seconds": 2, "title": "Player demo"], as: ProjectSummary.self)
        let clip = try AddYourselfClip.load(projectDir: item.dir)
        let player = ClipPlayer()
        let began = ContinuousClock.now
        try await player.load(clip)
        print("Demo clip ready after \(ContinuousClock.now - began)")
    }
}
