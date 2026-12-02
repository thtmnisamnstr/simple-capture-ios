import Testing

@testable import SimpleCapture

private let NS = TimelineMath.ns

@Suite struct TimelineTrimTests {
    let clips = [
        TimelineClip(id: "a", srcInRecNs: 0, srcOutRecNs: 4 * NS),
        TimelineClip(
            id: "b", srcInRecNs: 10 * NS, srcOutRecNs: 14 * NS, speed: TimelineSpeed(num: 2, den: 1)),
    ]
    var st: [Int64] { TimelineMath.starts(clips) }
    let noSnap: (Int64) -> Int64 = { $0 }

    @Test func endTrimMovesByTheDragInRecordingTime() {
        // 40 points at 40 points per second is one second.
        let rec = TimelineMath.trimRec(
            clip: clips[0], index: 0, starts: st, edge: .end, dxPx: 40, pxPerSec: 40, snap: noSnap)
        #expect(rec == 5 * NS)
    }

    @Test func speedScalesTheRecordingTime() {
        // Half a second of timeline at 2x is one second of recording.
        let rec = TimelineMath.trimRec(
            clip: clips[1], index: 1, starts: st, edge: .start, dxPx: 20, pxPerSec: 40, snap: noSnap)
        #expect(rec == 11 * NS)
    }

    @Test func snappingMovesTheEdgeOntoTheTarget() {
        // Dragging the end of clip a 0.95 s lands 50 ms from a target at 4.9 s on the timeline.
        let target: Int64 = 4_900_000_000
        let threshold = TimelineMath.snapThresholdNs(px: 12, pxPerSec: 40)
        #expect(threshold == 300_000_000)
        let rec = TimelineMath.trimRec(
            clip: clips[0], index: 0, starts: st, edge: .end, dxPx: 38, pxPerSec: 40
        ) { TimelineMath.snapTo($0, [target], threshold) }
        #expect(rec == target)
        let far = TimelineMath.trimRec(
            clip: clips[0], index: 0, starts: st, edge: .end, dxPx: 80, pxPerSec: 40
        ) { TimelineMath.snapTo($0, [target], threshold) }
        #expect(far == 6 * NS)
    }

    @Test func snappingAtSpeedConvertsBackToRecordingTime() {
        // Clip b starts at 4 s on the timeline; snapping its start to 4.5 s is 1 s of recording.
        let rec = TimelineMath.trimRec(
            clip: clips[1], index: 1, starts: st, edge: .start, dxPx: 18, pxPerSec: 40
        ) { TimelineMath.snapTo($0, [4_500_000_000], 100_000_000) }
        #expect(rec == 11 * NS)
    }

    @Test func trimsNeverLeaveLessThanTheShortestClip() {
        let start = TimelineMath.trimRec(
            clip: clips[0], index: 0, starts: st, edge: .start, dxPx: 10_000, pxPerSec: 40, snap: noSnap)
        #expect(start == 4 * NS - TimelineMath.minClipNs)
        let end = TimelineMath.trimRec(
            clip: clips[0], index: 0, starts: st, edge: .end, dxPx: -10_000, pxPerSec: 40, snap: noSnap)
        #expect(end == TimelineMath.minClipNs)
        let before = TimelineMath.trimRec(
            clip: clips[0], index: 0, starts: st, edge: .start, dxPx: -400, pxPerSec: 40, snap: noSnap)
        #expect(before == 0)
    }

    @Test func ghostFollowsTheLinkedRule() {
        let endGhost = TimelineMath.trimGhost(
            clip: clips[0], index: 0, starts: st, edge: .end, rec: 3 * NS, linked: true)
        #expect(endGhost.start == 0 && endGhost.end == 3 * NS)
        let linked = TimelineMath.trimGhost(
            clip: clips[1], index: 1, starts: st, edge: .start, rec: 12 * NS, linked: true)
        #expect(linked.start == 4 * NS && linked.end == 5 * NS)
        let unlinked = TimelineMath.trimGhost(
            clip: clips[1], index: 1, starts: st, edge: .start, rec: 12 * NS, linked: false)
        #expect(unlinked.start == 5 * NS && unlinked.end == 6 * NS)
    }
}
