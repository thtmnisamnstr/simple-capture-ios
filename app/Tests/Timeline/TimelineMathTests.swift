import Testing

@testable import SimpleCapture

private let NS = TimelineMath.ns

private func clip(_ a: Int64, _ b: Int64, _ num: Int64 = 1, _ den: Int64 = 1) -> TimelineClip {
    TimelineClip(
        id: "\(a)-\(b)", srcInRecNs: a * NS, srcOutRecNs: b * NS, speed: TimelineSpeed(num: num, den: den))
}

/// Ported from `engine/ui/tests/editor.test.ts`.
@Suite struct TimelineMathPortedTests {
    @Test func timelineMathsMatchTheRustEditModel() {
        let clips = [clip(0, 4), clip(10, 14, 2, 1), clip(20, 21, 1, 2)]
        #expect(clips.map(TimelineMath.tlLen) == [4 * NS, 2 * NS, 2 * NS])
        let st = TimelineMath.starts(clips)
        #expect(st == [0, 4 * NS, 6 * NS, 8 * NS])
        #expect(TimelineMath.locate(clips, st, 3 * NS)?.recNs == 3 * NS)
        #expect(
            TimelineMath.locate(clips, st, 5 * NS)
                == TimelineLocated(index: 1, start: 4 * NS, end: 6 * NS, recNs: 12 * NS))
        #expect(TimelineMath.locate(clips, st, 7 * NS)?.recNs == 20 * NS + NS / 2)
        #expect(TimelineMath.locate(clips, st, 8 * NS) == nil)
        #expect(TimelineMath.recToTl(clips, st, 12 * NS) == [5 * NS])
        let twice = [clip(0, 5), clip(0, 5)]
        #expect(TimelineMath.recToTl(twice, TimelineMath.starts(twice), 2 * NS) == [2 * NS, 7 * NS])
    }

    @Test func formattingSnappingAndTicks() {
        #expect(TimelineMath.formatTime(0) == "0:00.0")
        #expect(TimelineMath.formatTime(61_250_000_000) == "1:01.2")
        #expect(TimelineMath.formatTime(3725 * NS) == "1:02:05.0")
        #expect(TimelineMath.formatTime(1_500_000_000, fps: 30) == "0:01:15")
        #expect(TimelineMath.snapTo(1_010_000_000, [NS, 2 * NS], 50_000_000) == NS)
        #expect(TimelineMath.snapTo(1_200_000_000, [NS, 2 * NS], 50_000_000) == 1_200_000_000)
        #expect(TimelineMath.tickStep(40) == 2 * NS)
        #expect(TimelineMath.tickStep(400) == 250_000_000)
    }

    @Test func theKeyInEffectIsTheLastAtOrBeforeTheTime() {
        #expect(TimelineMath.keyAt([], 5) == nil)
        #expect(TimelineMath.keyAt([0, 10], 5) == 0)
        #expect(TimelineMath.keyAt([0, 10], 10) == 1)
        #expect(TimelineMath.keyAt([3], 1) == 0)
    }

    @Test func overlappingItemsStackAndTheRestShareTheFirstRow() {
        let items: [(id: String, start: Int64, end: Int64)] = [
            ("a", 0, 10), ("b", 5, 15), ("c", 10, 20), ("d", 6, 8), ("e", 30, 40),
        ]
        let (rows, row) = TimelineMath.stackRows(items)
        #expect(rows == 3)
        #expect(["a", "b", "c", "d", "e"].map { row[$0] } == [0, 1, 0, 2, 0])
        #expect(TimelineMath.stackRows([]).rows == 1)
    }
}

@Suite struct TimelineMathTests {
    @Test func integerDivisionMatchesJavaScriptFloorAndRound() {
        #expect(TimelineMath.floorDiv(7, 2) == 3)
        #expect(TimelineMath.floorDiv(-7, 2) == -4)
        #expect(TimelineMath.floorDiv(-8, 2) == -4)
        #expect(TimelineMath.roundDiv(5, 2) == 3)
        #expect(TimelineMath.roundDiv(-5, 2) == -2)
        #expect(TimelineMath.roundDiv(7, 3) == 2)
        #expect(TimelineMath.jsRound(2.5) == 3)
        #expect(TimelineMath.jsRound(-2.5) == -2)
        // A zero divisor is 1, as the engine's `max(1)`, never a crash.
        #expect(TimelineMath.floorDiv(7, 0) == 7)
        #expect(TimelineMath.roundDiv(7, 0) == 7)
    }

    @Test func speedsAndLabels() {
        #expect(TimelineMath.speedLabel(TimelineSpeed(num: 2, den: 4)) == "0.5×")
        #expect(TimelineMath.speedLabel(TimelineSpeed(num: 3, den: 1)) == "3.00×")
        #expect(TimelineMath.speeds.map(\.label) == ["0.5×", "1×", "1.5×", "2×", "4×"])
    }

