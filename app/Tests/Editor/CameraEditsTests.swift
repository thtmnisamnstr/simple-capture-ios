import CoreGraphics
import Foundation
import Testing

@testable import SimpleCapture

private let NS: Int64 = 1_000_000_000

/// The camera controls send the desktop's ops (engine/ui/src/components/editor/Inspector.svelte
/// Camera tab and routes/Editor.svelte `camMove`), and the preview bubble hit-tests and drags
/// with the desktop's maths.
@Suite struct CameraEditsTests {
    static func key(t: Int64 = 0, x: Double = 0.5, y: Double = 0.5, size: Double = 0.26) -> CameraKey {
        CameraKey(
            t_rec_ns: t, visible: true, shape: .circle, corner_radius: 1, center_norm: PointF(x: x, y: y),
            size_norm: size, zoom: 1, pan_norm: PointF(x: 0, y: 0), mirror: false, easing: .step)
    }

    static func overlay(_ keys: [CameraKey]) -> CameraOverlay {
        CameraOverlay(id: "cam0", track_id: "camera", keyframes: keys)
    }

    static let keyJSON = """
        {"t_rec_ns":0,"visible":true,"shape":"circle","corner_radius":1,"center_norm":{"x":0.5,"y":0.5},
         "size_norm":0.26,"zoom":1,"pan_norm":{"x":0,"y":0},"mirror":false,"easing":"step"}
        """

    // MARK: Keyframes

    @Test func keyAtIsTheLastKeyAtOrBeforeTheTimeElseTheFirst() {
        let keys = [Self.key(t: NS), Self.key(t: 3 * NS, x: 0.2)]
        #expect(CameraEdits.keyAt(keys, 0)?.t_rec_ns == NS)
        #expect(CameraEdits.keyAt(keys, 2 * NS)?.t_rec_ns == NS)
        #expect(CameraEdits.keyAt(keys, 3 * NS)?.t_rec_ns == 3 * NS)
        #expect(CameraEdits.keyAt(keys, 9 * NS)?.t_rec_ns == 3 * NS)
        #expect(CameraEdits.keyAt([], 0) == nil)
    }

    @Test func setKeyReplacesTheKeyInEffect() throws {
        var k = Self.key()
        k.mirror = true
        try EditorEditsTests.expectEdit(
            CameraEdits.set(Self.overlay([Self.key()]), k),
            #"{"op":"set_camera_key","overlay_id":"cam0","key":\#(Self.keyJSON.replacingOccurrences(of: #""mirror":false"#, with: #""mirror":true"#))}"#
        )
    }

