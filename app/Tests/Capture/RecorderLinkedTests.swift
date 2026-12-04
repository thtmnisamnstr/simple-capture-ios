import AVFoundation
import Foundation
import Testing

@testable import SimpleCapture

/// The synthetic source with its microphone only, as `MicCaptureSource` declares it: video frames
/// still arrive but no track takes them.
final class SyntheticMicSource: CaptureSource, @unchecked Sendable {
    let inner: SyntheticCaptureSource

    init() {
        var o = SyntheticCaptureSource.Options()
        o.mainWidth = 64
        o.mainHeight = 36
        o.cameraSize = nil
        o.fps = 10
        inner = SyntheticCaptureSource(options: o)
    }

    var hardwareCost: Double { 0 }

    func prepare() async throws -> CaptureConfiguration {
        var config = try await inner.prepare()
        config.tracks = config.tracks.filter { $0.audio != nil }
        return config
    }

    func start(sink: any CaptureSink, queue: DispatchQueue) async throws {
        try await inner.start(sink: sink, queue: queue)
    }

    func stop() async { await inner.stop() }

    func simulateInterruption(_ interruption: CaptureInterruption) {
        inner.simulateInterruption(interruption)
    }
}

/// iOS ADR-070: the recorder's linked timebase (a capture for a Mac) with the synthetic sources
/// and the real capture-folder backend.
@Suite(.serialized) struct RecorderLinkedTests {
    static let device = CaptureDevice(name: "Test iPhone", model: "iPhone16,1", id: "phone-1")
    /// Mac host time is phone host time − 5 s.
    static let gap: Int64 = 5_000_000_000

    static func model() -> LinkedClockModel {
        LinkedClockModel(anchorMacNs: HostTime.nowNs() - gap, offsetNs: gap, skewPpm: 0)
    }

    static func macNow() -> Int64 { HostTime.nowNs() - gap }

    static func backend(_ root: URL, session: String = "s1") -> CaptureFolderBackend {
        CaptureFolderBackend(root: root, session: session, macDeviceID: "mac-1", device: device)
    }

    static func manifest(_ backend: CaptureFolderBackend) throws -> CaptureManifest {
        let data = try Data(contentsOf: backend.folder.appendingPathComponent(CaptureManifest.fileName))
        return try EngineJSON.decode(CaptureManifest.self, from: data, strict: true)
    }

    static func waitDone(_ recorder: Recorder) async throws -> Bool {
        try await CaptureTestSupport.waitUntil(timeout: .seconds(30)) {
            if case .done = recorder.state { return true }
            return false
        }
    }

    @Test func aMicOnlyCaptureKeepsRecordingInTheBackgroundAndKeepsPausesAsGaps() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = Self.backend(root)
        let log = EventLog()
        let source = SyntheticMicSource()
        let recorder = Recorder(
            source: source, backend: backend, environment: RecorderTests.quietEnvironment(),
            timebase: .linked(LinkedRecordingClock()), onEvent: { log.append($0) })

        try await recorder.start()
        #expect(recorder.state == .recording)
        #expect(recorder.sync(Self.model()))
        try await Task.sleep(for: .milliseconds(200))
        let start = Self.macNow()
        recorder.start(atMac: start)
        try await Task.sleep(for: .milliseconds(500))
        source.simulateInterruption(.appInBackground)
        try await Task.sleep(for: .milliseconds(300))
        #expect(recorder.state == .recording, "the app going to the background does not stop the microphone")
        let pauseAt = Self.macNow()
        recorder.pause(atMac: pauseAt)
        #expect(recorder.state == .paused)
        recorder.pause()
        recorder.resume()
        #expect(recorder.state == .paused, "the phone's own pause and resume do nothing in a linked take")
        try await Task.sleep(for: .milliseconds(600))
        let resumeAt = Self.macNow()
        recorder.resume(atMac: resumeAt)
        recorder.pause(atMac: pauseAt)
        #expect(recorder.state == .recording, "a replayed pause is ignored")
        try await Task.sleep(for: .milliseconds(500))
        let stopAt = Self.macNow()
        let summary = try await recorder.stop(atMac: stopAt, ended: "stopped")

        #expect(recorder.state == .done(summary))
        #expect(recorder.ended == "stopped")
        #expect(log.states == [.starting, .recording, .paused, .recording, .finishing, .done(summary)])
        #expect(summary.dir == backend.folder.path)
        #expect(summary.durationNs == stopAt - start)

