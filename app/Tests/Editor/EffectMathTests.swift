import CoreGraphics
import Foundation
import Testing
import UIKit

@testable import SimpleCapture

private let NS: Int64 = 1_000_000_000

/// The sums of clip effects, crops and movement against the engine's own (engine/ui/tests/
/// effects_math.json), and the edits of engine/ui/tests/effects.test.ts.
@Suite struct EffectMathTests {
    struct Cases: Decodable {
        struct ClipCase: Decodable {
            var clip: Clip
            var tl_len: Int64
            var rec_at: [[Int64]]
            var tl_at: [[Int64]]
        }
        struct CropCase: Decodable {
            var crop: Crop
            var size: SizePx
            var fitted: RectNorm
            var shown: SizePx
        }
        struct Pose: Decodable {
            var center_norm: PointF
            var scale: Double
            var rotation_deg: Double
            var opacity: Double
        }
        struct At: Decodable {
            var ns: Int64
            var pose: Pose

            init(from decoder: any Decoder) throws {
                var c = try decoder.unkeyedContainer()
                ns = try c.decode(Int64.self)
                pose = try c.decode(Pose.self)
            }
        }
        struct Moves: Decodable {
            var keys: [MotionKey]
            var at: [At]
        }
        var clips: [ClipCase]
        var crops: [CropCase]
        var moves: Moves
    }

