import Foundation
import Testing

@testable import SimpleCapture

/// docs/PLAN.md G.4 round-trip check for every type Swift sends back inside an op. The Rust-written
/// fixtures (rust/sc-mobile/tests/fixtures/roundtrip-*.json) are checked by MirrorFixtureTests;
/// these hand-written samples, from the serde types in engine/crates/core/src/project.rs and
/// engine/crates/export/src/settings.rs, cover the variants and edge cases next to them.
@Suite struct MirrorRoundTripTests {
    static let textItem = """
        {"id":"t1","start_tl_ns":1500000000,"end_tl_ns":9007199254740993,"layer":2,"content":"Hello\\nworld",
         "style":{"font_family":"Montserrat","size_1080":96.5,"weight":900,"italic":true,"uppercase":true,
           "align":"right","line_height":1.35,"letter_spacing":0.04,"opacity":0.8,
           "fill":{"linear":{"stops":[[1,0.5,0.25,1],[0.1,0.2,0.3,0.4]],"angle_deg":45}},
           "outline":{"width_1080":6,"color":[0,0,0,1]},
           "shadow":{"blur_1080":8,"offset_1080":{"x":1.5,"y":3},"color":[0,0,0,0.45]},
           "glow":{"radius_1080":14,"color":[1,0.36,0.85,1]},
           "background":{"kind":"per_line","color":[0,0,0,0.7],"radius_1080":6,"padding_1080":{"x":14,"y":4}}},
         "transform":{"center_norm":{"x":0.25,"y":0.78},"scale":1.5,"rotation_deg":-15},
         "anim":{"in":{"kind":"words","duration_s":0.35,"easing":"ease_out"},
                 "out":{"kind":"fade","duration_s":0.25,"easing":"linear"},
                 "emphasis":{"kind":"wiggle","period_s":1.2}},
         "caption":{"v":1,"track":"mic","locale":"en-US","words":[[0,400000000,"Hello"],[450000000,900000000,"world"]]}}
        """

    static let textItemSolid = """
        {"id":"t2","start_tl_ns":0,"end_tl_ns":3000000000,"layer":-1,"content":"x",
         "style":{"font_family":"Inter","size_1080":72,"weight":800,"italic":false,"uppercase":false,
           "align":"left","line_height":1.15,"letter_spacing":0,"opacity":1,"fill":{"solid":[1,1,1,1]},
           "background":{"kind":"merged","color":[1,0.18,0.33,1],"radius_1080":16,"padding_1080":{"x":22,"y":6}}},
         "transform":{"center_norm":{"x":0.5,"y":0.5},"scale":1,"rotation_deg":0},
         "anim":{}}
        """

    static let redaction = """
        {"id":"r1","start_rec_ns":1000000000,"end_rec_ns":4000000001,
         "rect_norm":{"x":0.35,"y":0.4,"w":0.3,"h":0.2},"style":"black"}
        """

    static let zoom = """
        {"id":"z1","start_rec_ns":1000000000,"end_rec_ns":4000000001,"scale":1.8,
         "focus_norm":{"x":0.25,"y":0.75},"auto":true}
        """

    static let annotation = """
        {"id":"a1","start_rec_ns":1000000000,"end_rec_ns":4000000001,"kind":"arrow",
         "from_norm":{"x":0.1,"y":0.2},"to_norm":{"x":0.6,"y":0.5},"color":[1,0.25,0.2,1],"width_1080":8}
        """

    static let stops = """
        [{"at":0,"color":[0.1,0.2,0.3,1]},{"at":0.6,"color":[0.9,0.8,0.7,0.5]}]
        """

    static let backgrounds = [
        #"{"kind":"solid","color":[0.07,0.07,0.08,1]}"#,
        #"{"kind":"linear","stops":\#(stops),"angle_deg":135}"#,
        #"{"kind":"radial","stops":\#(stops),"center_norm":{"x":0.5,"y":0.4},"radius_norm":0.8}"#,
        #"{"kind":"image","asset":"assets/bg-1.png","sha256":"9f86d081884c7d65","fit":"contain","focus_norm":{"x":0.3,"y":0.7}}"#,
    ]

    static func canvas(_ background: String) -> String {
        #"{"aspect":"9:16","ratio":{"num":9,"den":16},"fit":"cover","background":\#(background)}"#
    }

