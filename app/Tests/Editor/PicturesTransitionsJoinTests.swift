import CoreGraphics
import Foundation
import Testing

@testable import SimpleCapture

private func picture(_ id: String, layer: Int = 0, start: Int64 = 0, end: Int64 = 1_000_000_000) -> Picture {
    Picture(
        id: id, file: "assets/\(id).png", px: SizePx(w: 400, h: 200), start_tl_ns: start, end_tl_ns: end,
        layer: layer, center_norm: PointF(x: 0.5, y: 0.5), size_norm: 0.5)
}

/// The picture functions of the desktop's lib/pictures.ts and routes/Editor.svelte (ADR-121).
@Suite struct PictureEditsTests {
    private let canvas = CGSize(width: 1920, height: 1080)

    private func doc(_ pictures: [Picture]) throws -> Doc {
        var doc = try EditorTimelineMappingTests.fixture().doc
        doc.pictures = pictures
        return doc
    }

    @Test func theLongerSideIsAShareOfTheShorterCanvasSide() {
        let size = PictureEdits.size(picture("p"), on: canvas)
        #expect(size == CGSize(width: 540, height: 270))
    }

    @Test func cornersKeepTheSameMarginOnBothSides() {
        let p = picture("p")
        let size = PictureEdits.size(p, on: canvas)
        for place in PictureEdits.places {
            let at = PictureEdits.placed(p, on: canvas, at: place)
            guard place.x != 0 else {
                #expect(at == PointF(x: 0.5, y: 0.5))
                continue
            }
            let x = at.x * canvas.width
            let y = at.y * canvas.height
            let gapX = place.x < 0 ? x - size.width / 2 : canvas.width - x - size.width / 2
            let gapY = place.y < 0 ? y - size.height / 2 : canvas.height - y - size.height / 2
            #expect(abs(gapX - 43.2) < 1e-6 && abs(gapY - 43.2) < 1e-6, "\(place.label)")
        }
    }

    @Test func orderGoesPastTheOthers() throws {
        let d = try doc([picture("a", layer: 2), picture("b", layer: 5), picture("c", layer: -1)])
        #expect(PictureEdits.order(d.pictures[0], dir: 1, in: d)?.layer == 6)
        #expect(PictureEdits.order(d.pictures[0], dir: -1, in: d)?.layer == -2)
        let one = try doc([picture("a")])
        #expect(PictureEdits.order(one.pictures[0], dir: 1, in: one) == nil)
    }

    @Test func aPasteStaysInTheVideo() throws {
        let d = try doc([picture("a", layer: 4)])
        let total = EditorTimelineMapping.duration(d)
        let mid = PictureEdits.paste(d.pictures[0], id: "n", in: d, playheadNs: 500_000_000)
        #expect(mid.start_tl_ns == 500_000_000 && mid.end_tl_ns == 1_500_000_000)
        #expect(mid.layer == 5 && mid.id == "n")
        let late = PictureEdits.paste(d.pictures[0], id: "n", in: d, playheadNs: total - 200_000_000)
        #expect(late.start_tl_ns == total - 1_000_000_000 && late.end_tl_ns == total)
        let long = PictureEdits.paste(
            picture("b", end: total * 3), id: "n", in: d, playheadNs: total)
        #expect(long.start_tl_ns == 0 && long.end_tl_ns == total)
    }

    @Test func aCopyIsSetOffAndOnTop() throws {
        var a = picture("a", layer: 1)
        a.center_norm = PointF(x: 0.95, y: 0.2)
        let copy = PictureEdits.duplicate(a, id: "n", in: try doc([a]))
        #expect(copy.layer == 2)
        #expect(abs(copy.center_norm.x - 0.9) < 1e-9 && abs(copy.center_norm.y - 0.25) < 1e-9)
    }
}

/// lib/transitions.ts (desktop ADR-123).
@Suite struct TransitionEditsTests {
    private func clip(_ id: String, hidden: Bool = false, _ kind: String? = nil) -> Clip {
        Clip(
            id: id, src_in_rec_ns: 0, src_out_rec_ns: 1_000_000_000, speed: Speed(num: 1, den: 1),
            muted: false, hidden: hidden,
            transition: kind.map { Transition(kind: $0, len_ns: 500_000_000) })
    }

    @Test func aGapHasNoTransition() {
        let clips = [clip("a"), clip("b"), clip("gap", hidden: true), clip("c"), clip("d")]
        #expect(TransitionEdits.cuts(clips).map(\.id) == ["b", "d"])
    }

    @Test func theSelectionWinsOverThePlayhead() {
        let clips = [clip("a"), clip("b"), clip("c")]
        #expect(TransitionEdits.here(clips, selected: ["b", "c"], playheadNs: 0).map(\.id) == ["b", "c"])
        #expect(TransitionEdits.here(clips, selected: [], playheadNs: 1_900_000_000).map(\.id) == ["c"])
        // The first clip follows nothing.
        #expect(TransitionEdits.here(clips, selected: ["a"], playheadNs: 0).map(\.id) == ["b"])
        #expect(TransitionEdits.here([clip("a")], selected: ["a"], playheadNs: 0).isEmpty)
    }

    @Test func thePickerSaysWhenTheyDiffer() {
        #expect(TransitionEdits.shown([clip("a"), clip("b")]) == .none)
        #expect(TransitionEdits.shown([clip("a", "wipe"), clip("b", "wipe")]) == .one("wipe"))
        #expect(TransitionEdits.shown([clip("a", "wipe"), clip("b")]) == .mixed)
        #expect(TransitionEdits.Shown.one("wipe").known)
        #expect(!TransitionEdits.Shown.one("star").known)
    }

