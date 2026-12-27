import Foundation

/// A playback speed as a fraction (mirrors `sc_core::edit::Speed`).
nonisolated struct TimelineSpeed: Hashable, Sendable {
    var num: Int64
    var den: Int64

    static let normal = TimelineSpeed(num: 1, den: 1)
}

/// The part of a clip the timeline maths needs (mirrors the desktop `Clip` in
/// `engine/ui/src/lib/editor.ts`).
nonisolated struct TimelineClip: Hashable, Sendable, Identifiable {
    var id: String
    var srcInRecNs: Int64
    var srcOutRecNs: Int64
    var speed: TimelineSpeed = .normal
    var muted: Bool = false
    var hidden: Bool = false
    /// On the camera lane: the camera take this clip plays (desktop ADR-080); nil is the
    /// recording's own camera.
    var take: String? = nil
    /// How it takes over from the clip before it ("Dissolve, 0.5 s"); nil at a cut.
    var transition: String? = nil
    var reversed = false
    /// Its speed as it plays; `speed` is then the mean.
    var ramp: Ramp? = nil

    /// A held frame (desktop ADR-105): a moment of the recording played very slowly.
    var isHold: Bool {
        !hidden && srcOutRecNs - srcInRecNs == TimelineMath.holdSrcNs && speed.num == 1 && speed.den > 1
    }
}

/// A clip found at a timeline time: its index, timeline span and the recording time shown.
nonisolated struct TimelineLocated: Hashable, Sendable {
    var index: Int
    var start: Int64
    var end: Int64
    var recNs: Int64
}

nonisolated enum TimelineEdge: String, Hashable, Sendable {
    case start
    case end
}

