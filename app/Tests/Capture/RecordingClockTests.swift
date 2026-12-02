import CoreMedia
import Testing

@testable import SimpleCapture

/// docs/PLAN.md M2.2: table-driven tests of the G.3 timing contract. Times are in milliseconds
/// here and scaled to nanoseconds.
@Suite struct RecordingClockTests {
    static let ms: Int64 = 1_000_000

    struct Setup: Sendable {
        var t0: Int64 = 1_000
        var pauses: [(Int64, Int64?)] = []
        var stop: Int64?

        func clock() -> RecordingClock {
            var c = RecordingClock()
            c.offerMainVideo(hostNs: t0 * RecordingClockTests.ms)
            for (start, end) in pauses {
                c.pause(atHostNs: start * RecordingClockTests.ms)
                if let end { c.resume(atHostNs: end * RecordingClockTests.ms) }
            }
            if let stop { c.stop(atHostNs: stop * RecordingClockTests.ms) }
            return c
        }
    }

    struct VideoCase: Sendable, CustomTestStringConvertible {
        var name: String
        var setup: Setup
        var host: Int64
        var rec: Int64?
        var testDescription: String { name }
    }

    static let onePause = Setup(pauses: [(2_000, 3_000)])
    static let twoPauses = Setup(pauses: [(2_000, 3_000), (4_000, 4_500)])

    static let videoCases: [VideoCase] = [
        VideoCase(name: "no pause, t0 itself", setup: Setup(), host: 1_000, rec: 0),
        VideoCase(name: "no pause, later", setup: Setup(), host: 1_500, rec: 500),
        VideoCase(name: "before t0", setup: Setup(), host: 999, rec: nil),
        VideoCase(name: "long before t0", setup: Setup(), host: 10, rec: nil),
        VideoCase(name: "one pause, just before it", setup: onePause, host: 1_999, rec: 999),
        VideoCase(name: "one pause, at its start", setup: onePause, host: 2_000, rec: nil),
        VideoCase(name: "one pause, inside", setup: onePause, host: 2_500, rec: nil),
        VideoCase(name: "one pause, last instant", setup: onePause, host: 2_999, rec: nil),
        VideoCase(name: "one pause, at its end", setup: onePause, host: 3_000, rec: 1_000),
        VideoCase(name: "one pause, after", setup: onePause, host: 3_500, rec: 1_500),
        VideoCase(name: "two pauses, between", setup: twoPauses, host: 3_999, rec: 1_999),
        VideoCase(name: "two pauses, inside the second", setup: twoPauses, host: 4_200, rec: nil),
        VideoCase(name: "two pauses, after both", setup: twoPauses, host: 4_500, rec: 2_000),
        VideoCase(name: "two pauses, later", setup: twoPauses, host: 5_000, rec: 2_500),
        VideoCase(
            name: "open pause drops everything after it", setup: Setup(pauses: [(2_000, nil)]), host: 9_000,
            rec: nil),
        VideoCase(
            name: "before the stop", setup: Setup(pauses: [(2_000, 3_000)], stop: 6_000), host: 5_999,
            rec: 3_999),
        VideoCase(
            name: "at the stop", setup: Setup(pauses: [(2_000, 3_000)], stop: 6_000), host: 6_000, rec: nil),
        VideoCase(
            name: "pause started before t0 counts from t0", setup: Setup(t0: 1_000, pauses: [(500, 1_500)]),
            host: 2_000, rec: 500),
    ]

    @Test(arguments: videoCases)
    func videoSample(_ c: VideoCase) {
        let clock = c.setup.clock()
        #expect(clock.recNs(hostNs: c.host * Self.ms) == c.rec.map { $0 * Self.ms })
    }

    struct AudioCase: Sendable, CustomTestStringConvertible {
        var name: String
        var setup: Setup
        var host: Int64
        var duration: Int64
        var rec: Int64?
        var testDescription: String { name }
    }

