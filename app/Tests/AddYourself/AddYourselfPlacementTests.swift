import CoreGraphics
import Foundation
import Testing

@testable import SimpleCapture

/// ADR-084: placing the camera bubble before Add Yourself records. The canvas is drawn
/// aspect-fit like the editor's preview and the bubble uses the editor's geometry, so a point
/// on screen maps to the same `center_norm` the editor would give.
struct AddYourselfPlacementTests {
    static let portrait = SizePx(w: 896, h: 1280)

    static func key(_ x: Double, _ y: Double, size: Double = 0.26) -> CameraKey {
        CameraKey(
            t_rec_ns: 0, visible: true, shape: .circle, corner_radius: 0, center_norm: PointF(x: x, y: y),
            size_norm: size, zoom: 1, pan_norm: PointF(x: 0, y: 0), mirror: false, easing: .linear)
    }

    @Test func theCanvasIsAspectFitAndCentred() {
        let r = AddYourselfPlacement.canvasRect(canvasPx: Self.portrait, in: CGSize(width: 700, height: 500))
        #expect(abs(r.height - 500) < 1e-9)
        #expect(abs(r.width - 350) < 1e-9)
        #expect(abs(r.minX - 175) < 1e-9 && r.minY == 0)
        let wide = AddYourselfPlacement.canvasRect(
            canvasPx: SizePx(w: 1280, h: 720), in: CGSize(width: 320, height: 600))
        #expect(abs(wide.width - 320) < 1e-9 && abs(wide.height - 180) < 1e-9)
        #expect(abs(wide.minY - 210) < 1e-9)
        #expect(AddYourselfPlacement.canvasRect(canvasPx: Self.portrait, in: .zero) == .zero)
    }

    @Test func theBubbleSitsWhereTheEditorDrawsIt() {
        let rect = CGRect(x: 175, y: 0, width: 350, height: 500)
        let m = AddYourselfPlacement.mapping(canvasPx: Self.portrait, rect: rect)
        let c = m.canvasRect
        #expect(
            abs(c.minX - 175) < 1e-9 && abs(c.minY) < 1e-9 && abs(c.width - 350) < 1e-9
                && abs(c.height - 500) < 1e-9)
        let k = Self.key(0.5, 0.5, size: 0.2)
        let b = AddYourselfPlacement.bubbleRect(k, mapping: m)
        // A circle of 20 % of the short side (350 pt) at the centre of the canvas.
        #expect(abs(b.width - 70) < 0.01 && abs(b.height - 70) < 0.01)
        #expect(abs(b.midX - 350) < 0.01 && abs(b.midY - 250) < 0.01)
        let screen = AddYourselfPlacement.screenRect(RectPx(x: 0, y: 128, w: 896, h: 1024), mapping: m)
        #expect(abs(screen.minX - 175) < 0.01 && abs(screen.minY - 50) < 0.01)
        #expect(abs(screen.width - 350) < 0.01 && abs(screen.height - 400) < 0.01)
    }

    @Test func draggingMovesTheCentreByTheCanvasFraction() {
        let rect = CGRect(x: 0, y: 0, width: 350, height: 500)
        let m = AddYourselfPlacement.mapping(canvasPx: Self.portrait, rect: rect)
        let start = Self.key(0.5, 0.5, size: 0.2)
        let moved = CameraBubbleGeometry.moved(start, by: CGSize(width: -70, height: -100), mapping: m)
        #expect(abs(moved.center_norm.x - 0.3) < 1e-6 && abs(moved.center_norm.y - 0.3) < 1e-6)
        // Past the edge it stays inside the canvas, as in the editor.
        let far = CameraBubbleGeometry.moved(start, by: CGSize(width: -1000, height: 1000), mapping: m)
        #expect(abs(far.center_norm.x - 0.1) < 1e-6, "half the bubble (35 pt of 350)")
        #expect(abs(far.center_norm.y - 0.93) < 1e-6, "half the bubble (35 pt of 500)")
    }

    @Test func pinchingAndVoiceOverKeepTheSizeLimits() {
        let m = AddYourselfPlacement.mapping(
            canvasPx: Self.portrait, rect: CGRect(x: 0, y: 0, width: 350, height: 500))
        let start = Self.key(0.5, 0.5, size: 0.2)
        #expect(abs(CameraBubbleGeometry.pinched(start, scale: 2, mapping: m).size_norm - 0.4) < 1e-9)
        #expect(CameraBubbleGeometry.pinched(start, scale: 100, mapping: m).size_norm == Geo.cameraSizeMax)
        #expect(CameraBubbleGeometry.pinched(start, scale: 0.01, mapping: m).size_norm == Geo.cameraSizeMin)
        let up = CameraBubbleGeometry.withSize(
            start, start.size_norm + AddYourselfPlacement.sizeStep, mapping: m)
        #expect(abs(up.size_norm - 0.22) < 1e-9)
    }

    @Test func thePlacementGoesToAddTracks() throws {
        let k = Self.key(0.2, 0.3, size: 0.18)
        let p = AddYourselfPlacement.placement(k)
        #expect(p == AddTracksPlacement(centerNorm: PointF(x: 0.2, y: 0.3), sizeNorm: 0.18))
        var spec = AddTracksSpec(
            t0HostNs: 1, device: RecordingDevice(id: "f", name: "Front Camera"), tracks: [])
        let without = try RecordingJSON.encode(spec)
        #expect(!without.contains("placement"), "absent unless placed: \(without)")
        spec.placement = p
        let json = try RecordingJSON.encode(spec)
        #expect(json.contains(#""placement":{"center_norm":{"x":0.2,"y":0.3},"size_norm":0.18}"#), "\(json)")
        #expect(try RecordingJSON.decode(AddTracksSpec.self, from: json) == spec)
    }
}
