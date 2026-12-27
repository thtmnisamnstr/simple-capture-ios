import CoreGraphics
import Foundation

/// Where things sit on the preview, in points of the preview view, from the `editor-frame`
/// event (drawable pixels of the layer: `rect` is the canvas in the layer; text quads and the
/// screen rectangle are relative to the canvas), and the drag maths of the desktop preview
/// (engine/ui/src/routes/Editor.svelte `boxOf`, `inBox`, `onTextMove`, `blurMove`).
nonisolated struct PreviewGeometry: Equatable, Sendable {
    /// The canvas in points.
    var canvas: CGRect
    /// The screen picture in points, when the frame shows one.
    var screen: CGRect?
    /// Points per drawable pixel.
    var scale: CGFloat

    init(frame: EditorFrame, scale: CGFloat) {
        let s = max(scale, 0.01)
        self.scale = s
        canvas = CGRect(
            x: frame.rect.x / s, y: frame.rect.y / s, width: frame.rect.w / s, height: frame.rect.h / s)
        screen = frame.screen.map {
            CGRect(
                x: (frame.rect.x + $0.x) / s, y: (frame.rect.y + $0.y) / s, width: $0.w / s, height: $0.h / s)
        }
    }

    /// A text quad (four corners in canvas pixels) in preview points.
    func points(_ quad: [[Double]]) -> [CGPoint] {
        quad.map {
            CGPoint(x: canvas.minX + ($0.first ?? 0) / scale, y: canvas.minY + ($0.last ?? 0) / scale)
        }
    }

    func box(_ quad: [[Double]]) -> TextBox? { TextBox(quad: points(quad)) }

    /// A blur box's rectangle in preview points.
    func rect(_ r: RectNorm) -> CGRect? {
        guard let sc = screen else { return nil }
        return CGRect(
            x: sc.minX + r.x * sc.width, y: sc.minY + r.y * sc.height, width: r.w * sc.width,
            height: r.h * sc.height)
    }

    func point(_ p: PointF) -> CGPoint? {
        screen.map { CGPoint(x: $0.minX + p.x * $0.width, y: $0.minY + p.y * $0.height) }
    }

    /// The part of `r` on the canvas; a zoomed picture reaches far outside the preview, where it
    /// must not take touches from the rest of the editor.
    func onCanvas(_ r: CGRect) -> CGRect? {
        let shown = r.intersection(canvas)
        return shown.isNull || shown.width < 1 || shown.height < 1 ? nil : shown
    }

    /// A preview point as a fraction of the screen picture.
    func normalized(_ p: CGPoint) -> PointF? {
        guard let sc = screen, sc.width > 0, sc.height > 0 else { return nil }
        return PointF(x: (p.x - sc.minX) / sc.width, y: (p.y - sc.minY) / sc.height)
    }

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
    /// Its middle, as fractions of the canvas.
    var center: PointF { get set }
    var scale: Double { get set }
    var degrees: Double { get set }
    var layer: Int { get }
    static var scales: ClosedRange<Double> { get }
    static func all(_ doc: Doc) -> [Self]
    /// The edit that puts it in the document as it is.
    var upsert: EditOp { get }
}

nonisolated extension TextItem: LaidOver {
    var center: PointF {
        get { transform.center_norm }
        set { transform.center_norm = newValue }
    }
    var scale: Double {
        get { transform.scale }
        set { transform.scale = newValue }
    }
    var degrees: Double {
        get { transform.rotation_deg }
        set { transform.rotation_deg = newValue }
    }
    static var scales: ClosedRange<Double> { 0.2...6 }
    static func all(_ doc: Doc) -> [TextItem] { doc.text }
    var upsert: EditOp { .upsertText(item: self) }
}

nonisolated extension Picture: LaidOver {
    var center: PointF {
        get { center_norm }
        set { center_norm = newValue }
    }
    var scale: Double {
        get { size_norm }
        set { size_norm = newValue }
    }
    var degrees: Double {
        get { rotation_deg }
        set { rotation_deg = newValue }
    }
    static var scales: ClosedRange<Double> { 0.02...6 }
    static func all(_ doc: Doc) -> [Picture] { doc.pictures }
    var upsert: EditOp { .upsertPicture(item: self) }
}

/// The drags of what is laid over the preview, each from the item as it was when the drag began.
nonisolated enum LaidDrag {
    /// Moved by `delta` points on a canvas `canvas` points big, snapping to the centre, thirds
    /// and safe margins within 8 points. Returns the item and the guides to show.
    static func move<T: LaidOver>(_ start: T, delta: CGSize, canvas: CGSize) -> (
        item: T, gx: Double?, gy: Double?
    ) {
        guard canvas.width > 0, canvas.height > 0 else { return (start, nil, nil) }
        let nx = TextStyling.snapPos(start.center.x + delta.width / canvas.width, within: 8 / canvas.width)
        let ny = TextStyling.snapPos(start.center.y + delta.height / canvas.height, within: 8 / canvas.height)
        var item = start
        item.center = PointF(x: nx.v, y: ny.v)
        return (item, nx.guide, ny.guide)
    }

    /// Scaled by `factor` (a pinch, or a corner handle's distance from the centre over where it
    /// started), clamped to its range and rounded to hundredths.
    static func scale<T: LaidOver>(_ start: T, by factor: Double) -> T {
        var item = start
        let s = min(max(start.scale * factor, T.scales.lowerBound), T.scales.upperBound)
        item.scale = (s * 100).rounded() / 100
        return item
    }

    /// The factor a corner handle dragged from `from` to `to` scales by, around `center`.
    static func handleFactor(center: CGPoint, from: CGPoint, to: CGPoint) -> Double {
        let d0 = hypot(from.x - center.x, from.y - center.y)
        let d1 = hypot(to.x - center.x, to.y - center.y)
        return d1 / max(d0, 1)
    }

    /// Rotated by `degrees`, snapping at 0°, ±15°, ±90° and 180°, rounded to tenths.
    static func rotate<T: LaidOver>(_ start: T, by degrees: Double) -> T {
        var item = start
        item.degrees = (TextStyling.snapAngle(start.degrees + degrees) * 10).rounded() / 10
        return item
    }

    /// The degrees the rotate handle turned, dragged from `from` to `to` around `center`.
    static func handleDegrees(center: CGPoint, from: CGPoint, to: CGPoint) -> Double {
        let a0 = atan2(from.y - center.y, from.x - center.x)
        let a1 = atan2(to.y - center.y, to.x - center.x)
        return (a1 - a0) * 180 / .pi
    }
}