/// Pixel/time maths and snapping ported from `engine/ui/src/lib/editor.ts` and
/// `engine/ui/src/components/editor/Timeline.svelte`. Times are whole nanoseconds.
nonisolated enum TimelineMath {
    static let ns: Int64 = 1_000_000_000
    /// Space before time zero and after the end, in points (desktop `PAD`).
    static let pad: Double = 16
    /// Shortest clip a trim may leave (desktop `MIN_CLIP_NS`).
    static let minClipNs: Int64 = 10_000_000
    /// Shortest text or blur item (desktop `MIN_TEXT_NS`).
    static let minTextNs: Int64 = 100_000_000
    static let minPxPerSec: Double = 2
    static let maxPxPerSec: Double = 600
    /// Waveform peak bins are 10 ms of recording time (`editor_media.rs`).
    static let peakBinNs: Int64 = 10_000_000

    // MARK: Integer helpers matching JavaScript's Math.floor / Math.round on exact quotients

    /// A zero divisor counts as 1, as the engine's `max(1)` does, so a bad speed never traps.
    static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let b = b == 0 ? 1 : b
        let q = a / b
        return (a % b != 0 && ((a < 0) != (b < 0))) ? q - 1 : q
    }

    /// `floor(a * num / den)`, exact also for a speed curve's mean, which is in millionths.
    static func scaled(_ a: Int64, _ num: Int64, _ den: Int64) -> Int64 {
        let n = Int128(a) * Int128(num)
        let d = Int128(max(den, 1))
        let q = n / d
        return Int64(clamping: n % d != 0 && n < 0 ? q - 1 : q)
    }

    /// `Math.round(a / b)`: halves round toward positive infinity.
    static func roundDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let b = b == 0 ? 1 : b
        return b < 0 ? floorDiv(-2 * a - b, -2 * b) : floorDiv(2 * a + b, 2 * b)
    }

    /// `Math.round` for doubles (halves toward positive infinity), as a whole nanosecond.
    static func jsRound(_ v: Double) -> Int64 {
        Int64((v + 0.5).rounded(.down))
    }

    // MARK: Speeds

    static let speeds: [(speed: TimelineSpeed, label: String)] = [
        (TimelineSpeed(num: 1, den: 2), "0.5×"),
        (TimelineSpeed(num: 1, den: 1), "1×"),
        (TimelineSpeed(num: 3, den: 2), "1.5×"),
        (TimelineSpeed(num: 2, den: 1), "2×"),
        (TimelineSpeed(num: 4, den: 1), "4×"),
    ]

    static func sameSpeed(_ a: TimelineSpeed, _ b: TimelineSpeed) -> Bool {
        a.num * b.den == b.num * a.den
    }

    static func speedLabel(_ s: TimelineSpeed) -> String {
        if let hit = speeds.first(where: { sameSpeed($0.speed, s) }) { return hit.label }
        return String(format: "%.2f×", Double(s.num) / Double(s.den))
    }

    // MARK: Clips on the timeline (editor.ts)

    static let holdSrcNs: Int64 = 10_000
    static let holdDefaultNs: Int64 = 2 * ns
    static let holdRangeNs: ClosedRange<Int64> = 100_000_000...600 * ns

    static func tlLen(_ c: TimelineClip) -> Int64 {
        scaled(c.srcOutRecNs - c.srcInRecNs, c.speed.den, c.speed.num)
    }

    /// How much of its source `c` has played `off` into it (Rust `Clip::played`).
    private static func played(_ c: TimelineClip, _ off: Int64) -> Int64 {
        let len = c.srcOutRecNs - c.srcInRecNs
        if let ramp = c.ramp {
            return min(Int64(Double(len) * ramp.done(Double(off) / Double(max(tlLen(c), 1)))), len)
        }
        return min(scaled(off, c.speed.num, c.speed.den), len)
    }

    /// Where the source on the other side of a cut `off` into the clip begins.
    private static func clipEdge(_ c: TimelineClip, _ off: Int64) -> Int64 {
        c.reversed ? max(c.srcOutRecNs - played(c, off), c.srcInRecNs) : c.srcInRecNs + played(c, off)
    }

    /// The recording time shown `off` into the clip.
    static func clipRec(_ c: TimelineClip, _ off: Int64) -> Int64 {
        c.reversed ? max(clipEdge(c, off) - 1, c.srcInRecNs) : clipEdge(c, off)
    }

    /// How far into the clip the recording time `rec` plays.
    static func clipTl(_ c: TimelineClip, _ rec: Int64) -> Int64 {
        let len = c.srcOutRecNs - c.srcInRecNs
        let done = min(max(c.reversed ? c.srcOutRecNs - rec : rec - c.srcInRecNs, 0), len)
        if let ramp = c.ramp {
            return Int64(Double(tlLen(c)) * ramp.time(Double(done) / Double(max(len, 1))))
        }
        return scaled(done, c.speed.den, c.speed.num)
    }

    /// Start of each clip, then the total duration (`clips.count + 1` values).
    static func starts(_ clips: [TimelineClip]) -> [Int64] {
        var out: [Int64] = [0]
        out.reserveCapacity(clips.count + 1)
        var t: Int64 = 0
        for c in clips {
            t += tlLen(c)
            out.append(t)
        }
        return out
    }

    static func locate(_ clips: [TimelineClip], _ st: [Int64], _ tl: Int64) -> TimelineLocated? {
        let total = st.last ?? 0
        if tl < 0 || tl >= total || clips.isEmpty { return nil }
        var lo = 0
        var hi = clips.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) >> 1
            if st[mid] <= tl { lo = mid } else { hi = mid - 1 }
        }
        let c = clips[lo]
        return TimelineLocated(index: lo, start: st[lo], end: st[lo + 1], recNs: clipRec(c, tl - st[lo]))
    }

    /// Timeline positions where a recording time is shown (one per clip that contains it).
    static func recToTl(_ clips: [TimelineClip], _ st: [Int64], _ rec: Int64) -> [Int64] {
        var out: [Int64] = []
        for (i, c) in clips.enumerated() where rec >= c.srcInRecNs && rec < c.srcOutRecNs {
            // Splitting a held frame leaves two clips at one moment; it is marked once.
            if i > 0, clips[i - 1].isHold, clips[i - 1].srcInRecNs == rec, c.srcInRecNs == rec { continue }
            out.append(st[i] + clipTl(c, rec))
        }
        return out
    }

    /// Where a blur box's recording span shows on the timeline: once per clip that plays it, with a
    /// held frame joined to what is played around it.
    static func onTimeline(_ clips: [TimelineClip], startRecNs: Int64, endRecNs: Int64) -> [(Int64, Int64)] {
        let st = starts(clips)
        var out: [(Int64, Int64)] = []
        for (i, c) in clips.enumerated() {
            let lo = max(startRecNs, c.srcInRecNs)
            let hi = min(endRecNs, c.srcOutRecNs)
            if hi <= lo { continue }
            let (a, b) = (clipTl(c, lo), clipTl(c, hi))
            let (from, to) = (min(a, b), max(a, b))
            let joins = i > 0 && (c.isHold || clips[i - 1].isHold)
            if joins, let last = out.last, last.1 == st[i], from == 0 {
                out[out.count - 1].1 = st[i] + to
            } else {
                out.append((st[i] + from, st[i] + to))
            }
        }
        return out
    }

    /// A box's recording span after its timeline appearance was moved or trimmed to `[s, e)`:
    /// measured in the clip under `s`, across held frames, and kept inside it.
    static func recSpan(_ clips: [TimelineClip], _ s: Int64, _ e: Int64) -> (Int64, Int64)? {
        let st = starts(clips)
        guard let at = locate(clips, st, s) else { return nil }
        let start = at.recNs
        var i = at.index
        while i + 1 < clips.count, e > st[i + 1] {
            let next = clips[i + 1]
            guard clips[i].isHold || next.isHold, !next.hidden,
                abs(next.srcInRecNs - clips[i].srcOutRecNs) <= holdSrcNs
            else { break }
            i += 1
        }
        let c = clips[i]
        let last = clipEdge(c, min(max(e - st[i], 0), tlLen(c)))
        if c.reversed {
            let b = i == at.index ? clipEdge(c, s - st[i]) : c.srcOutRecNs
            return (min(last, max(b - 100_000_000, c.srcInRecNs)), b)
        }
        let end = c.isHold ? c.srcOutRecNs : last
        return (start, max(end, min(start + 100_000_000, playedAround(clips, at.index, start))))
    }

    /// Where the recording that plays around clip `index` ends; for a held frame, that of the clip
    /// it was held in.
    private static func playedAround(_ clips: [TimelineClip], _ index: Int, _ rec: Int64) -> Int64 {
        guard clips[index].isHold else { return clips[index].srcOutRecNs }
        let around = Array(clips[(index + 1)...]) + clips[..<index].reversed()
        let clip = around.first {
            !$0.hidden && $0.take == nil && !$0.isHold && $0.srcInRecNs <= rec && rec < $0.srcOutRecNs
        }
        return clip?.srcOutRecNs ?? rec + 3 * ns
    }

    /// A held frame's length after dragging its end edge `dxPx` points.
    static func heldLength(
        index: Int, starts st: [Int64], dxPx: Double, pxPerSec: Double, snap: (Int64) -> Int64
    ) -> Int64 {
        let end = snap(st[index + 1] + Int64((dxPx / pxPerSec * Double(ns)).rounded()))
        return min(max(end - st[index], holdRangeNs.lowerBound), holdRangeNs.upperBound)
    }

    /// Index of the camera key in effect at `rec`: the last at or before it, else the first.
    static func keyAt(_ keyTimes: [Int64], _ rec: Int64) -> Int? {
        guard !keyTimes.isEmpty else { return nil }
        var k = 0
        for (i, t) in keyTimes.enumerated() where t <= rec { k = i }
        return k
    }

    // MARK: Snapping

    static func snapTo(_ t: Int64, _ targets: [Int64], _ thresholdNs: Int64) -> Int64 {
        var best = t
        var dist = thresholdNs
        for x in targets {
            let d = abs(x - t)
            if d <= dist {
                dist = d
                best = x
            }
        }
        return best
    }

    /// Snap threshold for a distance in points at a zoom (desktop uses 8 px).
    static func snapThresholdNs(px: Double, pxPerSec: Double) -> Int64 {
        Int64((px / pxPerSec * Double(ns)).rounded())
    }

    // MARK: Formatting and ruler

    /// `m:ss.t` (tenths), or `m:ss:ff` (frames) when `fps` is given; hours when needed.
    static func formatTime(_ v: Int64, fps: Double = 0) -> String {
        let neg = v < 0
        let t = Double(v.magnitude) / Double(ns)
        let h = Int((t / 3600).rounded(.down))
        let m = Int((t.truncatingRemainder(dividingBy: 3600) / 60).rounded(.down))
        let s = Int(t.truncatingRemainder(dividingBy: 60).rounded(.down))
        let fracPart = t.truncatingRemainder(dividingBy: 1)
        let frac =
            fps > 0
            ? pad2(Int((fracPart * fps).rounded(.down)))
            : String(Int((fracPart * 10).rounded(.down)))
        let sep = fps > 0 ? ":" : "."
        let body = h != 0 ? "\(h):\(pad2(m)):\(pad2(s))" : "\(m):\(pad2(s))"
        return "\(neg ? "−" : "")\(body)\(sep)\(frac)"
    }

    /// `formatTime` without the tenths, as the desktop ruler labels whole-second ticks.
    static func shortTime(_ v: Int64) -> String {
        let full = formatTime(v)
        guard let dot = full.lastIndex(of: ".") else { return full }
        return String(full[..<dot])
    }

    private static func pad2(_ n: Int) -> String { n < 10 ? "0\(n)" : String(n) }

    /// Ruler tick spacing (ns) for a zoom, so labels stay at least `minPx` apart.
    static func tickStep(_ pxPerSec: Double, minPx: Double = 70) -> Int64 {
        let steps: [Double] = [0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600]
        for s in steps where s * pxPerSec >= minPx { return Int64((s * Double(ns)).rounded()) }
        return 3600 * ns
    }

    /// Ruler ticks between content x positions `fromX` and `toX`, with their labels.
    static func ticks(
        pxPerSec: Double, fromX: Double, toX: Double, duration: Int64, minPx: Double = 70
    ) -> [(t: Int64, label: String)] {
        let step = tickStep(pxPerSec, minPx: minPx)
        let first = max(0, floorDiv(time(atContentX: fromX, pxPerSec: pxPerSec), step) * step)
        let last = min(duration, time(atContentX: toX, pxPerSec: pxPerSec) + step)
        var out: [(Int64, String)] = []
        var v = first
        while v <= last {
            out.append((v, step >= ns ? shortTime(v) : formatTime(v)))
            v += step
        }
        return out
    }

    // MARK: Rows

    /// Rows for timeline items: each goes on the first row that is free at its start, so items
    /// that overlap in time stack and the rest share row 0.
    static func stackRows(_ items: [(id: String, start: Int64, end: Int64)]) -> (
        rows: Int, row: [String: Int]
    ) {
        let sorted = items.enumerated().sorted { a, b in
            if a.element.start != b.element.start { return a.element.start < b.element.start }
            if a.element.end != b.element.end { return a.element.end < b.element.end }
            return a.offset < b.offset
        }
        var ends: [Int64] = []
        var row: [String: Int] = [:]
        for (_, it) in sorted {
            var r = ends.firstIndex(where: { $0 <= it.start }) ?? -1
            if r < 0 {
                ends.append(0)
                r = ends.count - 1
            }
            ends[r] = it.end
            row[it.id] = r
        }
        return (max(1, ends.count), row)
    }

    // MARK: Pixels and time (Timeline.svelte `x` and `t`)

    /// Content x (points from the left of the whole timeline) for a timeline time.
    static func contentX(_ t: Int64, pxPerSec: Double) -> Double {
        pad + Double(t) / Double(ns) * pxPerSec
    }

    /// Timeline time for a content x.
    static func time(atContentX px: Double, pxPerSec: Double) -> Int64 {
        Int64(((px - pad) / pxPerSec * Double(ns)).rounded())
    }

    /// Width of the whole timeline content (desktop `contentW`).
    static func contentWidth(duration: Int64, pxPerSec: Double) -> Double {
        pad * 2 + Double(duration) / Double(ns) * pxPerSec
    }

    static func clampZoom(_ pxPerSec: Double) -> Double {
        min(max(pxPerSec, minPxPerSec), maxPxPerSec)
    }

    /// The zoom that fits the whole timeline in `trackWidth` points (desktop `fitZoom`: the
    /// timeline element's width less the 84-point lane headers and 40 points of padding).
    static func fitPxPerSec(trackWidth: Double, duration: Int64) -> Double {
        guard duration > 0 else { return 40 }
        return min(max((trackWidth - 40) / (Double(duration) / Double(ns)), 2), 400)
    }

    /// Scroll offset after zooming to `newPxPerSec` so the time under `anchorX` (a point in the
    /// visible track area) stays under it (desktop `onwheel`).
    static func scrollAfterZoom(scrollX: Double, anchorX: Double, oldPxPerSec: Double, newPxPerSec: Double)
        -> Double
    {
        let atT = (scrollX + anchorX - pad) / oldPxPerSec
        return max(0, pad + atT * newPxPerSec - anchorX)
    }

    /// Largest scroll offset for a viewport `width` wide.
    static func maxScroll(duration: Int64, pxPerSec: Double, width: Double) -> Double {
        max(0, contentWidth(duration: duration, pxPerSec: pxPerSec) - width)
    }

    /// The scroll offset that keeps the playhead visible (desktop auto-follow effect), or nil
    /// when no scroll is needed.
    static func followPlayhead(_ playhead: Int64, scrollX: Double, width: Double, pxPerSec: Double) -> Double?
    {
        let px = contentX(playhead, pxPerSec: pxPerSec)
        if px > scrollX + width - 40 { return px - 80 }
        if px < scrollX { return max(0, px - 80) }
        return nil
    }

    // MARK: Trim (Timeline.svelte `trimRec` and the trim ghost)

    /// The recording time a clip edge moves to after dragging it `dxPx` points, snapped to
    /// `snap` (which returns its argument when nothing is near).
    static func trimRec(
        clip c: TimelineClip, index: Int, starts st: [Int64], edge: TimelineEdge, dxPx: Double,
        pxPerSec: Double,
        snap: (Int64) -> Int64
    ) -> Int64 {
        let dTl = dxPx / pxPerSec * Double(ns)
        let base = edge == .start ? st[index] : st[index + 1]
        let raw = Int64((Double(base) + dTl).rounded())
        let snapped = snap(raw)
        let by = snapped != raw ? Double(snapped - base) : dTl
        let step = jsRound((c.reversed ? -by : by) * Double(c.speed.num) / Double(c.speed.den))
        if startsSource(c, edge) { return min(max(c.srcInRecNs + step, 0), c.srcOutRecNs - minClipNs) }
        return max(c.srcOutRecNs + step, c.srcInRecNs + minClipNs)
    }

    /// Where a clip shows on the timeline while its edge is dragged to `rec`. When the screen
    /// and camera are linked a start trim pulls the rest of the timeline left, so the clip keeps
    /// its start; unlinked, it keeps its end.
    static func trimGhost(
        clip c: TimelineClip, index: Int, starts st: [Int64], edge: TimelineEdge, rec: Int64, linked: Bool
    ) -> (start: Int64, end: Int64) {
        let src = startsSource(c, edge) ? c.srcOutRecNs - rec : rec - c.srcInRecNs
        let len = scaled(src, c.speed.den, c.speed.num)
        return edge == .end || linked
            ? (st[index], st[index] + len) : (st[index + 1] - len, st[index + 1])
    }

    /// Whether the clip's edge is where its source begins: the right one of a clip played
    /// backwards.
    private static func startsSource(_ c: TimelineClip, _ edge: TimelineEdge) -> Bool {
        (edge == .start) != c.reversed
    }

    // MARK: Moving clips and items

    /// The clip boundary nearest content x `pointerX` (desktop `dropAt`).
    static func dropBoundary(starts st: [Int64], pointerX: Double, pxPerSec: Double) -> Int {
        var best = 0
        var bestD = Double.infinity
        for (i, s) in st.enumerated() {
            let d = abs(contentX(s, pxPerSec: pxPerSec) - pointerX)
            if d < bestD {
                bestD = d
                best = i
            }
        }
        return best
    }

    /// The `to_index` of a `move_clip` op for a clip dropped at a boundary, or nil for no move.
    static func moveTarget(from index: Int, boundary: Int) -> Int? {
        let to = boundary > index ? boundary - 1 : boundary
        return to == index ? nil : to
    }

    nonisolated enum SpanPart: Hashable, Sendable {
        case body
        case start
        case end
    }

    /// A text or blur item's new span after dragging part of it by `dt` (desktop text drag).
    static func retimeSpan(
        start s0: Int64, end e0: Int64, part: SpanPart, dt: Int64, duration: Int64, snap: (Int64) -> Int64
    ) -> (start: Int64, end: Int64) {
        switch part {
        case .body:
            let len = e0 - s0
            let s = min(max(snap(s0 + dt), 0), max(0, duration - len))
            return (s, s + len)
        case .start:
            return (min(max(snap(s0 + dt), 0), e0 - minTextNs), e0)
        case .end:
            return (s0, max(min(snap(e0 + dt), duration), s0 + minTextNs))
        }
    }

    /// How far an unlinked camera clip slides (desktop `slide`): never before time zero.
    static func slideBy(clipStart s0: Int64, dt: Int64, snap: (Int64) -> Int64) -> Int64 {
        max(0, snap(s0 + dt)) - s0
    }

    // MARK: Media

    /// Thumbnail index for a recording time.
    static func thumbIndex(recNs: Int64, stepMs: Int, count: Int) -> Int {
        let idx = Int(jsRound(Double(recNs) / (Double(stepMs) * 1e6)))
        return min(count - 1, max(0, idx))
    }

    /// The loudest peak (0...255) under a waveform column 2 points wide starting at timeline
    /// time `tl` inside clip `index` (desktop `paint`).
    static func peak(
        _ peaks: [UInt8], clips: [TimelineClip], starts st: [Int64], index i: Int, tl: Int64, pxPerSec: Double
    ) -> UInt8? {
        guard let loc = locate(clips, st, min(tl, st[i + 1] - 1)) else { return nil }
        let c = clips[i]
        let bin = Int(floorDiv(loc.recNs, peakBinNs))
        let over = 2 / pxPerSec * Double(ns)
        let rate = c.ramp.map { $0.speed(at: Double(tl - st[i]) / Double(max(tlLen(c), 1))) }
        let span = max(
            1,
            Int((over / Double(peakBinNs) * (rate ?? Double(c.speed.num) / Double(c.speed.den))).rounded(.up))
        )
        var m: UInt8 = 0
        var b = max(0, bin)
        while b < bin + span && b < peaks.count {
            m = max(m, peaks[b])
            b += 1
        }
        return m
    }
}
