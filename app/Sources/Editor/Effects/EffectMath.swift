import Foundation

// What a clip does besides playing, ported from engine/ui/src/lib/{effects,motion,placed}.ts.
// engine/ui/tests/effects_math.json, which the engine writes, holds the sums here to the engine's.

// MARK: - Speed that changes

nonisolated extension Ramp {
    static let speeds: ClosedRange<Double> = 0.1...10
    static let most = 12
    static let gap = 0.01

    private static func area(_ a: RampPoint, _ b: RampPoint) -> Double {
        (a.speed + b.speed) / 2 * (b.at - a.at)
    }

    var mean: Double { zip(points, points.dropFirst()).reduce(0) { $0 + Self.area($1.0, $1.1) } }

    /// The share of the source played at `u` (0 to 1) of the clip's time.
    func done(_ u: Double) -> Double {
        if u >= 1 { return 1 }
        let at = max(u, 0)
        var sum = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            if at < b.at {
                let x = at - a.at
                return (sum + x * (a.speed + (b.speed - a.speed) / (b.at - a.at) * x / 2)) / mean
            }
            sum += Self.area(a, b)
        }
        return 1
    }

    func speed(at u: Double) -> Double {
        guard let i = points.indices.dropFirst().first(where: { u < points[$0].at }) else {
            return points.last?.speed ?? 1
        }
        let (a, b) = (points[i - 1], points[i])
        return a.speed + (b.speed - a.speed) * max(u - a.at, 0) / (b.at - a.at)
    }

    /// The other way round: when the share `s` of the source has played.
    func time(_ s: Double) -> Double {
        if s >= 1 { return 1 }
        var left = max(s, 0) * mean
        for (a, b) in zip(points, points.dropFirst()) {
            let here = Self.area(a, b)
            if left < here {
                let slope = (b.speed - a.speed) / (b.at - a.at)
                return a.at + 2 * left / (a.speed + max(a.speed * a.speed + 2 * slope * left, 0).squareRoot())
            }
            left -= here
        }
        return 1
    }

    func isLike(_ other: Ramp) -> Bool {
        points.count == other.points.count
            && zip(points, other.points).allSatisfy {
                abs($0.at - $1.at) < 1e-3 && abs($0.speed - $1.speed) < 1e-3
            }
    }

    /// With the point `i` at `at` and `speed`, between its neighbours; the first and the last stay
    /// at the ends.
    func moving(_ i: Int, at: Double, speed: Double) -> Ramp {
        guard points.indices.contains(i) else { return self }
        var out = self
        let last = points.count - 1
        out.points[i].at =
            i == 0
            ? 0
            : i == last ? 1 : min(max(at, points[i - 1].at + Self.gap * 2), points[i + 1].at - Self.gap * 2)
        let v = min(max(speed, Self.speeds.lowerBound), Self.speeds.upperBound)
        out.points[i].speed = (v * 100).rounded() / 100
        return out
    }

    /// With one more point in the middle of its widest stretch, on the curve; nil at `most`.
    func addingPoint() -> (ramp: Ramp, index: Int)? {
        guard points.count < Self.most,
            let i = points.indices.dropFirst().max(by: {
                points[$0].at - points[$0 - 1].at < points[$1].at - points[$1 - 1].at
            }), points[i].at - points[i - 1].at >= Self.gap * 4
        else { return nil }
        let (a, b) = (points[i - 1], points[i])
        var out = self
        out.points.insert(RampPoint(at: (a.at + b.at) / 2, speed: (a.speed + b.speed) / 2), at: i)
        return (out.moving(i, at: out.points[i].at, speed: out.points[i].speed), i)
    }

    func removing(_ i: Int) -> Ramp {
        guard i > 0, i < points.count - 1 else { return self }
        var out = self
        out.points.remove(at: i)
        return out
    }
}

// MARK: - Crop