    @Test func lengthsAreTenthsOfASecond() {
        #expect(TransitionEdits.ns(0.3) == 300_000_000)
        #expect(TransitionEdits.ns(0.1 + 0.2) == 300_000_000)
        #expect(TransitionEdits.fade(0) == "Off")
        #expect(TransitionEdits.fade(1.25) == "1.2 s" || TransitionEdits.fade(1.25) == "1.3 s")
    }
}

@Suite struct VoiceNameTests {
    private let tracks = [
        EditorTrack(id: "voice-1", kind: .voiceOver), EditorTrack(id: "voice-2", kind: .voiceOver),
        EditorTrack(id: "joined", kind: .voiceOver, name: "Team Call"),
        EditorTrack(id: "music-1", kind: .music, name: "Sunny Day"), EditorTrack(id: "music-2", kind: .music),
    ]

    @Test func aNamedSoundKeepsItsName() {
        #expect(
            tracks.map { VoiceEdits.name(tracks, $0.id) }
                == ["Voice-over 1", "Voice-over 2", "Team Call", "Sunny Day", "Music"])
    }

    @Test func musicAndVoicesHaveDifferentItems() {
        func sound(_ track: String) -> Sound {
            Sound(id: "s", track_id: track, start_tl_ns: 0, src_in_ns: 0, src_out_ns: 1)
        }
        #expect(VoiceEdits.ref(tracks, sound("music-1")) == .music("s"))
        #expect(VoiceEdits.ref(tracks, sound("joined")) == .voice("s"))
    }
}

/// Where another recording can go (desktop JoinSheet.svelte, ADR-124).
@Suite struct JoinRulesTests {
    private let s: Int64 = 1_000_000_000

    @Test func aPartLaidOverCannotStartAtTheEnd() {
        for part in [JoinPart.all, .screen] {
            #expect(
                JoinRules.places(part, playheadNs: 9 * s, durationNs: 10 * s) == [.start, .playhead, .end])
        }
        for part in [JoinPart.camera, .sound] {
            #expect(JoinRules.places(part, playheadNs: 9 * s, durationNs: 10 * s) == [.start, .playhead])
            #expect(JoinRules.places(part, playheadNs: 9 * s + 1, durationNs: 10 * s) == [.start])
        }
    }

    @Test func theChosenPlaceFallsBackToTheNearestOne() {
        #expect(JoinRules.place(.end, among: [.start, .playhead]) == .playhead)
        #expect(JoinRules.place(.end, among: [.start]) == .start)
        #expect(JoinRules.place(.start, among: JoinPlace.allCases) == .start)
        #expect(JoinRules.time(.playhead, playheadNs: 3, durationNs: 9) == 3)
        #expect(JoinRules.time(.end, playheadNs: 3, durationNs: 9) == 9)
    }

    @Test func onlyFinishedRecordingsWithPicturesAreOffered() throws {
        let data = try MirrorFixtureTests.fixtureFiles().first { $0.lastPathComponent == "app-library.json" }
        let library = try EngineJSON.decode(Library.self, from: Data(contentsOf: try #require(data)))
        var a = try #require(library.items.first)
        a.duration_ns = 5 * s
        a.state = .finalized
        a.unreadable = nil
        var recording = a
        recording.dir = "/Library/b.sc"
        recording.state = .recording
        var empty = a
        empty.dir = "/Library/c.sc"
        empty.duration_ns = 0
        var other = a
        other.dir = "/Library/d.sc"
        let shown = JoinRules.items([a, recording, empty, other], open: "/private/Library/" + a.folderName)
        #expect(shown.map(\.dir) == ["/Library/d.sc"])
    }

    @Test func aPartIsOfferedOnlyWhenTheRecordingHasIt() throws {
        let data = try MirrorFixtureTests.fixtureFiles().first { $0.lastPathComponent == "app-library.json" }
        let library = try EngineJSON.decode(Library.self, from: Data(contentsOf: try #require(data)))
        var item = try #require(library.items.first)
        item.has_camera = false
        item.camera_main = false
        item.has_sound = false
        #expect(JoinPart.allCases.filter { $0.isIn(item) } == [.all, .screen])
        item.camera_main = true
        // An engine that doesn't say whether there is sound.
        item.has_sound = nil
        #expect(JoinPart.allCases.filter { $0.isIn(item) } == JoinPart.allCases)
    }
}

/// The guide is only for vertical video (desktop SocialGuide.svelte, ADR-120).
@Suite struct SocialGuideTests {
    private let apps = ["tiktok", "reels", "shorts"].map { SocialApp(id: $0, name: $0, covered: []) }

    @Test func itShowsOnVerticalVideoOnly() {
        #expect(SocialGuide.fits(SizePx(w: 1080, h: 1920)))
        #expect(SocialGuide.fits(SizePx(w: 608, h: 1080)))
        #expect(!SocialGuide.fits(SizePx(w: 1920, h: 1080)))
        #expect(!SocialGuide.fits(SizePx(w: 1080, h: 1350)))
        #expect(!SocialGuide.fits(SizePx(w: 0, h: 0)))
    }

    @Test func oneAppAllOrNone() {
        let tall = SizePx(w: 1080, h: 1920)
        #expect(SocialGuide.shown(apps, "", on: tall).isEmpty)
        #expect(SocialGuide.shown(apps, "reels", on: tall).map(\.id) == ["reels"])
        #expect(SocialGuide.shown(apps, SocialGuide.all, on: tall).count == 3)
        #expect(SocialGuide.shown(apps, "gone", on: tall).isEmpty)
        #expect(SocialGuide.shown(apps, SocialGuide.all, on: SizePx(w: 1920, h: 1080)).isEmpty)
    }
}
