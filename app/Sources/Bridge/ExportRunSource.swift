import EngineFFI
import Foundation

/// Adapts the UniFFI `ExportRun` (rust/sc-mobile/src/export_run.rs) to the writers'
/// `ExportFrameSource`. The Rust object is internally locked, so the video and audio queues may
/// pull at the same time (docs/PLAN.md G.2).
nonisolated final class ExportRunSource: ExportFrameSource, @unchecked Sendable {
    let run: ExportRun

    init(_ run: ExportRun) {
        self.run = run
    }

    func info() -> ExportInfoValue {
        let i = run.info()
        return ExportInfoValue(
            kind: i.kind == .gif ? .gif : .video,
            width: i.width, height: i.height, fps: i.fps, frames: i.frames,
            hasAudio: i.hasAudio, sampleRate: i.sampleRate, channels: i.channels,
            videoCodec: i.videoCodec, bitrate: i.bitrate, container: i.container)
    }

    func nextVideo() throws -> VideoFrameValue? {
        try run.nextVideo().map { VideoFrameValue(index: $0.index, nv12: $0.nv12) }
    }

    func nextAudio(maxFrames: UInt32) throws -> AudioBlockValue? {
        try run.nextAudio(maxFrames: maxFrames).map {
            AudioBlockValue(firstFrame: $0.firstFrame, pcmF32le: $0.pcmF32le)
        }
    }

    func nextGif() throws -> GifFrameValue? {
        try run.nextGif().map { GifFrameValue(index: $0.index, delayMs: $0.delayMs, rgba: $0.rgba) }
    }

    func restart() { run.restart() }
    func cancel() { run.cancel() }
    func finish(error: String?) { run.finish(error: error) }
    var coverURL: URL? { run.coverPath().map { URL(fileURLWithPath: $0) } }
}

nonisolated final class SeparateExportRun: SeparateExportSource, @unchecked Sendable {
    let folder: URL
    let videos: [URL]
    let frames: UInt64
    private let run: SeparateExport

    init(_ run: SeparateExport) {
        self.run = run
        folder = URL(fileURLWithPath: run.folder(), isDirectory: true)
        videos = run.videos().map { URL(fileURLWithPath: $0) }
        frames = run.frames()
    }

    func startVideo(_ index: Int) throws -> any ExportFrameSource {
        ExportRunSource(try run.startVideo(index: UInt32(index)))
    }

    func writeSounds() throws { try run.writeSounds() }
    func cancel() { run.cancel() }
    func finish() { run.finish() }
}

/// The recorder's Rust calls (docs/FFI_RECORDING.md) through the one `EngineClient` actor.
nonisolated struct EngineRecordingBackend: RecordingBackend {
    let client: EngineClient

    func begin(specJSON: String) async throws -> String {
        try await client.recordingBegin(specJSON: specJSON)
    }

    func finish(dir: String, resultJSON: String) async throws -> String {
        try await client.recordingFinish(dir: dir, resultJSON: resultJSON)
    }

    func discard(dir: String) async throws {
        try await client.recordingDiscard(dir: dir)
    }
}