    static let cameraKey = """
        {"t_rec_ns":2500000000,"visible":false,"shape":"rect_16_9","corner_radius":0.35,
         "center_norm":{"x":0.82,"y":0.78},"size_norm":0.3,"zoom":1.4,"pan_norm":{"x":-0.1,"y":0.2},
         "mirror":true,"border":{"width_px_1080":4,"color":[1,1,1,1]},"shadow":{"strength":0.6},
         "easing":"ease_in_out"}
        """

    static let segmentFraming = #"{"fit":"cover","focus_norm":{"x":0.2,"y":0.8}}"#

    static let speed = #"{"num":3,"den":2}"#

    static let exportSettings = """
        {"format":"gif","video":"gif","audio":"none","encoder":"fast",
         "quality":{"tier":"custom","crf":23,"kbps":4000},"fps":24,"size":{"kind":"width","value":1280},
         "upscale":true,
         "gif":{"mode":"palette","quality":60,"motion_quality":70,"lossy":50,"colors":128,"dither":false,
                "repeat":{"kind":"times","times":3}},
         "out_dir":"/var/mobile/out","name":"{title}-{date}","audio_kbps":192,"separate":true}
        """

    static func check<T: Codable>(_ type: T.Type, _ json: String) throws {
        let diff = try MirrorCheck.roundTrip(type, json)
        #expect(diff == nil, "\(T.self) round trip: \(diff ?? "")")
    }

    @Test func textItem() throws {
        try Self.check(TextItem.self, Self.textItem)
        try Self.check(TextItem.self, Self.textItemSolid)
    }

