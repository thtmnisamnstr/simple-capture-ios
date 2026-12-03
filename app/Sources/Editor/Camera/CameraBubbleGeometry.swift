import CoreGraphics
import Foundation

/// Where the preview draws the canvas, in the preview view's points. The engine reports the
/// canvas in drawable pixels of the layer (`editor-frame` `rect` and `canvas_px`, docs/FFI.md);
/// dividing by the layer's scale gives points. Without a frame yet, `stage::fit` gives the same
/// placement from the canvas ratio and the drawable size.
nonisolated struct PreviewMapping: Hashable, Sendable {
    /// The canvas size in layer pixels (`canvas_px`).
    var canvasPx: GeoSize
    /// The canvas's top-left corner in layer pixels.
    var originPx: PointF
    /// Layer pixels per point.
    var scale: Double

    init(canvasPx: GeoSize, originPx: PointF, scale: Double) {
        self.canvasPx = canvasPx
        self.originPx = originPx
        self.scale = max(scale, 0.01)
    }

    init(frame: EditorFrame, scale: Double) {
        self.init(
            canvasPx: GeoSize(w: Double(frame.canvas_px.w), h: Double(frame.canvas_px.h)),
            originPx: PointF(x: frame.rect.x, y: frame.rect.y), scale: scale)
    }

    /// The placement `stage::fit` gives a canvas of `ratio` in a `drawable`-sized layer.
    init(ratio: Ratio, drawable: SizePx, scale: Double) {
        let canvas = Geo.stageFit(ratio, drawable)
        let at = Geo.stageOrigin(canvas: canvas, drawable: drawable)
        self.init(
            canvasPx: GeoSize(w: Double(canvas.w), h: Double(canvas.h)),
            originPx: PointF(x: Double(at.x), y: Double(at.y)),
            scale: scale)
    }

    /// The canvas size in points (the desktop's `frame.rect` in CSS pixels).
    var canvasPt: GeoSize { GeoSize(w: canvasPx.w / scale, h: canvasPx.h / scale) }

    var canvasRect: CGRect {
        CGRect(
            x: originPx.x / scale, y: originPx.y / scale, width: canvasPx.w / scale,
            height: canvasPx.h / scale)
    }

    /// A rectangle relative to the canvas, in canvas pixels, as points in the preview view.
    func rect(fromCanvasPx r: RectF) -> CGRect {
        CGRect(
            x: (originPx.x + r.x) / scale, y: (originPx.y + r.y) / scale, width: r.w / scale,
            height: r.h / scale)
    }

    /// A point in the preview view as canvas pixels.
    func canvasPx(fromPoint p: CGPoint) -> PointF {
        PointF(x: p.x * scale - originPx.x, y: p.y * scale - originPx.y)
    }

    /// The snapping distance, 12 points in canvas pixels (desktop: `12 * canvas_px.w / css.w`).
    var snapThresholdPx: Double { 12 * scale }
}