nonisolated extension Crop {
    static let least = 0.05
    static let angles: ClosedRange<Double> = -45...45

    var changesAnything: Bool {
        quarter_turns % 4 != 0 || flip || angle_deg != 0 || rect_norm.x > 0 || rect_norm.y > 0
            || rect_norm.w < 1 || rect_norm.h < 1
    }

    func turned(_ s: SizePx) -> SizePx {
        quarter_turns % 2 == 0 ? s : SizePx(w: s.h, h: s.w)
    }

    /// The part of the turned picture that shows: `rect_norm`, or as much of it as leaves no empty
    /// corner once the picture is straightened (Rust `Crop::fitted`).
    func fitted(_ size: SizePx) -> RectNorm {
        let r = rect_norm
        if angle_deg == 0 { return r }
        let t = turned(size)
        let (w, h) = (Double(t.w), Double(t.h))
        let rad = angle_deg * .pi / 180
        let (sin, cos) = (Foundation.sin(rad), Foundation.cos(rad))
        func back(_ x: Double, _ y: Double) -> (Double, Double) { (cos * x + sin * y, -sin * x + cos * y) }
        let mid = back((r.x + r.w / 2 - 0.5) * w, (r.y + r.h / 2 - 0.5) * h)
        let half = (r.w * w / 2, r.h * h / 2)
        let reach = [back(half.0, half.1), back(half.0, -half.1)]
        func most(_ at: Double, _ side: Double, _ a: Double, _ b: Double) -> Double {
            max((side / 2 - abs(at)) / max(abs(a), abs(b), 1e-9), 0)
        }
        let k = min(most(mid.0, w, reach[0].0, reach[1].0), most(mid.1, h, reach[0].1, reach[1].1), 1)
        if k < Self.least / min(r.w, r.h) {
            let middle = RectNorm(x: 0.5 - r.w / 2, y: 0.5 - r.h / 2, w: r.w, h: r.h)
            if middle.x != r.x || middle.y != r.y {
                var centred = self
                centred.rect_norm = middle
                return centred.fitted(size)
            }
        }
        return RectNorm(x: r.x + r.w * (1 - k) / 2, y: r.y + r.h * (1 - k) / 2, w: r.w * k, h: r.h * k)
    }

    /// How large the part of a picture of `size` that shows is (Rust `Crop::size_on`).
    func shownSize(_ size: SizePx) -> SizePx {
        let r = fitted(size)
        let t = turned(size)
        func side(_ n: Int, _ k: Double) -> Int { min(max(Int((Double(n) * k).rounded()), 1), max(n, 1)) }
        return SizePx(w: side(t.w, r.w), h: side(t.h, r.h))
    }

    /// Turned a quarter clockwise as it is seen, still showing the same part. The picture is
    /// mirrored after it is turned, which makes a turn go the other way.
    var turnedOnce: Crop {
        var out = self
        let r = rect_norm
        out.quarter_turns = (quarter_turns + (flip ? 3 : 1)) % 4
        out.rect_norm = RectNorm(x: 1 - r.y - r.h, y: r.x, w: r.h, h: r.w)
        return out
    }

    /// Mirrored as it is seen, still showing the same part.
    var flipped: Crop {
        var out = self
        out.flip.toggle()
        out.angle_deg = -angle_deg
        out.rect_norm.x = 1 - rect_norm.x - rect_norm.w
        return out
    }

    /// The largest rectangle of the shape `ratio` (width by height, in pixels) inside `r`.
    static func shaped(_ r: RectNorm, ratio: Double, size: SizePx) -> RectNorm {
        let k = ratio * Double(size.h) / Double(max(size.w, 1))
        let w = min(r.w, r.h * k)
        let h = w / k
        func at(_ from: Double, _ len: Double, _ side: Double) -> Double {
            min(max(from + (len - side) / 2, 0), 1 - side)
        }
        return RectNorm(x: at(r.x, r.w, w), y: at(r.y, r.h, h), w: w, h: h)
    }

    /// `r` dragged by `dx, dy`, whole or by a corner or an edge (`0` for an axis that stays); with a
    /// `ratio` it keeps that shape.
    static func dragged(
        _ r: RectNorm, dx: Double, dy: Double, part: (x: Int, y: Int)?, ratio: Double?, size: SizePx
    ) -> RectNorm {
        guard let part else {
            return RectNorm(
                x: min(max(r.x + dx, 0), 1 - r.w), y: min(max(r.y + dy, 0), 1 - r.h), w: r.w, h: r.h)
        }
        func side(_ from: Double, _ len: Double, _ by: Double, _ dir: Int) -> (Double, Double) {
            if dir == 0 { return (from, len) }
            if dir < 0 {
                let to = from + len
                let at = min(max(from + by, 0), to - least)
                return (at, to - at)
            }
            return (from, min(max(len + by, least), 1 - from))
        }
        let (x, w) = side(r.x, r.w, dx, part.x)
        let (y, h) = side(r.y, r.h, dy, part.y)
        guard let ratio else { return RectNorm(x: x, y: y, w: w, h: h) }
        let k = ratio * Double(size.h) / Double(max(size.w, 1))
        let fixed = (x: part.x < 0 ? r.x + r.w : r.x, y: part.y < 0 ? r.y + r.h : r.y)
        let room = (w: part.x < 0 ? fixed.x : 1 - fixed.x, h: part.y < 0 ? fixed.y : 1 - fixed.y)
        let want = part.x == 0 ? h * k : part.y == 0 ? w : max(w, h * k)
        let nw = min(max(want, least, least * k), room.w, room.h * k)
        let nh = nw / k
        return RectNorm(
            x: part.x < 0 ? fixed.x - nw : fixed.x, y: part.y < 0 ? fixed.y - nh : fixed.y, w: nw, h: nh)
    }
}