    static func cases(file: String = #filePath) throws -> Cases {
        let root = (0..<4).reduce(URL(fileURLWithPath: file)) { u, _ in u.deletingLastPathComponent() }
        let url = root.appendingPathComponent("engine/ui/tests/effects_math.json")
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    static func close(_ a: RectNorm, _ b: RectNorm, by e: Double = 1e-9) -> Bool {
        abs(a.x - b.x) <= e && abs(a.y - b.y) <= e && abs(a.w - b.w) <= e && abs(a.h - b.h) <= e
    }

    static func close(_ a: PointF, _ b: PointF, by e: Double = 1e-9) -> Bool {
        abs(a.x - b.x) <= e && abs(a.y - b.y) <= e
    }

    // MARK: Against the engine

    @Test func aClipsMomentsAreTheEngines() throws {
        let cases = try Self.cases().clips
        #expect(cases.count >= 7)
        for c in cases {
            let clip = EditorTimelineMapping.clip(c.clip)
            #expect(TimelineMath.tlLen(clip) == c.tl_len)
            for pair in c.rec_at {
                #expect(abs(TimelineMath.clipRec(clip, pair[0]) - pair[1]) <= 1, "rec at \(pair[0])")
            }
            for pair in c.tl_at {
                #expect(abs(TimelineMath.clipTl(clip, pair[0]) - pair[1]) <= 1, "tl at \(pair[0])")
            }
        }
    }

    @Test func aStraightenedPictureShowsWhatTheEngineShows() throws {
        for c in try Self.cases().crops {
            #expect(Self.close(c.crop.fitted(c.size), c.fitted), "\(c.crop)")
            #expect(c.crop.shownSize(c.size) == c.shown)
        }
    }

    @Test func aMovingItemIsWhereTheEngineDrawsIt() throws {
        let moves = try Self.cases().moves
        #expect(!moves.at.isEmpty)
        for at in moves.at {
            let got = try #require(Movement.pose(moves.keys, at: at.ns))
            #expect(Self.close(got.center_norm, at.pose.center_norm))
            #expect(abs(got.scale - at.pose.scale) < 1e-9)
            #expect(abs(got.rotation_deg - at.pose.rotation_deg) < 1e-9)
            #expect(abs(got.opacity - at.pose.opacity) < 1e-9)
        }
        #expect(Movement.pose([], at: 0) == nil)
    }

    // MARK: Ramps

    @Test func aRampPlaysAllOfItsSourceAndItsPointsStayInOrder() throws {
        let lists = try EditorFixtures.decode(EffectLists.self, "editor-effects.json")
        #expect(!lists.ramps.isEmpty)
        for p in lists.ramps {
            for i in 0...100 {
                let u = Double(i) / 100
                #expect(abs(p.ramp.time(p.ramp.done(u)) - u) < 1e-9, "\(p.id)")
            }
            #expect(p.ramp.done(1) == 1)
        }
        let r = Ramp(points: [RampPoint(at: 0, speed: 1), RampPoint(at: 1, speed: 3)])
        #expect(r.mean == 2)
        let three = try #require(r.addingPoint())
        #expect(three.index == 1 && three.ramp.points[1] == RampPoint(at: 0.5, speed: 2))
        #expect(three.ramp.moving(1, at: 5, speed: 99).points[1] == RampPoint(at: 0.98, speed: 10))
        #expect(three.ramp.moving(0, at: 0.4, speed: 1).points[0].at == 0, "the first stays")
        #expect(three.ramp.removing(1).isLike(r))
        #expect(r.removing(0) == r)
        var full = r
        while let next = full.addingPoint() { full = next.ramp }
        #expect(full.points.count == Ramp.most)
        #expect(zip(full.points, full.points.dropFirst()).allSatisfy { $1.at - $0.at >= Ramp.gap })
    }

    // MARK: Backwards

    @Test func whatLiesOnAClipPlayedBackwardsRunsBackwardsToo() throws {
        var back = EditorEditsTests.clip("b", 10 * NS, 20 * NS)
        back.reversed = true
        let clip = EditorTimelineMapping.clip(back)
        #expect(BlurEdits.newSpan(rec: 15 * NS, clip: clip) == (12 * NS + 1, 15 * NS + 1))
        #expect(BlurEdits.newSpan(rec: 10 * NS, clip: clip) == (10 * NS, 10 * NS + 100_000_000))
        let clips = [EditorTimelineMapping.clip(EditorEditsTests.clip("a", 0, 5 * NS)), clip]
        let st = TimelineMath.starts(clips)
        #expect(TimelineMath.locate(clips, st, 5 * NS)?.recNs == 20 * NS - 1)
        #expect(TimelineMath.recToTl(clips, st, 12 * NS) == [13 * NS])
        let shown = TimelineMath.onTimeline(clips, startRecNs: 11 * NS, endRecNs: 13 * NS)
        #expect(shown.map { [$0.0, $0.1] } == [[12 * NS, 14 * NS]])
        #expect(TimelineMath.recSpan(clips, 12 * NS, 14 * NS).map { [$0.0, $0.1] } == [11 * NS, 13 * NS])
    }

    // MARK: Crop

    private let size = SizePx(w: 1920, h: 1080)

    private func same(_ a: Crop, _ b: Crop) -> Bool {
        Self.close(a.rect_norm, b.rect_norm) && a.quarter_turns == b.quarter_turns && a.flip == b.flip
            && a.angle_deg == b.angle_deg
    }

    @Test func aCropTurnsAndMirrorsWithWhatItShows() {
        #expect(!Crop().changesAnything)
        let c = Crop(rect_norm: RectNorm(x: 0.1, y: 0.2, w: 0.3, h: 0.4), angle_deg: 5)
        #expect(Self.close(c.turnedOnce.rect_norm, RectNorm(x: 0.4, y: 0.1, w: 0.4, h: 0.3)))
        #expect(same(c.turnedOnce.turnedOnce.turnedOnce.turnedOnce, c))
        #expect(same(c.flipped.flipped, c))
        #expect(c.flipped.turnedOnce.quarter_turns == 3, "a mirrored picture turns the other way first")
        #expect(c.flipped.angle_deg == -5)
        #expect(same(c.turnedOnce.flipped.turnedOnce.flipped, c))
    }

    @Test func aCropIsDraggedInsideThePictureAndKeepsItsShape() {
        #expect(
            Self.close(
                Crop.shaped(Crop.whole, ratio: 1, size: size), RectNorm(x: 0.21875, y: 0, w: 0.5625, h: 1)))
        let r = RectNorm(x: 0.2, y: 0.2, w: 0.4, h: 0.4)
        func drag(_ dx: Double, _ dy: Double, _ part: (x: Int, y: Int)?) -> RectNorm {
            Crop.dragged(r, dx: dx, dy: dy, part: part, ratio: nil, size: size)
        }
        #expect(Self.close(drag(5, -5, nil), RectNorm(x: 0.6, y: 0, w: 0.4, h: 0.4)))
        #expect(Self.close(drag(-0.1, 0.1, (-1, 1)), RectNorm(x: 0.1, y: 0.2, w: 0.5, h: 0.5)))
        #expect(Self.close(drag(0.1, 9, (1, 0)), RectNorm(x: 0.2, y: 0.2, w: 0.5, h: 0.4)))
        #expect(Self.close(drag(9, 0, (-1, 0)), RectNorm(x: 0.55, y: 0.2, w: 0.05, h: 0.4)))
        let square = Crop.shaped(r, ratio: 1, size: size)
        for (dx, dy, part) in [
            (0.1, 0.0, (x: 1, y: 1)), (-9, -9, (x: -1, y: -1)), (9, 0, (x: 1, y: -1)), (0, 0.2, (x: 0, y: 1)),
        ] {
            let d = Crop.dragged(square, dx: dx, dy: dy, part: part, ratio: 1, size: size)
            #expect(abs(d.w * 1920 - d.h * 1080) < 1e-6)
            #expect(d.x >= -1e-9 && d.y >= -1e-9 && d.x + d.w <= 1 + 1e-9 && d.y + d.h <= 1 + 1e-9)
        }
    }

