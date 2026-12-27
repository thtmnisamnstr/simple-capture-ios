import Foundation
import Testing
import UIKit

@testable import SimpleCapture

/// iOS ADR-113 on the Record screen's model: clips, speed, length, zoom, focus, light, steadying.
@MainActor
@Suite(.serialized) struct RecordClipsTests {
    private func ready(_ rig: RecordRig) async -> RecordModel {
        let m = rig.model()
        await m.appear()
        #expect(m.phase == .ready)
        return m
    }

    @Test func clipsAreRecordedLinedUpAndDeleted() async throws {
        let rig = try RecordRig()
        let m = await ready(rig)
        await m.record()
        #expect(try await rig.wait { m.elapsedNs > 300_000_000 })
        m.togglePause()
        #expect(m.clips.clips.count == 1)
        #expect(try await rig.wait { m.lineUp != nil }, "the last frame shows as an outline")
        let picture = try #require(m.lineUp.flatMap { UIImage(data: $0) })
        #expect(picture.size.width > 0)
        let first = m.elapsedNs
        m.linesUp = false
        #expect(m.lineUp == nil)
        m.linesUp = true

        await m.setSpeed(TakeSpeed.all[1])
        m.togglePause()
        #expect(m.lineUp == nil, "not while recording")
        #expect(try await rig.wait { m.elapsedNs > first + 400_000_000 })
        m.togglePause()
        #expect(m.clips.clips.map(\.speed) == [.one, Speed(num: 1, den: 2)])
        await m.deleteLastClip()
        #expect(m.phase == .paused)
        #expect(m.elapsedNs == first)
        #expect(m.lineUp != nil, "the clip before it shows again")

        await m.stop()
        #expect(rig.backend.result?.clips?.count == 1)
        #expect(rig.done.count == 1)
    }

    @Test func deletingTheOnlyClipThrowsTheTakeAway() async throws {
        let rig = try RecordRig()
        let m = await ready(rig)
        await m.record()
        #expect(try await rig.wait { m.elapsedNs > 200_000_000 })
        m.togglePause()
        await m.deleteLastClip()
        #expect(m.phase == .ready)
        #expect(m.elapsedNs == 0 && m.clips.clips.isEmpty)
        #expect(rig.backend.calls.last == "discard")
        await m.close()
    }

    @Test func theChoicesAreRememberedAndTheCountdownIsKept() async throws {
        let rig = try RecordRig()
        rig.defaults.countdown = 10
        rig.defaults.limit = .minute
        let m = await ready(rig)
        #expect(m.limit == .minute)
        m.setLimit(.quarterMinute)
        await m.setSteadiness(.strong)
        await m.setMode(.back)
        let saved = try #require(rig.saved.last)
        #expect(saved.limit == .quarterMinute && saved.steadiness == .strong)
        #expect(saved.countdown == 10, "Settings' countdown stays as it was")
        #expect(rig.sources.last?.camera.steadiness == .strong, "the new camera is steadied too")
        await m.close()
    }

    @Test func slowClipsRunTheCameraFaster() async throws {
        let rig = try RecordRig()
        let m = await ready(rig)
        #expect(rig.sources.last?.camera.fps == 30)
        await m.setSpeed(TakeSpeed.all[1])
        #expect(rig.sources.last?.camera.fps == 60)
        await m.setMode(.back)
        #expect(rig.sources.last?.camera.fps == 60, "the next camera as well")
        await m.setSpeed(.normal)
        #expect(rig.sources.last?.camera.fps == 30)
        await m.close()
    }

