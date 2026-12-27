import Foundation

/// Zooms as pure functions, ported from engine/ui/src/lib/editor.ts (`newZoom`, `zoomView`,
/// `panZoom`, `zoomLabel`).
nonisolated enum ZoomEdits {
    static let scales = 1.1...4.0
    static let defaultScale = 1.8
    static let minNs: Int64 = 300_000_000

    /// A zoom at the playhead, three seconds long or to the next zoom or the end of the clip; nil
    /// where one is already or there is no room.
    static func add(id: String, doc: Doc, playheadNs: Int64) -> Zoom? {
        guard let at = RecordingSpans.at(playheadNs, doc: doc), current(doc.zooms, at: at.rec) == nil else {
            return nil
        }
        let before = max(
            at.clip.srcInRecNs, doc.zooms.map(\.end_rec_ns).filter { $0 <= at.rec }.max() ?? Int64.min)
        let after = min(
            at.clip.srcOutRecNs, doc.zooms.map(\.start_rec_ns).filter { $0 > at.rec }.min() ?? Int64.max)
        var start = max(before, min(at.rec, after - minNs))
        var end = min(after, start + 3_000_000_000)
        if at.clip.reversed {
            end = min(after, max(at.rec + 1, before + minNs))
            start = max(before, end - 3_000_000_000)
        }
        guard end - start >= minNs else { return nil }
        return Zoom(
            id: id, start_rec_ns: start, end_rec_ns: end, scale: defaultScale,
            focus_norm: PointF(x: 0.5, y: 0.5))
    }

    static func current(_ zooms: [Zoom], at rec: Int64) -> Zoom? {
        RecordingSpans.shown(zooms, at: rec).first
    }

    static func selected(_ selection: Set<TimelineItemRef>, in doc: Doc?) -> Zoom? {
        RecordingSpans.selected(selection, .zoom, in: doc?.zooms ?? [])
    }

    /// The part of the picture a zoom shows, kept inside it.
    static func view(_ z: Zoom) -> RectNorm {
        let side = 1 / z.scale
        func edge(_ v: Double) -> Double { min(max(v - side / 2, 0), 1 - side) }
        return RectNorm(x: edge(z.focus_norm.x), y: edge(z.focus_norm.y), w: side, h: side)
    }

    /// The zoom after its picture was dragged by `dx, dy` (fractions of the whole picture).
    static func pan(_ z: Zoom, dx: Double, dy: Double) -> Zoom {
        let v = view(z)
        func c(_ at: Double) -> Double { min(max(at, v.w / 2), 1 - v.w / 2) }
        var next = z
        next.focus_norm = PointF(x: c(v.x + v.w / 2 - dx), y: c(v.y + v.h / 2 - dy))
        return next
    }

    /// A zoom somebody changed is theirs, so Zoom to Clicks leaves it alone.
    static func upsert(_ z: Zoom) -> EditOp {
        var next = z
        next.auto = false
        return .upsertZoom(item: next)
    }

    static func label(_ z: Zoom) -> String { "Zoom \(size(z.scale))" }

    static func size(_ scale: Double) -> String { String(format: "%.1f×", scale) }
}
