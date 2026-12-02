import Foundation

/// Blur and black boxes (desktop `Redaction`) as pure functions, ported from
/// engine/ui/src/lib/editor.ts (`newRedaction`, `dragRect`, `onTimeline`) and the box handlers
/// of engine/ui/src/routes/Editor.svelte (`addBlur`, `deleteBlur`, `blurMove`).
nonisolated enum BlurEdits {
    static let defaultRect = RectNorm(x: 0.35, y: 0.4, w: 0.3, h: 0.2)
    /// The smallest side a box can be resized or drawn to, as a fraction of the picture.
    static let minSide = 0.02

    /// A box from recording time `rec` for three seconds, inside the clip that ends at `clipEnd`.
    static func newRedaction(id: String, rec: Int64, clipEnd: Int64, rect: RectNorm = defaultRect)
        -> Redaction
    {
        let start = max(0, min(rec, clipEnd - 100_000_000))
        return Redaction(
            id: id, start_rec_ns: start, end_rec_ns: min(clipEnd, start + 3_000_000_000), rect_norm: rect,
            style: .pixelate)
    }

    /// A box added at the playhead (desktop `addBlur`): nil past the end of the timeline.
    static func add(id: String, doc: Doc, playheadNs: Int64, rect: RectNorm = defaultRect) -> Redaction? {
        let clips = EditorTimelineMapping.clips(doc.edl)
        let st = TimelineMath.starts(clips)
        let duration = st.last ?? 0
        guard let at = TimelineMath.locate(clips, st, min(max(0, playheadNs), duration - 1)) else {
            return nil
        }
        return newRedaction(id: id, rec: at.recNs, clipEnd: clips[at.index].srcOutRecNs, rect: rect)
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
        boxes.filter { $0.start_rec_ns <= rec && rec < $0.end_rec_ns }
    }

    /// The selected box, if the selection is one box.
    static func selected(_ selection: Set<TimelineItemRef>, in doc: Doc?) -> Redaction? {
        let ids = selection.filter { $0.kind == .blur }.map(\.id)
        guard ids.count == 1, let id = ids.first else { return nil }
        return doc?.redactions.first { $0.id == id }
    }

    /// Where a box first shows on the timeline.
    static func firstSpan(_ box: Redaction, doc: Doc) -> (Int64, Int64)? {
        TimelineMath.onTimeline(
            EditorTimelineMapping.clips(doc.edl), startRecNs: box.start_rec_ns, endRecNs: box.end_rec_ns
        ).first
    }

    /// The recording time the preview shows at timeline time `tl` (desktop `recNs`).
    static func recNs(doc: Doc, playheadNs: Int64) -> Int64? {
        let clips = EditorTimelineMapping.clips(doc.edl)
        let st = TimelineMath.starts(clips)
        return TimelineMath.locate(clips, st, min(playheadNs, (st.last ?? 0) - 1))?.recNs
    }

    static func label(_ style: RedactStyle) -> String { style == .black ? "Black box" : "Blur box" }
}
