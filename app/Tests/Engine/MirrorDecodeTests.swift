import Foundation
import Testing

@testable import SimpleCapture

/// Action replies in the desktop shapes (engine/app/src/editor.rs, about.rs, exports.rs,
/// library.rs), until Rust decode fixtures land.
@Suite struct MirrorDecodeTests {
    @Test func editorState() throws {
        let json = """
            {"project_dir":"/p/Take 1.sc","title":"Take 1","rec_len_ns":30000000000,"fps":30,
             "tracks":[{"id":"screen-000","kind":"screen"},{"id":"camera","kind":"camera"},{"id":"mic","kind":"mic"},
                       {"id":"device_audio","kind":"device_audio"}],
             "segments":[{"id":"s0","start_rec_ns":0,"end_rec_ns":null}],
             "doc":\(EventSamples.doc),"revision":0,"can_undo":false,"can_redo":false,"playhead_tl_ns":0,
             "playing":false,"clipboard_ns":0,"frames_presented":12,"first_frame_ms":null}
            """
        let s = try EngineJSON.decode(EditorState.self, from: json)
        #expect(s.tracks.map(\.kind) == [.screen, .camera, .mic, .deviceAudio])
        #expect(s.segments.first?.end_rec_ns == nil)
        #expect(s.doc.camera_layout.overlays.first?.keyframes.first?.shape == .rect16x9)
        #expect(s.frames_presented == 12)
    }

    @Test func docUpdateShapes() throws {
        #expect(try EngineJSON.decode(DocUpdate.self, from: #"{"revision":4}"#) == DocUpdate(revision: 4))
        #expect(
            try EngineJSON.decode(DocUpdate.self, from: #"{"clipboard_ns":2000000000}"#).clipboard_ns
                == 2_000_000_000)
        #expect(try EngineJSON.decode(PlayState.self, from: #"{"playhead_tl_ns":5,"playing":true}"#).playing)
    }

    @Test func library() throws {
        let json = """
            {"root":"/Documents","free_bytes":null,"items":[
              {"dir":"/Documents/Take 1.sc","title":"Take 1","created_at":"2026-12-01T10:47:00-08:00",
               "state":"recovered","duration_ns":30000000000,"edited_ns":0,"bytes":123456789,"has_camera":true,
               "modified_s":1764600000,
               "recovery":{"dropped":[{"track_id":"camera","reason":"unreadable"}],"notes":["fixed"]}}]}
            """
        let lib = try EngineJSON.decode(Library.self, from: json)
        let item = try #require(lib.items.first)
        #expect(
            item.state == .recovered && item.folderName == "Take 1.sc" && item.length_ns == 30_000_000_000)
        #expect(item.recovery?.dropped?.first?.track_id == "camera")
        #expect(try EngineJSON.decode(ProjectSummary?.self, from: "null") == nil)
        #expect(
            try EngineJSON.decode(LibraryRenameResult.self, from: #"{"dir":"/d/New.sc"}"#).dir == "/d/New.sc")
    }

    @Test func exportOptionsAndEstimate() throws {
        let options = """
            {"store":{"last_format":"mp4","per_format":{"mp4":\(MirrorRoundTripTests.exportSettings)},
                      "presets":[{"name":"Mine","settings":\(MirrorRoundTripTests.exportSettings)}]},
             "available":{"video":{"h264":{"best":true,"fast":true},"hevc":{"best":true,"fast":false}},"gifski":false},
             "recording_fps":60,"reference":{"w":1920,"h":1080},"ratio":[16,9],"default_dir":"/Documents"}
            """
        let o = try EngineJSON.decode(ExportOptions.self, from: options)
        #expect(o.store.presets.first?.settings.quality == .custom(crf: 23, kbps: 4000))
        #expect(o.available.video["hevc"]?.fast == false)
        #expect(try EngineJSON.decode(ExportStore.self, from: "{}") == ExportStore())

        let estimate = """
            {"canvas":{"w":1080,"h":1920},"fps":30,"frames":900,"duration_ns":30000000000,"file":"/o/Take.mp4",
             "bytes_low":1000,"bytes_high":2000,"seconds":12.5,"audio":true,"less_compatible":null,
             "too_large_for_fast":false,"size_preview":{"w":1080,"h":1920}}
            """
        #expect(try EngineJSON.decode(ExportEstimate.self, from: estimate).frames == 900)
    }