    // MARK: Look and background

    @Test func aLookIsThereWhileSomethingIsChangedAndSaysWhat() {
        let filters = [NamedEffect(id: "mono", name: "Mono")]
        #expect(Look.changed(nil) { $0.brightness = 0 } == nil)
        let l = Look.changed(nil) { $0.filter = "mono" }
        #expect(Look.name(l, filters: filters) == "Mono")
        #expect(Look.name(Look.changed(l) { $0.contrast = 0.2 }, filters: filters) == "Mono, adjusted")
        #expect(Look.name(Look.changed(nil) { $0.contrast = 0.2 }, filters: filters) == "Adjusted")
        #expect(Look.name(nil, filters: filters) == "As recorded")
        #expect(Look.name(Look(filter: "later"), filters: filters) == "From a newer version")
        #expect(Look.changed(l) { $0.filter = nil } == nil)
    }

    @Test func aBackgroundStartsAsTheMacDoes() {
        let person = Cutout.choosing(Cutout.person, from: nil)
        #expect(person.behind == .blur(amount: 0.5) && Cutout.name(person) == "Blurred")
        let wall = Cutout.choosing(Cutout.wall, from: nil)
        #expect(wall.behind == .nothing && Cutout.name(wall) == "Removed")
        #expect(Cutout.choosing(Cutout.wall, from: person).behind == person.behind)
        #expect(Cutout.name(nil) == "As recorded")
    }

