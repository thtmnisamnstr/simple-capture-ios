import CoreGraphics
import Foundation
import Testing

@testable import SimpleCapture

private let NS: Int64 = 1_000_000_000

/// The text model ported from engine/ui/src/lib/text.ts and TextInspector.svelte: the JSON each
/// function produces is what the desktop produces for the same input.
@MainActor @Suite struct TextStylingTests {
    static func json(_ v: some Encodable) throws -> JSONValue {
        try MirrorCheck.tree(try EngineJSON.encode(v))
    }

    static func expectJSON(
        _ v: some Encodable, _ want: String, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let diff = MirrorCheck.difference(try MirrorCheck.tree(want), try json(v))
        let got = try EngineJSON.encode(v)
        #expect(diff == nil, "\(got)", sourceLocation: sourceLocation)
    }

    static func fonts() throws -> [FontInfo] {
        try EditorFixtures.decode(FontsResult.self, "editor-fonts.json").bundled
    }

    @Test func defaultStyleIsTheDesktops() throws {
        try Self.expectJSON(
            TextStyling.defaultStyle(),
            #"""
            {"font_family":"Inter","size_1080":72,"weight":800,"italic":false,"uppercase":false,"align":"center",
             "line_height":1.15,"letter_spacing":0,"opacity":1,"fill":{"solid":[1,1,1,1]},
             "shadow":{"blur_1080":6,"offset_1080":{"x":0,"y":3},"color":[0,0,0,0.45]}}
            """#)
    }

    @Test func newItemIsTheDesktops() throws {
        let item = TextStyling.newItem(id: "t1", start: 2 * NS)
        try Self.expectJSON(
            item,
            #"""
            {"id":"t1","start_tl_ns":2000000000,"end_tl_ns":5000000000,"layer":0,"content":"Your text",
             "style":{"font_family":"Inter","size_1080":72,"weight":800,"italic":false,"uppercase":false,
               "align":"center","line_height":1.15,"letter_spacing":0,"opacity":1,"fill":{"solid":[1,1,1,1]},
               "shadow":{"blur_1080":6,"offset_1080":{"x":0,"y":3},"color":[0,0,0,0.45]}},
             "transform":{"center_norm":{"x":0.5,"y":0.78},"scale":1,"rotation_deg":0},
             "anim":{"in":{"kind":"pop","duration_s":0.35,"easing":"ease_out"},
                     "out":{"kind":"fade","duration_s":0.25,"easing":"ease_out"}}}
            """#)
    }

    @Test func addingNearTheEndKeepsTheTextOnTheTimeline() {
        // At the playhead, three seconds long.
        var item = TextStyling.itemForAdding(id: "a", playheadNs: NS, durationNs: 6 * NS, style: nil)
        #expect(item.start_tl_ns == NS && item.end_tl_ns == 4 * NS)
        // Near the end: shortened to the end.
        item = TextStyling.itemForAdding(id: "a", playheadNs: 5 * NS, durationNs: 6 * NS, style: nil)
        #expect(item.start_tl_ns == 5 * NS && item.end_tl_ns == 6 * NS)
        // Past the end: starts 0.1 s before it.
        item = TextStyling.itemForAdding(id: "a", playheadNs: 6 * NS, durationNs: 6 * NS, style: nil)
        #expect(item.start_tl_ns == 6 * NS - 100_000_000 && item.end_tl_ns == 6 * NS)
        // With the last style used.
        var s = TextStyling.defaultStyle()
        s.font_family = "Caveat"
        item = TextStyling.itemForAdding(id: "a", playheadNs: 0, durationNs: 6 * NS, style: s)
        #expect(item.style.font_family == "Caveat")
    }

    @Test func presetsMatchTheDesktopList() {
        #expect(
            TextStyling.presets.map(\.name) == [
                "Classic", "Outline", "Box", "Inverted", "Neon", "Headline", "Typewriter", "Handwritten",
                "Elegant",
                "Marker",
            ])
    }

    @Test func aPresetSetsItsKeysAndKeepsTheRest() throws {
        var item = TextStyling.newItem(id: "t", start: 0)
        item.style.size_1080 = 140
        item.style.letter_spacing = 3
        let box = try #require(TextStyling.presets.first { $0.name == "Box" })
        let next = TextStyling.applyPreset(item, box)
        try Self.expectJSON(
            next.style,
            #"""
            {"font_family":"Inter","size_1080":140,"weight":700,"italic":false,"uppercase":false,"align":"center",
             "line_height":1.15,"letter_spacing":3,"opacity":1,"fill":{"solid":[0,0,0,1]},
             "background":{"kind":"merged","color":[1,1,1,1],"radius_1080":16,"padding_1080":{"x":22,"y":6}}}
            """#)
        #expect(next.anim == item.anim)
    }

    @Test func theTypewriterPresetBringsItsAnimation() throws {
        let p = try #require(TextStyling.presets.first { $0.name == "Typewriter" })
        let next = TextStyling.applyPreset(TextStyling.newItem(id: "t", start: 0), p)
        try Self.expectJSON(
            next.anim,
            #"{"in":{"kind":"typewriter","duration_s":1.2,"easing":"linear"},"out":{"kind":"fade","duration_s":0.25,"easing":"ease_out"}}"#
        )
        #expect(next.style.background?.kind == .perLine)
    }

    @Test func headlineIsBigAndUppercase() throws {
        let p = try #require(TextStyling.presets.first { $0.name == "Headline" })
        let s = TextStyling.applyPreset(TextStyling.newItem(id: "t", start: 0), p).style
        #expect(s.font_family == "Bebas Neue" && s.size_1080 == 110 && s.uppercase && s.weight == 400)
    }

    @Test func familyChangeClampsTheWeightAndDropsItalic() throws {
        let fonts = try Self.fonts()
        var s = TextStyling.defaultStyle()
        s.weight = 900
        s.italic = true
        // Oswald is variable 200…700 without italics.
        let oswald = TextStyling.setFamily(s, "Oswald", fonts: fonts)
        #expect(oswald.font_family == "Oswald" && oswald.weight == 700 && !oswald.italic)
        // Montserrat has the weight and italics.
        let m = TextStyling.setFamily(s, "Montserrat", fonts: fonts)
        #expect(m.weight == 900 && m.italic)
        // A static family takes its default weight when it lacks the current one.
        let bebas = try #require(fonts.first { $0.name == "Bebas Neue" })
        let b = TextStyling.setFamily(s, "Bebas Neue", fonts: fonts)
        #expect(b.weight == (bebas.static_weights.contains(900) ? 900 : bebas.default_weight))
    }

    @Test func weightChoicesFollowTheFamily() throws {
        let fonts = try Self.fonts()
        let oswald = TextStyling.font(named: "oswald", in: fonts)
        #expect(TextStyling.weightChoices(for: oswald).map(\.weight) == [200, 300, 400, 500, 600, 700])
        #expect(TextStyling.weightChoices(for: nil).count == 9)
    }

    @Test func colourGoesToTheFillOrTheGradientStart() throws {
        var s = TextStyling.defaultStyle()
        let red = Rgba(1, 0, 0, 1)
        s = TextStyling.setColor(s, red)
        #expect(s.fill == .solid(red))
        s = TextStyling.setGradient(s, true)
        try Self.expectJSON(s.fill, #"{"linear":{"stops":[[1,0,0,1],[0.04,0.52,1,1]],"angle_deg":0}}"#)
        s = TextStyling.setColor(s, Rgba(0, 1, 0, 1))
        s = TextStyling.setGradientEnd(s, Rgba(0, 0, 1, 1))
        s = TextStyling.setGradientAngle(s, 45)
        try Self.expectJSON(s.fill, #"{"linear":{"stops":[[0,1,0,1],[0,0,1,1]],"angle_deg":45}}"#)
        s = TextStyling.setGradient(s, false)
        #expect(s.fill == .solid(Rgba(0, 1, 0, 1)))
    }

    @Test func effectsStartAtTheDesktopValues() throws {
        var s = TextStyling.setColor(TextStyling.defaultStyle(), Rgba(1, 0.5, 0, 1))
        s = TextStyling.setOutline(s, true)
        s = TextStyling.setShadow(s, true)
        s = TextStyling.setGlow(s, true)
        try Self.expectJSON(s.outline, #"{"width_1080":5,"color":[0,0,0,1]}"#)
        try Self.expectJSON(s.shadow, #"{"blur_1080":6,"offset_1080":{"x":0,"y":3},"color":[0,0,0,0.5]}"#)
        try Self.expectJSON(s.glow, #"{"radius_1080":14,"color":[1,0.5,0,1]}"#)
        s = TextStyling.setShadowColor(s, Rgba(1, 1, 1, 1))
        #expect(s.shadow?.color == Rgba(1, 1, 1, 0.5))
        s = TextStyling.setOutline(TextStyling.setShadow(TextStyling.setGlow(s, false), false), false)
        #expect(s.outline == nil && s.shadow == nil && s.glow == nil)
    }

    @Test func backgroundBoxKeepsItsLookAcrossKinds() throws {
        var s = TextStyling.setBox(TextStyling.defaultStyle(), .perLine)
        try Self.expectJSON(
            s.background,
            #"{"kind":"per_line","color":[0,0,0,0.75],"radius_1080":14,"padding_1080":{"x":20,"y":6}}"#)
        s = TextStyling.setBoxColor(s, Rgba(1, 1, 1, 1))
        s = TextStyling.setBoxOpacity(s, 0.4)
        s = TextStyling.setBox(s, .merged)
        try Self.expectJSON(
            s.background,
            #"{"kind":"merged","color":[1,1,1,0.4],"radius_1080":14,"padding_1080":{"x":20,"y":6}}"#)
        #expect(TextStyling.boxChoice(s) == .merged)
        s.background?.kind = .inverted
        #expect(TextStyling.boxChoice(s) == .merged)
        #expect(TextStyling.boxChoice(TextStyling.setBox(s, .none)) == .none)
    }

    @Test func animationsKeepDurationAndEasing() {
        var item = TextStyling.newItem(id: "t", start: 0)
        item = TextStyling.patchAnim(item, .in, duration: 0.8, easing: "back")
        item = TextStyling.setAnim(item, .in, kind: "bounce")
        #expect(item.anim.in_ == Anim(kind: "bounce", duration_s: 0.8, easing: "back"))
        item = TextStyling.setAnim(item, .out, kind: nil)
        #expect(item.anim.out == nil)
        item = TextStyling.setAnim(item, .out, kind: "typewriter")
        #expect(item.anim.out == Anim(kind: "typewriter", duration_s: 1.2, easing: "ease_out"))
        item = TextStyling.setEmphasis(item, .pulse)
        #expect(item.anim.emphasis == Emphasis(kind: .pulse, period_s: 1.2))
        item.anim.emphasis?.period_s = 2
        item = TextStyling.setEmphasis(item, .float)
        #expect(item.anim.emphasis == Emphasis(kind: .float, period_s: 2))
        #expect(TextStyling.setEmphasis(item, nil).anim.emphasis == nil)
    }

    /// MANUAL_TEST T14: a 3 s text with a 3 s fade in and a 1 s fade out shares the clip
    /// 2.25 s then 0.75 s.
    @Test func overlappingAnimationsShareTheItem() throws {
        var item = TextStyling.newItem(id: "t", start: 0)
        item = TextStyling.patchAnim(item, .in, duration: 3)
        item = TextStyling.patchAnim(item, .out, duration: 1)
        let shared = try #require(TextStyling.sharedAnim(item))
        #expect(abs(shared.in - 2.25) < 1e-9 && abs(shared.out - 0.75) < 1e-9)
        #expect(TextStyling.sharedAnim(TextStyling.newItem(id: "t", start: 0)) == nil)
    }

    @Test func layerOrderGoesPastEveryOtherText() {
        let a = TextStyling.newItem(id: "a", start: 0)
        var b = TextStyling.newItem(id: "b", start: 0)
        b.layer = 3
        var c = TextStyling.newItem(id: "c", start: 0)
        c.layer = -2
        #expect(TextStyling.layer(toward: 1, of: a, among: [a, b, c]) == 4)
        #expect(TextStyling.layer(toward: -1, of: a, among: [a, b, c]) == -3)
        #expect(TextStyling.layer(toward: 1, of: a, among: [a]) == nil)
        var top = a
        top.layer = 4
        #expect(TextStyling.layer(toward: 1, of: top, among: [top, b, c]) == nil)
    }

    @Test func duplicateFollowsTheOriginal() {
        var item = TextStyling.newItem(id: "a", start: NS)
        item.end_tl_ns = 2 * NS
        let copy = TextStyling.duplicate(item, id: "b")
        #expect(copy.id == "b" && copy.start_tl_ns == 2 * NS && copy.end_tl_ns == 3 * NS)
        #expect(copy.content == item.content && copy.style == item.style)
    }

    @Test func anglesSnapLikeTheDesktop() {
        #expect(TextStyling.snapAngle(2) == 0)
        #expect(TextStyling.snapAngle(16.5) == 15)
        #expect(TextStyling.snapAngle(-88) == -90)
        #expect(TextStyling.snapAngle(178) == 180)
        #expect(TextStyling.snapAngle(-179) == 180)
        #expect(TextStyling.snapAngle(361) == 0)
        #expect(TextStyling.snapAngle(370) == 10)
        #expect(TextStyling.snapAngle(40) == 40)
        #expect(TextStyling.snapAngle(200) == -160)
    }

    @Test func positionsSnapToCentreThirdsAndMargins() {
        #expect(TextStyling.snapPos(0.51, within: 0.02) == (0.5, 0.5))
        #expect(TextStyling.snapPos(0.34, within: 0.02).guide == 1.0 / 3)
        #expect(TextStyling.snapPos(0.94, within: 0.02).v == 0.95)
        #expect(TextStyling.snapPos(0.2, within: 0.02) == (0.2, nil))
    }

    @Test func hexConversionMatchesTheDesktop() {
        #expect(TextStyling.hexToRgba("#ff2d55") == Rgba(1, 45.0 / 255, 85.0 / 255, 1))
        #expect(TextStyling.hexToRgba("nonsense") == Rgba(0, 0, 0, 1))
        #expect(TextStyling.rgbaToHex(Rgba(1, 0.84, 0.04, 1)) == "#ffd60a")
        #expect(TextStyling.rgbaToHex(Rgba(2, -1, 0.5, 1)) == "#ff0080")
        #expect(TextStyling.backgroundSwatches.prefix(3) == ["#000000", "#ffffff", "#121214"])
        #expect(TextStyling.textSwatches.count == 12)
    }
}

/// The text edits send the desktop's `EditOp`s.
@MainActor @Suite struct TextEditsTests {
    @Test func addSendsAnUpsertAtThePlayhead() throws {
        let (op, item) = TextEdits.add(id: "n", playheadNs: NS, durationNs: 6 * NS, style: nil)
        #expect(item.start_tl_ns == NS)
        let args = try EngineArgs.edit(op)
        let tree = try MirrorCheck.tree(args)
        #expect(tree["op"]?["op"]?.stringValue == "upsert_text")
        #expect(tree["op"]?["item"]?["id"]?.stringValue == "n")
    }

    @Test func deleteAndOrderOps() throws {
        try EditorEditsTests.expectEdit(TextEdits.delete("t"), #"{"op":"delete_text","ids":["t"]}"#)
        var doc = try EditorEditsTests.doc()
        let a = TextStyling.newItem(id: "a", start: 0)
        var b = TextStyling.newItem(id: "b", start: 0)
        b.layer = 2
        doc.text = [a, b]
        let op = try #require(TextEdits.order(a, dir: 1, in: doc))
        guard case .upsertText(let next) = op else { Issue.record("not an upsert"); return }
        #expect(next.layer == 3 && next.id == "a")
        #expect(
            TextEdits.order(
                a, dir: 1,
                in: {
                    var d = doc; d.text = [a]; return d
                }()) == nil)
    }

    @Test func selectionNamesOneTextItem() throws {
        var doc = try EditorEditsTests.doc()
        doc.text = [TextStyling.newItem(id: "a", start: 0), TextStyling.newItem(id: "b", start: 0)]
        #expect(TextEdits.selected([.text("a")], in: doc)?.id == "a")
        #expect(TextEdits.selected([.text("a"), .text("b")], in: doc) == nil)
        #expect(TextEdits.selected([.clip("a")], in: doc) == nil)
    }

    @Test func pickingTextOutsideThePlayheadSeeksIntoIt() {
        #expect(TextEdits.seekInto(start: 2 * NS, end: 5 * NS, playheadNs: 3 * NS) == nil)
        #expect(TextEdits.seekInto(start: 2 * NS, end: 5 * NS, playheadNs: 0) == 2 * NS + 500_000_000)
        #expect(
            TextEdits.seekInto(start: 2 * NS, end: 2 * NS + 400_000_000, playheadNs: 0) == 2 * NS
                + 200_000_000)
    }

    @Test func newTextIsShownOnceItsInAnimationEnds() {
        var t = TextStyling.newItem(id: "a", start: NS)
        #expect(TextEdits.visibleAt(t) == NS + 350_000_000)
        t.anim.in_ = nil
        #expect(TextEdits.visibleAt(t) == NS)
        t = TextStyling.newItem(id: "a", start: NS)
        t.end_tl_ns = NS + 200_000_000
        // In and out share a short item: in gets 0.2 × 0.35 / 0.6 s.
        #expect(TextEdits.visibleAt(t) == NS + 116_666_667)
    }

    @Test func titlesUseTheFirstLine() {
        var t = TextStyling.newItem(id: "a", start: 0)
        t.content = "Hello\nworld"
        #expect(TextEdits.title(t) == "Hello")
        t.content = "  "
        #expect(TextEdits.title(t) == "Text")
    }

    @Test func recentStylesKeepSixNewestFirst() throws {
        let defaults = try #require(UserDefaults(suiteName: "sc.test.recent.\(UUID().uuidString)"))
        for size in 1...8 {
            var s = TextStyling.defaultStyle()
            s.size_1080 = Double(size)
            RecentTextStyles.remember(s, defaults)
        }
        var again = TextStyling.defaultStyle()
        again.size_1080 = 5
        RecentTextStyles.remember(again, defaults)
        #expect(RecentTextStyles.load(defaults).map(\.size_1080) == [5, 8, 7, 6, 4, 3])
    }

    @Test func aStyleJustUsedIsInTheOpenEditorsRecentStyles() {
        let was = UserDefaults.standard.data(forKey: RecentTextStyles.key)
        defer { UserDefaults.standard.set(was, forKey: RecentTextStyles.key) }
        let session = PreviewEditSession.of(EditorModel(app: AppModel(), projectDir: "/nowhere"))
        var style = TextStyling.defaultStyle()
        style.size_1080 = 77
        session.remember(style)
        #expect(session.recentStyles.first == style)
    }
}

/// The preview's drag maths (desktop `boxOf`, `inBox`, `onTextMove`).
@MainActor @Suite struct PreviewGeometryTests {
    @Test func frameRectanglesBecomePoints() throws {
        var frame = try EditorFixtures.decode(EditorFrame.self, "event-editor-frame.json")
        frame.screen = frame.rect  // the fixture's picture is zoomed (ZoomAndDrawTests)
        frame.screen_map = nil
        let geo = PreviewGeometry(frame: frame, scale: 2)
        #expect(geo.canvas == CGRect(x: 0, y: 0, width: 320, height: 180))
        #expect(geo.screen == CGRect(x: 0, y: 0, width: 320, height: 180))
        let quad = try #require(frame.text?.first?.quad)
        let box = try #require(geo.box(quad))
        // The fixture's text is turning; a second in it is at -30 degrees.
        #expect(abs(box.angle * 180 / .pi - -30) < 0.1)
        #expect(box.contains(box.center))
        #expect(!box.contains(CGPoint(x: box.cx + box.w, y: box.cy)))
        #expect(
            geo.rect(RectNorm(x: 0.5, y: 0.5, w: 0.25, h: 0.5))
                == CGRect(x: 160, y: 90, width: 80, height: 90))
        #expect(geo.normalized(CGPoint(x: 80, y: 45)) == PointF(x: 0.25, y: 0.25))
    }

    @Test func moveSnapsToTheCentre() {
        let start = TextStyling.newItem(id: "t", start: 0)
        let r = LaidDrag.move(
            start, at: 0, delta: CGSize(width: 3, height: -100), canvas: CGSize(width: 400, height: 200))
        #expect(r.item.transform.center_norm.x == 0.5 && r.gx == 0.5)
        #expect(abs(r.item.transform.center_norm.y - 0.28) < 1e-9 && r.gy == nil)
    }

    @Test func scaleAndRotateClampAndSnap() {
        let start = TextStyling.newItem(id: "t", start: 0)
        #expect(LaidDrag.scale(start, at: 0, by: 1.234).transform.scale == 1.23)
        #expect(LaidDrag.scale(start, at: 0, by: 20).transform.scale == 6)
        #expect(LaidDrag.scale(start, at: 0, by: 0.01).transform.scale == 0.2)
        #expect(LaidDrag.rotate(start, at: 0, by: 14).transform.rotation_deg == 15)
        #expect(LaidDrag.rotate(start, at: 0, by: 33.33).transform.rotation_deg == 33.3)
        let c = CGPoint(x: 0, y: 0)
        #expect(LaidDrag.handleFactor(center: c, from: CGPoint(x: 10, y: 0), to: CGPoint(x: 20, y: 0)) == 2)
        #expect(
            abs(LaidDrag.handleDegrees(center: c, from: CGPoint(x: 10, y: 0), to: CGPoint(x: 0, y: 10)) - 90)
                < 1e-9)
    }
}