    @Test func textItemKeepsNanosecondsExact() throws {
        let item = try EngineJSON.decode(TextItem.self, from: Self.textItem)
        #expect(item.end_tl_ns == 9_007_199_254_740_993)
        #expect(
            item.caption?.words.last == CaptionWord(start_ns: 450_000_000, end_ns: 900_000_000, text: "world")
        )
        #expect(item.anim.in_?.kind == "words")
    }

    @Test func redaction() throws {
        try Self.check(Redaction.self, Self.redaction)
    }

    @Test func zoomsAndDrawings() throws {
        try Self.check(Zoom.self, Self.zoom)
        try Self.check(Annotation.self, Self.annotation)
        let later = Self.annotation.replacingOccurrences(of: "arrow", with: "spiral")
        try Self.check(Annotation.self, later)
        #expect(try EngineJSON.decode(Annotation.self, from: later).kind == .other("spiral"))
    }

    @Test(arguments: backgrounds)
    func canvasWithEveryBackground(_ background: String) throws {
        try Self.check(Background.self, background)
        try Self.check(ProjectCanvas.self, Self.canvas(background))
    }

    @Test func cameraKey() throws {
        try Self.check(CameraKey.self, Self.cameraKey)
    }

    @Test func segmentFraming() throws {
        try Self.check(SegmentFraming.self, Self.segmentFraming)
    }

    @Test func speed() throws {
        try Self.check(Speed.self, Self.speed)
    }

    @Test func exportSettings() throws {
        try Self.check(ExportSettings.self, Self.exportSettings)
    }

    @Test(arguments: [
        #"{"tier":"small"}"#, #"{"tier":"balanced"}"#, #"{"tier":"high"}"#,
        #"{"tier":"custom","crf":null,"kbps":8000}"#, #"{"tier":"target_size","mb":18.5}"#,
    ])
    func everyQuality(_ json: String) throws {
        try Self.check(Quality.self, json)
    }

    @Test(arguments: [
        #"{"kind":"original"}"#, #"{"kind":"class","value":1080}"#, #"{"kind":"width","value":640}"#,
        #"{"kind":"height","value":720}"#, #"{"kind":"long","value":1920}"#,
    ])
    func everySizeChoice(_ json: String) throws {
        try Self.check(SizeChoice.self, json)
    }

    @Test(arguments: [#"{"kind":"forever"}"#, #"{"kind":"once"}"#, #"{"kind":"times","times":5}"#])
    func everyLoop(_ json: String) throws {
        try Self.check(Loop.self, json)
    }

    /// Rust reads missing export keys as `ExportSettings::default()` (`#[serde(default)]`).
    @Test func exportSettingsDefaultsLikeRust() throws {
        let s = try EngineJSON.decode(ExportSettings.self, from: #"{"format":"mov"}"#)
        #expect(s.format == .mov)
        #expect(s.video == .h264 && s.audio == .aac && s.fps == 30 && s.size == .original)
        #expect(s.quality == .balanced && s.encoder == .best && s.name == "{title}")
        #expect(s.gif == GifSettings())
        let encoded = try MirrorCheck.tree(try EngineJSON.encode(ExportSettings.forFormat(.mp4)))
        #expect(encoded["out_dir"] == .null)
        #expect(encoded["audio_kbps"] == .null)
    }

    /// Keys Swift does not know survive a decode and encode at every level (trap 14), and the
    /// strict decoder used by the round-trip checks refuses them.
    @Test func unknownKeysSurvive() throws {
        let json = """
            {"id":"t1","start_tl_ns":1,"end_tl_ns":2,"layer":0,"content":"a","future_top":{"a":[1,2.5,null]},
             "style":{"font_family":"Inter","size_1080":72,"weight":700,"italic":false,"uppercase":false,
               "align":"center","line_height":1.2,"letter_spacing":0,"opacity":1,"future_style":true,
               "fill":{"linear":{"stops":[[1,1,1,1],[0,0,0,1]],"angle_deg":0,"future_fill":"x"}},
               "outline":{"width_1080":1,"color":[0,0,0,1],"future_outline":1}},
             "transform":{"center_norm":{"x":0.5,"y":0.5},"scale":1,"rotation_deg":0,"future_tf":-3},
             "anim":{"in":{"kind":"pop","duration_s":0.3,"easing":"back","future_anim":1},"future_a":2},
             "caption":{"v":2,"track":"mic","locale":"de-DE","words":[],"future_caption":{}}}
            """
        #expect(try MirrorCheck.roundTrip(TextItem.self, json, strict: false) == nil)
        #expect(throws: DecodingError.self) { try EngineJSON.decode(TextItem.self, from: json, strict: true) }

        let others: [(any Codable.Type, String)] = [
            (Zoom.self, String(Self.zoom.dropLast()) + #","z":1}"#),
            (Annotation.self, String(Self.annotation.dropLast()) + #","z":1}"#),
            (FrameStyle.self, #"{"padding_1080":1,"radius_1080":2,"shadow":0.5,"z":1}"#),
            (
                Redaction.self,
                #"{"id":"r","start_rec_ns":0,"end_rec_ns":1,"rect_norm":{"x":0,"y":0,"w":1,"h":1},"style":"pixelate","z":1}"#
            ),
            (
                ProjectCanvas.self,
                Self.canvas(#"{"kind":"linear","stops":[{"at":0,"color":[1,1,1,1],"z":1}],"angle_deg":0}"#)
                    .replacingOccurrences(of: #""fit":"cover""#, with: #""fit":"cover","z":[true]"#)
            ),
            (
                CameraKey.self,
                Self.cameraKey.replacingOccurrences(of: #""strength":0.6"#, with: #""strength":0.6,"z":"s""#)
            ),
            (SegmentFraming.self, #"{"fit":"contain","focus_norm":{"x":0,"y":0},"z":0}"#),
            (
                Clip.self,
                #"{"id":"c","src_in_rec_ns":0,"src_out_rec_ns":5,"speed":{"num":1,"den":1},"muted":false,"z":1}"#
            ),
            (Transition.self, #"{"kind":"slide_up","len_ns":500000000,"z":1}"#),
            (Sound.self, String(EditOpTests.music.dropLast()) + #","z":[1]}"#),
            (Picture.self, String(EditOpTests.picture.dropLast()) + #","z":true}"#),
        ]
        for (type, sample) in others {
            #expect(try Self.untypedRoundTrip(type, sample) == nil, "\(type)")
        }
    }

    static func untypedRoundTrip<T: Codable>(_ type: T.Type, _ json: String) throws -> String? {
        try MirrorCheck.roundTrip(type, json, strict: false)
    }

    @Test func clipOmitsHiddenWhenFalse() throws {
        let clip = Clip(id: "c0", src_in_rec_ns: 0, src_out_rec_ns: 10, speed: .one, muted: false)
        #expect(try MirrorCheck.tree(try EngineJSON.encode(clip))["hidden"] == nil)
        var hidden = clip
        hidden.hidden = true
        #expect(try MirrorCheck.tree(try EngineJSON.encode(hidden))["hidden"] == .bool(true))
    }

    @Test func jsonValueComparesNumbersByValue() throws {
        #expect(JSONValue.int(1) == JSONValue.double(1.0))
        #expect(try MirrorCheck.tree("{\"a\":1,\"b\":[2]}") == MirrorCheck.tree("{\"b\":[2.0],\"a\":1.0}"))
        #expect(try MirrorCheck.tree("{\"a\":1}") != MirrorCheck.tree("{\"a\":1.5}"))
        #expect(try JSONValue(json: "9007199254740993") == .int(9_007_199_254_740_993))
    }
}
