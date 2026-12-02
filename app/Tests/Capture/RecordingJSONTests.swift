import Foundation
import Testing

@testable import SimpleCapture

/// The JSON of docs/FFI_RECORDING.md, decoded from and encoded to the contract's examples.
@Suite struct RecordingJSONTests {
    static func tree(_ json: String) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
    }

    @Test func beginSpecMatchesTheContract() throws {
        let contract = """
            {"title": null, "case": "two_cameras",
             "tracks": [
               {"id": "screen-000", "kind": "screen", "video": {"width": 1920, "height": 1080, "fps": 30}},
               {"id": "camera", "kind": "camera", "video": {"width": 1280, "height": 720, "fps": 30}},
               {"id": "mic", "kind": "mic", "audio": {"sample_rate": 48000, "channels": 1}}
             ],
             "device": {"id": "dev-1", "name": "Back Camera"}}
            """
        let spec = try RecordingJSON.decode(RecordingSpec.self, from: contract)
        #expect(spec.title == nil)
        #expect(spec.recordingCase == .twoCameras)
        #expect(spec.tracks.map(\.id) == ["screen-000", "camera", "mic"])
        #expect(spec.tracks[2].audio == RecordingAudioSpec(sampleRate: 48_000, channels: 1))
        #expect(spec.device == RecordingDevice(id: "dev-1", name: "Back Camera"))
        let encoded = try RecordingJSON.encode(spec)
        #expect(try Self.tree(encoded) == Self.tree(contract))
        #expect(encoded.contains("\"title\":null"))
    }

    @Test func synthesizedSpecUsesTheFixedIds() throws {
        let config = SyntheticCaptureSource().configuration
        let json = try RecordingJSON.encode(config.spec(title: "Take"))
        let t = try Self.tree(json)
        #expect(t["case"] as? String == "two_cameras")
        #expect(t["title"] as? String == "Take")
        let tracks = try #require(t["tracks"] as? [NSDictionary])
        #expect(tracks.compactMap { $0["id"] as? String } == ["screen-000", "camera", "mic"])
        #expect(tracks.compactMap { $0["kind"] as? String } == ["screen", "camera", "mic"])
    }

    @Test func casesAndKindsUseTheContractStrings() throws {
        #expect(RecordingCase.oneCamera.rawValue == "one_camera")
        #expect(RecordingCase.importScreenRecording.rawValue == "import_screen_recording")
        #expect(RecordingCase.importVideo.rawValue == "import_video")
        #expect(RecordingTrackKind.deviceAudio.rawValue == "device_audio")
    }

    @Test func beginReplyDecodes() throws {
        let reply = try RecordingJSON.decode(
            RecordingBeginReply.self,
            from: """
                {"id": "p1", "dir": "/abs/a.sc",
                 "files": {"screen-000": "/abs/a.sc/tracks/screen-000.mov", "mic": "/abs/a.sc/tracks/mic.mov"}}
                """)
        #expect(reply.id == "p1")
        #expect(reply.files["screen-000"] == "/abs/a.sc/tracks/screen-000.mov")
        #expect(reply.files.count == 2)
    }

    @Test func finishResultRoundTrips() throws {
        let contract = """
            {"t0_host_ns": 9123456789000123,
             "tracks": {"screen-000": {"first_sample_rec_ns": 0, "frames": 900, "dropped": 0},
                        "camera": {"first_sample_rec_ns": 4000000, "frames": 899, "dropped": 1},
                        "mic": {"first_sample_rec_ns": 1000000, "frames": 1440000, "dropped": 0}}}
            """
        let r = try RecordingJSON.decode(RecordingResult.self, from: contract)
        #expect(r.t0HostNs == 9_123_456_789_000_123)
        #expect(
            r.tracks["camera"] == RecordingTrackResult(firstSampleRecNs: 4_000_000, frames: 899, dropped: 1))
        let encoded = try RecordingJSON.encode(r)
        #expect(try Self.tree(encoded) == Self.tree(contract))
        #expect(encoded.contains("9123456789000123"))
    }

    @Test func summaryDecodes() throws {
        let s = try RecordingJSON.decode(
            RecordingSummary.self,
            from: """
                {"id": "p1", "dir": "/abs/a.sc", "duration_ns": 30000000000, "warnings": ["camera track unreadable: x"]}
                """)
        #expect(s.durationNs == 30_000_000_000)
        #expect(s.warnings == ["camera track unreadable: x"])
        let noWarnings = try RecordingJSON.decode(
            RecordingSummary.self, from: #"{"id": "p", "dir": "/d", "duration_ns": 1}"#)
        #expect(noWarnings.warnings.isEmpty)
    }

    @Test func addTracksSpecRoundTrips() throws {
        let contract = """
            {"t0_host_ns": 123456789000,
             "device": {"id": "f", "name": "Front Camera"},
             "tracks": [
               {"kind": "camera", "file": "/abs/tmp/camera.mov", "first_sample_rec_ns": 0, "frames": 300, "dropped": 0},
               {"kind": "mic", "file": "/abs/tmp/mic.mov", "first_sample_rec_ns": 0, "frames": 480000, "dropped": 0}
             ]}
            """
        let spec = try RecordingJSON.decode(AddTracksSpec.self, from: contract)
        #expect(spec.tracks.map(\.kind) == [.camera, .mic])
        #expect(spec.tracks[1].frames == 480_000)
        #expect(try Self.tree(RecordingJSON.encode(spec)) == Self.tree(contract))
    }
}