/// The camera bubble on the preview: hit-testing and the drag, resize and pinch maths of the
/// desktop's preview (routes/Editor.svelte `camDown`/`camMove`), with touch-sized handles.
nonisolated enum CameraBubbleGeometry {
    /// A handle's touch target (docs/PLAN.md D.8: 44 by 44 points).
    static let target: Double = 44

    /// What a touch at a point grabs.
    enum Hit: Hashable, Sendable {
        case body
        /// A corner: `sx`, `sy` are -1 for left/top and 1 for right/bottom (desktop `corner`).
        case corner(sx: Int, sy: Int)
    }

    static let corners: [(sx: Int, sy: Int)] = [(-1, -1), (1, -1), (-1, 1), (1, 1)]

    /// Where the camera is drawn for `key`, relative to the canvas in canvas pixels (the `dst`
    /// of `cameraRects`; the camera picture's own size only changes `src`).
    static func dst(_ key: CameraKey, canvasPx: GeoSize) -> RectF {
        Geo.cameraRects(canvasPx, GeoSize(w: 1, h: 1), CameraEdits.shapeAspect(key.shape), CameraPose(key))
            .dst
    }

    static func corner(of r: CGRect, sx: Int, sy: Int) -> CGPoint {
        CGPoint(x: sx < 0 ? r.minX : r.maxX, y: sy < 0 ? r.minY : r.maxY)
    }

    /// The area that takes touches: the bubble, its corner handles, and at least a 44-point
    /// square (`minSide` more when selected, so a small bubble can still be pinched).
    static func touchArea(_ r: CGRect, minSide: Double = target) -> CGRect {
        let grown = r.insetBy(dx: -target / 2, dy: -target / 2)
        let dw = max(minSide - grown.width, 0) / 2
        let dh = max(minSide - grown.height, 0) / 2
        return grown.insetBy(dx: -dw, dy: -dh)
    }

    /// What a touch at `p` grabs on a bubble drawn at `r` (points). Corners win near a corner of
    /// a bubble big enough to have room for both; on a small bubble the inside always moves it and
    /// the corners take touches just outside.
    static func hit(_ p: CGPoint, rect r: CGRect, minSide: Double = target) -> Hit? {
        let half = target / 2
        let roomy = min(r.width, r.height) >= 2 * target
        let inside = r.contains(p)
        if roomy || !inside {
            var best: (Hit, Double)?
            for c in corners {
                let q = corner(of: r, sx: c.sx, sy: c.sy)
                let dx = abs(p.x - q.x)
                let dy = abs(p.y - q.y)
                guard dx <= half, dy <= half else { continue }
                let d = Double(dx * dx + dy * dy)
                if best == nil || d < best!.1 { best = (.corner(sx: c.sx, sy: c.sy), d) }
            }
            if let best { return best.0 }
        }
        if inside { return .body }
        return touchArea(r, minSide: minSide).contains(p) ? .body : nil
    }

    /// Dragging the body by `d` points: the centre moves and snaps to the margins and centre
    /// lines (desktop: `snapCenter` with a 12-point threshold).
    static func moved(_ start: CameraKey, by d: CGSize, mapping m: PreviewMapping) -> CameraKey {
        var k = start
        let css = m.canvasPt
        let c = PointF(x: start.center_norm.x + d.width / css.w, y: start.center_norm.y + d.height / css.h)
        k.center_norm = Geo.snapCenter(
            m.canvasPx, CameraEdits.shapeAspect(start.shape), start.size_norm, c, m.snapThresholdPx)
        return k
    }

    /// Dragging corner (`sx`, `sy`) by `d` points: the size follows the drag, the centre stays,
    /// pulled inside the frame (desktop corner drag).
    static func resized(_ start: CameraKey, sx: Int, sy: Int, by d: CGSize, mapping m: PreviewMapping)
        -> CameraKey
    {
        let aspect = CameraEdits.shapeAspect(start.shape)
        let css = m.canvasPt
        let s0 = Geo.shapeSize(min(css.w, css.h) * start.size_norm, aspect)
        let grow = max(1 + (d.width * Double(sx)) / s0.w + (d.height * Double(sy)) / s0.h, 0.05)
        return withSize(start, start.size_norm * grow, mapping: m)
    }

    /// Pinching by `scale`: the size scales, the centre stays inside the frame.
    static func pinched(_ start: CameraKey, scale: Double, mapping m: PreviewMapping) -> CameraKey {
        withSize(start, start.size_norm * scale, mapping: m)
    }

    static func withSize(_ start: CameraKey, _ size: Double, mapping m: PreviewMapping) -> CameraKey {
        var k = start
        let s = Geo.clamp(size, Geo.cameraSizeMin, Geo.cameraSizeMax)
        k.size_norm = s
        k.center_norm = Geo.clampCenter(
            m.canvasPx, CameraEdits.shapeAspect(start.shape), s, start.center_norm)
        return k
    }
}