        let m = try Self.manifest(backend)
        #expect(m.v == 1 && m.session == "s1" && m.mac_device_id == "mac-1" && m.device == Self.device)
        #expect(m.start_mac_ns == start && m.stop_mac_ns == stopAt)
        #expect(m.pauses_mac == [[pauseAt, resumeAt]])
        #expect(m.applied.count == 1)
        #expect(m.ended == "stopped")
        #expect(m.tracks.count == 1)
        let mic = try #require(m.tracks.first)
        #expect(mic.kind == .mic && mic.file == "tracks/mic.mov" && mic.codec == "aac")
        #expect(mic.audio?.sample_rate == 48_000 && mic.audio?.channels == 1 && mic.video == nil)
        #expect(mic.first_sample_rec_ns >= 0 && mic.first_sample_rec_ns < 150_000_000)
        #expect(mic.health.frames > 48_000)
        let span = Double(stopAt - start) / 1e9
        let ends = Double(mic.first_sample_rec_ns + mic.duration_ns) / 1e9
        #expect(abs(ends - span) <= 0.15, "the pause stays in the file as a gap: ends \(ends) s of \(span) s")

        let files = try FileManager.default.contentsOfDirectory(
            atPath: backend.folder.appendingPathComponent("tracks").path)
        #expect(files == ["mic.mov"])
        let info = try await CaptureTestSupport.audioInfo(
            backend.folder.appendingPathComponent("tracks/mic.mov"))
        #expect(info.codec == "aac ")
        #expect(
            abs(info.durationS - ends) <= 0.05,
            "file time is recording time, pause included: \(info.durationS) s")
        #expect(info.durationS > span - 0.6 - 0.15, "the 0.6 s pause is not cut out")
    }

    @Test func aLinkedCameraEndsWhenTheAppGoesToTheBackground() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = Self.backend(root)
        var o = SyntheticCaptureSource.Options()
        o.mainWidth = 320
        o.mainHeight = 180
        o.cameraSize = nil
        let source = SyntheticCaptureSource(options: o)
        let recorder = Recorder(
            source: source, backend: backend, environment: RecorderTests.quietEnvironment(),
            timebase: .linked(LinkedRecordingClock()))
        try await recorder.start()
        recorder.sync(Self.model())
        recorder.start(atMac: Self.macNow())
        try await Task.sleep(for: .milliseconds(700))
        source.simulateInterruption(.appInBackground)
        #expect(try await Self.waitDone(recorder))
        #expect(recorder.ended == "interrupted:locked")
        #expect(recorder.stopMessage == Recorder.interruptedMessage)

        let m = try Self.manifest(backend)
        #expect(m.ended == "interrupted:locked")
        #expect(m.tracks.map(\.kind) == [.camera, .mic])
        let cam = try #require(m.tracks.first)
        #expect(cam.file == "tracks/camera.mov" && cam.codec == "hevc")
        #expect(cam.video == CaptureVideo(width: 320, height: 180, fps: 30))
        #expect(cam.health.frames > 0)
        let info = try await CaptureTestSupport.videoInfo(
            backend.folder.appendingPathComponent("tracks/camera.mov"))
        #expect(info.codec == "hvc1" && info.width == 320)
    }

    @Test func anInterruptedMicEndsTheTakeWithTheReason() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = Self.backend(root)
        let source = SyntheticMicSource()
        let recorder = Recorder(
            source: source, backend: backend, environment: RecorderTests.quietEnvironment(),
            timebase: .linked(LinkedRecordingClock()))
        try await recorder.start()
        recorder.sync(Self.model())
        recorder.start(atMac: Self.macNow())
        try await Task.sleep(for: .milliseconds(500))
        source.simulateInterruption(.cameraNeeded("call"))
        #expect(try await Self.waitDone(recorder))
        #expect(recorder.stopMessage == Recorder.micInterruptedMessage)
        #expect(try Self.manifest(backend).ended == "interrupted:call")
        #expect(try Self.manifest(backend).tracks.count == 1)
    }

    @Test func aTakeTheMacNeverStartedIsDiscarded() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = Self.backend(root)
        let recorder = Recorder(
            source: SyntheticMicSource(), backend: backend, environment: RecorderTests.quietEnvironment(),
            timebase: .linked(LinkedRecordingClock()))
        try await recorder.start()
        recorder.sync(Self.model())
        try await Task.sleep(for: .milliseconds(300))
        await #expect(throws: CaptureError.self) { try await recorder.stop() }
        #expect(recorder.state == .failed("Recording failed: nothing was recorded."))
        #expect(recorder.ended == "user")
        #expect(!FileManager.default.fileExists(atPath: backend.folder.path))
    }

    @Test func aLocalRecorderIgnoresLinkedCommands() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let recorder = Recorder(
            source: SilentCaptureSource(), backend: FakeRecordingBackend(root: root),
            environment: RecorderTests.quietEnvironment())
        #expect(!recorder.isLinked)
        #expect(!recorder.sync(Self.model()))
        try await recorder.start()
        recorder.pause(atMac: Self.macNow())
        #expect(recorder.state == .recording)
        #expect(recorder.linkedClock == nil)
        try await recorder.discard()
    }
}
