import CoreMedia
import CoreVideo
import Foundation

/// Records the front camera and the microphone for "Add yourself afterward" (docs/PLAN.md D.7,
/// G.3 last bullet) into temporary files, for `add_tracks`.
///
/// One `RecordingClock` whose `t0` is the host time `T` at which the clip starts playing
/// (`AVPlayer.setRate(1, time: .zero, atHostTime: T)`), so a sample at host time `h` lands at
/// file time `h − T`: the clip's recording time. The source's main video track (the front
/// camera, or the synthetic picture in the simulator) becomes `camera`; its `mic` track becomes
/// `mic` (Rust renames it `mic-2` when the project already has one). Samples before `T` or after
/// the clip's end are dropped. Writers and counters live on the recorder's serial queue.
nonisolated final class AddYourselfRecorder: CaptureSink, @unchecked Sendable {
    static let cameraFileName = "camera.mov"
    static let micFileName = "mic.mov"

    let source: any CaptureSource
    let workDir: URL
    /// Records the microphone alone, for a voice-over.
    let voiceOnly: Bool
    let queue = DispatchQueue(label: "com.simplecapture.addyourself", qos: .userInitiated)

    private let lock = NSLock()
    private var clockValue = RecordingClock()
    private var endHostNs = Int64.max
    private var configurationValue: CaptureConfiguration?
    private var onInterrupted: (@Sendable (CaptureInterruption) -> Void)?
    private var cancelled = false

    // Queue-confined.
    private var cameraWriter: TrackWriter?
    private var micWriter: TrackWriter?
    private var accepting = false
    private var sourceDropped: [String: Int64] = [:]

    init(source: any CaptureSource, workDir: URL, voiceOnly: Bool = false) {
        self.voiceOnly = voiceOnly
        self.source = source
        self.workDir = workDir
    }

    var configuration: CaptureConfiguration? { lock.withLock { configurationValue } }
    var clock: RecordingClock { lock.withLock { clockValue } }

    func setInterruptionHandler(_ handler: (@Sendable (CaptureInterruption) -> Void)?) {
        lock.withLock { onInterrupted = handler }
    }

    /// Recording time now (0 before `T`).
    var elapsedNs: Int64 { clock.elapsedNs(atHostNs: HostTime.nowNs()) }

    /// Configures the source, creates the writers and starts delivery. Samples are dropped until
    /// `arm` sets `T`.
    func start() async throws {
        let config = try await source.prepare()
        try await stopIfCancelled()
        let main = voiceOnly ? nil : config.tracks.first { $0.id == RecordingTrackID.main }?.video
        if main == nil, !voiceOnly { throw CaptureError.message("The camera delivers no video.") }
        lock.withLock { configurationValue = config }
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        let camera = try main.map { v in
            try TrackWriter(
                url: workDir.appendingPathComponent(Self.cameraFileName),
                media: .video(width: v.width, height: v.height, fps: v.fps))
        }
        var mic: TrackWriter?
        if let a = config.tracks.first(where: { $0.id == RecordingTrackID.mic })?.audio {
            do {
                mic = try TrackWriter(
                    url: workDir.appendingPathComponent(Self.micFileName),
                    media: .audio(sampleRate: a.sampleRate, channels: a.channels))
            } catch {
                camera?.cancel()
                throw error
            }
        }
        if voiceOnly, mic == nil { throw CaptureError.message("The microphone delivers no sound.") }
        let micWriter = mic
        await onQueue {
            self.cameraWriter = camera
            self.micWriter = micWriter
            self.accepting = true
        }
        do {
            try await source.start(sink: self, queue: queue)
        } catch {
            await cancel()
            throw error
        }
        try await stopIfCancelled()
    }

    /// `cancel` during `start` cannot stop what has not started yet, so `start` checks.
    private func stopIfCancelled() async throws {
        guard lock.withLock({ cancelled }) else { return }
        await cancel()
        throw CancellationError()
    }

    /// Sets `t0 = T` (the clip's start host time) and the end of the clip, `T + duration`.
    func arm(t0HostNs: Int64, durationNs: Int64) {
        lock.withLock {
            clockValue.offerMainVideo(hostNs: t0HostNs)
            endHostNs = t0HostNs + max(durationNs, 0)
        }
    }

    /// The spec `finish` will return, before anything is known about the files.
    func draft() -> AddTracksSpec {
        let (t0, config) = lock.withLock { (clockValue.t0HostNs, configurationValue) }
        func track(_ kind: RecordingTrackKind, _ name: String) -> AddTracksTrack {
            AddTracksTrack(
                kind: kind, file: workDir.appendingPathComponent(name).path, firstSampleRecNs: 0, frames: 0,
                dropped: 0)
        }
        var tracks = voiceOnly ? [] : [track(.camera, Self.cameraFileName)]
        if config?.tracks.contains(where: { $0.id == RecordingTrackID.mic }) == true {
            tracks.append(track(.mic, Self.micFileName))
        }
        return AddTracksSpec(
            t0HostNs: t0 ?? 0, device: Self.device(config), tracks: tracks)
    }

    private static func device(_ config: CaptureConfiguration?) -> RecordingDevice {
        config?.device ?? RecordingDevice(id: "ios:front-camera", name: "Front Camera")
    }

    /// Stops at `stopHostNs` (never later than the clip's end), finishes the files and returns
    /// the `add_tracks` spec.
    func finish(stopHostNs: Int64) async throws -> AddTracksSpec {
        let (t0, config) = lock.withLock { () -> (Int64?, CaptureConfiguration?) in
            clockValue.stop(atHostNs: min(stopHostNs, endHostNs))
            return (clockValue.t0HostNs, configurationValue)
        }
        await source.endSession()
        let (camera, mic, dropped) = await onQueue { () -> (TrackWriter?, TrackWriter?, [String: Int64]) in
            self.accepting = false
            return (self.cameraWriter, self.micWriter, self.sourceDropped)
        }
        guard let t0, camera != nil || voiceOnly else {
            await cancel()
            throw CaptureError.message("The recording never started.")
        }
        var tracks: [AddTracksTrack] = []
        if let camera {
            let cam = try await finishOnQueue(camera)
            guard cam.frames > 0, let camFirst = cam.firstSampleRecNs else {
                await cancel()
                throw CaptureError.message("No video arrived from the camera.")
            }
            tracks.append(
                AddTracksTrack(
                    kind: .camera, file: cam.url.path, firstSampleRecNs: max(camFirst, 0),
                    frames: cam.frames, dropped: cam.dropped + (dropped[RecordingTrackID.main] ?? 0)))
        }
        var micDone: TrackWriter.Finished?
        if let mic { micDone = try? await finishOnQueue(mic) }
        if let m = micDone, m.frames > 0, let first = m.firstSampleRecNs {
            tracks.append(
                AddTracksTrack(
                    kind: .mic, file: m.url.path, firstSampleRecNs: max(first, 0), frames: m.frames,
                    dropped: m.dropped + (dropped[RecordingTrackID.mic] ?? 0)))
        }
        if tracks.isEmpty {
            await cancel()
            throw CaptureError.message("No sound arrived from the microphone.")
        }
        return AddTracksSpec(t0HostNs: t0, device: Self.device(config), tracks: tracks)
    }

    /// Stops delivery and throws the files away.
    func cancel() async {
        lock.withLock { cancelled = true }
        await onQueue {
            self.accepting = false
            self.cameraWriter?.cancel()
            self.micWriter?.cancel()
            self.cameraWriter = nil
            self.micWriter = nil
        }
        await source.endSession()
        try? FileManager.default.removeItem(at: workDir)
    }

    // MARK: CaptureSink (on `queue`)

    func captureVideo(_ pixelBuffer: CVPixelBuffer, trackID: String, hostNs: Int64) {
        guard accepting, trackID == RecordingTrackID.main, let w = cameraWriter else { return }
        let rec = lock.withLock { () -> Int64? in
            hostNs < endHostNs ? clockValue.recNs(hostNs: hostNs) : nil
        }
        guard let rec else { return }
        if case .failed = w.appendVideo(pixelBuffer, recNs: rec) {
            accepting = false
            let h = lock.withLock { onInterrupted }
            h?(.cameraNeeded("the camera video could not be saved"))
        }
    }

    func captureAudio(_ sampleBuffer: CMSampleBuffer, trackID: String, hostNs: Int64) {
        guard accepting, trackID == RecordingTrackID.mic, let w = micWriter,
            let asbd = SampleBuffers.asbd(of: sampleBuffer), asbd.mSampleRate > 0
        else { return }
        let frames = Int64(CMSampleBufferGetNumSamples(sampleBuffer))
        let dur = AudioGapFiller.framesToNs(frames, rate: Int64(asbd.mSampleRate.rounded()))
        let rec = lock.withLock { () -> Int64? in
            hostNs + dur <= endHostNs ? clockValue.audioRecNs(hostNs: hostNs, durationNs: dur) : nil
        }
        guard let rec else { return }
        if case .failed = w.appendAudio(sampleBuffer, recNs: rec) {
            w.cancel()
            micWriter = nil
        }
    }

    func captureDropped(trackID: String, count: Int) {
        guard accepting, clock.isStarted else { return }
        sourceDropped[trackID, default: 0] += Int64(count)
    }

    func captureInterrupted(_ interruption: CaptureInterruption) {
        let h = lock.withLock { onInterrupted }
        h?(interruption)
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
