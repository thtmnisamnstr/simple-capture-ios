import CoreMedia
import CoreVideo
import Foundation
import os

/// One screen recording as the broadcast extension writes it (ADR-058): the screen, the
/// microphone and the apps' sound, each through the recorder's own `TrackWriter` with one
/// `RecordingClock` (G.3: `t0` is the first screen frame's host time, file time is recording
/// time), into `Broadcasts/<id>/` of the App Group, with `manifest.json` describing it. The
/// app turns the folder into a project afterwards (`BroadcastImporter`).
///
/// The extension may use about 50 MB, so nothing here copies a frame: ReplayKit's buffers go
/// straight to the hardware encoder, and the upright picture, the selection and the constant
/// frame rate are made by the app. Thread-safe: ReplayKit calls from its own queue.
nonisolated final class BroadcastTake: @unchecked Sendable {
    enum Kind: Sendable {
        case video
        case appAudio
        case mic
    }

    static let screenFile = "screen.mov"
    static let micFile = "mic.mov"
    static let appAudioFile = "app-audio.mov"
    /// The rate ReplayKit delivers at most; the writer's expected rate.
    static let captureFps = 60
    static let audioRate = 48_000
    /// How often the manifest's `touchedAt` is refreshed while recording.
    static let touchEveryNs: Int64 = 2_000_000_000
    private static let log = Logger(subsystem: "com.simplecapture.desktop", category: "broadcast")

    let dir: URL
    private let lock = NSLock()
    private var manifest: BroadcastManifest
    private var clock = RecordingClock()
    private var screen: TrackWriter?
    private var mic: TrackWriter?
    private var appAudio: TrackWriter?
    private var lastTouchNs: Int64 = 0
    private var done = false

    private init(dir: URL, manifest: BroadcastManifest) {
        self.dir = dir
        self.manifest = manifest
    }

    /// Creates `inbox/<id>/` and its manifest. `request` is the app's latest request when it is
    /// recent enough.
    static func start(
        inbox: URL, request: BroadcastRequest?, now: Date = Date(), id: String = UUID().uuidString
    )
        throws -> BroadcastTake
    {
        let dir = inbox.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fresh = request.flatMap { r in
            now.timeIntervalSince(r.requestedAt) <= BroadcastShared.requestMaxAgeS ? r : nil
        }
        let m = BroadcastManifest(
            id: id, state: .recording, startedAt: now, touchedAt: now, request: fresh)
        try BroadcastShared.write(m, to: dir.appendingPathComponent(BroadcastShared.manifestName))
        return BroadcastTake(dir: dir, manifest: m)
    }

    var currentManifest: BroadcastManifest { lock.withLock { manifest } }

    /// Why the screen can no longer be written, or nil: the extension ends the broadcast.
    var failure: String? { lock.withLock { manifest.error } }

    /// One ReplayKit buffer. `orientation` is the video buffer's `RPVideoSampleOrientationKey`.
    func append(_ sb: CMSampleBuffer, kind: Kind, orientation: UInt32? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard !done, CMSampleBufferDataIsReady(sb) else { return }
        let host = HostTime.ns(CMSampleBufferGetPresentationTimeStamp(sb))
        switch kind {
        case .video:
            appendVideo(sb, host: host, orientation: orientation)
        case .appAudio, .mic:
            appendAudio(sb, host: host, kind: kind)
        }
        if host - lastTouchNs >= Self.touchEveryNs, manifest.t0HostNs != nil {
            lastTouchNs = host
            manifest.touchedAt = Date()
            saveManifest()
        }
    }

    private func appendVideo(_ sb: CMSampleBuffer, host: Int64, orientation: UInt32?) {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        if screen == nil {
            let w = CVPixelBufferGetWidth(pb) & ~1
            let h = CVPixelBufferGetHeight(pb) & ~1
            guard w > 0, h > 0, clock.offerMainVideo(hostNs: host) else { return }
            do {
                screen = try TrackWriter(
                    url: dir.appendingPathComponent(Self.screenFile),
                    media: .video(width: w, height: h, fps: Self.captureFps))
            } catch {
                fail(error.localizedDescription)
                return
            }
            manifest.t0HostNs = host
            manifest.orientation = orientation ?? 1
            lastTouchNs = host
            saveManifest()
            BroadcastShared.post(BroadcastShared.startedNotification)
        }
        guard let screen, let rec = clock.recNs(hostNs: host) else { return }
        noteOrientation(orientation ?? 1, recNs: rec)
        if case .failed(let why) = screen.appendVideo(pb, recNs: rec) { fail(why) }
    }

    /// The device turned while recording (ADR-076). The encoder's size is fixed and the
    /// import turns the whole file by the first frame's value, so the picture keeps that turn;
    /// the change is logged and kept in the manifest for diagnosis. The lock is held.
    private func noteOrientation(_ o: UInt32, recNs: Int64) {
        let current = manifest.orientationChanges?.last?.orientation ?? manifest.orientation ?? 1
        guard o != current else { return }
        var changes = manifest.orientationChanges ?? []
        guard changes.count < BroadcastManifest.maxOrientationChanges else { return }
        changes.append(.init(recNs: recNs, orientation: o))
        manifest.orientationChanges = changes
        Self.log.info(
            "screen orientation changed from \(current, privacy: .public) to \(o, privacy: .public) at \(recNs, privacy: .public) ns; keeping the first"
        )
        saveManifest()
    }

    private func appendAudio(_ sb: CMSampleBuffer, host: Int64, kind: Kind) {
        guard clock.isStarted, let asbd = SampleBuffers.asbd(of: sb), asbd.mSampleRate > 0 else { return }
        let frames = Int64(CMSampleBufferGetNumSamples(sb))
        let durationNs = frames * HostTime.nsPerSecond / Int64(asbd.mSampleRate.rounded())
        guard let rec = clock.audioRecNs(hostNs: host, durationNs: durationNs) else { return }
        let writer: TrackWriter
        if let existing = kind == .mic ? mic : appAudio {
            writer = existing
        } else {
            let channels = kind == .mic ? 1 : 2
            let file = kind == .mic ? Self.micFile : Self.appAudioFile
            guard
                let made = try? TrackWriter(
                    url: dir.appendingPathComponent(file),
                    media: .audio(sampleRate: Self.audioRate, channels: channels))
            else { return }
            if kind == .mic { mic = made } else { appAudio = made }
            writer = made
        }
        // A failed sound track is dropped by `recording_finish`; the screen goes on.
        _ = writer.appendAudio(sb, recNs: rec)
    }

    func pause() {
        lock.withLock { if clock.isStarted, !clock.isPaused { clock.pause(atHostNs: HostTime.nowNs()) } }
    }

    func resume() {
        lock.withLock { if clock.isPaused { clock.resume(atHostNs: HostTime.nowNs()) } }
    }

    /// Finishes every file and the manifest (`finished`, or `failed` without a picture), then
    /// tells the app. Blocks until the files are written: ReplayKit ends the extension when
    /// `broadcastFinished` returns.
    @discardableResult
    func finish(timeoutS: Double = 10) -> BroadcastManifest {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return manifest }
        done = true
        if clock.isStarted { clock.stop(atHostNs: HostTime.nowNs()) }
        let writers: [(String, TrackWriter?)] = [
            (BroadcastManifest.screen, screen), (BroadcastManifest.mic, mic),
            (BroadcastManifest.appAudio, appAudio),
        ]
        for (key, writer) in writers {
            guard let writer else { continue }
            let box = ResultBox()
            let sem = DispatchSemaphore(value: 0)
            writer.finish { result in
                box.set(result)
                sem.signal()
            }
            if sem.wait(timeout: .now() + timeoutS) == .success, case .success(let f)? = box.get() {
                guard f.frames > 0 else { continue }
                manifest.tracks[key] = .init(
                    file: f.url.lastPathComponent, firstSampleRecNs: max(f.firstSampleRecNs ?? 0, 0),
                    frames: f.frames, dropped: f.dropped)
            } else if let left = Self.unfinished(writer.url) {
                manifest.tracks[key] = left
            }
        }
        if manifest.tracks[BroadcastManifest.screen] == nil {
            manifest.state = .failed
            manifest.error = manifest.error ?? "Nothing was recorded."
        } else {
            manifest.state = .finished
        }
        manifest.touchedAt = Date()
        saveManifest()
        BroadcastShared.post(BroadcastShared.finishedNotification)
        return manifest
    }

    /// A track whose file was never finished, if it holds anything: a fragmented movie is
    /// readable up to the last second written. Its frame count then comes from the file.
    static func unfinished(_ url: URL) -> BroadcastManifest.Track? {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else { return nil }
        return .init(file: url.lastPathComponent, firstSampleRecNs: 0, frames: 0, dropped: 0)
    }

    /// Records why the take stopped; the lock is held.
    private func fail(_ why: String) {
        if manifest.error == nil { manifest.error = why }
    }

    private func saveManifest() {
        try? BroadcastShared.write(manifest, to: dir.appendingPathComponent(BroadcastShared.manifestName))
    }
}

private nonisolated final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<TrackWriter.Finished, any Error>?

    func set(_ v: Result<TrackWriter.Finished, any Error>) { lock.withLock { value = v } }
    func get() -> Result<TrackWriter.Finished, any Error>? { lock.withLock { value } }
}
