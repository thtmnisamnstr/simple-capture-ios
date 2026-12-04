import Foundation

/// What a linked `Recorder` hands `RecordingBackend.finish` in place of `RecordingResult`: the
/// Mac instants it heard, the live mapping it used, why it ended, and each track's span. Swift
/// only; `CaptureFolderBackend` turns it into `capture.json`.
nonisolated struct LinkedRecordingResult: Codable, Equatable, Sendable {
    var startMacNs: Int64
    var stopMacNs: Int64?
    var pausesMac: [[Int64]]
    var applied: [CaptureAppliedSync]
    var ended: String
    var tracks: [String: LinkedTrackResult]

    enum CodingKeys: String, CodingKey {
        case startMacNs = "start_mac_ns"
        case stopMacNs = "stop_mac_ns"
        case pausesMac = "pauses_mac"
        case applied, ended, tracks
    }
}

nonisolated struct LinkedTrackResult: Codable, Equatable, Sendable {
    var firstSampleRecNs: Int64
    var durationNs: Int64
    var frames: Int64
    var dropped: Int64

    enum CodingKeys: String, CodingKey {
        case firstSampleRecNs = "first_sample_rec_ns"
        case durationNs = "duration_ns"
        case frames, dropped
    }
}

/// A `RecordingBackend` for a capture recorded for a Mac (desktop ADR-086 §3, iOS ADR-070): no
/// Rust and no project. `begin` makes `<root>/<session>/tracks/` with `camera.mov` for the video
/// track and `mic.mov` for the audio track; `finish` writes `capture.json` last, atomically, so a
/// folder with a manifest is complete. The Mac pulls the folder and merges it into its recording.
nonisolated final class CaptureFolderBackend: RecordingBackend, @unchecked Sendable {
    let root: URL
    let session: String
    let macDeviceID: String
    let device: CaptureDevice
    private let lock = NSLock()
    private var specValue: RecordingSpec?

    /// `<Application Support>/simple-capture/captures`.
    static func root(in paths: AppPaths) -> URL {
        paths.data.appendingPathComponent("captures", isDirectory: true)
    }

    static let cameraFile = "tracks/camera.mov"
    static let micFile = "tracks/mic.mov"

    init(root: URL, session: String, macDeviceID: String, device: CaptureDevice) {
        self.root = root
        self.session = session
        self.macDeviceID = macDeviceID
        self.device = device
    }

    var folder: URL { root.appendingPathComponent(session, isDirectory: true) }

    func begin(specJSON: String) async throws -> String {
        let spec = try RecordingJSON.decode(RecordingSpec.self, from: specJSON)
        guard Self.isSafeName(session) else {
            throw CaptureError.message("the capture session id \"\(session)\" is not a folder name")
        }
        let video = spec.tracks.filter { $0.video != nil }
        let audio = spec.tracks.filter { $0.audio != nil }
        guard video.count <= 1, audio.count <= 1, !spec.tracks.isEmpty else {
            throw CaptureError.message("a capture records one camera, one microphone or both")
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path) {
            throw CaptureError.message("the capture \(session) already exists")
        }
        try fm.createDirectory(
            at: folder.appendingPathComponent("tracks", isDirectory: true), withIntermediateDirectories: true)
        var files: [String: String] = [:]
        for t in video { files[t.id] = folder.appendingPathComponent(Self.cameraFile).path }
        for t in audio { files[t.id] = folder.appendingPathComponent(Self.micFile).path }
        lock.withLock { specValue = spec }
        return try RecordingJSON.encode(RecordingBeginReply(id: session, dir: folder.path, files: files))
    }

    func finish(dir: String, resultJSON: String) async throws -> String {
        guard let spec = lock.withLock({ specValue }) else {
            throw CaptureError.message("the capture was never begun")
        }
        let result = try RecordingJSON.decode(LinkedRecordingResult.self, from: resultJSON)
        let manifest = Self.manifest(
            spec: spec, result: result, session: session, macDeviceID: macDeviceID, device: device)
        let dirURL = URL(fileURLWithPath: dir, isDirectory: true)
        let kept = Set(manifest.tracks.map(\.file))
        for file in [Self.cameraFile, Self.micFile] where !kept.contains(file) {
            try? FileManager.default.removeItem(at: dirURL.appendingPathComponent(file))
        }
        let data = try EngineJSON.encoder().encode(manifest)
        try data.write(to: dirURL.appendingPathComponent(CaptureManifest.fileName), options: .atomic)
        let end = result.stopMacNs.map { $0 - result.startMacNs }
        let longest = result.tracks.values.map { $0.firstSampleRecNs + $0.durationNs }.max() ?? 0
        return try RecordingJSON.encode(
            RecordingSummary(id: session, dir: dir, durationNs: max(0, end ?? longest), warnings: []))
    }

    func discard(dir: String) async throws {
        try FileManager.default.removeItem(atPath: dir)
    }

    /// `capture.json` for a finished take. Tracks without a result (nothing written) are left out.
    static func manifest(
        spec: RecordingSpec, result: LinkedRecordingResult, session: String, macDeviceID: String,
        device: CaptureDevice
    ) -> CaptureManifest {
        var tracks: [CaptureTrack] = []
        for t in spec.tracks.sorted(by: { ($0.video == nil ? 1 : 0) < ($1.video == nil ? 1 : 0) }) {
            guard let r = result.tracks[t.id] else { continue }
            let health = CaptureHealth(frames: r.frames, dropped: r.dropped)
            if let v = t.video {
                tracks.append(
                    CaptureTrack(
                        kind: .camera, file: cameraFile, codec: "hevc",
                        first_sample_rec_ns: r.firstSampleRecNs,
                        duration_ns: r.durationNs,
                        video: CaptureVideo(width: v.width, height: v.height, fps: v.fps),
                        health: health))
            } else if let a = t.audio {
                tracks.append(
                    CaptureTrack(
                        kind: .mic, file: micFile, codec: "aac", first_sample_rec_ns: r.firstSampleRecNs,
                        duration_ns: r.durationNs,
                        audio: CaptureAudio(sample_rate: a.sampleRate, channels: a.channels), health: health))
            }
        }
        return CaptureManifest(
            v: CaptureManifest.version, session: session, mac_device_id: macDeviceID,
            start_mac_ns: result.startMacNs, stop_mac_ns: result.stopMacNs, pauses_mac: result.pausesMac,
            device: device, tracks: tracks, applied: result.applied, ended: result.ended)
    }

    /// A session id becomes a folder name: letters, digits, `-` and `_` only.
    static func isSafeName(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 64
            && s.unicodeScalars.allSatisfy {
                CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_"
            }
    }
}
