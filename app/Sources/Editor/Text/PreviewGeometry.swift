import SwiftUI

/// Where things sit on the preview, in points of the preview view, from the `editor-frame`
/// event (drawable pixels of the layer: `rect` is the canvas in the layer; text quads and the
/// recorded picture are relative to the canvas), and the drag maths of the desktop preview
/// (engine/ui/src/routes/Editor.svelte `boxOf`, `inBox`, `onTextMove`, `blurMove`).
nonisolated struct PreviewGeometry: Equatable, Sendable {
    /// The canvas in points.
    var canvas: CGRect
    /// Where the recorded picture lies, in points, when the frame shows one.
    var map: PictureMap?
    /// Points per drawable pixel.
    var scale: CGFloat

    init(frame: EditorFrame, scale: CGFloat) {
        let s = max(scale, 0.01)
        self.scale = s
        canvas = CGRect(
            x: frame.rect.x / s, y: frame.rect.y / s, width: frame.rect.w / s, height: frame.rect.h / s)
        map = PictureMap(frame).map {
            PictureMap(
                $0.a / s, $0.b / s, $0.c / s, $0.d / s, (frame.rect.x + $0.e) / s, (frame.rect.y + $0.f) / s)
        }
    }

    /// The box around the whole recorded picture, with what a crop leaves out.
    var screen: CGRect? { rect(RectNorm(x: 0, y: 0, w: 1, h: 1)) }

    /// A text quad (four corners in canvas pixels) in preview points.
    func points(_ quad: [[Double]]) -> [CGPoint] {
        quad.map {
            CGPoint(x: canvas.minX + ($0.first ?? 0) / scale, y: canvas.minY + ($0.last ?? 0) / scale)
        }
    }

    func box(_ quad: [[Double]]) -> TextBox? { TextBox(quad: points(quad)) }

    /// The box around a part of the recorded picture, in preview points.
    func rect(_ r: RectNorm) -> CGRect? {
        map.map {
            let b = $0.bounds(r)
            return CGRect(x: b.x, y: b.y, width: b.w, height: b.h)
        }
    }

    func point(_ p: PointF) -> CGPoint? {
        map.map {
            let q = $0.onPreview(p)
            return CGPoint(x: q.x, y: q.y)
        }
    }

    /// What of a part of the recorded picture shows on the canvas, leaning with the picture.
    func outline(_ r: RectNorm) -> Path? {
        guard let map else { return nil }
        let corners = [(r.x, r.y), (r.x + r.w, r.y), (r.x + r.w, r.y + r.h), (r.x, r.y + r.h)].map {
            let q = map.onPreview(PointF(x: $0.0, y: $0.1))
            return CGPoint(x: q.x, y: q.y)
        }
        var p = Path()
        p.addLines(corners)
        p.closeSubpath()
        let shown = map.lean == 0 ? Path(p.boundingRect.intersection(canvas)) : p.intersection(Path(canvas))
        return onCanvas(p.boundingRect) == nil || shown.isEmpty ? nil : shown
    }

    /// The two ends of a drawn shape. An arrow leans with the picture; the engine draws the others
    /// upright.
    func ends(_ from: PointF, _ to: PointF, upright: Bool) -> (from: CGPoint, to: CGPoint)? {
        guard let f = point(from), let t = point(to), let map else { return nil }
        guard upright, map.lean != 0 else { return (f, t) }
        let mid = CGPoint(x: (f.x + t.x) / 2, y: (f.y + t.y) / 2)
        let turn = CGAffineTransform(translationX: mid.x, y: mid.y).rotated(by: -map.lean * .pi / 180)
            .translatedBy(x: -mid.x, y: -mid.y)
        return (f.applying(turn), t.applying(turn))
    }

    /// What a drag of `by` is on the recorded picture, in fractions of it.
    func across(_ by: CGSize) -> PointF { map?.across(by.width, by.height) ?? PointF(x: 0, y: 0) }

    /// What a step of `dx, dy` (fractions of the picture as it is seen) is on the picture.
    func step(_ dx: Double, _ dy: Double) -> PointF {
        let r = screen ?? .zero
        return across(CGSize(width: dx * r.width, height: dy * r.height))
    }

    /// The part of `r` on the canvas; a zoomed picture reaches far outside the preview, where it
    /// must not take touches from the rest of the editor.
    func onCanvas(_ r: CGRect) -> CGRect? {
        let shown = r.intersection(canvas)
        return shown.isNull || shown.width < 1 || shown.height < 1 ? nil : shown
    }

    /// A preview point as a fraction of the screen picture.
    func normalized(_ p: CGPoint) -> PointF? { map?.onPicture(PointF(x: p.x, y: p.y)) }

    /// The text size in points the canvas draws `style` at (for the inline text field).
    func fontSize(_ style: TextStyle, scale s: Double) -> CGFloat {
        CGFloat(style.size_1080 * Double(min(canvas.width, canvas.height)) / 1080 * s)
    }
}

