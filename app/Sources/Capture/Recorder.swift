import CoreMedia
import CoreVideo
import Foundation

/// The Rust recording calls (`Engine.recording_begin`, `recording_finish`, `recording_discard`),
/// behind a protocol so the recorder can be tested without the FFI. JSON shapes are in
/// docs/FFI_RECORDING.md.
nonisolated protocol RecordingBackend: Sendable {
    func begin(specJSON: String) async throws -> String
    func finish(dir: String, resultJSON: String) async throws -> String
    func discard(dir: String) async throws
}

/// Device conditions the recorder watches while recording (D.6). Replaceable in tests.
nonisolated struct RecorderEnvironment: Sendable {
    var thermalState: @Sendable () -> ProcessInfo.ThermalState
    /// Bytes available for the folder at `url`, or nil when unknown.
    var freeBytes: @Sendable (_ url: URL) -> Int64?
    /// How often thermal state and free space are checked.
    var checkIntervalMs: Int

    static let live = RecorderEnvironment(
        thermalState: { ProcessInfo.processInfo.thermalState },
        freeBytes: { url in
            let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            return values?.volumeAvailableCapacityForImportantUsage
        },
        checkIntervalMs: 1000)
}

/// Records one take: owns the `RecordingClock`, one `TrackWriter` per track and a
/// `CaptureSource` (docs/PLAN.md D.7, G.3).
///
/// Sink callbacks, writers and the per-track counters live on one serial queue. `state`, the
/// clock and the messages are guarded by a lock so the UI can read them from any thread.
/// Events are delivered on the recorder's queue; the UI hops to the main actor.
nonisolated final class Recorder: CaptureSink, @unchecked Sendable {
    enum State: Equatable, Sendable {
        case idle
        case starting
        case recording
        case paused
        case finishing
        case done(RecordingSummary)
        case failed(String)

        var isActive: Bool {
            switch self {
            case .starting, .recording, .paused, .finishing: true
            default: false
            }
        }
    }

    enum Event: Equatable, Sendable {
        case state(State)
        /// Shown while recording continues (thermal `.serious`).
        case warning(String)
        /// The recorder stopped the take by itself; the take is finalized up to that point.
        case autoStopped(String)
    }

    static let interruptedMessage = "Recording stopped: the camera was needed elsewhere."
    static let thermalWarning = "Your device is getting hot. Recording stops if it gets hotter."
    static let thermalStopMessage = "Recording stopped: your device got too hot."
    static let lowSpaceMessage = "Recording stopped: less than 500 MB of storage is left."
    static let writeFailedMessage = "Recording stopped: the video could not be saved."
    static let minimumFreeBytes: Int64 = 500 * 1_000_000

    let source: any CaptureSource
    let backend: any RecordingBackend
    let title: String?
    let environment: RecorderEnvironment
    let queue = DispatchQueue(label: "com.simplecapture.recorder", qos: .userInitiated)

    private let lock = NSLock()
    private var stateValue: State = .idle
    private var clockValue = RecordingClock()
    private var stopTask: Task<RecordingSummary, any Error>?
    private var autoStopMessage: String?
    private var thermalWarned = false
    private var onEvent: (@Sendable (Event) -> Void)?
    private var tapValue: (any CaptureSink)?
    private var dirValue: String?
    private var lastResultValue: RecordingResult?

    // Queue-confined.
    private var reply: RecordingBeginReply?
    private var configuration: CaptureConfiguration?
    private var writers: [String: TrackWriter] = [:]
    private var sourceDropped: [String: Int64] = [:]
    private var monitor: (any DispatchSourceTimer)?
    private var acceptingSamples = false

    init(
        source: any CaptureSource, backend: any RecordingBackend, title: String? = nil,
        environment: RecorderEnvironment = .live, onEvent: (@Sendable (Event) -> Void)? = nil
    ) {
        self.source = source
        self.backend = backend
        self.title = title
        self.environment = environment
        self.onEvent = onEvent
    }

    // MARK: Observable state

    var state: State { lock.withLock { stateValue } }

    var clock: RecordingClock { lock.withLock { clockValue } }

    /// Recording time shown to the user: frozen while paused.
    var elapsedNs: Int64 {
        let c = clock
        return c.elapsedNs(atHostNs: HostTime.nowNs())
    }

    /// The message of the last automatic stop (interruption, heat, storage), if any.
    var stopMessage: String? { lock.withLock { autoStopMessage } }

    /// The take folder once `recording_begin` returned.
    var projectDir: String? { lock.withLock { dirValue } }

    /// The JSON sent to `recording_finish`, once the take is done.
    var lastResult: RecordingResult? { lock.withLock { lastResultValue } }

    func setEventHandler(_ handler: (@Sendable (Event) -> Void)?) {
        lock.withLock { onEvent = handler }
    }

    /// A sink that sees every video frame and audio buffer the source delivers, before the clock
    /// judges it (the Record screen's preview and level meter). Called on the recorder's queue;
    /// it must not block.
    func setTap(_ tap: (any CaptureSink)?) {
        lock.withLock { tapValue = tap }
    }

    private var tap: (any CaptureSink)? { lock.withLock { tapValue } }

    private func emit(_ e: Event) {
        let h = lock.withLock { onEvent }
        h?(e)
    }

    private func setState(_ s: State) {
        lock.withLock { stateValue = s }
        emit(.state(s))
    }

    // MARK: Start

    func start() async throws {
        try lock.withLock {
            guard case .idle = stateValue else {
                throw CaptureError.message("the recorder can start only once")
            }
            stateValue = .starting
        }
        emit(.state(.starting))
        var begun: RecordingBeginReply?
        do {
            let config = try await source.prepare()
            guard config.tracks.contains(where: { $0.id == RecordingTrackID.main && $0.video != nil }) else {
                throw CaptureError.message("the source has no main video track")
            }
            let specJSON = try RecordingJSON.encode(config.spec(title: title))
            let reply = try RecordingJSON.decode(
                RecordingBeginReply.self, from: try await backend.begin(specJSON: specJSON))
            begun = reply
            lock.withLock { dirValue = reply.dir }
            let writers = try Self.makeWriters(config: config, reply: reply)
            await onQueue {
                self.reply = reply
                self.configuration = config
                self.writers = writers
                self.acceptingSamples = true
            }
            try await source.start(sink: self, queue: queue)
            await onQueue { self.startMonitor() }
            setState(.recording)
        } catch {
            await onQueue {
                self.acceptingSamples = false
                for w in self.writers.values { w.cancel() }
                self.writers = [:]
            }
            await source.stop()
            if let begun, (try? await backend.discard(dir: begun.dir)) != nil { await forgetTake() }
            let text = "Recording could not start: \(error.localizedDescription)"
            setState(.failed(text))
            throw error
        }
    }

    private static func makeWriters(config: CaptureConfiguration, reply: RecordingBeginReply) throws
        -> [String: TrackWriter]
    {
        var out: [String: TrackWriter] = [:]
        do {
            for t in config.tracks {
                guard let path = reply.files[t.id] else {
                    throw CaptureError.message("recording_begin returned no file for track \(t.id)")
                }
                let url = URL(fileURLWithPath: path)
                if let v = t.video {
                    out[t.id] = try TrackWriter(
                        url: url, media: .video(width: v.width, height: v.height, fps: v.fps))
                } else if let a = t.audio {
                    out[t.id] = try TrackWriter(
                        url: url, media: .audio(sampleRate: a.sampleRate, channels: a.channels))
                }
            }
        } catch {
            for w in out.values { w.cancel() }
            throw error
        }
        return out
    }

    // MARK: Pause, resume

    /// Pause, resume and stop read the host clock while holding the lock that `captureVideo`
    /// and `captureAudio` take to judge a sample. A sample judged before the pause therefore has
    /// a host time before the pause start (a sample is delivered after it is presented), so no
    /// frame presented after the press slips in at the edge.
    func pause() {
        let changed = lock.withLock { () -> Bool in
            guard case .recording = stateValue else { return false }
            clockValue.pause(atHostNs: HostTime.nowNs())
            stateValue = .paused
            return true
        }
        if changed { emit(.state(.paused)) }
    }

    func resume() {
        let changed = lock.withLock { () -> Bool in
            guard case .paused = stateValue else { return false }
            clockValue.resume(atHostNs: HostTime.nowNs())
            stateValue = .recording
            return true
        }
        if changed { emit(.state(.recording)) }
    }

    // MARK: Stop

    /// Stops and finalizes the take. Calling it again (or while an automatic stop runs) waits
    /// for the same result.
    @discardableResult
    func stop() async throws -> RecordingSummary {
        try await stopTaskOrStart(message: nil).value
    }

    private func stopTaskOrStart(message: String?) throws -> Task<RecordingSummary, any Error> {
        try lock.withLock {
            if let stopTask { return stopTask }
            switch stateValue {
            case .recording, .paused: break
            default: throw CaptureError.message("not recording")
            }
            clockValue.stop(atHostNs: HostTime.nowNs())
            stateValue = .finishing
            if let message { autoStopMessage = message }
            let task = Task { try await self.finalize(message: message) }
            stopTask = task
            return task
        }
    }

    private func autoStop(_ message: String) {
        _ = try? stopTaskOrStart(message: message)
    }

    private func finalize(message: String?) async throws -> RecordingSummary {
        emit(.state(.finishing))
        if let message { emit(.autoStopped(message)) }
        await source.stop()
        let (writers, reply, dropped) = await onQueue {
            () -> ([String: TrackWriter], RecordingBeginReply?, [String: Int64]) in
            self.acceptingSamples = false
            self.monitor?.cancel()
            self.monitor = nil
            return (self.writers, self.reply, self.sourceDropped)
        }
        guard let reply else { throw fail("Recording failed: the take was never created.") }
        let t0 = clock.t0HostNs
        var finished: [String: TrackWriter.Finished] = [:]
        var writeErrors: [String] = []
        for (id, w) in writers.sorted(by: { $0.key < $1.key }) {
            do {
                finished[id] = try await finishOnQueue(w)
            } catch {
                writeErrors.append("\(id): \(error.localizedDescription)")
            }
        }
        if writers[RecordingTrackID.main] != nil, finished[RecordingTrackID.main] == nil {
            let why = writeErrors.joined(separator: "; ")
            throw fail("Recording could not be saved: \(why)")
        }
        guard let t0, let main = finished[RecordingTrackID.main], main.frames > 0 else {
            if (try? await backend.discard(dir: reply.dir)) != nil { await forgetTake() }
            throw fail("Recording failed: no video arrived from the camera.")
        }
        var tracks: [String: RecordingTrackResult] = [:]
        for (id, f) in finished {
            guard f.frames > 0, let first = f.firstSampleRecNs else { continue }
            tracks[id] = RecordingTrackResult(
                firstSampleRecNs: max(first, 0), frames: f.frames, dropped: f.dropped + (dropped[id] ?? 0))
        }
        let result = RecordingResult(t0HostNs: t0, tracks: tracks)
        do {
            let json = try await backend.finish(dir: reply.dir, resultJSON: try RecordingJSON.encode(result))
            var summary = try RecordingJSON.decode(RecordingSummary.self, from: json)
            summary.warnings.append(contentsOf: writeErrors)
            lock.withLock { lastResultValue = result }
            setState(.done(summary))
            return summary
        } catch {
            throw fail("Recording could not be saved: \(error.localizedDescription)")
        }
    }

    private func fail(_ text: String) -> CaptureError {
        setState(.failed(text))
        return CaptureError.message(text)
    }

    // MARK: Discard

    /// After the take folder was deleted: forget it, so a later `discard()` only resets state.
    private func forgetTake() async {
        lock.withLock {
            dirValue = nil
            lastResultValue = nil
        }
        await onQueue {
            self.reply = nil
            self.configuration = nil
            self.writers = [:]
        }
    }

    /// Throws the take away: stops if needed, then deletes the project through the backend.
    func discard() async throws {
        let s = state
        if s == .recording || s == .paused || s == .finishing {
            _ = try? await stop()
        }
        let dir = await onQueue { () -> String? in
            for w in self.writers.values { w.cancel() }
            self.acceptingSamples = false
            return self.reply?.dir
        }
        if let dir { try await backend.discard(dir: dir) }
        lock.withLock {
            stateValue = .idle
            stopTask = nil
            dirValue = nil
            lastResultValue = nil
            clockValue = RecordingClock()
        }
        await onQueue {
            self.reply = nil
            self.writers = [:]
            self.sourceDropped = [:]
        }
        emit(.state(.idle))
    }

    // MARK: CaptureSink (on `queue`)

    func captureVideo(_ pixelBuffer: CVPixelBuffer, trackID: String, hostNs: Int64) {
        tap?.captureVideo(pixelBuffer, trackID: trackID, hostNs: hostNs)
        guard acceptingSamples, let w = writers[trackID] else { return }
        let rec = lock.withLock { () -> Int64? in
            if trackID == RecordingTrackID.main { clockValue.offerMainVideo(hostNs: hostNs) }
            return clockValue.recNs(hostNs: hostNs)
        }
        guard let rec else { return }
        handle(w.appendVideo(pixelBuffer, recNs: rec), trackID: trackID)
    }

    func captureAudio(_ sampleBuffer: CMSampleBuffer, trackID: String, hostNs: Int64) {
        tap?.captureAudio(sampleBuffer, trackID: trackID, hostNs: hostNs)
        guard acceptingSamples, let w = writers[trackID],
            let asbd = SampleBuffers.asbd(of: sampleBuffer), asbd.mSampleRate > 0
        else { return }
        let frames = Int64(CMSampleBufferGetNumSamples(sampleBuffer))
        let dur = AudioGapFiller.framesToNs(frames, rate: Int64(asbd.mSampleRate.rounded()))
        let rec = lock.withLock { clockValue.audioRecNs(hostNs: hostNs, durationNs: dur) }
        guard let rec else { return }
        handle(w.appendAudio(sampleBuffer, recNs: rec), trackID: trackID)
    }

    func captureDropped(trackID: String, count: Int) {
        guard acceptingSamples, clock.isStarted else { return }
        sourceDropped[trackID, default: 0] += Int64(count)
    }

    func captureInterrupted(_ interruption: CaptureInterruption) {
        switch interruption {
        case .cameraNeeded: autoStop(Self.interruptedMessage)
        case .appInBackground: _ = try? stopTaskOrStart(message: nil)
        }
    }

    private func handle(_ r: TrackWriter.Append, trackID: String) {
        guard case .failed = r else { return }
        if trackID == RecordingTrackID.main {
            autoStop(Self.writeFailedMessage)
        } else {
            writers[trackID]?.cancel()
            writers[trackID] = nil
        }
    }

    // MARK: Device conditions (D.6)

    private func startMonitor() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        let ms = max(environment.checkIntervalMs, 10)
        t.schedule(deadline: .now(), repeating: .milliseconds(ms), leeway: .milliseconds(50))
        t.setEventHandler { [weak self] in self?.checkConditions() }
        monitor = t
        t.resume()
    }

    private func checkConditions() {
        guard acceptingSamples else { return }
        switch environment.thermalState() {
        case .critical:
            autoStop(Self.thermalStopMessage)
            return
        case .serious:
            let first = lock.withLock { () -> Bool in
                defer { thermalWarned = true }
                return !thermalWarned
            }
            if first { emit(.warning(Self.thermalWarning)) }
        default:
            break
        }
        if let dir = reply?.dir, let free = environment.freeBytes(URL(fileURLWithPath: dir)),
            free < Self.minimumFreeBytes
        {
            autoStop(Self.lowSpaceMessage)
        }
    }

    // MARK: Queue helpers

    private func onQueue<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { cont in
            queue.async { cont.resume(returning: body()) }
        }
    }

    private func finishOnQueue(_ w: TrackWriter) async throws -> TrackWriter.Finished {
        try await withCheckedThrowingContinuation { cont in
            queue.async { w.finish { cont.resume(with: $0) } }
        }
    }
}
