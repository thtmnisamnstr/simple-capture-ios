import Foundation
import Testing

@testable import SimpleCapture

/// iOS ADR-070, desktop ADR-086 §5 "Phone sample test": `rec = L(h) − S`, dropped before the
/// start, inside a Mac pause `[a, b)` and at or after the stop; pauses are not subtracted.
@Suite struct LinkedRecordingClockTests {
    static let s: Int64 = 1_000_000_000
    static let ms: Int64 = 1_000_000
    /// Phone host time is Mac host time + 6000 s.
    static let gap: Int64 = 6_000 * s
    static let start: Int64 = 1_000 * s

    /// Phone host time of Mac time `start + recMs`.
    static func h(_ recMs: Int64) -> Int64 { start + recMs * ms + gap }

    static func clock() -> LinkedRecordingClock {
        var c = LinkedRecordingClock()
        c.sync(LinkedClockModel(anchorMacNs: start, offsetNs: gap, skewPpm: 0), atPhoneNs: h(-3_000))
        c.start(atMac: start)
        return c
    }

    @Test func nothingIsKeptBeforeTheSyncOrTheStart() {
        var c = LinkedRecordingClock()
        #expect(c.recNs(hostNs: Self.h(100)) == nil, "no mapping yet")
        c.start(atMac: Self.start)
        #expect(c.recNs(hostNs: Self.h(100)) == nil, "still no mapping")
        var synced = LinkedRecordingClock()
        synced.sync(
            LinkedClockModel(anchorMacNs: Self.start, offsetNs: Self.gap, skewPpm: 0), atPhoneNs: Self.h(0))
        #expect(synced.recNs(hostNs: Self.h(100)) == nil, "armed, not started")
        synced.start(atMac: Self.start)
        #expect(synced.recNs(hostNs: Self.h(100)) == 100 * Self.ms)
        #expect(synced.recNs(hostNs: Self.h(-1)) == nil, "before the start")
        #expect(synced.audioRecNs(hostNs: Self.h(-5), durationNs: 20 * Self.ms) == nil)
    }

    @Test func pausesAreGapsNotSubtracted() {
        var c = Self.clock()
        c.pause(atMac: Self.start + 2_000 * Self.ms)
        c.resume(atMac: Self.start + 3_000 * Self.ms)
        #expect(c.recNs(hostNs: Self.h(1_999)) == 1_999 * Self.ms)
        #expect(c.recNs(hostNs: Self.h(2_000)) == nil, "pause start is inside [a, b)")
        #expect(c.recNs(hostNs: Self.h(2_999)) == nil)
        #expect(c.recNs(hostNs: Self.h(3_000)) == 3_000 * Self.ms, "not 2000: the pause stays as a gap")
        #expect(c.audioRecNs(hostNs: Self.h(1_990), durationNs: 20 * Self.ms) == nil, "straddles the pause")
        #expect(c.audioRecNs(hostNs: Self.h(1_970), durationNs: 20 * Self.ms) == 1_970 * Self.ms)
        #expect(c.audioRecNs(hostNs: Self.h(3_000), durationNs: 20 * Self.ms) == 3_000 * Self.ms)
        #expect(c.pausesMac == [[Self.start + 2_000 * Self.ms, Self.start + 3_000 * Self.ms]])
    }

    @Test func aLatePauseAndResumeApplyFromWhenTheyArrive() {
        var c = Self.clock()
        // Written before the pause was heard: kept (it leaks media the Mac's EDL cuts out).
        let leaked = c.recNs(hostNs: Self.h(2_030))
        #expect(leaked == 2_030 * Self.ms)
        c.pause(atMac: Self.start + 2_000 * Self.ms)
        #expect(c.isPaused)
        #expect(c.recNs(hostNs: Self.h(2_060)) == nil)
        // The resume arrives 40 ms late: samples from its instant on are kept.
        c.resume(atMac: Self.start + 3_000 * Self.ms)
        #expect(c.recNs(hostNs: Self.h(3_010)) == 3_010 * Self.ms)
        #expect(c.recNs(hostNs: Self.h(2_990)) == nil)
    }

