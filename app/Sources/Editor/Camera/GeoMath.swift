import Foundation

// A port of engine/ui/src/lib/geometry.ts (the desktop's mirror of sc_geometry) and of the
// preview's `stage::fit` (engine/app/src/stage.rs), so the phone places, hit-tests and drags the
// camera bubble with the same numbers the engine draws with. Unit tests use the desktop's tables
// (engine/ui/tests/geometry.test.ts, camera.test.ts and engine/crates/geometry/tests/camera_cases.json).

/// A size in any unit, as doubles (geometry.ts `Size`).
nonisolated struct GeoSize: Hashable, Sendable {
    var w: Double
    var h: Double
}

/// A resize handle, or `move` for the whole box (geometry.ts `Handle`).
nonisolated enum GeoHandle: String, CaseIterable, Sendable {
    case n, s, e, w, ne, nw, se, sw, move

    /// The eight edge and corner handles, clockwise from top left (geometry.ts `HANDLES`).
    static let handles: [GeoHandle] = [.nw, .n, .ne, .e, .se, .s, .sw, .w]

    var movesW: Bool { self == .w || self == .nw || self == .sw }
    var movesE: Bool { self == .e || self == .ne || self == .se }
    var movesN: Bool { self == .n || self == .ne || self == .nw }
    var movesS: Bool { self == .s || self == .se || self == .sw }
}

/// A corner of the frame for the camera's position presets.
nonisolated enum GeoCorner: String, CaseIterable, Sendable {
    case topLeft = "top_left"
    case topRight = "top_right"
    case bottomLeft = "bottom_left"
    case bottomRight = "bottom_right"

    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    var isTop: Bool { self == .topLeft || self == .topRight }
}

/// Where and how big the camera is (geometry.ts `CameraPose`).
nonisolated struct CameraPose: Hashable, Sendable {
    var center: PointF
    var size: Double
    var zoom: Double
    var pan: PointF
    var radius: Double

    init(center: PointF, size: Double, zoom: Double, pan: PointF, radius: Double) {
        self.center = center
        self.size = size
        self.zoom = zoom
        self.pan = pan
        self.radius = radius
    }

    init(_ k: CameraKey) {
        self.init(
            center: k.center_norm, size: k.size_norm, zoom: k.zoom, pan: k.pan_norm, radius: k.corner_radius)
    }
}

/// The camera's place on the canvas and the part of the camera picture shown there.
nonisolated struct CameraRects: Hashable, Sendable {
    var dst: RectF
    var src: RectF
    var radius_px: Double
}

