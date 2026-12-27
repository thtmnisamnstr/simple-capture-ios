import Foundation

/// Blur and black boxes (desktop `Redaction`) as pure functions, ported from
/// engine/ui/src/lib/editor.ts (`newRedaction`, `dragRect`, `onTimeline`) and the box handlers
/// of engine/ui/src/routes/Editor.svelte (`addBlur`, `deleteBlur`, `blurMove`).
nonisolated enum BlurEdits {
    static let defaultRect = RectNorm(x: 0.35, y: 0.4, w: 0.3, h: 0.2)
    /// The smallest side a box can be resized or drawn to, as a fraction of the picture.
    static let minSide = 0.02

    /// Three seconds from recording time `rec` on, as `clip` plays them (desktop `newSpan`).
    static func newSpan(rec: Int64, clip: TimelineClip) -> (start: Int64, end: Int64) {
        if clip.reversed {
            let end = max(rec + 1, clip.srcInRecNs + 100_000_000)
            return (max(clip.srcInRecNs, end - 3_000_000_000), end)
        }
        let start = max(0, min(rec, clip.srcOutRecNs - 100_000_000))
        return (start, min(clip.srcOutRecNs, start + 3_000_000_000))
    }

    /// A box added at the playhead (desktop `addBlur`): nil past the end of the timeline.
    static func add(id: String, doc: Doc, playheadNs: Int64, rect: RectNorm = defaultRect) -> Redaction? {
        RecordingSpans.at(playheadNs, doc: doc).map {
            let span = newSpan(rec: $0.rec, clip: $0.clip)
            return Redaction(
                id: id, start_rec_ns: span.start, end_rec_ns: span.end, rect_norm: rect, style: .pixelate)
        }
    }

    static func upsert(_ box: Redaction) -> EditOp { .upsertRedaction(item: box) }

    static func delete(_ id: String) -> EditOp { .deleteRedactions(ids: [id]) }

    static func setStyle(_ box: Redaction, _ style: RedactStyle) -> EditOp? {
        guard box.style != style else { return nil }
        var next = box
        next.style = style
        return .upsertRedaction(item: next)
    }

    /// `r` moved by `dx, dy` or, with `corner` (each -1 or 1), resized from that corner; kept
    /// inside the picture.
    static func dragRect(_ r: RectNorm, dx: Double, dy: Double, corner: (Int, Int)?, min m: Double = minSide)
        -> RectNorm
    {
        guard let corner else {
            return RectNorm(
                x: min(max(r.x + dx, 0), 1 - r.w), y: min(max(r.y + dy, 0), 1 - r.h), w: r.w, h: r.h)
        }
        var (x0, y0, x1, y1) = (r.x, r.y, r.x + r.w, r.y + r.h)
        if corner.0 < 0 { x0 = min(max(x0 + dx, 0), x1 - m) } else { x1 = max(min(x1 + dx, 1), x0 + m) }
        if corner.1 < 0 { y0 = min(max(y0 + dy, 0), y1 - m) } else { y1 = max(min(y1 + dy, 1), y0 + m) }
        return RectNorm(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
    }

    /// The box a finger drew from `a` to `b` (normalized, any direction), clamped to the
    /// picture; nil when either side is under `minSide`.
    static func drawnRect(from a: PointF, to b: PointF) -> RectNorm? {
        let x0 = min(max(min(a.x, b.x), 0), 1)
        let y0 = min(max(min(a.y, b.y), 0), 1)
        let x1 = min(max(max(a.x, b.x), 0), 1)
        let y1 = min(max(max(a.y, b.y), 0), 1)
        guard x1 - x0 >= minSide, y1 - y0 >= minSide else { return nil }
        return RectNorm(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
    }

    /// The boxes showing at recording time `rec`.
    static func shown(_ boxes: [Redaction], at rec: Int64) -> [Redaction] {
        RecordingSpans.shown(boxes, at: rec)
    }

    /// The selected box, if the selection is one box.
    static func selected(_ selection: Set<TimelineItemRef>, in doc: Doc?) -> Redaction? {
        RecordingSpans.selected(selection, .blur, in: doc?.redactions ?? [])
    }

    /// Where a box first shows on the timeline.
    static func firstSpan(_ box: Redaction, doc: Doc) -> (Int64, Int64)? {
        RecordingSpans.first(box, doc: doc)
    }

    static func label(_ style: RedactStyle) -> String { style == .black ? "Black box" : "Blur box" }
}
