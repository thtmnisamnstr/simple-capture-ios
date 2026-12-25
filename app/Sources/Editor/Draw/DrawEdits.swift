import CoreGraphics
import Foundation

/// Arrows, boxes and highlights as pure functions, ported from engine/ui/src/lib/editor.ts
/// (`drawnShape`, `reshape`, `drawRows`).
nonisolated enum DrawEdits {
    struct Look: Equatable, Sendable {
        var color: Rgba
        var width: Double
    }

    /// Which end a drag moves: one end of an arrow, or a corner by the ends its x and y belong to.
    enum Part: Hashable, Sendable {
        case all
        case ends(x: End, y: End)
    }

    enum End: Hashable, Sendable { case from, to }

    static let widths = 3.0...30.0
    /// The smallest side, as a fraction of the picture.
    static let minSide = 0.01

    static let colors: [(name: String, hex: String)] = [
        ("Red", "#ff3b30"), ("Orange", "#ff9500"), ("Yellow", "#ffd60a"), ("Green", "#34c759"),
        ("Blue", "#0a84ff"), ("White", "#ffffff"), ("Black", "#000000"),
    ]

    static func defaultLook(_ kind: AnnotationKind) -> Look {
        Look(color: TextStyling.hexToRgba(kind == .highlight ? "#ffd60a" : "#ff3b30"), width: 8)
    }

    static func label(_ kind: AnnotationKind) -> String {
        switch kind {
        case .arrow: "Arrow"
        case .box: "Box"
        case .highlight: "Highlight"
        case .other: "Drawing"
        }
    }

    static func symbol(_ kind: AnnotationKind) -> String {
        switch kind {
        case .arrow: "arrow.up.right"
        case .box: "rectangle"
        case .highlight: "highlighter"
        case .other: "scribble"
        }
    }

    /// The shape dragged from `a` to `b`, kept on the picture; nil for little more than a tap.
    static func drawn(_ kind: AnnotationKind, from a: PointF, to b: PointF) -> (from: PointF, to: PointF)? {
        func unit(_ p: PointF) -> PointF { PointF(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1)) }
        let (f, t) = (unit(a), unit(b))
        let (w, h) = (abs(f.x - t.x), abs(f.y - t.y))
        let small = kind == .arrow ? max(w, h) < minSide * 2 : min(w, h) < minSide
        return small ? nil : (f, t)
    }

    /// A drawing from the playhead for three seconds, or to the end of its clip.
    static func add(
        id: String, doc: Doc, playheadNs: Int64, kind: AnnotationKind, from: PointF, to: PointF, look: Look
    ) -> Annotation? {
        guard let shape = drawn(kind, from: from, to: to), let at = RecordingSpans.at(playheadNs, doc: doc)
        else { return nil }
        let span = BlurEdits.newRedaction(id: id, rec: at.rec, clipEnd: at.clip.srcOutRecNs)
        return Annotation(
            id: id, start_rec_ns: span.start_rec_ns, end_rec_ns: span.end_rec_ns, kind: kind,
            from_norm: shape.from, to_norm: shape.to, color: look.color, width_1080: look.width)
    }

    /// `a` moved by `dx, dy` (fractions of the picture) or, with a part, reshaped from there.
    static func reshape(_ a: Annotation, dx: Double, dy: Double, part: Part) -> Annotation {
        var next = a
        guard case .ends(let ex, let ey) = part else {
            func by(_ p: Double, _ q: Double, _ d: Double) -> Double {
                min(max(d, -min(p, q)), 1 - max(p, q))
            }
            let mx = by(a.from_norm.x, a.to_norm.x, dx)
            let my = by(a.from_norm.y, a.to_norm.y, dy)
            next.from_norm = PointF(x: a.from_norm.x + mx, y: a.from_norm.y + my)
            next.to_norm = PointF(x: a.to_norm.x + mx, y: a.to_norm.y + my)
            return next
        }
        if ex == .from { next.from_norm.x += dx } else { next.to_norm.x += dx }
        if ey == .from { next.from_norm.y += dy } else { next.to_norm.y += dy }
        guard let shape = drawn(a.kind, from: next.from_norm, to: next.to_norm) else { return a }
        next.from_norm = shape.from
        next.to_norm = shape.to
        return next
    }

    static func parts(_ kind: AnnotationKind) -> [Part] {
        let ends: [Part] = [.ends(x: .from, y: .from), .ends(x: .to, y: .to)]
        return kind == .arrow ? ends : ends + [.ends(x: .from, y: .to), .ends(x: .to, y: .from)]
    }

    static func selected(_ selection: Set<TimelineItemRef>, in doc: Doc?) -> Annotation? {
        RecordingSpans.selected(selection, .draw, in: doc?.annotations ?? [])
    }
}