// MARK: - Movement

/// Where an item is and how it looks: its own place, or for a moment of one that moves, that.
nonisolated struct ItemSpot: Hashable, Sendable {
    var center: PointF
    var size: Double
    var rotationDeg: Double
    var opacity: Double
}

nonisolated enum Movement {
    static let scales: ClosedRange<Double> = 0.05...10
    static let mostKeys = 100
    static let gapNs: Int64 = 20_000_000

    /// Nil for an item that keeps still. `at_ns` and `easing` of the answer mean nothing.
    static func pose(_ keys: [MotionKey], at: Int64) -> MotionKey? {
        guard let first = keys.first, let last = keys.last else { return nil }
        guard let next = keys.firstIndex(where: { $0.at_ns > at }) else { return last }
        if next == 0 { return first }
        let (a, b) = (keys[next - 1], keys[next])
        let u = Double(at - a.at_ns) / Double(max(b.at_ns - a.at_ns, 1))
        let x: Double =
            switch a.easing {
            case .step: 0
            case .linear: u
            case .easeInOut: u * u * (3 - 2 * u)
            }
        func mix(_ p: Double, _ q: Double) -> Double { p + (q - p) * x }
        return MotionKey(
            at_ns: at,
            center_norm: PointF(
                x: mix(a.center_norm.x, b.center_norm.x), y: mix(a.center_norm.y, b.center_norm.y)),
            scale: a.scale * pow(b.scale / a.scale, x),
            rotation_deg: mix(a.rotation_deg, b.rotation_deg), opacity: mix(a.opacity, b.opacity),
            easing: a.easing)
    }

    static func index(near at: Int64, in keys: [MotionKey]) -> Int? {
        keys.indices.filter { abs(keys[$0].at_ns - at) < gapNs }
            .min { abs(keys[$0].at_ns - at) < abs(keys[$1].at_ns - at) }
    }

    /// `keys` with `pose` at `at`: the key there changes, or a new one is made.
    static func setting(_ pose: MotionKey, at: Int64, in keys: [MotionKey]) -> [MotionKey] {
        var out = keys
        var key = pose
        if let i = index(near: at, in: keys) {
            key.at_ns = keys[i].at_ns
            key.easing = keys[i].easing
            key.extra = keys[i].extra
            out[i] = key
            return out
        }
        key.at_ns = at
        key.easing = keys.last { $0.at_ns < at }?.easing ?? .easeInOut
        key.extra = [:]
        out.append(key)
        return out.sorted { $0.at_ns < $1.at_ns }
    }

    static func spot(_ own: ItemSpot, _ keys: [MotionKey], at: Int64) -> ItemSpot {
        guard let p = pose(keys, at: at) else { return own }
        return ItemSpot(
            center: p.center_norm, size: own.size * p.scale, rotationDeg: own.rotationDeg + p.rotation_deg,
            opacity: own.opacity * p.opacity)
    }

    /// What changes on the item so that it is at `next` at `at`: its own place, or once it moves,
    /// the key there.
    static func placing(_ own: ItemSpot, _ keys: [MotionKey], at: Int64, next: ItemSpot) -> (
        own: ItemSpot, keys: [MotionKey]
    ) {
        guard !keys.isEmpty else { return (next, []) }
        let pose = MotionKey(
            at_ns: 0, center_norm: next.center,
            scale: min(max(next.size / max(own.size, 1e-9), scales.lowerBound), scales.upperBound),
            rotation_deg: next.rotationDeg - own.rotationDeg,
            opacity: own.opacity > 0 ? min(next.opacity / own.opacity, 1) : 1)
        return (own, setting(pose, at: at, in: keys))
    }

    /// The keys of an item whose start moves by `by` while the moments stay where they are.
    static func keys(_ keys: [MotionKey], from by: Int64) -> [MotionKey] {
        func later(_ ks: [MotionKey]) -> [MotionKey] {
            ks.map {
                var k = $0
                k.at_ns -= by
                return k
            }
        }
        guard by > 0, !keys.contains(where: { $0.at_ns == by }),
            let under = keys.last(where: { $0.at_ns < by }), var first = pose(keys, at: by)
        else { return later(keys.filter { $0.at_ns >= by }) }
        first.at_ns = 0
        first.easing = under.easing
        return [first] + later(keys.filter { $0.at_ns > by })
    }

    /// Ready-made moves; each uses the item's whole length, or its first or last second.
    nonisolated enum Move: String, CaseIterable, Identifiable, Sendable {
        case grow = "Slowly Grow"
        case shrink = "Slowly Shrink"
        case flyIn = "Fly In"
        case flyOut = "Fly Out"
        case across = "Across"
        case spinIn = "Spin In"

        var id: String { rawValue }

        func keys(lengthNs len: Int64, home c: PointF) -> [MotionKey] {
            let part = min(800_000_000, len / 2)
            func at(_ x: Double) -> PointF { PointF(x: x, y: c.y) }
            return switch self {
            case .grow:
                [
                    MotionKey(at_ns: 0, center_norm: c, easing: .linear),
                    MotionKey(at_ns: len, center_norm: c, scale: 1.25),
                ]
            case .shrink:
                [
                    MotionKey(at_ns: 0, center_norm: c, scale: 1.25, easing: .linear),
                    MotionKey(at_ns: len, center_norm: c),
                ]
            case .flyIn: [MotionKey(at_ns: 0, center_norm: at(-0.6)), MotionKey(at_ns: part, center_norm: c)]
            case .flyOut:
                [MotionKey(at_ns: len - part, center_norm: c), MotionKey(at_ns: len, center_norm: at(1.6))]
            case .across:
                [
                    MotionKey(at_ns: 0, center_norm: at(-0.5), easing: .linear),
                    MotionKey(at_ns: len, center_norm: at(1.5)),
                ]
            case .spinIn:
                [
                    MotionKey(at_ns: 0, center_norm: c, scale: 0.05, rotation_deg: -360, opacity: 0),
                    MotionKey(at_ns: part, center_norm: c),
                ]
            }
        }
    }
}