nonisolated enum Geo {
    static let shortSideCap: Double = 2160
    static let originalLongCap: Double = 8192
    static let minRegionPt: Double = 4

    static let cameraSizePresets: [Double] = [0.18, 0.26, 0.36]
    static let cameraSizeMin = 0.08
    static let cameraSizeMax = 0.9
    static let cameraMargin = 0.03
    static let cameraZoomMax: Double = 4

    // MARK: Numbers

    /// f64::round semantics: half away from zero.
    static func roundHalfAway(_ x: Double) -> Double { x.rounded(.toNearestOrAwayFromZero) }

    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), hi) }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        var (a, b) = (a, b)
        while b != 0 { (a, b) = (b, a % b) }
        return a
    }

    static func ratio(_ num: Int, _ den: Int) -> Ratio {
        if num <= 0 || den <= 0 { return Ratio(num: 1, den: 1) }
        let g = gcd(num, den)
        return Ratio(num: num / g, den: den / g)
    }

    static func ratioOf(_ s: GeoSize) -> Ratio { ratio(Int(s.w.rounded()), Int(s.h.rounded())) }

    static func ratioF(_ r: Ratio) -> Double { Double(r.num) / Double(r.den) }

    static func aspectRatio(_ a: Aspect) -> Ratio? {
        switch a {
        case .r16x9: Ratio(num: 16, den: 9)
        case .r4x3: Ratio(num: 4, den: 3)
        case .r1x1: Ratio(num: 1, den: 1)
        case .r9x16: Ratio(num: 9, den: 16)
        case .r4x5: Ratio(num: 4, den: 5)
        case .original: nil
        }
    }

    static func evenRound(_ x: Double) -> Double { max(2, 2 * roundHalfAway(x / 2)) }

    // MARK: Fitting

    static func containFit(_ canvas: GeoSize, _ content: GeoSize) -> RectPx {
        if content.w <= 0 || content.h <= 0 { return RectPx(x: 0, y: 0, w: 0, h: 0) }
        let s = min(canvas.w / content.w, canvas.h / content.h)
        let x = (canvas.w - content.w * s) / 2
        let y = (canvas.h - content.h * s) / 2
        let x0 = Int(roundHalfAway(x))
        let y0 = Int(roundHalfAway(y))
        let x1 = Int(roundHalfAway(x + content.w * s))
        let y1 = Int(roundHalfAway(y + content.h * s))
        return RectPx(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
    }

    static func coverSrcRect(_ image: GeoSize, _ dst: GeoSize, _ focus: PointF) -> RectF {
        let s = max(dst.w / image.w, dst.h / image.h)
        let w = dst.w / s
        let h = dst.h / s
        func clampTo(_ v: Double, _ hi: Double) -> Double { min(max(v, 0), max(hi, 0)) }
        return RectF(
            x: clampTo(focus.x * image.w - w / 2, image.w - w),
            y: clampTo(focus.y * image.h - h / 2, image.h - h),
            w: w, h: h)
    }

    static func naturalCanvas(_ r: Ratio, _ content: GeoSize) -> (Double, Double) {
        let a = ratioF(r)
        return content.w / content.h >= a ? (content.w, content.w / a) : (content.h * a, content.h)
    }

    private static func sidesFromShort(_ short: Double, _ a: Double) -> (Double, Double) {
        a >= 1 ? (short * a, short) : (short, short / a)
    }

    /// `r` is only used for Original, where it is the first source's shape.
    static func referenceCanvasSize(_ aspect: Aspect, _ r: Ratio, _ segments: [GeoSize]) -> GeoSize {
        let segs = segments.filter { $0.w > 0 && $0.h > 0 }
        guard let first = segs.first else { return GeoSize(w: 2, h: 2) }
        let fixed = aspectRatio(aspect)
        if fixed == nil && segs.count == 1 {
            return GeoSize(
                w: max(2, (first.w / 2).rounded(.down) * 2), h: max(2, (first.h / 2).rounded(.down) * 2))
        }
        let lock = fixed ?? r
        let a = ratioF(lock)
        var short =
            segs.map { s in
                let (w, h) = naturalCanvas(lock, s)
                return min(w, h)
            }.max() ?? 2
        if fixed != nil { short = min(short, shortSideCap) }
        var (w, h) = sidesFromShort(short, a)
        if fixed == nil {
            let long = max(w, h)
            if long > originalLongCap {
                let k = originalLongCap / long
                w *= k
                h *= k
            }
        }
        return GeoSize(w: evenRound(w), h: evenRound(h))
    }

    /// Export size presets by short side (`cls` is 2160, 1440, 1080, 720, 480, 360 or 240).
    static func presetSize(_ cls: Double, _ r: Ratio, gif: Bool) -> GeoSize {
        let (w, h) = sidesFromShort(cls, ratioF(r))
        return gif
            ? GeoSize(w: roundHalfAway(w), h: roundHalfAway(h)) : GeoSize(w: evenRound(w), h: evenRound(h))
    }

    /// The largest even-sized `ratio` rectangle inside `inner` (engine/app/src/stage.rs `fit`):
    /// where the preview draws the canvas inside its layer.
    static func stageFit(_ ratio: Ratio, _ inner: SizePx) -> SizePx {
        let r = ratioF(ratio)
        let w = Double(inner.w)
        let h = Double(inner.h)
        let (fw, fh) = w / h > r ? (h * r, h) : (w, w / r)
        func evenCap(_ v: Int) -> Int { max(v & ~1, 2) }
        return SizePx(
            w: min(Int(evenRound(fw)), evenCap(inner.w)), h: min(Int(evenRound(fh)), evenCap(inner.h)))
    }

    /// The canvas's top-left corner in the preview layer (sc-mobile editor_render: centred,
    /// rounded down).
    static func stageOrigin(canvas: SizePx, drawable: SizePx) -> (x: Int, y: Int) {
        (max(drawable.w - canvas.w, 0) / 2, max(drawable.h - canvas.h, 0) / 2)
    }

    // MARK: Points and pixels

    static func ptToPx(_ r: RectF, _ scale: Double) -> RectPx {
        let x0 = Int(roundHalfAway(r.x * scale))
        let y0 = Int(roundHalfAway(r.y * scale))
        let x1 = Int(roundHalfAway((r.x + r.w) * scale))
        let y1 = Int(roundHalfAway((r.y + r.h) * scale))
        return RectPx(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
    }

    static func flipY(_ r: RectF, _ containerHPt: Double) -> RectF {
        RectF(x: r.x, y: containerHPt - r.y - r.h, w: r.w, h: r.h)
    }

    static func snapRegionEvenPx(_ r: RectF, _ scale: Double) -> RectF {
        RectF(
            x: roundHalfAway(r.x * scale) / scale, y: roundHalfAway(r.y * scale) / scale,
            w: evenRound(r.w * scale) / scale, h: evenRound(r.h * scale) / scale)
    }

    /// Pixel size of a region snapped like the capture does: both edges rounded to whole pixels,
    /// then the size floored to even, at least 2.
    static func snappedRegionSizePx(_ r: RectF, _ scale: Double) -> GeoSize {
        func side(_ o: Double, _ len: Double) -> Double {
            let p0 = roundHalfAway(o * scale)
            let p1 = roundHalfAway((o + len) * scale)
            return max(2, ((p1 - p0) / 2).rounded(.down) * 2)
        }
        return GeoSize(w: side(r.x, r.w), h: side(r.y, r.h))
    }

    private static func finite(_ r: RectF) -> Bool { [r.x, r.y, r.w, r.h].allSatisfy(\.isFinite) }

    /// Union of window rects, each clipped to the display, as display-local points; nil when
    /// nothing is left or a side is under 2 pt.
    static func appBoundsPt(_ windows: [RectF], _ display: RectF) -> RectF? {
        guard finite(display) else { return nil }
        var acc: (Double, Double, Double, Double)?
        for w in windows where finite(w) {
            let x0 = max(w.x, display.x)
            let y0 = max(w.y, display.y)
            let x1 = min(w.x + w.w, display.x + display.w)
            let y1 = min(w.y + w.h, display.y + display.h)
            if x1 <= x0 || y1 <= y0 { continue }
            acc = acc.map { (min($0.0, x0), min($0.1, y0), max($0.2, x1), max($0.3, y1)) } ?? (x0, y0, x1, y1)
        }
        guard let (x0, y0, x1, y1) = acc else { return nil }
        let w = x1 - x0
        let h = y1 - y0
        return w >= 2 && h >= 2 ? RectF(x: x0 - display.x, y: y0 - display.y, w: w, h: h) : nil
    }

    // MARK: Regions

    /// For `move`, `to` is the new top-left corner; otherwise the dragged handle's position.
    static func aspectLockedResize(
        _ r: RectF, _ lock: Ratio?, _ handle: GeoHandle, _ to: PointF, _ bounds: RectF
    )
        -> RectF
    {
        let bx1 = bounds.x + bounds.w
        let by1 = bounds.y + bounds.h
        if handle == .move {
            let w = min(r.w, bounds.w)
            let h = min(r.h, bounds.h)
            return RectF(x: clamp(to.x, bounds.x, bx1 - w), y: clamp(to.y, bounds.y, by1 - h), w: w, h: h)
        }
        let p = PointF(x: clamp(to.x, bounds.x, bx1), y: clamp(to.y, bounds.y, by1))
        var x0 = r.x
        var y0 = r.y
        var x1 = r.x + r.w
        var y1 = r.y + r.h
        if handle.movesW { x0 = p.x }
        if handle.movesE { x1 = p.x }
        if handle.movesN { y0 = p.y }
        if handle.movesS { y1 = p.y }
        guard let lock else {
            var left = min(x0, x1)
            var right = max(x0, x1)
            var top = min(y0, y1)
            var bottom = max(y0, y1)
            if right - left < minRegionPt {
                right = min(left + minRegionPt, bx1)
                left = right - minRegionPt
            }
            if bottom - top < minRegionPt {
                bottom = min(top + minRegionPt, by1)
                top = bottom - minRegionPt
            }
            return RectF(x: left, y: top, w: right - left, h: bottom - top)
        }
        let a = ratioF(lock)
        let ax = handle.movesW ? r.x + r.w : r.x
        let ay = handle.movesN ? r.y + r.h : r.y
        let minW = max(minRegionPt, minRegionPt * a)
        func fitW(_ want: Double, _ maxW: Double, _ maxH: Double) -> Double {
            let cap = min(maxW, maxH * a)
            return max(min(want, cap), min(minW, cap))
        }
        if (handle.movesW || handle.movesE) && (handle.movesN || handle.movesS) {
            let dirX: Double = p.x >= ax ? 1 : -1
            let dirY: Double = p.y >= ay ? 1 : -1
            let dw = abs(p.x - ax)
            let dh = abs(p.y - ay)
            let want = dw / max(dh, 1e-9) > a ? dw : dh * a
            let w = fitW(want, dirX > 0 ? bx1 - ax : ax - bounds.x, dirY > 0 ? by1 - ay : ay - bounds.y)
            let h = w / a
            return RectF(x: dirX > 0 ? ax : ax - w, y: dirY > 0 ? ay : ay - h, w: w, h: h)
        }
        if handle.movesN || handle.movesS {
            let cx = r.x + r.w / 2
            let dirY: Double = p.y >= ay ? 1 : -1
            let maxH = dirY > 0 ? by1 - ay : ay - bounds.y
            let w = fitW(abs(p.y - ay) * a, 2 * min(cx - bounds.x, bx1 - cx), maxH)
            let h = w / a
            return RectF(x: cx - w / 2, y: dirY > 0 ? ay : ay - h, w: w, h: h)
        }
        let cy = r.y + r.h / 2
        let dirX: Double = p.x >= ax ? 1 : -1
        let maxW = dirX > 0 ? bx1 - ax : ax - bounds.x
        let w = fitW(abs(p.x - ax), maxW, 2 * min(cy - bounds.y, by1 - cy))
        let h = w / a
        return RectF(x: dirX > 0 ? ax : ax - w, y: cy - h / 2, w: w, h: h)
    }

    /// Largest rect of ratio `lock` centred in `r`.
    static func fitRatioInside(_ r: RectF, _ lock: Ratio) -> RectF {
        let a = ratioF(lock)
        var w = r.w
        var h = w / a
        if h > r.h {
            h = r.h
            w = h * a
        }
        return RectF(x: r.x + (r.w - w) / 2, y: r.y + (r.h - h) / 2, w: w, h: h)
    }

    /// The largest box with `shape`'s aspect that fits inside a `max`×`max` square.
    static func fitBox(_ shape: GeoSize, _ maxSide: Double) -> GeoSize {
        guard shape.w > 0, shape.h > 0 else { return GeoSize(w: maxSide, h: maxSide) }
        let k = maxSide / max(shape.w, shape.h)
        return GeoSize(w: max(1, (shape.w * k).rounded()), h: max(1, (shape.h * k).rounded()))
    }

    static func smallContent(_ canvas: GeoSize, _ content: GeoSize) -> Bool {
        let d = containFit(canvas, content)
        return Double(d.w) < canvas.w * 0.25 || Double(d.h) < canvas.h * 0.25
    }

    static func rectContains(_ r: RectF, _ p: PointF) -> Bool {
        p.x >= r.x && p.y >= r.y && p.x < r.x + r.w && p.y < r.y + r.h
    }

    // MARK: Camera overlay (sc_geometry::camera)

    static func shapeSize(_ short: Double, _ aspect: Ratio) -> GeoSize {
        let a = ratioF(aspect)
        return a >= 1 ? GeoSize(w: short * a, h: short) : GeoSize(w: short, h: short / a)
    }

    static func cameraRects(_ canvas: GeoSize, _ camera: GeoSize, _ aspect: Ratio, _ pose: CameraPose)
        -> CameraRects
    {
        let short = min(canvas.w, canvas.h) * clamp(pose.size, cameraSizeMin, cameraSizeMax)
        let s = shapeSize(short, aspect)
        func inside(_ c: Double, _ len: Double, _ side: Double) -> Double {
            len >= side ? side / 2 : clamp(c * side, len / 2, side - len / 2)
        }
        let dst = RectF(
            x: inside(pose.center.x, s.w, canvas.w) - s.w / 2,
            y: inside(pose.center.y, s.h, canvas.h) - s.h / 2,
            w: s.w, h: s.h)
        let fw = max(camera.w, 1)
        let fh = max(camera.h, 1)
        let a = ratioF(aspect)
        let (fillW, fillH) = fw / fh > a ? (fh * a, fh) : (fw, fw / a)
        let zoom = clamp(pose.zoom, 1, cameraZoomMax)
        let sw = fillW / zoom
        let sh = fillH / zoom
        let src = RectF(
            x: ((fw - sw) / 2) * (1 + clamp(pose.pan.x, -1, 1)),
            y: ((fh - sh) / 2) * (1 + clamp(pose.pan.y, -1, 1)), w: sw, h: sh)
        return CameraRects(dst: dst, src: src, radius_px: (clamp(pose.radius, 0, 1) * min(s.w, s.h)) / 2)
    }

    static func cornerCenter(_ canvas: GeoSize, _ aspect: Ratio, _ size: Double, _ corner: GeoCorner)
        -> PointF
    {
        let short = min(canvas.w, canvas.h)
        let s = shapeSize(short * size, aspect)
        let m = short * cameraMargin
        let x = corner.isLeft ? m + s.w / 2 : canvas.w - m - s.w / 2
        let y = corner.isTop ? m + s.h / 2 : canvas.h - m - s.h / 2
        return PointF(x: x / canvas.w, y: y / canvas.h)
    }

    static func clampCenter(_ canvas: GeoSize, _ aspect: Ratio, _ size: Double, _ center: PointF) -> PointF {
        let s = shapeSize(min(canvas.w, canvas.h) * size, aspect)
        let fx = min(s.w / 2 / canvas.w, 0.5)
        let fy = min(s.h / 2 / canvas.h, 0.5)
        return PointF(x: clamp(center.x, fx, 1 - fx), y: clamp(center.y, fy, 1 - fy))
    }

    static func snapCenter(
        _ canvas: GeoSize, _ aspect: Ratio, _ size: Double, _ center: PointF, _ thresholdPx: Double
    )
        -> PointF
    {
        let short = min(canvas.w, canvas.h)
        let s = shapeSize(short * size, aspect)
        let m = short * cameraMargin
        func snap(_ v: Double, _ targets: [Double]) -> Double {
            var best: Double?
            var bestD = Double.infinity
            for t in targets {
                let d = abs(t - v)
                if d <= thresholdPx && d < bestD {
                    best = t
                    bestD = d
                }
            }
            return best ?? v
        }
        let x = snap(center.x * canvas.w, [m + s.w / 2, canvas.w / 2, canvas.w - m - s.w / 2])
        let y = snap(center.y * canvas.h, [m + s.h / 2, canvas.h / 2, canvas.h - m - s.h / 2])
        return clampCenter(canvas, aspect, size, PointF(x: x / canvas.w, y: y / canvas.h))
    }
}
