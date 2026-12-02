import AVFoundation
import Foundation
import Testing

@testable import SimpleCapture

/// docs/PLAN.md M2.4: the recorder with the synthetic source and a fake Rust backend.
@Suite(.serialized) struct RecorderTests {
    static func smallSource() -> SyntheticCaptureSource {
        var o = SyntheticCaptureSource.Options()
        o.mainWidth = 320
        o.mainHeight = 180
        o.cameraSize = (192, 112)
        return SyntheticCaptureSource(options: o)
    }

    static func quietEnvironment() -> RecorderEnvironment {
        RecorderEnvironment(
            thermalState: { .nominal }, freeBytes: { _ in 10_000_000_000 }, checkIntervalMs: 50)
    }

    /// The synthetic main frames are presented on the grid `t0 + k × frameNs` (t0 is frame 0).
    /// The recorder keeps exactly the frames in `[t0, pause start)`, `[pause end, next pause
    /// start)` … `[last pause end, stop)`. Counting grid points per kept span is exact;
    /// `floor((stop − t0 − paused) / frameNs)` is not: each span rounds up on its own, so a take
    /// with one pause keeps up to two frames more than the floor of the summed length.
    static func gridFramesKept(clock: RecordingClock, frameNs: Int64) -> Int64 {
        guard let t0 = clock.t0HostNs, let stop = clock.stopHostNs else { return 0 }
        func ceilDiv(_ a: Int64, _ b: Int64) -> Int64 { a <= 0 ? -((-a) / b) : (a + b - 1) / b }
        func points(from a: Int64, to b: Int64) -> Int64 {
            guard b > a else { return 0 }
            return max(0, ceilDiv(b - t0, frameNs) - ceilDiv(max(a, t0) - t0, frameNs))
        }
        var total: Int64 = 0
        var from = t0
        for p in clock.pauses {
            total += points(from: from, to: p.startHostNs)
            from = max(from, p.endHostNs ?? stop)
        }
        return total + points(from: from, to: stop)
    }

    @Test func gridModelCountsEachSpanOnItsOwn() {
        var clock = RecordingClock()
        clock.offerMainVideo(hostNs: 1_000)
        // Spans of 2.1 and 2.1 frames: 3 + 3 grid points, though floor(4.2) = 4.
        clock.pause(atHostNs: 1_000 + 210)
        clock.resume(atHostNs: 1_000 + 500)
        clock.stop(atHostNs: 1_000 + 500 + 210)
        #expect(Self.gridFramesKept(clock: clock, frameNs: 100) == 6)
        var plain = RecordingClock()
        plain.offerMainVideo(hostNs: 0)
        plain.stop(atHostNs: 1_000)
        #expect(Self.gridFramesKept(clock: plain, frameNs: 100) == 10, "the frame at the stop is dropped")
    }

    @Test func recordsWithAPauseAndFinishes() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = FakeRecordingBackend(root: root)
        let log = EventLog()
        let source = Self.smallSource()
        let recorder = Recorder(
            source: source, backend: backend, title: "Pause test", environment: Self.quietEnvironment(),
            onEvent: { log.append($0) })
        #expect(recorder.state == .idle)

        try await recorder.start()
        #expect(recorder.state == .recording)
        try await Task.sleep(for: .seconds(1))
        recorder.pause()
        #expect(recorder.state == .paused)
        let frozen = recorder.elapsedNs
        try await Task.sleep(for: .seconds(1))
        #expect(recorder.elapsedNs == frozen, "elapsed time stands still while paused")
        recorder.resume()
        #expect(recorder.state == .recording)
        try await Task.sleep(for: .seconds(1))
        let summary = try await recorder.stop()

        #expect(recorder.state == .done(summary))
        #expect(log.states == [.starting, .recording, .paused, .recording, .finishing, .done(summary)])
        #expect(backend.calls == ["begin", "finish"])
        let spec = try #require(backend.spec)
        #expect(spec.title == "Pause test")
        #expect(spec.recordingCase == .twoCameras)
        #expect(spec.device?.id == "ios:synthetic")

        let clock = recorder.clock
        let t0 = try #require(clock.t0HostNs)
        let stop = try #require(clock.stopHostNs)
        let paused = clock.pausedBefore(stop)
        #expect(clock.pauses.count == 1)
        #expect(paused >= 900_000_000, "about one second paused: \(paused)")
        let expectedNs = stop - t0 - paused