/// A drawn text item: centre, size and angle (radians) of its quad.
nonisolated struct TextBox: Equatable, Sendable {
    var cx: Double
    var cy: Double
    var w: Double
    var h: Double
    var angle: Double

    init(cx: Double, cy: Double, w: Double, h: Double, angle: Double) {
        self.cx = cx
        self.cy = cy
        self.w = w
        self.h = h
        self.angle = angle
    }

    /// From corners top-left, top-right, bottom-right, bottom-left (desktop `boxOf`).
    init?(quad q: [CGPoint]) {
        guard q.count == 4 else { return nil }
        let a = q[0]
        let b = q[1]
        let d = q[3]
        cx = (q[0].x + q[2].x) / 2
        cy = (q[0].y + q[2].y) / 2
        w = hypot(b.x - a.x, b.y - a.y)
        h = hypot(d.x - a.x, d.y - a.y)
        angle = atan2(b.y - a.y, b.x - a.x)
    }

    var center: CGPoint { CGPoint(x: cx, y: cy) }

    /// True when `p` is on the box or within `slop` points of it (desktop `inBox`, 6 points).
    func contains(_ p: CGPoint, slop: Double = 6) -> Bool {
        let dx = p.x - cx
        let dy = p.y - cy
        let c = cos(-angle)
        let s = sin(-angle)
        let lx = dx * c - dy * s
        let ly = dx * s + dy * c
        return abs(lx) <= w / 2 + slop && abs(ly) <= h / 2 + slop
    }
}

/// Something laid over the video that is moved, resized and turned on the preview: a text or a
/// picture (desktop `Laid`).
nonisolated protocol LaidOver: Identifiable, Hashable, Sendable where ID == String {
    var start_tl_ns: Int64 { get }
    var end_tl_ns: Int64 { get }
    /// Its own place, which its keyframes change.
    var ownSpot: ItemSpot { get set }
    var motion: [MotionKey] { get set }
    var layer: Int { get }
    static var scales: ClosedRange<Double> { get }
    static func all(_ doc: Doc) -> [Self]
    /// The edit that puts it in the document as it is.
    var upsert: EditOp { get }
}

nonisolated extension LaidOver {
    /// How far into it the time `tl` on the timeline is; before and after it, its ends.
    private func within(_ tl: Int64) -> Int64 { max(min(tl, end_tl_ns) - start_tl_ns, 0) }

    /// Where it is at `tl` on the timeline.
    func spot(at tl: Int64) -> ItemSpot { Movement.spot(ownSpot, motion, at: within(tl)) }

    /// Changed at `tl`: its own place, or once it moves, the keyframe there.
    func placed(at tl: Int64, _ change: (inout ItemSpot) -> Void) -> Self {
        var next = spot(at: tl)
        change(&next)
        var out = self
        (out.ownSpot, out.motion) = Movement.placing(ownSpot, motion, at: within(tl), next: next)
        return out
    }

    /// Moved by `dx, dy`, and every place it moves to with it.
    func shifted(_ dx: Double, _ dy: Double) -> Self {
        func by(_ p: PointF) -> PointF { PointF(x: p.x + dx, y: p.y + dy) }
        var out = self
        out.ownSpot.center = by(ownSpot.center)
        for i in out.motion.indices { out.motion[i].center_norm = by(motion[i].center_norm) }
        return out
    }
}

