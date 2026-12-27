import Foundation
import Testing

@testable import SimpleCapture

/// `EditOp` encodes in the serde shape of sc_core::edit::EditOp (engine/crates/core/src/edit.rs):
/// internally tagged by `"op"`, snake_case tags, field names as in Rust.
@Suite struct EditOpTests {
    static let key = MirrorRoundTripTests.cameraKey
    static let item = MirrorRoundTripTests.textItem
    static let canvas = MirrorRoundTripTests.canvas(MirrorRoundTripTests.backgrounds[1])

    static let sound =
        #"{"id":"v1","track_id":"voice-1","start_tl_ns":500000000,"src_in_ns":0,"src_out_ns":2000000000}"#
    static let music = #"""
        {"id":"m1","track_id":"music-1","start_tl_ns":0,"src_in_ns":0,"src_out_ns":9000000000,
         "fade_in_ns":500000000,"fade_out_ns":2000000000,"duck_db":12.0}
        """#
    static let picture = #"""
        {"id":"p1","file":"assets/logo.png","px":{"w":400,"h":200},"start_tl_ns":0,"end_tl_ns":5000000000,
         "layer":3,"center_norm":{"x":0.8,"y":0.1},"size_norm":0.25,"rotation_deg":-15.0,"opacity":0.75,
         "corner_radius":0.5,"fade_ns":300000000}
        """#

    /// Every variant, as Rust writes it.
    static let all: [String] = [
        #"{"op":"split","at_tl_ns":5000000000,"track":"camera"}"#,
        #"{"op":"split","at_tl_ns":5000000000,"track":null}"#,
        #"{"op":"trim","clip_id":"c1","edge":"end","rec_ns":7000000000}"#,
        #"{"op":"delete_range","a_tl_ns":1000000000,"b_tl_ns":2000000000}"#,
        #"{"op":"delete_ranges","ranges":[[1,2],[3000000000,4000000000]]}"#,
        #"{"op":"delete_clips","ids":["c1","c2"]}"#,
        #"""
        {"op":"paste","at_tl_ns":3,"clipboard":{"clips":[{"id":"c9","src_in_rec_ns":0,"src_out_rec_ns":10,
         "speed":{"num":1,"den":2},"muted":true,"hidden":true}],"text":[\#(item)],"track":"screen"}}
        """#,
        #"{"op":"duplicate","ids":["c3"]}"#,
        #"{"op":"move_clip","id":"c3","to_index":4}"#,
        #"{"op":"set_speed","ids":["c1"],"speed":{"num":4,"den":1}}"#,
        #"{"op":"set_muted","ids":["c1","c4"],"muted":true}"#,
        #"{"op":"hold","at_tl_ns":1500000000,"len_ns":2000000000}"#,
        #"{"op":"set_hold_length","id":"c1","len_ns":3000000000}"#,
        #"{"op":"set_sound_fix","even_loudness":true,"less_noise":false}"#,
        #"{"op":"upsert_sound","item":\#(sound)}"#,
        #"{"op":"upsert_sound","item":\#(music)}"#,
        #"{"op":"repeat_sound","id":"m1"}"#,
        #"{"op":"sync_sound","id":"v1","src_ns":750000000,"at_tl_ns":3000000000}"#,
        #"{"op":"fit_sound","id":"v1","end_tl_ns":4000000000}"#,
        #"{"op":"upsert_picture","item":\#(picture)}"#,
        #"{"op":"delete_pictures","ids":["p1","p2"]}"#,
        #"{"op":"set_fades","in_ns":500000000,"out_ns":0}"#,
        #"{"op":"set_transition","ids":["c2"],"transition":{"kind":"slide_up","len_ns":500000000}}"#,
        #"{"op":"set_transition","ids":["c2","c3"],"transition":null}"#,
        #"{"op":"delete_sounds","ids":["v1"]}"#,
        #"{"op":"split_sound","id":"v1","at_tl_ns":1500000000}"#,
        #"{"op":"set_camera_key","overlay_id":"cam0","key":\#(key)}"#,
        #"{"op":"delete_camera_key","overlay_id":"cam0","t_rec_ns":2500000000}"#,
        #"{"op":"set_camera_static","overlay_id":"cam0","key":\#(key)}"#,
        #"{"op":"set_track_mix","track_id":"mic","gain_db":-6.5,"muted":true}"#,
        #"{"op":"set_canvas","canvas":\#(canvas)}"#,
        #"{"op":"upsert_text","item":\#(item)}"#,
        #"{"op":"delete_text","ids":["t1"]}"#,
        #"{"op":"upsert_redaction","item":\#(MirrorRoundTripTests.redaction)}"#,
        #"{"op":"delete_redactions","ids":["r1","r2"]}"#,
        #"{"op":"upsert_zoom","item":\#(MirrorRoundTripTests.zoom)}"#,
        #"{"op":"delete_zooms","ids":["z1"]}"#,
        #"{"op":"upsert_annotation","item":\#(MirrorRoundTripTests.annotation)}"#,
        #"{"op":"delete_annotations","ids":["a1"]}"#,
        #"{"op":"set_linked","linked":false}"#,
        #"{"op":"slide_clip","id":"c2","by_tl_ns":-250000000}"#,
        #"{"op":"set_segment_framing","segment_id":"s0","framing":\#(MirrorRoundTripTests.segmentFraming)}"#,
        #"{"op":"set_segment_framing","segment_id":"s0","framing":null}"#,
    ]

    @Test(arguments: all)
    func roundTrips(_ json: String) throws {
        let diff = try MirrorCheck.roundTrip(EditOp.self, json)
        #expect(diff == nil, "\(diff ?? "")")
    }

    @Test func everyVariantIsCovered() throws {
        let tags = Set(try Self.all.map { try EngineJSON.decode(EditOp.self, from: $0).op })
        #expect(tags.count == 39)
    }

    @Test func encodesTheRustShape() throws {
        let split = try MirrorCheck.tree(try EngineJSON.encode(EditOp.split(at_tl_ns: 1_500_000_000)))
        #expect(split == ["op": "split", "at_tl_ns": 1_500_000_000, "track": nil])
        let mix = try MirrorCheck.tree(
            try EngineJSON.encode(EditOp.setTrackMix(track_id: "mic", gain_db: -3, muted: false)))
        #expect(mix == ["op": "set_track_mix", "track_id": "mic", "gain_db": -3, "muted": false])
        let ranges = try MirrorCheck.tree(
            try EngineJSON.encode(EditOp.deleteRanges(ranges: [TimeSpanNs(1, 2), TimeSpanNs(5, 9)])))
        #expect(ranges == ["op": "delete_ranges", "ranges": [[1, 2], [5, 9]]])
    }

    @Test func unknownOpFails() {
        #expect(throws: DecodingError.self) {
            try EngineJSON.decode(EditOp.self, from: #"{"op":"explode"}"#)
        }
    }

    @Test func editArgsCarryTheOpAndCoalesceKey() throws {
        let args = try MirrorCheck.tree(try EngineArgs.edit(.setLinked(linked: true), coalesce: "drag-1"))
        #expect(args == ["op": ["op": "set_linked", "linked": true], "coalesce": "drag-1"])
        let plain = try MirrorCheck.tree(try EngineArgs.edit(.duplicate(ids: ["a"])))
        #expect(plain["coalesce"] == .null)
        #expect(try MirrorCheck.tree(try EngineArgs.paste(at: 42)) == ["at_tl_ns": 42])
        #expect(
            try MirrorCheck.tree(try EngineArgs.copy(Selection(ids: ["c1"]))) == ["range": ["ids": ["c1"]]])
        let silences = try MirrorCheck.tree(try EngineArgs.silences(threshold_db: nil, min_ms: 750))
        #expect(silences == ["threshold_db": nil, "min_ms": 750, "pad_ms": nil])
    }
}