    @Test func theWallsColourIsTheMiddleOfAFewPoints() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 60), format: format).image {
            ctx in
            UIColor(red: 0, green: 0.8, blue: 0.2, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 60))
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 50, y: 30, width: 1, height: 1))
        }
        let cg = try #require(image.cgImage)
        let c = try #require(WallColour.around(x: 0.5, y: 0.5, in: cg))
        #expect(abs(c.r) < 0.02 && abs(c.g - 0.8) < 0.02 && abs(c.b - 0.2) < 0.02, "one red point is noise")
        #expect(WallColour.around(x: 1, y: 1, in: cg) != nil, "the corner")
        #expect(WallColour.around(x: 1.1, y: 0.5, in: cg) == nil)
    }

    // MARK: Movement

    @Test func aKeyIsMadeOnceForAMomentAndEveryMoveCanBePlayed() {
        let at = PointF(x: 0.5, y: 0.5)
        let one = Movement.setting(MotionKey(at_ns: 0, center_norm: at), at: NS, in: [])
        let two = Movement.setting(MotionKey(at_ns: 0, center_norm: at, scale: 2), at: 0, in: one)
        #expect(two.map(\.at_ns) == [0, NS])
        let again = Movement.setting(
            MotionKey(at_ns: 0, center_norm: at, opacity: 0.5), at: NS + 1000, in: two)
        #expect(again.map(\.at_ns) == [0, NS] && again.map(\.opacity) == [1, 0.5])
        #expect(Movement.index(near: NS / 2, in: again) == nil)
        for m in Movement.Move.allCases {
            let keys = m.keys(lengthNs: 3 * NS, home: at)
            #expect(keys.allSatisfy { (0...3 * NS).contains($0.at_ns) }, "\(m)")
            #expect(zip(keys, keys.dropFirst()).allSatisfy { $0.at_ns < $1.at_ns }, "\(m)")
        }
    }

    /// Moved at a moment, an item that keeps still moves as a whole; one with keyframes gets one there.
    @Test func placingChangesTheItemOrItsKeyframe() throws {
        var t = TextStyling.newItem(id: "t", start: 2 * NS)
        t.end_tl_ns = 6 * NS
        let still = t.placed(at: 3 * NS) { $0.center.x = 0.2 }
        #expect(still.transform.center_norm.x == 0.2 && still.motion.isEmpty)
        t.motion = [MotionKey(at_ns: 0, center_norm: t.transform.center_norm)]
        let moved = t.placed(at: 3 * NS) {
            $0.center.x = 0.2
            $0.size *= 2
        }
        #expect(moved.transform == t.transform)
        #expect(moved.motion.map(\.at_ns) == [0, NS])
        #expect(moved.motion[1].center_norm.x == 0.2 && abs(moved.motion[1].scale - 2) < 1e-9)
        #expect(abs(moved.spot(at: 3 * NS).size - t.transform.scale * 2) < 1e-9)
        let far = moved.shifted(0.1, 0)
        #expect(abs(far.motion[1].center_norm.x - 0.3) < 1e-9)
        #expect(t.placed(at: 9 * NS) { $0.size *= 2 }.motion.map(\.at_ns) == [0, 4 * NS], "past its end")
        #expect(t.placed(at: 0) { $0.size *= 2 }.motion.map(\.at_ns) == [0], "before its start")
    }

    @Test func trimmingTheStartKeepsTheMomentsWhereTheyAre() {
        let keys = [
            MotionKey(at_ns: 0, center_norm: PointF(x: 0, y: 0), easing: .linear),
            MotionKey(at_ns: 4 * NS, center_norm: PointF(x: 1, y: 0)),
        ]
        let later = Movement.keys(keys, from: NS)
        #expect(later.map(\.at_ns) == [0, 3 * NS])
        #expect(abs(later[0].center_norm.x - 0.25) < 1e-9 && later[0].easing == .linear)
        #expect(Movement.keys(keys, from: -NS).map(\.at_ns) == [NS, 5 * NS])
    }

    // MARK: Where the picture lies

    @Test func aPlaceOnThePreviewIsAPlaceOnThePictureHoweverItLies() {
        let lean = 15 * Double.pi / 180
        let maps = [
            PictureMap(RectF(x: 10, y: 20, w: 400, h: 200)), PictureMap(0, 400, -200, 0, 210, 20),
            PictureMap(-400, 0, 0, 200, 410, 20),
            PictureMap(
                400 * cos(lean), 400 * sin(lean), -200 * sin(lean), 200 * cos(lean), 60, -10),
        ]
        for m in maps {
            let p = PointF(x: 0.3, y: 0.8)
            #expect(Self.close(m.onPicture(m.onPreview(p)), p))
            #expect(abs(m.size.w - 400) < 1e-9 && abs(m.size.h - 200) < 1e-9)
        }
        #expect(maps[0].lean == 0 && maps[1].lean == 0 && maps[2].lean == 0)
        #expect(abs(maps[3].lean - 15) < 1e-9)
        #expect(maps[1].bounds(Crop.whole) == RectF(x: 10, y: 20, w: 200, h: 400))
    }
}

/// Edits of what is laid over the video, its sound and the clips the effect tools change.
@Suite struct EffectEditsTests {
    private func film() -> Picture {
        var p = Picture(
            id: "p", file: "assets/p.png", px: SizePx(w: 640, h: 360), start_tl_ns: 2 * NS, end_tl_ns: 4 * NS,
            center_norm: PointF(x: 0.5, y: 0.5), size_norm: 0.4)
        p.film = Film(track_id: "video-1", sound_id: "music-1", src_in_ns: NS, speed: Speed(num: 2, den: 1))
        return p
    }

    @Test func aVideosStartIsTrimmedWithWhatItPlays() {
        let p = film()
        let later = PictureEdits.shown(p, from: 3 * NS, to: 4 * NS)
        #expect(later.start_tl_ns == 3 * NS && later.film?.src_in_ns == 3 * NS)
        let earlier = PictureEdits.shown(p, from: 0, to: 4 * NS)
        #expect(earlier.start_tl_ns == 2 * NS - NS / 2 && earlier.film?.src_in_ns == 0, "no more is there")
        let moved = PictureEdits.shown(p, from: 3 * NS, to: 5 * NS)
        #expect(moved.film?.src_in_ns == NS)
    }

