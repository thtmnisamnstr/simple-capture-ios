import Foundation
import Testing

@testable import SimpleCapture

/// `capture.json` against the desktop contract (`sc_core::remote_capture::CaptureManifest`, golden
/// fixture crates/core/tests/fixtures/capture_v1.json, copied to Tests/Capture/Fixtures) and the
/// capture folder the backend writes (iOS ADR-070).
@Suite struct CaptureFolderBackendTests {
    static let ms: Int64 = 1_000_000

    static func golden() throws -> Data {
        let url = try #require(
            Bundle(for: MirrorBundleToken.self).url(forResource: "capture_v1", withExtension: "json"),
            "capture_v1.json is not in the test bundle")
        return try Data(contentsOf: url)
    }

    /// The value `crates/core/src/remote_capture/tests.rs` `golden()` builds.
    static let expected = CaptureManifest(
        v: 1, session: "5f1c2a9e0b7d4c31", mac_device_id: "8d0f6c1e-2b7a-4e55-9c3d-6a1b2c3d4e5f",
        start_mac_ns: 1_000_000_000_000, stop_mac_ns: 1_093_500_000_000,
        pauses_mac: [[1_020_000_000_000, 1_025_000_000_000], [1_050_000_000_000, 1_052_500_000_000]],
        device: CaptureDevice(
            name: "iPhone", model: "iPhone16,1", id: "3c9e7b2a-1f4d-4a8e-b6c5-0d2e4f6a8b1c"),
        tracks: [
            CaptureTrack(
                kind: .camera, file: "tracks/camera.mov", codec: "hevc", first_sample_rec_ns: 12 * ms,
                duration_ns: 93_488 * ms, video: CaptureVideo(width: 1920, height: 1080, fps: 30),
                health: CaptureHealth(frames: 2580, dropped: 1)),
            CaptureTrack(
                kind: .mic, file: "tracks/mic.m4a", codec: "aac", first_sample_rec_ns: 3 * ms,
                duration_ns: 93_497 * ms, audio: CaptureAudio(sample_rate: 48_000, channels: 1),
                health: CaptureHealth(frames: 4031, dropped: 0)),
        ],
        applied: [
            CaptureAppliedSync(at_phone_ns: 6_999_950_000_000, at_mac_ns: 999_950_000_000, slope: 0.99996),
            CaptureAppliedSync(
                at_phone_ns: 7_045_000_000_000, at_mac_ns: 1_044_998_200_000, slope: 0.9999582),
        ],
        ended: "stopped")

    @Test func theGoldenCaptureDecodesToTheContractValue() throws {
        let m = try EngineJSON.decode(CaptureManifest.self, from: try Self.golden(), strict: true)
        #expect(m == Self.expected)
    }

    @Test func theGoldenCaptureRoundTrips() throws {
        let diff = try MirrorCheck.roundTrip(CaptureManifest.self, try Self.golden())
        #expect(diff == nil, "\(diff ?? "")")
        let written = try EngineJSON.encoder().encode(Self.expected)
        #expect(
            MirrorCheck.difference(try MirrorCheck.tree(try Self.golden()), try MirrorCheck.tree(written))
                == nil)
    }

    @Test func unknownFieldsSurviveAndOptionalOnesMayBeMissing() throws {
        guard case .object(var o) = try MirrorCheck.tree(try Self.golden()) else {
            Issue.record("the golden capture is not an object")
            return
        }
        o["future"] = .int(1)
        o["stop_mac_ns"] = nil
        o["pauses_mac"] = nil
        o["applied"] = nil
        let data = try EngineJSON.encoder().encode(JSONValue.object(o))
        let m = try EngineJSON.decode(CaptureManifest.self, from: data)
        #expect(m.stop_mac_ns == nil && m.pauses_mac.isEmpty && m.applied.isEmpty)
        #expect(m.extra["future"] == .int(1))
        let again = try MirrorCheck.tree(try EngineJSON.encoder().encode(m))
        guard case .object(let back) = again else { return }
        #expect(back["future"] == .int(1))
        #expect(back["stop_mac_ns"] == nil)
        #expect(throws: (any Error).self) {
            try EngineJSON.decode(CaptureManifest.self, from: data, strict: true)
        }
    }

    @Test func theLiveMappingInvertsAsTheMacReadsIt() {
        // CaptureManifest::live_phone_of_mac: the last segment whose at_mac_ns ≤ mac.
        var tb = LinkedTimebase()
        tb.apply(
            LinkedClockModel(anchorMacNs: 1_000_000_000_000, offsetNs: 6_000_000_000_000, skewPpm: 40),
            atPhoneNs: 6_999_950_000_000)
        tb.apply(
            LinkedClockModel(anchorMacNs: 1_030_000_000_000, offsetNs: 6_000_001_000_000, skewPpm: 41.8),
            atPhoneNs: 7_045_000_000_000)
        for seg in tb.segments {
            let h = seg.at_phone_ns + 1_000_000_000
            let mac = tb.macNs(phoneNs: h)!
            let owner = tb.segments.last { $0.at_mac_ns <= mac }!
            let back = owner.at_phone_ns + Int64((Double(mac - owner.at_mac_ns) / owner.slope).rounded())
            #expect(abs(back - h) <= 1)
        }
    }

    // MARK: The backend

    static let device = CaptureDevice(
        name: "iPhone", model: "iPhone16,1", id: "3c9e7b2a-1f4d-4a8e-b6c5-0d2e4f6a8b1c")

    static func spec(video: Int = 1, audio: Int = 1) -> RecordingSpec {
        var tracks: [RecordingTrackSpec] = []
        for i in 0..<video {
            tracks.append(
                RecordingTrackSpec(
                    id: i == 0 ? RecordingTrackID.main : "camera", kind: .camera,
                    video: RecordingVideoSpec(width: 1920, height: 1080, fps: 30), audio: nil))
        }
        for _ in 0..<audio {
            tracks.append(
                RecordingTrackSpec(
                    id: RecordingTrackID.mic, kind: .mic, video: nil,
                    audio: RecordingAudioSpec(sampleRate: 48_000, channels: 1)))
        }
        return RecordingSpec(title: nil, recordingCase: .oneCamera, tracks: tracks, device: nil)
    }

    /// The result that the golden capture's take would have produced.
    static let goldenResult = LinkedRecordingResult(
        startMacNs: expected.start_mac_ns, stopMacNs: expected.stop_mac_ns, pausesMac: expected.pauses_mac,
        applied: expected.applied, ended: "stopped",
        tracks: [
            RecordingTrackID.main: LinkedTrackResult(
                firstSampleRecNs: 12 * ms, durationNs: 93_488 * ms, frames: 2580, dropped: 1),
            RecordingTrackID.mic: LinkedTrackResult(
                firstSampleRecNs: 3 * ms, durationNs: 93_497 * ms, frames: 4031, dropped: 0),
        ])

    @Test func theBackendWritesTheGoldenShape() throws {
        let m = CaptureFolderBackend.manifest(
            spec: Self.spec(), result: Self.goldenResult, session: Self.expected.session,
            macDeviceID: Self.expected.mac_device_id, device: Self.device)
        var golden = Self.expected
        golden.tracks[1].file = CaptureFolderBackend.micFile
        #expect(m == golden, "the same capture, with the microphone in a QuickTime file")
    }

    @Test func beginMakesTheFolderAndFinishWritesTheManifestLast() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = CaptureFolderBackend(
            root: root, session: Self.expected.session, macDeviceID: Self.expected.mac_device_id,
            device: Self.device)
        let reply = try RecordingJSON.decode(
            RecordingBeginReply.self,
            from: try await backend.begin(specJSON: RecordingJSON.encode(Self.spec())))
        #expect(reply.dir == root.appendingPathComponent(Self.expected.session).path)
        #expect(
            reply.files[RecordingTrackID.main]
                == backend.folder.appendingPathComponent("tracks/camera.mov").path)
        #expect(
            reply.files[RecordingTrackID.mic] == backend.folder.appendingPathComponent("tracks/mic.mov").path)
        let manifestURL = backend.folder.appendingPathComponent("capture.json")
        #expect(!FileManager.default.fileExists(atPath: manifestURL.path))
        for path in reply.files.values { try Data("x".utf8).write(to: URL(fileURLWithPath: path)) }

        var result = Self.goldenResult
        result.tracks[RecordingTrackID.main] = nil
        let summary = try RecordingJSON.decode(
            RecordingSummary.self,
            from: try await backend.finish(dir: reply.dir, resultJSON: RecordingJSON.encode(result)))
        #expect(summary.id == Self.expected.session)
        #expect(summary.durationNs == 93_500 * Self.ms)
        let m = try EngineJSON.decode(
            CaptureManifest.self, from: try Data(contentsOf: manifestURL), strict: true)
        #expect(m.tracks.map(\.kind) == [.mic])
        #expect(
            !FileManager.default.fileExists(atPath: reply.files[RecordingTrackID.main]!),
            "a track with nothing in it is not left behind")

        try await backend.discard(dir: reply.dir)
        #expect(!FileManager.default.fileExists(atPath: reply.dir))
    }

    @Test func beginRefusesWhatACaptureCannotHold() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let ok = CaptureFolderBackend(root: root, session: "abc-1_2", macDeviceID: "m", device: Self.device)
        for spec in [Self.spec(video: 2), Self.spec(video: 0, audio: 0)] {
            await #expect(throws: CaptureError.self) {
                try await ok.begin(specJSON: RecordingJSON.encode(spec))
            }
        }
        for bad in ["", "../x", "a/b", ".hidden", String(repeating: "a", count: 65)] {
            let b = CaptureFolderBackend(root: root, session: bad, macDeviceID: "m", device: Self.device)
            await #expect(throws: CaptureError.self) {
                try await b.begin(specJSON: RecordingJSON.encode(Self.spec()))
            }
        }
        _ = try await ok.begin(specJSON: RecordingJSON.encode(Self.spec(video: 0)))
        await #expect(throws: CaptureError.self, "a session's folder is never reused") {
            try await ok.begin(specJSON: RecordingJSON.encode(Self.spec(video: 0)))
        }
        #expect(MicCaptureSource.configuration.tracks.map(\.id) == [RecordingTrackID.mic])
        #expect(MicCaptureSource.configuration.videoTracks.isEmpty)
    }
}
