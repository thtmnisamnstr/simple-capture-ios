import CoreGraphics
import Foundation
import Testing

@testable import SimpleCapture

private let NS: Int64 = 1_000_000_000

@Suite struct ZoomEditsTests {
    @Test func aNewZoomKeepsClearOfItsNeighbours() throws {
        var doc = try EditorEditsTests.doc()  // clips a 0–2 s, b 2–4 s, c 4–6 s
        let first = try #require(ZoomEdits.add(id: "a", doc: doc, playheadNs: NS / 2))
        #expect(first.start_rec_ns == NS / 2 && first.end_rec_ns == 2 * NS, "to the end of the clip")
        #expect(first.scale == 1.8 && first.focus_norm == PointF(x: 0.5, y: 0.5))
        doc.zooms = [first]
        #expect(ZoomEdits.add(id: "b", doc: doc, playheadNs: NS) == nil, "one is there already")
        let before = try #require(ZoomEdits.add(id: "b", doc: doc, playheadNs: NS / 10))
        #expect(before.start_rec_ns == NS / 10 && before.end_rec_ns == NS / 2)
    }

    @Test func aDragMovesThePictureAndStopsAtItsEdges() {
        let z = Zoom(
            id: "z", start_rec_ns: 0, end_rec_ns: NS, scale: 2, focus_norm: PointF(x: 0.5, y: 0.5), auto: true
        )
        let moved = ZoomEdits.pan(z, dx: -0.125, dy: 0.125)
        #expect(moved.focus_norm == PointF(x: 0.625, y: 0.375))
        #expect(ZoomEdits.pan(z, dx: -9, dy: 9).focus_norm == PointF(x: 0.75, y: 0.25))
        guard case .upsertZoom(let sent) = ZoomEdits.upsert(moved) else { return }
        #expect(!sent.auto, "Zoom to Clicks must not replace one somebody changed")
    }

    @Test func movedOnTheLaneItIsMeasuredInTheRecording() throws {
        var doc = try EditorEditsTests.doc()
        doc.zooms = [
            Zoom(
                id: "z", start_rec_ns: 0, end_rec_ns: NS, scale: 2, focus_norm: PointF(x: 0.5, y: 0.5),
                auto: true)
        ]
        guard
            case .upsertZoom(let z)? = EditorEdits.retime(
                doc: doc, ref: .zoom("z"), startNs: 2 * NS, endNs: 3 * NS)
        else {
            Issue.record("no edit")
            return
        }
        #expect(z.start_rec_ns == 2 * NS && z.end_rec_ns == 3 * NS && !z.auto)
    }
}

@Suite struct DrawEditsTests {
    private func box() -> Annotation {
        Annotation(
            id: "a", start_rec_ns: 0, end_rec_ns: NS, kind: .box, from_norm: PointF(x: 0.25, y: 0.25),
            to_norm: PointF(x: 0.5, y: 0.75), color: Rgba(1, 0, 0, 1), width_1080: 8)
    }

    @Test func aTapDrawsNothingAndADragStaysOnThePicture() throws {
        #expect(DrawEdits.drawn(.arrow, from: PointF(x: 0.5, y: 0.5), to: PointF(x: 0.505, y: 0.5)) == nil)
        #expect(DrawEdits.drawn(.box, from: PointF(x: 0.1, y: 0.5), to: PointF(x: 0.9, y: 0.5)) == nil)
        let doc = try EditorEditsTests.doc()
        let a = try #require(
            DrawEdits.add(
                id: "x", doc: doc, playheadNs: NS, kind: .arrow, from: PointF(x: 0.1, y: 0.5),
                to: PointF(x: 1.9, y: 0.5), look: DrawEdits.defaultLook(.arrow)))
        #expect(a.to_norm == PointF(x: 1, y: 0.5))
        #expect(a.start_rec_ns == NS && a.end_rec_ns == 2 * NS)
        #expect(TextStyling.rgbaToHex(a.color) == "#ff3b30")
    }

    @Test func movingKeepsTheSizeAndCornersReshape() {
        let moved = DrawEdits.reshape(box(), dx: 0.75, dy: -0.5, part: .all)
        #expect(moved.from_norm == PointF(x: 0.75, y: 0) && moved.to_norm == PointF(x: 1, y: 0.5))
        let corner = DrawEdits.reshape(box(), dx: 0.125, dy: 0.125, part: .ends(x: .from, y: .to))
        #expect(corner.from_norm == PointF(x: 0.375, y: 0.25) && corner.to_norm == PointF(x: 0.5, y: 0.875))
        #expect(DrawEdits.reshape(box(), dx: 0.25, dy: 0, part: .ends(x: .from, y: .from)) == box())
        #expect(DrawEdits.parts(.arrow).count == 2 && DrawEdits.parts(.highlight).count == 4)
    }

    @Test func aZoomedPictureTakesNoTouchesOutsideThePreview() throws {
        let frame = try EditorFixtures.decode(EditorFrame.self, "event-editor-frame.json")
        let geo = PreviewGeometry(frame: frame, scale: 2)  // 320 × 180 points
        // Partway out of a 1.8× zoom on the lower left: larger than the canvas on the other sides.
        let screen = try #require(geo.screen)
        #expect(screen.minX == 0 && abs(screen.maxY - 180) < 0.01 && screen.width > 320)
        #expect(geo.onCanvas(screen) == geo.canvas)
        #expect(geo.onCanvas(CGRect(x: -400, y: -200, width: 1600, height: 800)) == geo.canvas)
        #expect(geo.onCanvas(CGRect(x: 500, y: 0, width: 50, height: 50)) == nil)
    }
}

@MainActor @Suite struct DrawingSessionTests {
    @Test func drawingAShapeAndABlurBoxTakeTurns() throws {
        let model = EditorModel(app: AppModel(), projectDir: "/nowhere")
        let s = PreviewEditSession.of(model)
        s.toggleDrawing(model: model)
        #expect(s.drawing == .arrow)
        s.toggleDrawing(.box, model: model)
        #expect(s.drawing == .box)
        s.drawingBlur = true
        #expect(s.drawing == nil)
        s.toggleDrawing(model: model)
        #expect(s.drawing == .box && !s.drawingBlur, "the last shape, and no blur box")
        s.toggleDrawing(model: model)
        #expect(s.drawing == nil)
    }
}