nonisolated extension TextItem: LaidOver {
    var ownSpot: ItemSpot {
        get {
            ItemSpot(
                center: transform.center_norm, size: transform.scale, rotationDeg: transform.rotation_deg,
                opacity: style.opacity)
        }
        set {
            transform.center_norm = newValue.center
            transform.scale = newValue.size
            transform.rotation_deg = newValue.rotationDeg
            style.opacity = newValue.opacity
        }
    }
    static var scales: ClosedRange<Double> { 0.2...6 }
    static func all(_ doc: Doc) -> [TextItem] { doc.text }
    var upsert: EditOp { .upsertText(item: self) }
}

nonisolated extension Picture: LaidOver {
    var ownSpot: ItemSpot {
        get {
            ItemSpot(center: center_norm, size: size_norm, rotationDeg: rotation_deg, opacity: opacity)
        }
        set {
            center_norm = newValue.center
            size_norm = newValue.size
            rotation_deg = newValue.rotationDeg
            opacity = newValue.opacity
        }
    }
    static var scales: ClosedRange<Double> { 0.02...6 }
    static func all(_ doc: Doc) -> [Picture] { doc.pictures }
    var upsert: EditOp { .upsertPicture(item: self) }
}

/// The drags of what is laid over the preview, each from the item as it was when the drag began, at
/// the moment `tl` the preview shows.
nonisolated enum LaidDrag {
    /// Moved by `delta` points on a canvas `canvas` points big, snapping to the centre, thirds
    /// and safe margins within 8 points. Returns the item and the guides to show.
    static func move<T: LaidOver>(_ start: T, at tl: Int64, delta: CGSize, canvas: CGSize) -> (
        item: T, gx: Double?, gy: Double?
    ) {
        guard canvas.width > 0, canvas.height > 0 else { return (start, nil, nil) }
        let c = start.spot(at: tl).center
        let nx = TextStyling.snapPos(c.x + delta.width / canvas.width, within: 8 / canvas.width)
        let ny = TextStyling.snapPos(c.y + delta.height / canvas.height, within: 8 / canvas.height)
        return (start.placed(at: tl) { $0.center = PointF(x: nx.v, y: ny.v) }, nx.guide, ny.guide)
    }

    /// Scaled by `factor` (a pinch, or a corner handle's distance from the centre over where it
    /// started), clamped to its range and rounded to hundredths.
    static func scale<T: LaidOver>(_ start: T, at tl: Int64, by factor: Double) -> T {
        start.placed(at: tl) {
            let s = min(max($0.size * factor, T.scales.lowerBound), T.scales.upperBound)
            $0.size = (s * 100).rounded() / 100
        }
    }

    /// The factor a corner handle dragged from `from` to `to` scales by, around `center`.
    static func handleFactor(center: CGPoint, from: CGPoint, to: CGPoint) -> Double {
        let d0 = hypot(from.x - center.x, from.y - center.y)
        let d1 = hypot(to.x - center.x, to.y - center.y)
        return d1 / max(d0, 1)
    }

    /// Rotated by `degrees`, snapping at 0°, ±15°, ±90° and 180°, rounded to tenths.
    static func rotate<T: LaidOver>(_ start: T, at tl: Int64, by degrees: Double) -> T {
        start.placed(at: tl) {
            $0.rotationDeg = (TextStyling.snapAngle($0.rotationDeg + degrees) * 10).rounded() / 10
        }
    }

    /// The degrees the rotate handle turned, dragged from `from` to `to` around `center`.
    static func handleDegrees(center: CGPoint, from: CGPoint, to: CGPoint) -> Double {
        let a0 = atan2(from.y - center.y, from.x - center.x)
        let a1 = atan2(to.y - center.y, to.x - center.x)
        return (a1 - a0) * 180 / .pi
    }
}