    static let audioCases: [AudioCase] = [
        AudioCase(name: "no pause", setup: Setup(), host: 1_100, duration: 20, rec: 100),
        AudioCase(name: "straddles t0", setup: Setup(), host: 990, duration: 20, rec: nil),
        AudioCase(
            name: "ends exactly at the pause start", setup: onePause, host: 1_980, duration: 20, rec: 980),
        AudioCase(name: "straddles the pause start", setup: onePause, host: 1_990, duration: 20, rec: nil),
        AudioCase(name: "inside the pause", setup: onePause, host: 2_400, duration: 20, rec: nil),
        AudioCase(name: "straddles the pause end", setup: onePause, host: 2_990, duration: 20, rec: nil),
        AudioCase(name: "starts at the pause end", setup: onePause, host: 3_000, duration: 20, rec: 1_000),
        AudioCase(name: "after two pauses", setup: twoPauses, host: 4_600, duration: 20, rec: 2_100),
        AudioCase(name: "straddles the second pause", setup: twoPauses, host: 3_990, duration: 20, rec: nil),
        AudioCase(
            name: "inside an open pause", setup: Setup(pauses: [(2_000, nil)]), host: 2_500, duration: 20,
            rec: nil),
        AudioCase(name: "ends at the stop", setup: Setup(stop: 3_000), host: 2_980, duration: 20, rec: 1_980),
        AudioCase(name: "straddles the stop", setup: Setup(stop: 3_000), host: 2_990, duration: 20, rec: nil),
    ]

    @Test(arguments: audioCases)
    func audioBuffer(_ c: AudioCase) {
        let clock = c.setup.clock()
        #expect(
            clock.audioRecNs(hostNs: c.host * Self.ms, durationNs: c.duration * Self.ms)
                == c.rec.map { $0 * Self.ms })
    }

    @Test func t0IsTheFirstAcceptedMainFrame() {
        var c = RecordingClock()
        #expect(c.recNs(hostNs: 5 * Self.ms) == nil)
        #expect(c.audioRecNs(hostNs: 5 * Self.ms, durationNs: Self.ms) == nil)
        c.pause(atHostNs: 100 * Self.ms)
        let accepted150 = c.offerMainVideo(hostNs: 150 * Self.ms)
        #expect(accepted150 == false)
        #expect(c.t0HostNs == nil)
        c.resume(atHostNs: 200 * Self.ms)
        let accepted250 = c.offerMainVideo(hostNs: 250 * Self.ms)
        #expect(accepted250)
        let accepted300 = c.offerMainVideo(hostNs: 300 * Self.ms)
        #expect(accepted300)
        #expect(c.t0HostNs == 250 * Self.ms)
        #expect(c.recNs(hostNs: 250 * Self.ms) == 0)
    }

    @Test func noFirstFrameAfterTheStop() {
        var c = RecordingClock()
        c.stop(atHostNs: 100 * Self.ms)
        let accepted = c.offerMainVideo(hostNs: 100 * Self.ms)
        #expect(accepted == false)
        #expect(c.t0HostNs == nil)
    }

    @Test func stopClosesAnOpenPause() {
        var c = Setup(pauses: [(2_000, nil)]).clock()
        c.stop(atHostNs: 2_500 * Self.ms)
        #expect(c.isPaused == false)
        #expect(c.pausedBefore(3_000 * Self.ms) == 500 * Self.ms)
    }

    @Test func pauseAndResumeAreIdempotent() {
        var c = Setup().clock()
        c.pause(atHostNs: 2_000 * Self.ms)
        c.pause(atHostNs: 2_100 * Self.ms)
        c.resume(atHostNs: 3_000 * Self.ms)
        c.resume(atHostNs: 3_500 * Self.ms)
        #expect(c.pauses.count == 1)
        #expect(c.pausedBefore(4_000 * Self.ms) == 1_000 * Self.ms)
    }

    @Test func elapsedFreezesWhilePaused() {
        var c = Setup().clock()
        #expect(c.elapsedNs(atHostNs: 1_500 * Self.ms) == 500 * Self.ms)
        c.pause(atHostNs: 2_000 * Self.ms)
        #expect(c.elapsedNs(atHostNs: 2_700 * Self.ms) == 1_000 * Self.ms)
        c.resume(atHostNs: 3_000 * Self.ms)
        #expect(c.elapsedNs(atHostNs: 2_500 * Self.ms) == 1_000 * Self.ms)
        #expect(c.elapsedNs(atHostNs: 3_250 * Self.ms) == 1_250 * Self.ms)
        c.stop(atHostNs: 4_000 * Self.ms)
        #expect(c.elapsedNs(atHostNs: 9_000 * Self.ms) == 2_000 * Self.ms)
    }

    @Test func hostTimeIsNanoseconds() {
        let a = HostTime.nowNs()
        let b = HostTime.nowNs()
        #expect(a > 0)
        #expect(b >= a)
        #expect(HostTime.ns(HostTime.cmTime(ns: 123_456_789)) == 123_456_789)
        #expect(HostTime.ns(CMTime(value: 3, timescale: 2)) == 1_500_000_000)
    }
}
