import Foundation
import Testing

@testable import SimpleCapture

/// The Lab's PASS/FAIL thresholds (docs/PLAN.md M0.6, M0.8 to M0.12).
@Suite struct LabCriteriaTests {
    @Test func verdictNeedsEveryCheckAndAtLeastOne() {
        var e = LabEvaluation()
        #expect(e.verdict == .fail)
        e.info("only information", "1")
        #expect(e.verdict == .fail)
        e.check("a", "1", true)
        #expect(e.verdict == .pass)
        #expect(e.summary == "Every check passed.")
        e.check("b", "2", false)
        #expect(e.verdict == .fail)
        #expect(e.summary == "Failed: b.")
        #expect(LabEvaluation.needsDevice("no cameras").verdict == .needsDevice)
        #expect(LabEvaluation.failed("boom").verdict == .fail)
        #expect(LabEvaluation.failed("boom").summary == "boom")
    }

    @Test func textThresholds() {
        let good = LabCriteria.Text(freetype: true, unresolved: 0, latinInk: 501, emojiColorful: 301)
        #expect(LabCriteria.text(good).verdict == .pass)
        var t = good
        t.latinInk = 500
        #expect(LabCriteria.text(t).verdict == .fail)
        t = good
        t.emojiColorful = 300
        #expect(LabCriteria.text(t).verdict == .fail)
        t = good
        t.unresolved = 1
        #expect(LabCriteria.text(t).verdict == .fail)
        t = good
        t.freetype = false
        #expect(LabCriteria.text(t).verdict == .fail)
    }

    @Test func renderNeedsFiveSecondsAtFiftyFiveAndAParkedResume() {
        let good = LabCriteria.Render(
            windowFps: [60, 59.5, 55, 60, 60], framesWhileParked: 0, framesAfterResume: 58, appCycles: 0,
            error: nil)
        #expect(LabCriteria.render(good).verdict == .pass)
        var r = good
        r.windowFps[2] = 54.9
        #expect(LabCriteria.render(r).verdict == .fail, "one slow second fails")
        r = good
        r.windowFps.removeLast()
        #expect(LabCriteria.render(r).verdict == .fail, "fewer than 5 s measured")
        r = good
        r.framesWhileParked = 1
        #expect(LabCriteria.render(r).verdict == .fail, "drew while parked")
        r = good
        r.framesAfterResume = 0
        #expect(LabCriteria.render(r).verdict == .fail, "counter stopped after resuming")
        r = good
        r.error = "lost device"
        #expect(LabCriteria.render(r).verdict == .fail)
    }

    @Test func audioClockWithinTwentyMilliseconds() {
        let good = LabCriteria.AudioClock(seconds: 60, samples: 1_800, maxDriftMs: 20, jitterP95Ms: 30)
        #expect(LabCriteria.audioClock(good).verdict == .pass, "jitter is information only")
        var a = good
        a.maxDriftMs = 20.1
        #expect(LabCriteria.audioClock(a).verdict == .fail)
        a = good
        a.maxDriftMs = -20.1
        #expect(LabCriteria.audioClock(a).verdict == .fail)
        a = good
        a.samples = 299
        #expect(LabCriteria.audioClock(a).verdict == .fail, "too few playhead readings")
    }

    @Test func clockMathIgnoresJitterButSeesDrift() {
        let s: Int64 = 1_000_000_000
        // 60 s of readings every 33 ms, one in five delivered 15 ms late, no drift.
        var steady: [(wall: Int64, tl: Int64)] = []
        for i in 0..<1_800 {
            let wall = Int64(i) * 33_333_333
            let jitter: Int64 = i % 5 == 0 ? 15_000_000 : 0
            steady.append((wall + jitter + 5 * s, wall))
        }
        let d = LabClockMath.drift(steady)
        #expect(d.maxDriftMs < 1)
        #expect(abs(d.jitterP95Ms - 15) < 0.5)
        // The playhead runs 0.05 % slow: 30 ms behind after 60 s.
        let slow = (0..<1_800).map { i -> (wall: Int64, tl: Int64) in
            let wall = Int64(i) * 33_333_333
            return (wall, wall - wall / 2_000)
        }
        let ds = LabClockMath.drift(slow)
        #expect(ds.maxDriftMs > 28 && ds.maxDriftMs < 31)
        #expect(LabClockMath.drift([]).maxDriftMs == 0)
    }

    private func goodExport() -> LabCriteria.Export {
        LabCriteria.Export(
            plannedWidth: 1920, plannedHeight: 1080, plannedFps: 30, plannedFrames: 600, plannedAudio: true,
            videoTracks: 1, codec: "avc1", width: 1920, height: 1080, nominalFps: 30, videoSeconds: 20.0,
            primaries: "ITU_R_709_2", transfer: "ITU_R_709_2", matrix: "ITU_R_709_2", audioTracks: 1,
            audioFormat: "aac", sampleRate: 48_000, channels: 2, audioGapMs: 21, elapsedSeconds: 20)
    }

