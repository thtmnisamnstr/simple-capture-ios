import Foundation
import Testing

@testable import SimpleCapture

/// The Swift port of engine/ui/src/lib/geometry.ts (`Geo`), checked with the desktop's own tests
/// (engine/ui/tests/geometry.test.ts and camera.test.ts) and the camera case table shared with
/// the Rust crate (engine/crates/geometry/tests/camera_cases.json), plus the preview's
/// `stage::fit` (engine/app/src/stage.rs tests).
@Suite struct GeometryTests {
    static func size(_ w: Double, _ h: Double) -> GeoSize { GeoSize(w: w, h: h) }
    static func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> RectF {
        RectF(x: x, y: y, w: w, h: h)
    }

    /// The desktop tests' `xorshift` (32-bit), so the seeded cases are the same cases.
    struct XorShift {
        var s: UInt32
        init(_ seed: UInt32) { s = seed == 0 ? 1 : seed }
        mutating func next() -> Double {
            s ^= s << 13
            s ^= s >> 17
            s ^= s << 5
            return Double(s) / 4_294_967_296
        }
    }

    @Test func containFitWorkedExamples() {
        #expect(
            Geo.containFit(Self.size(1920, 1080), Self.size(7680, 2160))
                == RectPx(x: 0, y: 270, w: 1920, h: 540))
        #expect(
            Geo.containFit(Self.size(1080, 1920), Self.size(7680, 2160))
                == RectPx(x: 0, y: 808, w: 1080, h: 304))
    }

    @Test func referenceCanvasSizeExamples() {
        let big = Self.size(7680, 2160)
        let r = Geo.ratioOf(big)
        #expect(Geo.referenceCanvasSize(.r16x9, r, [big]) == Self.size(3840, 2160))
        #expect(Geo.referenceCanvasSize(.r9x16, r, [big]) == Self.size(2160, 3840))
        #expect(Geo.referenceCanvasSize(.original, r, [big]) == Self.size(7680, 2160))
        let win = Self.size(3024, 1964)
        #expect(Geo.referenceCanvasSize(.r16x9, Geo.ratioOf(win), [win]) == Self.size(3492, 1964))
        #expect(
            Geo.referenceCanvasSize(.original, Geo.ratio(16, 9), [Self.size(1281, 721)])
                == Self.size(1280, 720))
    }

    @Test func originalWithSeveralSegmentsCapsTheLongSide() {
        let s = Geo.referenceCanvasSize(
            .original, Geo.ratio(32, 9), [Self.size(7680, 2160), Self.size(3024, 1964)])
        #expect(max(s.w, s.h) <= 8192)
        #expect(s.w.truncatingRemainder(dividingBy: 2) == 0)
        #expect(s.h.truncatingRemainder(dividingBy: 2) == 0)
    }

    @Test func presetTable() {
        let table: [Double: [String]] = [
            2160: ["3840×2160", "2880×2160", "2160×2160", "2160×3840", "2160×2700"],
            1440: ["2560×1440", "1920×1440", "1440×1440", "1440×2560", "1440×1800"],
            1080: ["1920×1080", "1440×1080", "1080×1080", "1080×1920", "1080×1350"],
            720: ["1280×720", "960×720", "720×720", "720×1280", "720×900"],
            480: ["854×480", "640×480", "480×480", "480×854", "480×600"],
            360: ["640×360", "480×360", "360×360", "360×640", "360×450"],
            240: ["427×240", "320×240", "240×240", "240×427", "240×300"],
        ]
        let aspects: [Aspect] = [.r16x9, .r4x3, .r1x1, .r9x16, .r4x5]
        for (cls, row) in table {
            for (i, a) in aspects.enumerated() {
                let s = Geo.presetSize(cls, Geo.aspectRatio(a)!, gif: cls <= 360)
                #expect("\(Int(s.w))×\(Int(s.h))" == row[i], "\(cls) \(a)")
            }
        }
        #expect(Geo.presetSize(240, Geo.ratio(16, 9), gif: false) == Self.size(426, 240))
    }

    @Test func evenRounding() {
        #expect(Geo.evenRound(853.33) == 854)
        #expect(Geo.evenRound(3491.56) == 3492)
        #expect(Geo.evenRound(0.2) == 2)
        #expect(Geo.evenRound(5) == 6)
    }

    @Test func containFitPropertiesOver100kSeededCases() {
        var rnd = XorShift(0x5eed)
        func dim(_ m: Double) -> Double { 2 + (rnd.next() * m).rounded(.down) }
        for _ in 0..<100_000 {
            let canvas = Self.size(dim(4000), dim(4000))
            let content = Self.size(dim(8000), dim(8000))
            let d = Geo.containFit(canvas, content)
            let (x, y, w, h) = (Double(d.x), Double(d.y), Double(d.w), Double(d.h))
            guard x >= 0, y >= 0, x + w <= canvas.w, y + h <= canvas.h else {
                Issue.record("outside: \(d) in \(canvas)")
                return
            }
            let s = min(canvas.w / content.w, canvas.h / content.h)
            guard abs(w - content.w * s) <= 1, abs(h - content.h * s) <= 1 else {
                Issue.record("aspect error over 1 px: \(d) for \(content) in \(canvas)")
                return
            }
            guard abs(x + w / 2 - canvas.w / 2) <= 0.5, abs(y + h / 2 - canvas.h / 2) <= 0.5 else {
                Issue.record("not centred: \(d) in \(canvas)")
                return
            }
        }
    }

    @Test func smallContentRule() {
        #expect(Geo.smallContent(Self.size(1080, 1920), Self.size(7680, 2160)))
        #expect(!Geo.smallContent(Self.size(1920, 1080), Self.size(7680, 2160)))
        #expect(!Geo.smallContent(Self.size(3840, 2160), Self.size(7680, 2160)))
        #expect(Geo.smallContent(Self.size(2160, 3840), Self.size(7680, 2160)))
        #expect(!Geo.smallContent(Self.size(1920, 1080), Self.size(2000, 4000)))
        #expect(Geo.smallContent(Self.size(1920, 1080), Self.size(100, 4000)))
    }

    @Test func pointsPixelsAndFlips() {
        #expect(Geo.ptToPx(Self.rect(10.25, 0, 100.5, 50), 2) == RectPx(x: 21, y: 0, w: 201, h: 100))
        #expect(Geo.flipY(Self.rect(0, 10, 5, 20), 100) == Self.rect(0, 70, 5, 20))
        let s = Geo.snapRegionEvenPx(Self.rect(10.3, 4.1, 100.7, 33.3), 2)
        #expect((s.w * 2).truncatingRemainder(dividingBy: 2) == 0)
        #expect((s.h * 2).truncatingRemainder(dividingBy: 2) == 0)
        #expect((s.x * 2).rounded() == s.x * 2 && (s.y * 2).rounded() == s.y * 2)
    }

    @Test func coverSourceRectStaysInsideAndKeepsTheRatio() {
        let r = Geo.coverSrcRect(Self.size(4000, 3000), Self.size(1920, 1080), PointF(x: 0.9, y: 0.5))
        #expect(r.x >= 0 && r.x + r.w <= 4000 + 1e-9 && r.y >= 0 && r.y + r.h <= 3000 + 1e-9)
        #expect(abs(r.w / r.h - 1920.0 / 1080.0) < 1e-9)
    }

    @Test func aspectLockedResizeKeepsTheRatioAndStaysInBounds() {
        let bounds = Self.rect(0, 0, 1512, 982)
        var rnd = XorShift(42)
        let locks = [Geo.ratio(16, 9), Geo.ratio(9, 16), Geo.ratio(4, 3), Geo.ratio(1, 1)]
        for i in 0..<20_000 {
            let lock = locks[i % locks.count]
            let w = 20 + rnd.next() * 600
            let r = Self.rect(rnd.next() * (bounds.w - w), rnd.next() * 400, w, w / Geo.ratioF(lock))
            if r.y + r.h > bounds.h { continue }
            let handle = GeoHandle.handles[Int((rnd.next() * Double(GeoHandle.handles.count)).rounded(.down))]
            let to = PointF(x: -200 + rnd.next() * 1900, y: -200 + rnd.next() * 1400)
            let out = Geo.aspectLockedResize(r, lock, handle, to, bounds)
            let eps = 1e-6
            #expect(abs(out.w / out.h - Geo.ratioF(lock)) < 1e-6, "ratio \(handle)")
            #expect(
                out.x >= -eps && out.y >= -eps && out.x + out.w <= bounds.w + eps
                    && out.y + out.h <= bounds.h + eps,
                "bounds \(handle)")
            #expect(out.w > 0 && out.h > 0)
        }
    }

    @Test func freeResizeFollowsTheHandleAndMoveClamps() {
        let bounds = Self.rect(0, 0, 1000, 800)
        let r = Self.rect(100, 100, 200, 100)
        #expect(
            Geo.aspectLockedResize(r, nil, .se, PointF(x: 500, y: 450), bounds)
                == Self.rect(100, 100, 400, 350))
        #expect(
            Geo.aspectLockedResize(r, nil, .nw, PointF(x: 400, y: 300), bounds)
                == Self.rect(300, 200, 100, 100))
        #expect(
            Geo.aspectLockedResize(r, nil, .move, PointF(x: 950, y: -20), bounds)
                == Self.rect(800, 0, 200, 100))
        let locked = Geo.aspectLockedResize(r, Geo.ratio(16, 9), .se, PointF(x: 420, y: 120), bounds)
        #expect([locked.x, locked.y, locked.w.rounded()] == [100, 100, 320])
    }

    @Test func appBoundsUnionClippedToTheDisplay() {
        let d = Self.rect(0, 0, 1512, 982)
        let right = Self.rect(1512, -100, 1920, 1080)
        let r = Self.rect
        let cases: [(String, [RectF], RectF, RectF?)] = [
            ("no windows", [], d, nil),
            ("one window", [r(100, 50, 800, 600)], d, r(100, 50, 800, 600)),
            ("union of two", [r(100, 50, 400, 300), r(600, 200, 300, 500)], d, r(100, 50, 800, 650)),
            ("clipped to the display", [r(-50, 900, 300, 200)], d, r(0, 900, 250, 82)),
            (
                "window on another display", [r(100, 50, 200, 100), r(1600, 0, 800, 600)], d,
                r(100, 50, 200, 100)
            ),
            ("display-local on a secondary display", [r(1612, 0, 400, 300)], right, r(100, 100, 400, 300)),
            ("sliver under 2 pt", [r(1511, 10, 100, 100)], d, nil),
            ("empty window", [r(10, 10, 0, 0)], d, nil),
            ("non-finite window skipped", [r(.nan, 0, 10, 10), r(10, 10, 20, 20)], d, r(10, 10, 20, 20)),
            ("covers the whole display", [r(-10, -10, 2000, 2000)], d, d),
        ]
        for (name, windows, display, want) in cases {
            #expect(Geo.appBoundsPt(windows, display) == want, "\(name)")
        }
    }

    @Test func snappedRegionSizeMatchesTheCapture() {
        #expect(Geo.snappedRegionSizePx(Self.rect(100, 50, 800, 600), 2) == Self.size(1600, 1200))
        #expect(Geo.snappedRegionSizePx(Self.rect(10.25, 20, 300.5, 201), 2) == Self.size(600, 402))
        #expect(Geo.snappedRegionSizePx(Self.rect(0, 0, 0.2, 0.2), 2) == Self.size(2, 2))
    }

    @Test func fitBoxKeepsTheFrameShape() {
        #expect(Geo.fitBox(Self.size(2160, 3840), 112) == Self.size(63, 112))
        #expect(Geo.fitBox(Self.size(3840, 2160), 112) == Self.size(112, 63))
        #expect(Geo.fitBox(Self.size(2160, 2160), 112) == Self.size(112, 112))
        #expect(Geo.fitBox(Self.size(0, 0), 112) == Self.size(112, 112))
    }

    @Test func fitRatioInsideAndContains() {
        #expect(Geo.fitRatioInside(Self.rect(0, 0, 200, 100), Geo.ratio(1, 1)) == Self.rect(50, 0, 100, 100))
        #expect(Geo.rectContains(Self.rect(0, 0, 10, 10), PointF(x: 0, y: 9.9)))
        #expect(!Geo.rectContains(Self.rect(0, 0, 10, 10), PointF(x: 10, y: 5)))
    }

    // MARK: stage::fit (engine/app/src/stage.rs `fit_keeps_the_frame_shape_inside_the_window`)

    @Test func stageFitKeepsTheFrameShapeInsideTheWindow() {
        #expect(Geo.stageFit(Geo.ratio(16, 9), SizePx(w: 960, h: 960)) == SizePx(w: 960, h: 540))
        #expect(Geo.stageFit(Geo.ratio(9, 16), SizePx(w: 960, h: 600)) == SizePx(w: 338, h: 600))
        #expect(Geo.stageFit(Geo.ratio(1, 1), SizePx(w: 3, h: 3)) == SizePx(w: 2, h: 2))
        let at = Geo.stageOrigin(canvas: SizePx(w: 338, h: 600), drawable: SizePx(w: 960, h: 600))
        #expect(at.x == 311 && at.y == 0)
    }

    // MARK: Camera (camera.test.ts with the shared Rust cases)

    struct CameraCases: Decodable {
        struct Pose: Decodable {
            var center: [Double]
            var size: Double
            var zoom: Double
            var pan: [Double]
            var radius: Double
        }
        struct RectCase: Decodable {
            var name: String
            var canvas: [Double]
            var camera: [Double]
            var aspect: [Int]
            var pose: Pose
            var dst: [Double]
            var src: [Double]
            var radius_px: Double
        }
        struct CornerCase: Decodable {
            var canvas: [Double]
            var aspect: [Int]
            var size: Double
            var corner: String
            var center: [Double]
        }
        struct SnapCase: Decodable {
            var name: String
            var canvas: [Double]
            var aspect: [Int]
            var size: Double
            var center: [Double]
            var threshold_px: Double
            var snapped: [Double]
        }
        var rects: [RectCase]
        var corners: [CornerCase]
        var snaps: [SnapCase]
    }

    /// The case table is read from the desktop submodule (the simulator reads the Mac's files).
    static func cameraCases(file: String = #filePath) throws -> CameraCases {
        let root = URL(fileURLWithPath: file).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("engine/crates/geometry/tests/camera_cases.json")
        return try JSONDecoder().decode(CameraCases.self, from: Data(contentsOf: url))
    }

    static func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-9 * max(abs(b), 1) }

    static func close(_ r: RectF, _ v: [Double]) -> Bool {
        close(r.x, v[0]) && close(r.y, v[1]) && close(r.w, v[2]) && close(r.h, v[3])
    }

    @Test func cameraRectsMatchTheSharedRustCases() throws {
        let cases = try Self.cameraCases()
        #expect(cases.rects.count >= 5)
        for c in cases.rects {
            let p = c.pose
            let r = Geo.cameraRects(
                Self.size(c.canvas[0], c.canvas[1]), Self.size(c.camera[0], c.camera[1]),
                Geo.ratio(c.aspect[0], c.aspect[1]),
                CameraPose(
                    center: PointF(x: p.center[0], y: p.center[1]), size: p.size, zoom: p.zoom,
                    pan: PointF(x: p.pan[0], y: p.pan[1]), radius: p.radius))
            #expect(Self.close(r.dst, c.dst), "\(c.name): dst \(r.dst)")
            #expect(Self.close(r.src, c.src), "\(c.name): src \(r.src)")
            #expect(Self.close(r.radius_px, c.radius_px), "\(c.name): radius \(r.radius_px)")
        }
    }

    @Test func cornerPresetsAndSnappingMatchTheSharedRustCases() throws {
        let cases = try Self.cameraCases()
        for c in cases.corners {
            let corner = try #require(GeoCorner(rawValue: c.corner))
            let got = Geo.cornerCenter(
                Self.size(c.canvas[0], c.canvas[1]), Geo.ratio(c.aspect[0], c.aspect[1]), c.size, corner)
            #expect(Self.close(got.x, c.center[0]) && Self.close(got.y, c.center[1]), "\(got)")
        }
        for c in cases.snaps {
            let got = Geo.snapCenter(
                Self.size(c.canvas[0], c.canvas[1]), Geo.ratio(c.aspect[0], c.aspect[1]), c.size,
                PointF(x: c.center[0], y: c.center[1]), c.threshold_px)
            #expect(Self.close(got.x, c.snapped[0]) && Self.close(got.y, c.snapped[1]), "\(c.name): \(got)")
        }
    }

    @Test func pickingRoundedGivesCornersSquareDropsThem() {
        var base = CameraEditsTests.key()
        base.corner_radius = 0
        #expect(CameraEdits.shapeChange(base, .rounded).corner_radius == CameraEdits.roundedRadius)
        base.corner_radius = 0.6
        #expect(CameraEdits.shapeChange(base, .rounded).corner_radius == 0.6)
        #expect(CameraEdits.shapeChange(base, .square).corner_radius == 0)
        let wide = CameraEdits.shapeChange(base, .rect16x9)
        #expect(wide.shape == .rect16x9 && wide.corner_radius == 0.6)
    }
}
