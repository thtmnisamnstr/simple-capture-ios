import AVFoundation
import CoreMedia
import Foundation

/// The microphone alone (a capture for a Mac in Mic mode, desktop ADR-086, iOS ADR-070): an
/// `AVCaptureSession` with one audio input and an `AVCaptureAudioDataOutput`, delivering LPCM to
/// the sink exactly as `CameraCaptureSource` delivers its microphone track. It records through the
/// app's audio session, which the caller sets up (and which keeps recording while the phone is
/// locked, with the `audio` background mode). Behaviour on a device is a ★ gate item.
nonisolated final class MicCaptureSource: NSObject, CaptureSource,
    AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable
{
    static let sampleRate = CameraCaptureSource.audioSampleRate

    /// The one track this source delivers.
    static let configuration = CaptureConfiguration(
        recordingCase: .oneCamera,
        tracks: [
            RecordingTrackSpec(
                id: RecordingTrackID.mic, kind: .mic, video: nil,
                audio: RecordingAudioSpec(sampleRate: sampleRate, channels: 1))
        ],
        device: nil)

    private let sessionQueue = DispatchQueue(label: "com.simplecapture.mic.session")
    private let lock = NSLock()
    private var sessionValue: AVCaptureSession?
    private var output: AVCaptureAudioDataOutput?
    private var device: RecordingDevice?
    private var sink: (any CaptureSink)?
    private var observers: [any NSObjectProtocol] = []

    var hardwareCost: Double { 0 }

    private var session: AVCaptureSession? { lock.withLock { sessionValue } }

    func prepare() async throws -> CaptureConfiguration {
        try await withCheckedThrowingContinuation {
            (cont: CheckedContinuation<CaptureConfiguration, any Error>) in
            sessionQueue.async { cont.resume(with: Result { try self.configure() }) }
        }
    }

    /// On the session queue.
    private func configure() throws -> CaptureConfiguration {
        if session == nil {
            guard let mic = AVCaptureDevice.default(for: .audio) else {
                throw CaptureError.message("No microphone is available.")
            }
            let session = AVCaptureSession()
            session.beginConfiguration()
            session.usesApplicationAudioSession = true
            session.automaticallyConfiguresApplicationAudioSession = false
            let input = try AVCaptureDeviceInput(device: mic)
            let out = AVCaptureAudioDataOutput()
            guard session.canAddInput(input), session.canAddOutput(out) else {
                session.commitConfiguration()
                throw CaptureError.message("The microphone could not be used.")
            }
            session.addInput(input)
            session.addOutput(out)
            session.commitConfiguration()
            lock.withLock {
                sessionValue = session
                output = out
                device = RecordingDevice(id: mic.uniqueID, name: mic.localizedName)
            }
        }
        var config = Self.configuration
        config.tracks[0].device = lock.withLock { device }
        return config
    }

    func start(sink: any CaptureSink, queue: DispatchQueue) async throws {
        _ = try await prepare()
        let out = lock.withLock { () -> AVCaptureAudioDataOutput? in
            self.sink = sink
            return output
        }
        out?.setSampleBufferDelegate(self, queue: queue)
        observeInterruptions()
        let running = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            sessionQueue.async {
                guard let session = self.session else { return cont.resume(returning: false) }
                if !session.isRunning { session.startRunning() }
                cont.resume(returning: session.isRunning)
            }
        }
        if !running { throw CaptureError.message("The microphone could not start.") }
    }

    /// Stops delivery and the session; a buffer already in the pipeline may still arrive while the
    /// session drains.
    func stop() async {
        try? await Task.sleep(for: .milliseconds(CameraCaptureSource.drainMilliseconds))
        let out = lock.withLock { () -> AVCaptureAudioDataOutput? in
            sink = nil
            return output
        }
        out?.setSampleBufferDelegate(nil, queue: nil)
        removeObservers()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                if let session = self.session, session.isRunning { session.stopRunning() }
                cont.resume()
            }
        }
    }

    // MARK: Interruptions

    private func observeInterruptions() {
        guard let session else { return }
        removeObservers()
        let center = NotificationCenter.default
        let tokens = [
            center.addObserver(
                forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil
            ) { [weak self] note in
                self?.interrupted(CameraCaptureSource.interruption(from: note.userInfo))
            },
            center.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
            ) { [weak self] _ in
                self?.interrupted(.cameraNeeded("runtime error"))
            },
        ]
        lock.withLock { observers = tokens }
    }

    private func removeObservers() {
        let tokens = lock.withLock { () -> [any NSObjectProtocol] in
            defer { observers = [] }
            return observers
        }
        for t in tokens { NotificationCenter.default.removeObserver(t) }
    }

    private func interrupted(_ interruption: CaptureInterruption) {
        guard let sink = lock.withLock({ sink }) else { return }
        sink.captureInterrupted(interruption)
    }

    // MARK: Delegate (on the recorder's queue)

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let sink = lock.withLock({ sink }) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        sink.captureAudio(sampleBuffer, trackID: RecordingTrackID.mic, hostNs: hostNs(pts))
    }

    private func hostNs(_ pts: CMTime) -> Int64 {
        guard let clock = session?.synchronizationClock else { return HostTime.ns(pts) }
        let host = CMClockGetHostTimeClock()
        if clock === host { return HostTime.ns(pts) }
        return HostTime.ns(CMSyncConvertTime(pts, from: clock, to: host))
    }
}
