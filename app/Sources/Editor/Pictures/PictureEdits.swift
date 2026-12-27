import CoreGraphics
import Foundation

/// The picture edits of the desktop editor (engine/ui/src/lib/pictures.ts and the picture functions
/// of routes/Editor.svelte, desktop ADR-121). Every change is a whole-item `upsert_picture`.
nonisolated enum PictureEdits {
    static let fadeNs: Int64 = 300_000_000
    /// The Size slider's range; a drag goes further (`Picture.scales`).
    static let sizes = 0.05...2.0
    private static let margin = 0.04

    nonisolated struct Place: Hashable, Sendable {
        var label: String
        var symbol: String
        var x: Int
        var y: Int
    }

    static let places = [
        Place(label: "Top left", symbol: "arrow.up.left", x: -1, y: -1),
        Place(label: "Top right", symbol: "arrow.up.right", x: 1, y: -1),
        Place(label: "Middle", symbol: "circle.fill", x: 0, y: 0),
        Place(label: "Bottom left", symbol: "arrow.down.left", x: -1, y: 1),
        Place(label: "Bottom right", symbol: "arrow.down.right", x: 1, y: 1),
    ]

    static func size(_ p: Picture, on canvas: CGSize) -> CGSize {
        let k = p.size_norm * min(canvas.width, canvas.height) / Double(max(p.px.w, p.px.h, 1))
        return CGSize(width: Double(p.px.w) * k, height: Double(p.px.h) * k)
    }

    /// Its middle when it lies in a corner of the canvas, or in the middle.
    static func placed(_ p: Picture, on canvas: CGSize, at place: Place) -> PointF {
        let s = size(p, on: canvas)
        let m = margin * min(canvas.width, canvas.height)
        func along(_ side: Int, _ length: Double, _ of: Double) -> Double {
            side == 0 ? 0.5 : side < 0 ? (m + length / 2) / of : 1 - (m + length / 2) / of
        }
        return PointF(x: along(place.x, s.width, canvas.width), y: along(place.y, s.height, canvas.height))
    }

    static func selected(_ selection: Set<TimelineItemRef>, in doc: Doc?) -> Picture? {
        guard selection.count == 1, let ref = selection.first, ref.kind == .picture else { return nil }
        return doc?.pictures.first { $0.id == ref.id }
    }

    static func shown(_ p: Picture, from start: Int64, to end: Int64) -> EditOp {
        var next = p
        next.start_tl_ns = start
        next.end_tl_ns = end
        return .upsertPicture(item: next)
    }

    /// Bring to Front (`dir` 1) or Send to Back (-1); nil when it is the only one.
    static func order(_ p: Picture, dir: Int, in doc: Doc) -> Picture? {
        let others = doc.pictures.filter { $0.id != p.id }
        guard !others.isEmpty else { return nil }
        var next = p
        next.layer = layer(others, dir: dir)
        return next
    }

    static func layer(_ items: [Picture], dir: Int) -> Int {
        let layers = items.map(\.layer)
        guard let top = layers.max(), let bottom = layers.min() else { return 0 }
        return dir > 0 ? top + 1 : bottom - 1
    }

    static func duplicate(_ p: Picture, id: String, in doc: Doc) -> Picture {
        func off(_ v: Double) -> Double { v < 0.9 ? v + 0.05 : v - 0.05 }
        var copy = p
        copy.id = id
        copy.layer = layer(doc.pictures, dir: 1)
        copy.center_norm = PointF(x: off(p.center_norm.x), y: off(p.center_norm.y))
        return copy
    }

    /// A copied picture at the playhead, on top; over the last stretch when that is where it ends.
    static func paste(_ p: Picture, id: String, in doc: Doc, playheadNs: Int64) -> Picture {
        let total = EditorTimelineMapping.duration(doc)
        let length = p.end_tl_ns - p.start_tl_ns
        var copy = p
        copy.id = id
        copy.layer = layer(doc.pictures, dir: 1)
        copy.start_tl_ns = total - playheadNs < 1_000_000_000 ? max(0, total - length) : playheadNs
        copy.end_tl_ns = max(min(copy.start_tl_ns + length, total), copy.start_tl_ns + 100_000_000)
        return copy
    }

    /// Where a picture is first fully there (at its start it has only begun to fade in).
    static func visibleAt(_ p: Picture) -> Int64 {
        min(p.start_tl_ns + p.fade_ns, p.start_tl_ns + (p.end_tl_ns - p.start_tl_ns) / 2)
    }
}