    @Test func addKeyCopiesTheKeyToThePlayheadWithLinearEasing() throws {
        let o = Self.overlay([Self.key()])
        let want = Self.keyJSON.replacingOccurrences(of: #""t_rec_ns":0"#, with: #""t_rec_ns":2500000000"#)
            .replacingOccurrences(of: #""easing":"step""#, with: #""easing":"linear""#)
        try EditorEditsTests.expectEdit(
            CameraEdits.addKey(o, Self.key(), at: 2_500_000_000),
            #"{"op":"set_camera_key","overlay_id":"cam0","key":\#(want)}"#)
    }

    @Test func deleteOnlyAtAKeyAndNeverTheLast() throws {
        let one = Self.overlay([Self.key()])
        #expect(CameraEdits.deleteKey(one, Self.key(), at: 0) == nil)
        let two = Self.overlay([Self.key(), Self.key(t: 2 * NS)])
        #expect(CameraEdits.deleteKey(two, Self.key(t: 2 * NS), at: 3 * NS) == nil)
        #expect(CameraEdits.keyHere(two, 2 * NS + 999_999))
        #expect(!CameraEdits.keyHere(two, 2 * NS + 1_000_000))
        try EditorEditsTests.expectEdit(
            CameraEdits.deleteKey(two, Self.key(t: 2 * NS), at: 2 * NS + 500_000),
            #"{"op":"delete_camera_key","overlay_id":"cam0","t_rec_ns":2000000000}"#)
    }

    @Test func useEverywhereNeedsTwoKeys() throws {
        #expect(CameraEdits.useEverywhere(Self.overlay([Self.key()]), Self.key()) == nil)
        try EditorEditsTests.expectEdit(
            CameraEdits.useEverywhere(Self.overlay([Self.key(), Self.key(t: NS)]), Self.key()),
            #"{"op":"set_camera_static","overlay_id":"cam0","key":\#(Self.keyJSON)}"#)
    }

    // MARK: Options

    @Test func optionsChangeOnlyTheirField() {
        let k = Self.key()
        #expect(CameraEdits.sized(k, 0.36).size_norm == 0.36)
        #expect(CameraEdits.sized(k, 5).size_norm == Geo.cameraSizeMax)
        #expect(CameraEdits.sized(k, 0).size_norm == Geo.cameraSizeMin)
        #expect(CameraEdits.zoomed(k, 9).zoom == 4)
        var z = k
        z.zoom = 2
        z.pan_norm = PointF(x: 0.4, y: -0.2)
        let reset = CameraEdits.zoomReset(z)
        #expect(reset.zoom == 1 && reset.pan_norm == PointF(x: 0, y: 0))
        #expect(
            CameraEdits.bordered(k, true).border == CameraBorder(width_px_1080: 6, color: Rgba(1, 1, 1, 1)))
        #expect(CameraEdits.bordered(CameraEdits.bordered(k, true), false).border == nil)
        #expect(CameraEdits.shadowed(k, 0.4).shadow == CameraShadow(strength: 0.4))
        #expect(CameraEdits.shadowed(CameraEdits.shadowed(k, 0.4), 0).shadow == nil)
        #expect(CameraEdits.preset(of: CameraEdits.sized(k, 0.18)) == 0)
        #expect(CameraEdits.preset(of: CameraEdits.sized(k, 0.3)) == nil)
    }

    @Test func cornerUsesTheDesktopCornerCentre() {
        let k = CameraEdits.corner(Self.key(), canvasPx: GeoSize(w: 1920, h: 1080), .bottomRight)
        #expect(abs(k.center_norm.x - 0.91) < 1e-9 && abs(k.center_norm.y - 0.84) < 1e-9)
        #expect(CameraEdits.placeName(k) == "Bottom right")
        #expect(CameraEdits.placeName(Self.key()) == "Centre")
    }

    @Test func shapeAspects() {
        #expect(CameraEdits.shapeAspect(.rect16x9) == Ratio(num: 16, den: 9))
        #expect(CameraEdits.shapeAspect(.rect3x4) == Ratio(num: 3, den: 4))
        #expect(CameraEdits.shapeAspect(.rounded) == Ratio(num: 1, den: 1))
        #expect(
            CameraEdits.shapes.map(\.shape) == [
                .circle, .rounded, .square, .rect16x9, .rect4x3, .rect3x4, .rect9x16,
            ])
    }

    // MARK: Recording time and target

    @Test func recNsFollowsTheFrameThenTheClips() throws {
        var d = try EditorEditsTests.doc(overlay: true)
        #expect(CameraEdits.recNs(doc: d, frame: nil, playheadNs: 3 * NS) == 3 * NS)
        #expect(CameraEdits.recNs(doc: d, frame: nil, playheadNs: 99 * NS) == 6 * NS - 1)
        var f = try EditorFixtures.decode(EditorFrame.self, "event-editor-frame.json")
        f.rec_ns = 4 * NS
        f.camera_rec_ns = 2 * NS
        #expect(CameraEdits.recNs(doc: d, frame: f, playheadNs: 0) == 4 * NS)
        d.camera_edl = Edl(clips: [EditorEditsTests.clip("k1", NS, 7 * NS)])
        #expect(CameraEdits.recNs(doc: d, frame: f, playheadNs: 0) == 2 * NS)
        f.camera_rec_ns = nil
        #expect(CameraEdits.recNs(doc: d, frame: f, playheadNs: 500_000_000) == 1_500_000_000)
    }

    @Test func targetIsTheKeyInEffect() throws {
        var d = try EditorEditsTests.doc(overlay: true)
        d.camera_layout.overlays[0].keyframes = [Self.key(), Self.key(t: 2 * NS, x: 0.2)]
        let t = try #require(CameraTarget(doc: d, frame: nil, playheadNs: 3 * NS))
        #expect(t.key.t_rec_ns == 2 * NS)
        #expect(!t.keyHere)
        #expect(CameraTarget(doc: try EditorEditsTests.doc(), frame: nil, playheadNs: 0) == nil)
    }

    // MARK: Link and slide

    @Test func linkAndSlideOps() throws {
        try EditorEditsTests.expectEdit(CameraEdits.setLinked(false), #"{"op":"set_linked","linked":false}"#)
        try EditorEditsTests.expectEdit(CameraEdits.setLinked(true), #"{"op":"set_linked","linked":true}"#)
        let clip = EditorEditsTests.clip("k2", 0, NS)
        try EditorEditsTests.expectEdit(
            CameraEdits.slide(clip, byNs: -NS), #"{"op":"slide_clip","id":"k2","by_tl_ns":-1000000000}"#)
    }

    @Test func onlyOneVisibleUnlinkedCameraClipSlides() throws {
        var gap = EditorEditsTests.clip("k1", 0, NS)
        gap.hidden = true
        let cam = [gap, EditorEditsTests.clip("k2", NS, 6 * NS)]
        let linked = try EditorEditsTests.doc(overlay: true)
        #expect(CameraEdits.slidable(doc: linked, selection: [.cameraClip("a")]) == nil)
        let d = try EditorEditsTests.doc(camera: cam, overlay: true)
        #expect(CameraEdits.slidable(doc: d, selection: [.cameraClip("k2")])?.id == "k2")
        #expect(CameraEdits.slidable(doc: d, selection: [.cameraClip("k1")]) == nil)
        #expect(CameraEdits.slidable(doc: d, selection: [.clip("a")]) == nil)
        #expect(CameraEdits.slidable(doc: d, selection: [.cameraClip("k2"), .clip("a")]) == nil)
    }

    // MARK: Preview mapping and the bubble

    /// A 1280×720 canvas centred in a 1280×1000-pixel layer at scale 2 (640×500 points).
    static let mapping = PreviewMapping(
        canvasPx: GeoSize(w: 1280, h: 720), originPx: PointF(x: 0, y: 140), scale: 2)

    @Test func mappingFromTheFrameEventAndFromStageFit() throws {
        let f = try EditorFixtures.decode(EditorFrame.self, "event-editor-frame.json")
        let m = PreviewMapping(frame: f, scale: 2)
        #expect(m.canvasRect == CGRect(x: 0, y: 0, width: 320, height: 180))
        let cam = try #require(f.camera)
        #expect(
            m.rect(fromCanvasPx: cam)
                == CGRect(x: cam.x / 2, y: cam.y / 2, width: cam.w / 2, height: cam.h / 2))
        let fitted = PreviewMapping(ratio: Geo.ratio(16, 9), drawable: SizePx(w: 1280, h: 1000), scale: 2)
        #expect(fitted == Self.mapping)
        #expect(Self.mapping.canvasPx(fromPoint: CGPoint(x: 10, y: 80)) == PointF(x: 20, y: 20))
        #expect(Self.mapping.snapThresholdPx == 24)
    }

    @Test func bubbleRectIsTheCameraRectsDst() {
        let r = CameraBubbleGeometry.dst(Self.key(), canvasPx: GeoSize(w: 1920, h: 1080))
        #expect(abs(r.x - 819.6) < 1e-9 && abs(r.y - 399.6) < 1e-9 && abs(r.w - 280.8) < 1e-9)
    }

    @Test func hitTestPrefersCornersOnABigBubbleAndTheBodyOnASmallOne() {
        let big = CGRect(x: 100, y: 100, width: 120, height: 120)
        #expect(CameraBubbleGeometry.hit(CGPoint(x: 160, y: 160), rect: big) == .body)
        #expect(CameraBubbleGeometry.hit(CGPoint(x: 104, y: 104), rect: big) == .corner(sx: -1, sy: -1))
        #expect(CameraBubbleGeometry.hit(CGPoint(x: 230, y: 225), rect: big) == .corner(sx: 1, sy: 1))
        #expect(CameraBubbleGeometry.hit(CGPoint(x: 300, y: 300), rect: big) == nil)
        let small = CGRect(x: 100, y: 100, width: 40, height: 40)
        #expect(CameraBubbleGeometry.hit(CGPoint(x: 104, y: 104), rect: small) == .body)
        #expect(CameraBubbleGeometry.hit(CGPoint(x: 96, y: 96), rect: small) == .corner(sx: -1, sy: -1))
        // A selected bubble takes touches from a 120-point square.
        #expect(CameraBubbleGeometry.hit(CGPoint(x: 120, y: 70), rect: small, minSide: 120) == .body)
        #expect(CameraBubbleGeometry.hit(CGPoint(x: 120, y: 70), rect: small) == nil)
        #expect(CameraBubbleGeometry.touchArea(small).width == 84)
        #expect(CameraBubbleGeometry.touchArea(small, minSide: 120).width == 120)
    }

    @Test func dragMovesByCanvasFractionsAndSnaps() {
        let m = Self.mapping
        // 64 points is a tenth of the 640-point-wide canvas.
        let k = CameraBubbleGeometry.moved(
            Self.key(x: 0.3, y: 0.3), by: CGSize(width: 64, height: 0), mapping: m)
        #expect(abs(k.center_norm.x - 0.4) < 1e-9 && abs(k.center_norm.y - 0.3) < 1e-9)
        // Within 12 points of the vertical centre line: snaps to it.
        let snapped = CameraBubbleGeometry.moved(
            Self.key(x: 0.3, y: 0.3), by: CGSize(width: 125, height: 0), mapping: m)
        #expect(snapped.center_norm.x == 0.5)
        // Far past the edge: clamped inside.
        let out = CameraBubbleGeometry.moved(Self.key(), by: CGSize(width: 5000, height: 5000), mapping: m)
        let edge = Geo.clampCenter(m.canvasPx, Ratio(num: 1, den: 1), 0.26, PointF(x: 9, y: 9))
        #expect(out.center_norm == edge)
    }

    @Test func cornerDragAndPinchResize() {
        let m = Self.mapping
        // The bubble is 0.26 × 360 = 93.6 points wide; dragging the bottom-right corner out by
        // 46.8 points on both axes doubles the size.
        let k = CameraBubbleGeometry.resized(
            Self.key(), sx: 1, sy: 1, by: CGSize(width: 46.8, height: 46.8), mapping: m)
        #expect(abs(k.size_norm - 0.52) < 1e-9)
        let left = CameraBubbleGeometry.resized(
            Self.key(), sx: -1, sy: 1, by: CGSize(width: 46.8, height: 0), mapping: m)
        #expect(abs(left.size_norm - 0.13) < 1e-9)
        let tiny = CameraBubbleGeometry.resized(
            Self.key(), sx: 1, sy: 1, by: CGSize(width: -999, height: -999), mapping: m)
        #expect(tiny.size_norm == Geo.cameraSizeMin)
        #expect(abs(CameraBubbleGeometry.pinched(Self.key(), scale: 1.5, mapping: m).size_norm - 0.39) < 1e-9)
        #expect(
            CameraBubbleGeometry.pinched(Self.key(), scale: 10, mapping: m).size_norm == Geo.cameraSizeMax)
        // A big bubble in a corner is pulled inside the frame.
        let corner = CameraBubbleGeometry.pinched(Self.key(x: 0.95, y: 0.95), scale: 3, mapping: m)
        #expect(corner.center_norm.x < 0.95 && corner.center_norm.y < 0.95)
    }
}

/// The edit queue sends in order, replaces a waiting edit with the same coalescing key, makes
/// each op from the state at send time, and seals after what was queued before `end()`.
@MainActor
@Suite struct EditStreamTests {
    @MainActor final class Log {
        var sent: [String] = []
        var gate: CheckedContinuation<Void, Never>?
    }

    @Test func coalescesWaitingEditsAndSealsAfterThem() async {
        let log = Log()
        let stream = EditStream(
            send: { op, key in
                log.sent.append("\(op.op):\(key ?? "-")")
                if log.sent.count == 1 { await withCheckedContinuation { log.gate = $0 } }
            },
            seal: { log.sent.append("seal") })
        stream.push(.setLinked(linked: false), coalesce: "drag")
        await Task.yield()
        // The first edit is in flight; these wait. The two `drag` edits merge into the last.
        stream.push(.setTrackMix(track_id: "mic", gain_db: -1, muted: false), coalesce: "drag")
        stream.push(.setTrackMix(track_id: "mic", gain_db: -2, muted: false), coalesce: "drag")
        stream.push(.setLinked(linked: true))
        stream.end()
        stream.end()
        #expect(stream.busy)
        while log.gate == nil { await Task.yield() }
        log.gate?.resume()
        await stream.drain()
        #expect(log.sent == ["set_linked:drag", "set_track_mix:drag", "set_linked:-", "seal"])
        #expect(!stream.busy)
    }

    @Test func opsAreMadeWhenSent() async {
        var value = 1.0
        var got: [Double] = []
        let stream = EditStream(
            send: { op, _ in if case .setTrackMix(_, let g, _) = op { got.append(g) } }, seal: {})
        stream.push { .setTrackMix(track_id: "mic", gain_db: value, muted: false) }
        value = 7
        stream.push { nil }
        await stream.drain()
        #expect(got == [7])
    }
}

@Suite struct SliderStepsTests {
    @Test func aRangeWithNothingToChooseStillMakesASlider() {
        for len in [0.0, 0.1, 0.12, 0.15, 0.2, 3] {
            let t = EditSlider.track(0.1...max(0.1, len), step: 0.05)
            #expect(t.range.upperBound - t.range.lowerBound >= 0.05 - 1e-9)
            #expect(t.canChange == (len > 0.16), "\(len)")
            #expect(!t.canChange || t.range == 0.1...len)
        }
        #expect(!EditSlider.track(2...2, step: nil).canChange)
        #expect(EditSlider.track(0...1, step: nil).canChange)
    }

    @Test func aValueLandsOnTheSlidersSteps() {
        #expect(abs(EditSlider.snapped(0.337, step: 0.05, in: 0...1) - 0.35) < 1e-9)
        #expect(EditSlider.snapped(-14.9, step: 0.5, in: -15...15) == -15)
        #expect(EditSlider.snapped(0.99, step: 0.4, in: 0...1) == 0.8)
        #expect(EditSlider.snapped(2, step: 0.5, in: 0...1) == 1, "never past the end")
        #expect(EditSlider.snapped(0.337, step: nil, in: 0...1) == 0.337)
    }

    @Test func aSliderThatGoesBothWaysIsFilledFromZero() {
        #expect(EditSlider.middle(-1...1) == 0)
        #expect(EditSlider.middle(-45...45) == 0)
        #expect(EditSlider.middle(0...1) == nil)
        #expect(EditSlider.middle(-60...12) == nil, "a volume")
    }

    @Test func aStepStartsAfterAPauseAndHoldsTheGlideOfAFlick() {
        var steps = SliderSteps()
        var now = ContinuousClock.now
        func change(after ms: Int, dragging: Bool) -> Bool {
            now += .milliseconds(ms)
            return steps.change(dragging: dragging, at: now)
        }
        #expect(change(after: 0, dragging: false), "the finger goes down")
        #expect(!change(after: 20, dragging: true))
        #expect(!change(after: 9_000, dragging: true), "after resting on the slider")
        #expect(!change(after: 20, dragging: true), "the finger goes up")
        for _ in 0..<12 {
            #expect(!change(after: 60, dragging: false), "it glides on: a drag starts,")
            #expect(!change(after: 0, dragging: true), "has a value")
            #expect(!change(after: 0, dragging: true), "and ends")
        }
        #expect(!change(after: 180, dragging: false), "a last value after the end")
        #expect(change(after: 600, dragging: false), "the next drag, or a VoiceOver adjustment")
    }
}

/// `-scDemo camera` makes the demo with a camera track (camera UI tests); `-scDemo 1` does not.
@Suite struct CameraDemoLaunchTests {
    @Test func demoCameraArgument() {
        let cam = LaunchArguments.parse(["app", "-scDemo", "camera"])
        #expect(cam.demo && cam.demoCamera)
        let plain = LaunchArguments.parse(["app", "-scDemo", "1"])
        #expect(plain.demo && !plain.demoCamera)
        #expect(!LaunchArguments.parse(["app"]).demoCamera)
    }
}