        let result = try #require(backend.result)
        #expect(recorder.lastResult == result)
        #expect(result.t0HostNs == t0)
        #expect(
            Set(result.tracks.keys) == [RecordingTrackID.main, RecordingTrackID.camera, RecordingTrackID.mic])
        let main = try #require(result.tracks[RecordingTrackID.main])
        let camera = try #require(result.tracks[RecordingTrackID.camera])
        let mic = try #require(result.tracks[RecordingTrackID.mic])
        #expect(main.firstSampleRecNs == 0, "t0 is the first main frame")
        #expect(camera.firstSampleRecNs >= 0)
        #expect(mic.firstSampleRecNs >= 0)
        let frameNs = source.frameNs
        let gridFrames = Self.gridFramesKept(clock: clock, frameNs: frameNs)
        #expect(
            main.frames + main.dropped == gridFrames,
            "every grid frame outside the pause is written or counted dropped, and no other")
        #expect(main.frames > 30)
        #expect(mic.frames > 48_000)

        let dir = URL(fileURLWithPath: summary.dir).appendingPathComponent("tracks")
        let mainInfo = try await CaptureTestSupport.videoInfo(dir.appendingPathComponent("screen-000.mov"))
        #expect(mainInfo.codec == "hvc1")
        #expect(mainInfo.width == 320 && mainInfo.height == 180)
        let tolerance = Double(frameNs) * Double(1 + main.dropped) / 1e9 + 0.002
        #expect(
            abs(mainInfo.durationS - Double(expectedNs) / 1e9) <= tolerance,
            "main \(mainInfo.durationS) s, expected \(Double(expectedNs) / 1e9) s without the pause")
        #expect(mainInfo.durationS < Double(stop - t0) / 1e9 - 0.8, "the pause is not in the file")

        let camInfo = try await CaptureTestSupport.videoInfo(dir.appendingPathComponent("camera.mov"))
        #expect(camInfo.width == 192 && camInfo.height == 112)
        #expect(
            abs(camInfo.durationS - mainInfo.durationS) <= tolerance + Double(frameNs * camera.dropped) / 1e9)

        let micInfo = try await CaptureTestSupport.audioInfo(dir.appendingPathComponent("mic.mov"))
        #expect(micInfo.codec == "aac ")
        #expect(abs(micInfo.durationS - Double(expectedNs) / 1e9) <= 0.15, "mic \(micInfo.durationS) s")

        let first = try await CaptureTestSupport.decodedIndexes(
            dir.appendingPathComponent("screen-000.mov"), firstFrames: 2, fps: 30)
        #expect(first.first == 0, "the take starts with synthetic frame 0")
    }

    @Test func discardDeletesTheTake() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = FakeRecordingBackend(root: root)
        let log = EventLog()
        let recorder = Recorder(
            source: Self.smallSource(), backend: backend, environment: Self.quietEnvironment(),
            onEvent: { log.append($0) })
        try await recorder.start()
        let dir = try #require(recorder.projectDir)
        #expect(FileManager.default.fileExists(atPath: dir))
        try await Task.sleep(for: .milliseconds(500))
        try await recorder.discard()
        #expect(recorder.state == .idle)
        #expect(backend.discarded == [dir])
        #expect(!FileManager.default.fileExists(atPath: dir))
        #expect(log.states.last == .idle)
        #expect(recorder.projectDir == nil)
    }

    @Test func discardAfterDone() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = FakeRecordingBackend(root: root)
        let recorder = Recorder(
            source: Self.smallSource(), backend: backend, environment: Self.quietEnvironment())
        try await recorder.start()
        try await Task.sleep(for: .milliseconds(500))
        let summary = try await recorder.stop()
        try await recorder.discard()
        #expect(backend.calls == ["begin", "finish", "discard"])
        #expect(!FileManager.default.fileExists(atPath: summary.dir))
        #expect(recorder.state == .idle)
    }

    @Test func interruptionFinalizesTheTake() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = FakeRecordingBackend(root: root)
        let log = EventLog()
        let source = Self.smallSource()
        let recorder = Recorder(
            source: source, backend: backend, environment: Self.quietEnvironment(),
            onEvent: { log.append($0) })
        try await recorder.start()
        try await Task.sleep(for: .milliseconds(700))
        source.simulateInterruption()
        let done = try await CaptureTestSupport.waitUntil(timeout: .seconds(30)) {
            if case .done = recorder.state { return true }
            return false
        }
        #expect(done)
        #expect(recorder.stopMessage == "Recording stopped: the camera was needed elsewhere.")
        #expect(log.events.contains(.autoStopped(Recorder.interruptedMessage)))
        #expect(backend.calls == ["begin", "finish"])
        #expect((backend.result?.tracks[RecordingTrackID.main]?.frames ?? 0) > 0)
        let again = try await recorder.stop()
        #expect(recorder.state == .done(again), "a second stop returns the same take")
    }

    final class Thermal: @unchecked Sendable {
        private let lock = NSLock()
        private var value: ProcessInfo.ThermalState = .nominal
        var state: ProcessInfo.ThermalState {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    @Test func seriousHeatWarnsAndCriticalHeatStops() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = FakeRecordingBackend(root: root)
        let log = EventLog()
        let thermal = Thermal()
        let env = RecorderEnvironment(
            thermalState: { thermal.state }, freeBytes: { _ in 10_000_000_000 }, checkIntervalMs: 20)
        let recorder = Recorder(
            source: Self.smallSource(), backend: backend, environment: env, onEvent: { log.append($0) })
        try await recorder.start()
        thermal.state = .serious
        let warned = try await CaptureTestSupport.waitUntil {
            log.events.contains(.warning(Recorder.thermalWarning))
        }
        #expect(warned)
        #expect(recorder.state == .recording, "serious heat only warns")
        try await Task.sleep(for: .milliseconds(200))
        #expect(log.events.filter { $0 == .warning(Recorder.thermalWarning) }.count == 1, "warned once")
        thermal.state = .critical
        let done = try await CaptureTestSupport.waitUntil(timeout: .seconds(30)) {
            if case .done = recorder.state { return true }
            return false
        }
        #expect(done)
        #expect(recorder.stopMessage == Recorder.thermalStopMessage)
        #expect(backend.calls == ["begin", "finish"])
    }

    @Test func lowStorageStops() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = FakeRecordingBackend(root: root)
        let env = RecorderEnvironment(
            thermalState: { .nominal }, freeBytes: { _ in 400 * 1_000_000 }, checkIntervalMs: 20)
        let recorder = Recorder(source: Self.smallSource(), backend: backend, environment: env)
        try await recorder.start()
        let ended = try await CaptureTestSupport.waitUntil(timeout: .seconds(30)) { !recorder.state.isActive }
        #expect(ended)
        #expect(recorder.stopMessage == "Recording stopped: less than 500 MB of storage is left.")
        #expect(backend.calls.first == "begin")
    }

    @Test func aFailedBeginFailsTheRecorder() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = FakeRecordingBackend(root: root)
        backend.failBegin = true
        let recorder = Recorder(
            source: Self.smallSource(), backend: backend, environment: Self.quietEnvironment())
        await #expect(throws: CaptureError.self) { try await recorder.start() }
        guard case .failed(let text) = recorder.state else {
            Issue.record("state \(recorder.state)")
            return
        }
        #expect(text.contains("begin failed on purpose"))
        #expect(backend.calls == ["begin"])
    }

    @Test func stopOrPauseWhenIdleDoNothing() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let recorder = Recorder(
            source: Self.smallSource(), backend: FakeRecordingBackend(root: root),
            environment: Self.quietEnvironment())
        recorder.pause()
        recorder.resume()
        #expect(recorder.state == .idle)
        await #expect(throws: CaptureError.self) { try await recorder.stop() }
        #expect(recorder.state == .idle)
    }

    @Test func aRecorderStartsOnlyOnce() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let recorder = Recorder(
            source: Self.smallSource(), backend: FakeRecordingBackend(root: root),
            environment: Self.quietEnvironment())
        try await recorder.start()
        await #expect(throws: CaptureError.self) { try await recorder.start() }
        try await Task.sleep(for: .milliseconds(300))
        _ = try await recorder.stop()
    }

    @Test func discardAfterATakeWithNoVideoOnlyResets() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = FakeRecordingBackend(root: root)
        backend.failDiscardOfMissingDir = true
        let log = EventLog()
        let recorder = Recorder(
            source: SilentCaptureSource(), backend: backend, environment: Self.quietEnvironment(),
            onEvent: { log.append($0) })
        try await recorder.start()
        let dir = try #require(recorder.projectDir)
        try await Task.sleep(for: .milliseconds(200))
        await #expect(throws: CaptureError.self) { try await recorder.stop() }
        guard case .failed(let text) = recorder.state else {
            Issue.record("state \(recorder.state)")
            return
        }
        #expect(text == "Recording failed: no video arrived from the camera.")
        #expect(recorder.projectDir == nil, "the deleted take is forgotten")
        #expect(!FileManager.default.fileExists(atPath: dir))
        try await recorder.discard()
        #expect(recorder.state == .idle)
        #expect(backend.calls == ["begin", "discard"])
        #expect(log.states.last == .idle)
    }

    @Test func discardAfterAFailedStartOnlyResets() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = FakeRecordingBackend(root: root)
        backend.failDiscardOfMissingDir = true
        let recorder = Recorder(
            source: SilentCaptureSource(failStart: true), backend: backend,
            environment: Self.quietEnvironment())
        await #expect(throws: CaptureError.self) { try await recorder.start() }
        guard case .failed = recorder.state else {
            Issue.record("state \(recorder.state)")
            return
        }
        #expect(recorder.projectDir == nil)
        try await recorder.discard()
        #expect(recorder.state == .idle)
        #expect(backend.calls == ["begin", "discard"])
    }

    @Test func goingToTheBackgroundStopsWithoutTheInterruptionMessage() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = FakeRecordingBackend(root: root)
        let log = EventLog()
        let source = Self.smallSource()
        let recorder = Recorder(
            source: source, backend: backend, environment: Self.quietEnvironment(),
            onEvent: { log.append($0) })
        try await recorder.start()
        try await Task.sleep(for: .milliseconds(700))
        source.simulateInterruption(.appInBackground)
        let done = try await CaptureTestSupport.waitUntil(timeout: .seconds(30)) {
            if case .done = recorder.state { return true }
            return false
        }
        #expect(done)
        #expect(recorder.stopMessage == nil)
        #expect(!log.events.contains { if case .autoStopped = $0 { true } else { false } })
        #expect(backend.calls == ["begin", "finish"])
        #expect((backend.result?.tracks[RecordingTrackID.main]?.frames ?? 0) > 0)
    }
}