    @Test func replayedCommandsChangeNothing() {
        var c = Self.clock()
        let a1 = Self.start + 2_000 * Self.ms
        let b1 = Self.start + 3_000 * Self.ms
        let a2 = Self.start + 5_000 * Self.ms
        c.pause(atMac: a1)
        c.resume(atMac: b1)
        let once = c
        // A reconnect replays the whole log.
        c.start(atMac: Self.start + 7 * Self.ms)
        c.pause(atMac: a1)
        c.resume(atMac: b1)
        #expect(c == once)
        c.pause(atMac: a2)
        c.pause(atMac: a2)
        c.resume(atMac: Self.start + 6_000 * Self.ms)
        c.resume(atMac: Self.start + 6_000 * Self.ms)
        #expect(c.pausesMac.count == 2)
        c.pause(atMac: a1)
        #expect(!c.isPaused, "an old pause replayed after a newer one is ignored")
    }

    @Test func stopDropsEverythingFromItsInstant() {
        var c = Self.clock()
        c.pause(atMac: Self.start + 4_000 * Self.ms)
        c.stop(atMac: Self.start + 5_000 * Self.ms)
        #expect(c.isStopped)
        #expect(
            c.pausesMac == [[Self.start + 4_000 * Self.ms, Self.start + 5_000 * Self.ms]],
            "closed at the stop")
        #expect(c.recNs(hostNs: Self.h(3_999)) == 3_999 * Self.ms)
        #expect(c.recNs(hostNs: Self.h(5_000)) == nil)
        c.resume(atMac: Self.start + 4_500 * Self.ms)
        c.pause(atMac: Self.start + 6_000 * Self.ms)
        c.stop(atMac: Self.start + 9_000 * Self.ms)
        #expect(c.stopMacNs == Self.start + 5_000 * Self.ms, "the first stop wins")
        #expect(c.pausesMac.count == 1)

        var open = Self.clock()
        open.stop(atMac: Self.start + 1_000 * Self.ms)
        #expect(open.audioRecNs(hostNs: Self.h(990), durationNs: 20 * Self.ms) == nil, "ends after the stop")
        #expect(open.audioRecNs(hostNs: Self.h(970), durationNs: 20 * Self.ms) == 970 * Self.ms)
    }

    @Test func stoppingWithoutAMappingKeepsNothing() {
        var c = LinkedRecordingClock()
        c.start(atMac: Self.start)
        c.stop(atHostNs: Self.h(5_000))
        #expect(c.stopMacNs == Self.start)
    }

    @Test func elapsedTimeLeavesOutPausesAndFreezes() {
        var c = Self.clock()
        #expect(c.elapsedNs(atHostNs: Self.h(1_000)) == 1_000 * Self.ms)
        c.pause(atMac: Self.start + 2_000 * Self.ms)
        #expect(c.elapsedNs(atHostNs: Self.h(2_500)) == 2_000 * Self.ms, "frozen while paused")
        c.resume(atMac: Self.start + 3_000 * Self.ms)
        #expect(c.elapsedNs(atHostNs: Self.h(4_000)) == 3_000 * Self.ms)
        c.stop(atMac: Self.start + 5_000 * Self.ms)
        #expect(c.elapsedNs(atHostNs: Self.h(9_000)) == 4_000 * Self.ms)
    }

    @Test func syncAfterTheStartSlewsInsteadOfJumping() {
        var c = Self.clock()
        let before = c.macNs(hostNs: Self.h(10_000))
        c.sync(
            LinkedClockModel(anchorMacNs: Self.start, offsetNs: Self.gap + 3 * Self.ms, skewPpm: 0),
            atPhoneNs: Self.h(10_000))
        #expect(c.macNs(hostNs: Self.h(10_000)) == before)
        #expect(c.timebase.segments.count == 3)
        var armed = LinkedRecordingClock()
        armed.sync(
            LinkedClockModel(anchorMacNs: Self.start, offsetNs: Self.gap, skewPpm: 0),
            atPhoneNs: Self.h(-2_000))
        armed.sync(
            LinkedClockModel(anchorMacNs: Self.start, offsetNs: Self.gap + 3 * Self.ms, skewPpm: 0),
            atPhoneNs: Self.h(-1_000))
        #expect(armed.timebase.segments.count == 1, "before the start the mapping moves at once")
        #expect(armed.macNs(hostNs: Self.h(0)) == Self.start - 3 * Self.ms)
    }
}