// MARK: - Where the recorded picture lies

/// x' = a·x + c·y + e and y' = b·x + d·y + f, for x and y as fractions of the recorded picture: it
/// may be turned, mirrored, straightened, cropped and zoomed.
nonisolated struct PictureMap: Hashable, Sendable {
    var a, b, c, d, e, f: Double

    init(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) {
        (self.a, self.b, self.c, self.d, self.e, self.f) = (a, b, c, d, e, f)
    }

    init(_ r: RectF) { self.init(r.w, 0, 0, r.h, r.x, r.y) }

    /// Nil when the picture has no size to place anything on.
    init?(_ frame: EditorFrame) {
        if let m = frame.screen_map, m.count == 6 {
            self.init(m[0], m[1], m[2], m[3], m[4], m[5])
        } else if let r = frame.screen {
            self.init(r)
        } else {
            return nil
        }
        guard abs(determinant) > 1e-6 else { return nil }
    }

    private var determinant: Double { a * d - b * c }

    func onPreview(_ p: PointF) -> PointF { PointF(x: a * p.x + c * p.y + e, y: b * p.x + d * p.y + f) }

    /// What a move of `dx, dy` on the preview is on the picture.
    func across(_ dx: Double, _ dy: Double) -> PointF {
        PointF(x: (d * dx - c * dy) / determinant, y: (a * dy - b * dx) / determinant)
    }

    func onPicture(_ p: PointF) -> PointF { across(p.x - e, p.y - f) }

    /// The picture's own size on the preview.
    var size: (w: Double, h: Double) { (hypot(a, b), hypot(c, d)) }

    /// How far the picture leans from the nearest quarter turn, in degrees.
    var lean: Double {
        let deg = atan2(b, a) * 180 / .pi
        let off = deg - (deg / 90).rounded() * 90
        return abs(off) < 1e-6 ? 0 : off
    }

    /// The box around `r` on the preview.
    func bounds(_ r: RectNorm) -> RectF {
        let at = [(r.x, r.y), (r.x + r.w, r.y), (r.x, r.y + r.h), (r.x + r.w, r.y + r.h)]
            .map { onPreview(PointF(x: $0.0, y: $0.1)) }
        let (x, y) = (at.map(\.x).min() ?? 0, at.map(\.y).min() ?? 0)
        return RectF(x: x, y: y, w: (at.map(\.x).max() ?? 0) - x, h: (at.map(\.y).max() ?? 0) - y)
    }
}
