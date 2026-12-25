import CoreGraphics
import Foundation

/// The device's screen, for the project's segment source.
nonisolated struct ScreenInfo: Equatable, Sendable {
    /// "iPhone screen", "iPad screen".
    var name: String
    var scale: Double
    /// The screen in points, portrait.
    var portraitSizePt: CGSize
}

/// The camera the app recorded during a screen recording (live Screen + Camera), in the
/// recording's time (`t0` from the extension's manifest).
nonisolated struct BroadcastCameraTake: Equatable, Sendable {
    var file: URL
    var firstSampleRecNs: Int64
    var frames: Int64
    var dropped: Int64
    var width: Int
    var height: Int
    var fps: Int
    var device: RecordingDevice
    var mirror: Bool
}

/// Turns one finished screen recording into a project (ADR-058, the `screen` row of
/// docs/FFI_RECORDING.md): `recording_begin`, the picture re-encoded upright, cropped to the
/// selection and at a constant frame rate (the import transcoder), the sound files copied in
/// as they are, `recording_finish`, then the recording's folder is removed. A failure discards
/// the half-made project and leaves the recording in the inbox for another try.
nonisolated final class BroadcastImporter: @unchecked Sendable {
    static let projectTitle = "Screen recording"

    let entry: BroadcastInbox.Entry
    let inbox: BroadcastInbox
    let backend: any RecordingBackend
    let projectsDir: URL
    let screen: ScreenInfo
    let camera: BroadcastCameraTake?
    let freeBytes: @Sendable (URL) -> Int64?

    init(
        entry: BroadcastInbox.Entry, inbox: BroadcastInbox, backend: any RecordingBackend, projectsDir: URL,
        screen: ScreenInfo, camera: BroadcastCameraTake? = nil,
        freeBytes: @escaping @Sendable (URL) -> Int64? = ImportJob.liveFreeBytes
    ) {
        self.entry = entry
        self.inbox = inbox
        self.backend = backend
        self.projectsDir = projectsDir
        self.screen = screen
        self.camera = camera
        self.freeBytes = freeBytes
    }

    /// The `recording_begin` spec and the transcode plan for this recording.
    static func spec(
        manifest: BroadcastManifest, tracks: [String: BroadcastManifest.Track], info: ImportClipInfo,
        screen: ScreenInfo, camera: BroadcastCameraTake?
    ) -> (spec: RecordingSpec, info: ImportClipInfo) {
        let plan = BroadcastGeometry.plan(
            natural: CGSize(width: info.naturalWidth, height: info.naturalHeight),
            orientation: manifest.orientation, region: manifest.request?.region)
        var out = info
        out.width = plan.width
        out.height = plan.height
        out.renderTransform = plan.transform
        out.fps = min(max(manifest.request?.fps ?? 30, 1), ImportClipInfo.maxFps)
        out.audioTrackCount = 0
        var specTracks = [
            RecordingTrackSpec(
                id: RecordingTrackID.main, kind: .screen,
                video: RecordingVideoSpec(width: out.width, height: out.height, fps: out.fps), audio: nil)
        ]
        if let camera {
            specTracks.append(
                RecordingTrackSpec(
                    id: RecordingTrackID.camera, kind: .camera,
                    video: RecordingVideoSpec(width: camera.width, height: camera.height, fps: camera.fps),
                    audio: nil, device: camera.device, mirror: camera.mirror))
        }
        if tracks[BroadcastManifest.mic] != nil {
            specTracks.append(
                RecordingTrackSpec(
                    id: RecordingTrackID.mic, kind: .mic, video: nil,
                    audio: RecordingAudioSpec(sampleRate: BroadcastTake.audioRate, channels: 1)))
        }
        if tracks[BroadcastManifest.appAudio] != nil {
            specTracks.append(
                RecordingTrackSpec(
                    id: RecordingTrackID.deviceAudio, kind: .deviceAudio, video: nil,
                    audio: RecordingAudioSpec(sampleRate: BroadcastTake.audioRate, channels: 2)))
        }
        let frame = BroadcastGeometry.screenFrame(
            portraitSizePt: screen.portraitSizePt, landscape: plan.uprightLandscape, region: plan.region)
        let capture = RecordingScreenCapture(
            orientation: manifest.orientation ?? 1,
            naturalPx: SizePx(w: info.naturalWidth, h: info.naturalHeight),
            orientationChanges: (manifest.orientationChanges ?? []).map {
                .init(recNs: $0.recNs, orientation: $0.orientation)
            })
        let spec = RecordingSpec(
            title: projectTitle, recordingCase: .screen, tracks: specTracks, device: nil,
            screen: RecordingScreenSpec(
                displayName: screen.name, scale: screen.scale, framePt: frame.frame, regionPt: frame.region,
                capture: capture))
        return (spec, out)
    }

    func run(onPhase: @escaping @Sendable (ImportJob.Phase) -> Void = { _ in }) async throws
        -> RecordingSummary
    {
        onPhase(.checking)
        let tracks = BroadcastInbox.tracks(of: entry)
        guard let screenTrack = tracks[BroadcastManifest.screen] else { throw ImportError.noVideo }
        let source = entry.dir.appendingPathComponent(screenTrack.file)
        let probed = try await ImportClipInfo.probe(source)
        let (spec, info) = Self.spec(
            manifest: entry.manifest, tracks: tracks, info: probed, screen: screen, camera: camera)
        if case .insufficient(let needed) = ImportJob.spaceVerdict(
            info: info, available: freeBytes(projectsDir))
        {
            throw ImportError.notEnoughSpace(neededBytes: needed)
        }
        let reply: RecordingBeginReply
        do {
            let json = try await backend.begin(specJSON: try RecordingJSON.encode(spec))
            reply = try RecordingJSON.decode(RecordingBeginReply.self, from: json)
        } catch {
            throw ImportError.failed(EngineErrorText.of(error))
        }
        do {
            let summary = try await fill(
                reply: reply, source: source, info: info, tracks: tracks, onPhase: onPhase)
            inbox.remove(entry)
            return summary
        } catch {
            try? await backend.discard(dir: reply.dir)
            // It had a picture a moment ago, and a recording without one is deleted.
            if let e = error as? ImportError, e != .noVideo { throw e }
            throw ImportError.failed(EngineErrorText.of(error))
        }
    }

    private func fill(
        reply: RecordingBeginReply, source: URL, info: ImportClipInfo,
        tracks: [String: BroadcastManifest.Track],
        onPhase: @escaping @Sendable (ImportJob.Phase) -> Void
    ) async throws -> RecordingSummary {
        guard let videoPath = reply.files[RecordingTrackID.main] else {
            throw ImportError.failed("recording_begin returned no file for the picture.")
        }
        onPhase(.preparing(0))
        let video = try await ImportTranscoder(source: source, info: info).run(
            videoURL: URL(fileURLWithPath: videoPath), audioURL: nil, progress: { onPhase(.preparing($0)) }
        ).video
        onPhase(.finishing)
        var results: [String: RecordingTrackResult] = [
            RecordingTrackID.main: RecordingTrackResult(
                firstSampleRecNs: max(video.firstSampleRecNs ?? 0, 0), frames: video.frames,
                dropped: video.dropped)
        ]
        let fm = FileManager.default
        func copyIn(_ from: URL, id: String, first: Int64, frames: Int64, dropped: Int64) throws {
            guard let to = reply.files[id] else { return }
            let dest = URL(fileURLWithPath: to)
            try? fm.removeItem(at: dest)
            try fm.copyItem(at: from, to: dest)
            results[id] = RecordingTrackResult(firstSampleRecNs: first, frames: frames, dropped: dropped)
        }
        for (key, id) in [
            (BroadcastManifest.mic, RecordingTrackID.mic),
            (BroadcastManifest.appAudio, RecordingTrackID.deviceAudio),
        ] {
            guard let t = tracks[key] else { continue }
            try copyIn(
                entry.dir.appendingPathComponent(t.file), id: id, first: t.firstSampleRecNs, frames: 0,
                dropped: t.dropped)
        }
        if let camera {
            try copyIn(
                camera.file, id: RecordingTrackID.camera, first: camera.firstSampleRecNs,
                frames: camera.frames,
                dropped: camera.dropped)
        }
        let t0 = entry.manifest.t0HostNs ?? HostTime.nowNs()
        let json = try await backend.finish(
            dir: reply.dir,
            resultJSON: try RecordingJSON.encode(RecordingResult(t0HostNs: t0, tracks: results)))
        return try RecordingJSON.decode(RecordingSummary.self, from: json)
    }
}