    @Test func blurBoxesShowOncePerClipThatPlaysThem() {
        let clips = [clip(0, 5), clip(0, 5)]
        let spans = TimelineMath.onTimeline(clips, startRecNs: NS, endRecNs: 2 * NS)
        #expect(spans.map(\.0) == [NS, 6 * NS])
        #expect(spans.map(\.1) == [2 * NS, 7 * NS])
        let items = TimelineSpanItem.blurItems(
            id: "b", startRecNs: NS, endRecNs: 2 * NS, black: true, clips: clips)
        #expect(items.map(\.id) == ["b#0", "b#1"])
        #expect(items.allSatisfy { $0.ownerID == "b" && $0.style == .black })
    }

    @Test func recSpanMeasuresInTheClipUnderTheStart() {
        let clips = [clip(0, 4), clip(10, 14, 2, 1)]
        let span = TimelineMath.recSpan(clips, 5 * NS, 5 * NS + NS / 2)
        #expect(span?.0 == 12 * NS)
        #expect(span?.1 == 13 * NS)
        // Never shorter than 0.1 s, never past the clip.
        #expect(TimelineMath.recSpan(clips, 5 * NS, 5 * NS)?.1 == 12 * NS + 100_000_000)
        #expect(TimelineMath.recSpan(clips, 5 * NS, 9 * NS)?.1 == 14 * NS)
        #expect(TimelineMath.recSpan(clips, 6 * NS, 7 * NS) == nil)
    }

    private func held(_ at: Int64, _ len: Int64) -> TimelineClip {
        TimelineClip(
            id: "h", srcInRecNs: at, srcOutRecNs: at + TimelineMath.holdSrcNs,
            speed: TimelineSpeed(num: 1, den: Int64(len / TimelineMath.holdSrcNs)))
    }

    /// The same cases as the desktop's editor.test.ts (ADR-105).
    @Test func aBoxOverAHeldFrameIsOneBarAndKeepsItsRecordingSpan() {
        let h = held(4 * NS, 2 * NS)
        #expect(h.isHold)
        #expect(TimelineMath.tlLen(h) == 2 * NS)
        #expect(!clip(0, 1, 1, 2).isHold)
        let clips = [clip(0, 4), h, clip(4, 10)]
        func shown(_ a: Int64, _ b: Int64) -> [[Int64]] {
            TimelineMath.onTimeline(clips, startRecNs: a, endRecNs: b).map { [$0.0, $0.1] }
        }
        func span(_ a: Int64, _ b: Int64) -> [Int64]? {
            TimelineMath.recSpan(clips, a, b).map { [$0.0, $0.1] }
        }
        #expect(shown(3 * NS, 8 * NS) == [[3 * NS, 10 * NS]])
        #expect(shown(NS, 4 * NS) == [[NS, 4 * NS]])
        #expect(span(3 * NS, 10 * NS) == [3 * NS, 8 * NS])
        #expect(span(4 * NS, 9 * NS) == [4 * NS, 7 * NS])
        #expect(span(4 * NS, 5 * NS) == [4 * NS, 4 * NS + 100_000_000])
        #expect(TimelineMath.recToTl(clips, TimelineMath.starts(clips), 4 * NS) == [4 * NS])
    }

    @Test func aHeldFrameIsStretchedByItsEndWithinLimits() {
        let st = TimelineMath.starts([clip(0, 4), held(4 * NS, 2 * NS), clip(4, 10)])
        func len(_ dx: Double) -> Int64 {
            TimelineMath.heldLength(index: 1, starts: st, dxPx: dx, pxPerSec: 40) { $0 }
        }
        #expect(len(40) == 3 * NS)
        #expect(len(-400) == 100_000_000)
        #expect(len(1_000_000) == 600 * NS)
    }

    @Test func pixelsAndTimeAreInverse() {
        #expect(TimelineMath.contentX(0, pxPerSec: 40) == 16)
        #expect(TimelineMath.contentX(2 * NS, pxPerSec: 40) == 96)
        #expect(TimelineMath.time(atContentX: 96, pxPerSec: 40) == 2 * NS)
        #expect(TimelineMath.contentWidth(duration: 10 * NS, pxPerSec: 40) == 432)
        let vp = TimelineViewport(pxPerSec: 40, scrollX: 100, trackX: 84, trackWidth: 300)
        #expect(vp.viewX(2 * NS) == 84 + 96 - 100)
        #expect(vp.time(atViewX: vp.viewX(3 * NS)) == 3 * NS)
        #expect(vp.visibleRange.lo == TimelineMath.time(atContentX: 100, pxPerSec: 40))
    }

