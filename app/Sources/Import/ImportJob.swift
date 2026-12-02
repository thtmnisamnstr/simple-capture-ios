import Foundation

/// One import, start to finish (docs/PLAN.md D.7, M7.1, G.1 import rows):
/// probe the clip, apply the free-space rule (D.6), `recording_begin` with the import case,
/// re-encode into the files Rust named, then `recording_finish`. A failed or cancelled import
/// leaves nothing behind: the half-made project is discarded.
nonisolated final class ImportJob: @unchecked Sendable {
    enum Phase: Equatable, Sendable {
        case checking
        /// Re-encoding, 0...1.
        case preparing(Double)
        case finishing
    }

    let source: URL
    let kind: ImportKind
    let backend: any RecordingBackend
    let projectsDir: URL
    /// Bytes free for the projects folder, or nil when unknown.
    let freeBytes: @Sendable (URL) -> Int64?

    private let lock = NSLock()
    private var cancelledValue = false
    private var transcoder: ImportTranscoder?

    init(
        source: URL, kind: ImportKind, backend: any RecordingBackend, projectsDir: URL,
        freeBytes: @escaping @Sendable (URL) -> Int64? = ImportJob.liveFreeBytes
    ) {
        self.source = source
        self.kind = kind
        self.backend = backend
        self.projectsDir = projectsDir
        self.freeBytes = freeBytes
    }

    static let liveFreeBytes: @Sendable (URL) -> Int64? = { url in
        try? ExportSpaceCheck.availableBytes(at: url)
    }

    var isCancelled: Bool { lock.withLock { cancelledValue } }

    func cancel() {
        let t = lock.withLock { () -> ImportTranscoder? in
            cancelledValue = true
            return transcoder
        }
        t?.cancel()
    }

    /// The space rule: refuse to start with less than 500 MB free plus the estimated size of the
    /// re-encoded tracks, saying how much more is needed.
    static func spaceVerdict(info: ImportClipInfo, available: Int64?) -> ExportSpaceCheck.Verdict {
        guard let available else { return .enough }
        return ExportSpaceCheck.verdict(availableBytes: available, estimatedBytes: info.estimatedBytes)
    }

    func run(onPhase: @escaping @Sendable (Phase) -> Void = { _ in }) async throws -> RecordingSummary {
        onPhase(.checking)
        let info = try await ImportClipInfo.probe(source)
        if case .insufficient(let needed) = Self.spaceVerdict(info: info, available: freeBytes(projectsDir)) {
            throw ImportError.notEnoughSpace(neededBytes: needed)
        }
        if isCancelled { throw ImportError.cancelled }
        let reply: RecordingBeginReply
        do {
            let json = try await backend.begin(specJSON: try RecordingJSON.encode(info.spec(kind: kind)))
            reply = try RecordingJSON.decode(RecordingBeginReply.self, from: json)
        } catch {
            throw ImportError.failed(error.localizedDescription)
        }
        do {
            let summary = try await transcodeAndFinish(info: info, reply: reply, onPhase: onPhase)
            return summary
        } catch {
            try? await backend.discard(dir: reply.dir)
            if isCancelled { throw ImportError.cancelled }
            if let e = error as? ImportError { throw e }
            throw ImportError.failed(error.localizedDescription)
        }
    }

    private func transcodeAndFinish(
        info: ImportClipInfo, reply: RecordingBeginReply, onPhase: @escaping @Sendable (Phase) -> Void
    ) async throws -> RecordingSummary {
        guard let videoPath = reply.files[RecordingTrackID.main] else {
            throw ImportError.failed("recording_begin returned no file for the video.")
        }
        let audioPath = reply.files[RecordingTrackID.deviceAudio]
        let t = ImportTranscoder(source: source, info: info)
        let cancelledNow = lock.withLock { () -> Bool in
            transcoder = t
            return cancelledValue
        }
        if cancelledNow { throw ImportError.cancelled }
        let t0 = HostTime.nowNs()
        onPhase(.preparing(0))
        let result = try await t.run(
            videoURL: URL(fileURLWithPath: videoPath), audioURL: audioPath.map { URL(fileURLWithPath: $0) },
            progress: { onPhase(.preparing($0)) })
        if isCancelled { throw ImportError.cancelled }
        onPhase(.finishing)
        var tracks: [String: RecordingTrackResult] = [
            RecordingTrackID.main: RecordingTrackResult(
                firstSampleRecNs: max(result.video.firstSampleRecNs ?? 0, 0), frames: result.video.frames,
                dropped: result.video.dropped)
        ]
        if let a = result.audio, a.frames > 0, let first = a.firstSampleRecNs {
            tracks[RecordingTrackID.deviceAudio] = RecordingTrackResult(
                firstSampleRecNs: max(first, 0), frames: a.frames, dropped: a.dropped)
        }
        let json = try await backend.finish(
            dir: reply.dir,
            resultJSON: try RecordingJSON.encode(RecordingResult(t0HostNs: t0, tracks: tracks)))
        return try RecordingJSON.decode(RecordingSummary.self, from: json)
    }
}