    @Test func anotherSpeedKeepsWhatAVideoPlays() {
        var p = film()
        p.motion = [MotionKey(at_ns: NS, center_norm: PointF(x: 0.5, y: 0.5))]
        let slow = PictureEdits.respeed(p, .one)
        #expect(slow.end_tl_ns == 6 * NS && slow.motion[0].at_ns == 2 * NS && slow.film?.speed == .one)
    }

    @Test func aFasterSoundIsTrimmedByWhatItPlays() throws {
        var d = try EditorEditsTests.doc()
        var s = Sound(id: "s", track_id: "m", start_tl_ns: 2 * NS, src_in_ns: 2 * NS, src_out_ns: 8 * NS)
        s.speed = Speed(num: 2, den: 1)
        d.sounds = [s]
        #expect(s.endTlNs == 5 * NS)
        let later = try #require(VoiceEdits.retimed(d, "s", 3 * NS, 5 * NS))
        #expect(later.src_in_ns == 4 * NS && later.endTlNs == 5 * NS)
        let earlier = try #require(VoiceEdits.retimed(d, "s", 0, 5 * NS))
        #expect(earlier.start_tl_ns == NS && earlier.src_in_ns == 0)
        let longer = try #require(VoiceEdits.retimed(d, "s", 2 * NS, 6 * NS))
        #expect(longer.src_out_ns == 10 * NS && longer.start_tl_ns == 2 * NS)
    }

    @Test func whatIsLaidOverTheVideoIsCalledWhatItIs() {
        var p = film()
        #expect(PictureEdits.name(p) == "Video")
        p.film = nil
        #expect(PictureEdits.name(p) == "Picture")
        p.sticker = "heart"
        #expect(PictureEdits.name(p) == "Sticker")
        p.sticker = "😀"
        #expect(PictureEdits.name(p) == "😀")
    }

    @Test func aVideosSoundHasAVolumeAndAVoice() throws {
        var d = try EditorEditsTests.doc()
        d.pictures = [film()]
        let tracks = [
            EditorTrack(id: "mic", kind: .mic), EditorTrack(id: "device_audio", kind: .deviceAudio),
            EditorTrack(id: "music-1", kind: .music, name: "Holiday"),
            EditorTrack(id: "music-2", kind: .music), EditorTrack(id: "fx", kind: .music, effect: "pop"),
        ]
        #expect(AudioMixEdits.tracks(tracks, in: d).map(\.id) == ["mic", "device_audio", "music-1"])
        #expect(tracks.filter { AudioMixEdits.hasVoice($0, in: d) }.map(\.id) == ["mic", "music-1"])
    }

    @Test func theEffectToolsChangeTheSelectedClipsOrTheOneAtThePlayhead() throws {
        let d = try EditorEditsTests.doc(camera: [EditorEditsTests.clip("k", 0, 6 * NS)], overlay: true)
        let here = EffectClips(doc: d, selection: [], playheadNs: 3 * NS)
        #expect(here.ids == ["b"] && here.rec == 3 * NS && here.at == 0.5)
        let two = EffectClips(doc: d, selection: [.clip("c"), .clip("a")], playheadNs: 3 * NS)
        #expect(two.ids == ["a", "c"] && two.rec == 0 && two.at == nil, "it shows the first one's start")
        let camera = EffectClips(doc: d, selection: [.cameraClip("k")], playheadNs: 0)
        #expect(camera.ids.isEmpty && camera.onlyCamera)
    }

    @MainActor @Test func theFontsOfTheCaptionLooksAreThereOnceTheEditorOpens() throws {
        BundledFonts.registerOnce()
        for look in try EditorFixtures.decode(EffectLists.self, "editor-effects.json").caption_looks {
            let family = look.style.font_family
            // Not UIFont.familyNames: the system has a Bebas Neue of its own that it doesn't list.
            let drawn = UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: family]), size: 15)
            #expect(drawn.familyName == family, "\(look.id)")
        }
    }

    @MainActor @Test func stickersAreFoundByNameAndByWord() throws {
        let groups = try EditorFixtures.decode([StickerGroup].self, "editor-stickers.json")
        #expect(EffectStore.found(groups, " ").count == groups.count)
        #expect(EffectStore.found(groups, "HEART").flatMap(\.items).contains { $0.id == "heart" })
        #expect(EffectStore.found(groups, "love red").flatMap(\.items).contains { $0.id == "heart" })
        #expect(EffectStore.found(groups, "zzzz").isEmpty)
    }
}