    @Test func exportChecksTheFileAndTheSpeed() {
        #expect(LabCriteria.export(goodExport(), judgeSpeed: true).verdict == .pass)
        var x = goodExport()
        x.codec = "hvc1"
        #expect(LabCriteria.export(x, judgeSpeed: true).verdict == .fail)
        x = goodExport()
        x.width = 1280
        #expect(LabCriteria.export(x, judgeSpeed: true).verdict == .fail)
        x = goodExport()
        x.nominalFps = 29.4
        #expect(LabCriteria.export(x, judgeSpeed: true).verdict == .fail)
        x = goodExport()
        x.videoSeconds = 20.0 + 1.0 / 30
        #expect(LabCriteria.export(x, judgeSpeed: true).verdict == .pass, "within one frame")
        x.videoSeconds = 20.0 + 1.5 / 30
        #expect(LabCriteria.export(x, judgeSpeed: true).verdict == .fail)
        x = goodExport()
        x.matrix = nil
        #expect(LabCriteria.export(x, judgeSpeed: true).verdict == .fail)
        x = goodExport()
        x.sampleRate = 44_100
        #expect(LabCriteria.export(x, judgeSpeed: true).verdict == .fail)
        x = goodExport()
        x.channels = 1
        #expect(LabCriteria.export(x, judgeSpeed: true).verdict == .fail)
        x = goodExport()
        x.audioGapMs = 21.5
        #expect(LabCriteria.export(x, judgeSpeed: true).verdict == .fail)
        x = goodExport()
        x.elapsedSeconds = 20.5
        #expect(LabCriteria.export(x, judgeSpeed: true).verdict == .fail, "slower than real time")
        x = goodExport()
        x.plannedAudio = false
        x.audioTracks = 0
        #expect(LabCriteria.export(x, judgeSpeed: true).verdict == .pass)
    }

    @Test func decodeNeedsEveryFrameAtThirtyFps() {
        let good = LabCriteria.Decode(
            expectedFrames: 300, frames: 300, width: 1920, height: 1080, seconds: 10, peakMemoryMB: 120,
            memoryGrowthMB: 10)
        #expect(LabCriteria.decode(good, judgeSpeed: true).verdict == .pass)
        var d = good
        d.seconds = 10.01
        #expect(LabCriteria.decode(d, judgeSpeed: true).verdict == .fail)
        d = good
        d.frames = 299
        d.seconds = 1
        #expect(LabCriteria.decode(d, judgeSpeed: true).verdict == .fail)
    }

    private func goodCameras() -> LabCriteria.TwoCameras {
        LabCriteria.TwoCameras(
            hardwareCost: 0.8,
            tracks: [
                .init(id: "camera", isVideo: true, seconds: 60.01, frames: 1_800, dropped: 17),
                .init(id: "mic", isVideo: false, seconds: 60.0, frames: 2_880_000, dropped: 0),
                .init(id: "screen-000", isVideo: true, seconds: 60.03, frames: 1_800, dropped: 0),
            ],
            thermalState: ProcessInfo.ThermalState.fair.rawValue, seconds: 60)
    }

    @Test func screenCaptureCriteria() {
        let good = LabCriteria.ScreenCapture(
            backgroundMode: true, seconds: 120, frames: 4_000, awaySeconds: 60, framesAway: 2_000,
            sizes: ["1206×2622"], orientations: [1], appSoundSeconds: 118, microphoneSeconds: 119,
            largestSoundGapMs: 60, clockErrorMs: 12, peakMemoryMB: 90, stopped: nil)
        #expect(LabCriteria.screenCapture(good).verdict == .pass)
        func fails(_ change: (inout LabCriteria.ScreenCapture) -> Void) -> Bool {
            var c = good
            change(&c)
            return LabCriteria.screenCapture(c).verdict == .fail
        }
        #expect(fails { $0.backgroundMode = false })
        #expect(fails { $0.framesAway = 0 })
        #expect(fails { $0.awaySeconds = 2 })
        #expect(fails { $0.largestSoundGapMs = 3_000 })
        #expect(fails { $0.clockErrorMs = 5_000 })
        #expect(fails { $0.microphoneSeconds = 60 })
        #expect(fails { $0.stopped = "Stopped by the system" })
        #expect(!fails { $0.microphoneSeconds = nil })
        #expect(!LabItemID.unattended.contains(.screenCapture))
    }

    @Test func twoCamerasCriteria() {
        #expect(LabCriteria.twoCameras(goodCameras()).verdict == .pass)
        var c = goodCameras()
        c.hardwareCost = 1.0
        #expect(LabCriteria.twoCameras(c).verdict == .fail)
        c = goodCameras()
        c.tracks[0].dropped = 19
        #expect(LabCriteria.twoCameras(c).verdict == .fail, "1% or more dropped")
        c = goodCameras()
        c.tracks[2].seconds = 60.034
        #expect(LabCriteria.twoCameras(c).verdict == .fail, "durations more than 33 ms apart")
        c = goodCameras()
        c.thermalState = ProcessInfo.ThermalState.serious.rawValue
        #expect(LabCriteria.twoCameras(c).verdict == .fail)
        c = goodCameras()
        c.tracks.remove(at: 0)
        #expect(LabCriteria.twoCameras(c).verdict == .fail, "one camera only")
    }

    @Test func logFileNamesAndContents() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "lab-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let when = Date(timeIntervalSince1970: 1_764_583_200)
        let r = LabResult(
            item: .decode,
            evaluation: LabCriteria.decode(
                .init(
                    expectedFrames: 3, frames: 3, width: 64, height: 36, seconds: 0.01, peakMemoryMB: nil,
                    memoryGrowthMB: nil), judgeSpeed: true),
            quick: true, startedAt: when, seconds: 1.5)
        let url = try LabLog.write([r], quick: true, to: dir, now: when)
        #expect(url.deletingLastPathComponent().lastPathComponent == "Lab")
        #expect(url.lastPathComponent.hasSuffix(" decode.json"))
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let results = json?["results"] as? [[String: Any]]
        #expect(results?.first?["verdict"] as? String == "PASS")
        #expect(results?.first?["item"] as? String == "decode")
        #expect(json?["quick"] as? Bool == true)
        let all = try LabLog.write([r, r], quick: false, to: dir, now: when)
        #expect(all.lastPathComponent.hasSuffix(" all.json"))
    }
}