    @Test func fontsSilencesAndRecovery() throws {
        let fonts = """
            {"bundled":[{"name":"Inter","kind":"sans","default_weight":400,"weights":[100,900],
              "static_weights":[100,900],"italic":true,"variable":true,
              "faces":[{"file":"Inter.ttf","italic":false,"weights":[100,900]}]}],"system":[]}
            """
        #expect(try EngineJSON.decode(FontsResult.self, from: fonts).bundled.first?.variable == true)
        let silences = try EngineJSON.decode(
            Silences.self,
            from:
                #"{"ranges":[[1000,2000]],"removed_ns":1000,"duration_ns":5000,"threshold_db":-42.5,"suggested_db":-40}"#
        )
        #expect(silences.ranges == [TimeSpanNs(1000, 2000)])
        let recovery = try EngineJSON.decode(
            RecoveryReport.self,
            from: #"{"dir":"/d","outcome":"already_final","segments":2,"dropped_segments":["s1"],"notes":[]}"#
        )
        #expect(recovery.outcome == .alreadyFinal)
    }

    @Test func phoneProjectFile() throws {
        let json = """
            {"schema_version":1,"id":"01JABC","created_at":"2026-12-01T10:47:00-08:00","app_version":"0.1.0",
             "state":"finalized","title":"Imported video",
             "recording":{"clock":"mach_host","start_host_ns":100,"stop_host_ns":30000000100,"pauses":[],
               "screen":{"fps_requested":30,"resolution":"native","cursor":false,"click_highlight":false,
                 "segments":[{"id":"s0","track_id":"screen-000","start_rec_ns":0,"end_rec_ns":30000000000,
                   "start_reason":"record_start","end_reason":"record_stop","via":"system_picker",
                   "source":{"kind":"camera","device_id":"ios:import","device_name":"Imported video"},
                   "frame_px":{"w":1920,"h":1080},"content_px":{"x":0,"y":0,"w":1920,"h":1080}}]},
               "tracks":[{"id":"screen-000","kind":"screen","segment_id":"s0","file":"tracks/screen-000.mov",
                 "container":"mov_fragmented","codec":"hevc","first_sample_offset_ns":0,"duration_ns":30000000000,
                 "video":{"size_px":{"w":1920,"h":1080},"nominal_fps":30,"vfr":true,"keyframe_interval_s":1,
                   "color":{"primaries":"bt709","transfer":"bt709","matrix":"bt709","range":"limited"}},
                 "health":{"frames":900,"dropped":0,"writer_not_ready":0,"gaps":[]},"fragment_interval_s":1}],
               "system_audio":"off","ios":{"origin":"import","kind":"video"}},
             "camera_layout":{"overlays":[]},"edl":{"clips":[]},"audio_mix":{},"text":[],
             "output":{"canvas":\(MirrorRoundTripTests.canvas(MirrorRoundTripTests.backgrounds[0]))},
             "export_presets":{"last_format":"mp4","per_format":{},"named":[]},"fonts":[],
             "imported_from":{"device_id":"dev","project_id":"01JABC","rev":"ab12"}}
            """
        let p = try EngineJSON.decode(ProjectV1.self, from: json)
        #expect(p.recording.ios == IosProvenance(origin: "import", kind: "video"))
        #expect(p.imported_from?.rev == "ab12")
        #expect(
            p.recording.screen.segments.first?.source
                == .camera(device_id: "ios:import", device_name: "Imported video"))
    }
}