    @Test func zoomFocusExposureAndLight() async throws {
        let rig = try RecordRig()
        let m = await ready(rig)
        let source = try #require(rig.sources.last)
        let camera = m.camera
        #expect(camera.abilities.zoomStops == [0.5, 1, 2, 5])
        #expect(camera.currentStop == 1)
        camera.setZoom(2)
        #expect(source.camera.zoom == 2)
        camera.pinch(1.5)
        camera.pinch(2)
        camera.endPinch()
        #expect(camera.zoom == 4, "a pinch counts from where it began")
        #expect(camera.currentStop == 2)
        camera.pinch(100)
        camera.endPinch()
        #expect(source.camera.zoom == 10)

        camera.focus(at: CGPoint(x: 50, y: 25), in: CGSize(width: 100, height: 100))
        #expect(source.camera.focus == CGPoint(x: 0.5, y: 0.25))
        camera.setExposure(9)
        #expect(source.camera.exposure == 2 && camera.exposure == 2)
        source.simulateSceneChange()
        #expect(try await rig.wait { camera.mark == nil }, "the camera looks after itself again")
        #expect(source.camera.focus == nil && source.camera.exposure == 0)

        camera.focus(at: CGPoint(x: 50, y: 25), in: CGSize(width: 100, height: 100), locked: true)
        source.simulateSceneChange()
        try await Task.sleep(for: .milliseconds(200))
        #expect(camera.mark?.locked == true && source.camera.focusLocked)
        camera.focusAutomatically()
        #expect(camera.mark == nil && !source.camera.focusLocked)

        await camera.setLight(true)
        #expect(source.camera.light && camera.lightOn && !camera.lightsWithScreen)
        await m.setMode(.back)
        #expect(!source.camera.light, "the light goes out with its camera")
        #expect(!camera.lightOn && camera.zoom == 1)
        await m.close()
    }

    @Test func theScreenLightsTheFrontCamera() async throws {
        let c = CameraPanelModel()
        var bright: [Bool] = []
        c.setScreenBright = { bright.append($0) }
        var o = SyntheticCaptureSource.Options()
        o.abilities.light = .screen
        o.abilities.steadiness = [.off, .standard]
        c.steadiness = .strong
        let source = SyntheticCaptureSource(options: o)
        await c.connect(source)
        #expect(c.appliedSteadiness == .standard, "two cameras can't be steadied strongly")
        #expect(source.camera.steadiness == .standard)
        await c.setLight(true)
        #expect(c.lightsWithScreen && bright == [true])
        await c.disconnect()
        #expect(!c.lightOn && bright == [true, false])
        #expect(c.steadiness == .strong, "remembered for a camera that can")
    }

    @Test func textsForZoomAndExposure() {
        #expect(CameraPanelModel.zoomText(0.5) == "0.5×")
        #expect(CameraPanelModel.zoomText(1.04) == "1×")
        #expect(CameraPanelModel.zoomText(2.37) == "2.4×")
        #expect(CameraPanelModel.exposureText(0.02) == "Normal")
        #expect(CameraPanelModel.exposureText(-1.5) == "-1.5")
        #expect(CameraPanelModel.exposureText(1) == "+1.0")
    }

    @Test func theEnginePutsTheClipsOnTheTimeline() async throws {
        let rig = try RecordRig()
        let paths = try RecordEngineTests.paths(rig.root)
        let client = try EngineClient(paths: paths, appVersion: "test")
        let m = rig.model(backend: EngineRecordingBackend(client: client))
        await m.appear()
        await m.setSpeed(TakeSpeed.all[3])
        await m.record()
        #expect(try await rig.wait { m.elapsedNs > 400_000_000 })
        m.togglePause()
        await m.setSpeed(.normal)
        m.togglePause()
        #expect(try await rig.wait { m.elapsedNs > 900_000_000 })
        await m.stop()
        let dir = try #require(rig.done.first ?? nil)
        let data = try Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent("project.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let clips = try #require((json["edl"] as? [String: Any])?["clips"] as? [[String: Any]])
        #expect(clips.count == 2)
        let speeds = clips.compactMap { ($0["speed"] as? [String: Int])?["num"] }
        #expect(speeds == [2, 1])
    }
}