    @Test func zoomKeepsTheTimeUnderTheAnchor() {
        let anchor = 150.0
        let scroll = 200.0
        let before = TimelineMath.time(atContentX: scroll + anchor, pxPerSec: 40)
        let next = TimelineMath.scrollAfterZoom(
            scrollX: scroll, anchorX: anchor, oldPxPerSec: 40, newPxPerSec: 100)
        #expect(TimelineMath.time(atContentX: next + anchor, pxPerSec: 100) == before)
        #expect(TimelineMath.clampZoom(1) == 2)
        #expect(TimelineMath.clampZoom(1000) == 600)
        #expect(TimelineMath.scrollAfterZoom(scrollX: 0, anchorX: 0, oldPxPerSec: 40, newPxPerSec: 80) == 0)
    }

    @Test func fitAndFollowMatchTheDesktop() {
        // Desktop: (clientWidth - 124) / seconds, where clientWidth includes 84 points of headers.
        #expect(TimelineMath.fitPxPerSec(trackWidth: 440, duration: 10 * NS) == 40)
        #expect(TimelineMath.fitPxPerSec(trackWidth: 440, duration: 10_000 * NS) == 2)
        #expect(TimelineMath.fitPxPerSec(trackWidth: 4040, duration: NS) == 400)
        #expect(TimelineMath.followPlayhead(NS, scrollX: 0, width: 400, pxPerSec: 40) == nil)
        #expect(TimelineMath.followPlayhead(20 * NS, scrollX: 0, width: 400, pxPerSec: 40) == 736.0)
        #expect(TimelineMath.followPlayhead(NS, scrollX: 500, width: 400, pxPerSec: 40) == 0)
    }

    @Test func rulerTicksCoverTheVisibleRange() {
        let ticks = TimelineMath.ticks(pxPerSec: 40, fromX: 0, toX: 400, duration: 60 * NS)
        #expect(ticks.first?.t == 0)
        #expect(ticks.first?.label == "0:00")
        #expect(ticks.map(\.t).allSatisfy { $0 % (2 * NS) == 0 })
        #expect(ticks.last.map { $0.t <= 12 * NS } == true)
        let fine = TimelineMath.ticks(pxPerSec: 400, fromX: 16, toX: 116, duration: 60 * NS)
        #expect(fine.first?.label == "0:00.0")
        #expect(fine.dropFirst().first?.label == "0:00.2")
    }

    @Test func dropBoundaryAndMoveTarget() {
        let st: [Int64] = [0, 4 * NS, 6 * NS, 8 * NS]
        #expect(TimelineMath.dropBoundary(starts: st, pointerX: 16 + 39 * 40 / 10, pxPerSec: 40) == 1)
        #expect(TimelineMath.dropBoundary(starts: st, pointerX: 1000, pxPerSec: 40) == 3)
        #expect(TimelineMath.moveTarget(from: 0, boundary: 3) == 2)
        #expect(TimelineMath.moveTarget(from: 2, boundary: 0) == 0)
        #expect(TimelineMath.moveTarget(from: 1, boundary: 1) == nil)
        #expect(TimelineMath.moveTarget(from: 1, boundary: 2) == nil)
    }

    @Test func spansMoveAndTrimWithinTheTimeline() {
        let id: (Int64) -> Int64 = { $0 }
        let body = TimelineMath.retimeSpan(
            start: NS, end: 3 * NS, part: .body, dt: 20 * NS, duration: 10 * NS, snap: id)
        #expect(body.start == 8 * NS && body.end == 10 * NS)
        let start = TimelineMath.retimeSpan(
            start: NS, end: 3 * NS, part: .start, dt: 5 * NS, duration: 10 * NS, snap: id)
        #expect(start.start == 3 * NS - TimelineMath.minTextNs && start.end == 3 * NS)
        let end = TimelineMath.retimeSpan(
            start: NS, end: 3 * NS, part: .end, dt: -5 * NS, duration: 10 * NS, snap: id)
        #expect(end.end == NS + TimelineMath.minTextNs)
        #expect(TimelineMath.slideBy(clipStart: 2 * NS, dt: -5 * NS, snap: id) == -2 * NS)
    }

    @Test func thumbnailsAndPeaks() {
        #expect(TimelineMath.thumbIndex(recNs: 2_600_000_000, stepMs: 1000, count: 10) == 3)
        #expect(TimelineMath.thumbIndex(recNs: 99 * NS, stepMs: 1000, count: 10) == 9)
        var peaks = [UInt8](repeating: 10, count: 1000)
        peaks[212] = 200
        let clips = [clip(2, 8)]
        let st = TimelineMath.starts(clips)
        // At 40 points per second a 2-point column spans 5 bins (50 ms) from its start.
        #expect(
            TimelineMath.peak(peaks, clips: clips, starts: st, index: 0, tl: 100_000_000, pxPerSec: 40) == 200
        )
        #expect(TimelineMath.peak(peaks, clips: clips, starts: st, index: 0, tl: 0, pxPerSec: 40) == 10)
    }
}
