import Foundation

// Mirrors of sc_geometry (engine/crates/geometry/src/types.rs) and the small shared types of
// engine/ui/src/lib/types.ts. Property names are the JSON keys (docs/adr-drafts/mirrors-naming.md).

nonisolated struct PointF: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
}

nonisolated struct SizePx: Codable, Hashable, Sendable {
    var w: Int
    var h: Int
}

/// `RectPt`, `RectNorm` and the editor-frame rectangles: `{x, y, w, h}` as doubles.
nonisolated struct RectF: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double
}

typealias RectPt = RectF
typealias RectNorm = RectF

nonisolated struct RectPx: Codable, Hashable, Sendable {
    var x: Int
    var y: Int
    var w: Int
    var h: Int
}

nonisolated struct Ratio: Codable, Hashable, Sendable {
    var num: Int
    var den: Int
}

/// sRGB, straight alpha, 0...1; JSON `[r, g, b, a]`.
nonisolated struct Rgba: Hashable, Sendable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }
}

nonisolated extension Rgba: Codable {
    init(from decoder: any Decoder) throws {
        var c = try decoder.unkeyedContainer()
        r = try c.decode(Double.self)
        g = try c.decode(Double.self)
        b = try c.decode(Double.self)
        a = try c.decode(Double.self)
        guard c.isAtEnd else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Rgba has more than 4 values")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(r)
        try c.encode(g)
        try c.encode(b)
        try c.encode(a)
    }
}

/// The output frame shape (ADR-033 in the desktop repo).
nonisolated enum Aspect: String, Codable, Hashable, Sendable, CaseIterable {
    case original
    case r16x9 = "16:9"
    case r4x3 = "4:3"
    case r1x1 = "1:1"
    case r4x5 = "4:5"
    case r9x16 = "9:16"
}

nonisolated enum Fit: String, Codable, Hashable, Sendable, CaseIterable {
    case contain
    case cover
}

/// A `[start_ns, end_ns]` pair (silence ranges, `delete_ranges`).
nonisolated struct TimeSpanNs: Hashable, Sendable {
    var start_ns: Int64
    var end_ns: Int64

    init(_ start_ns: Int64, _ end_ns: Int64) {
        self.start_ns = start_ns
        self.end_ns = end_ns
    }
}

nonisolated extension TimeSpanNs: Codable {
    init(from decoder: any Decoder) throws {
        var c = try decoder.unkeyedContainer()
        start_ns = try c.decode(Int64.self)
        end_ns = try c.decode(Int64.self)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(start_ns)
        try c.encode(end_ns)
    }
}
