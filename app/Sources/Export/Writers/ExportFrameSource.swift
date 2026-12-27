import Foundation

/// What the export writers pull from. Mirrors the UniFFI `ExportRun` object of
/// `rust/sc-mobile/src/export_run.rs` (docs/PLAN.md G.2); an adapter wraps the generated
/// object. Video and audio are pulled from two different serial queues, so calls can overlap.
nonisolated protocol ExportFrameSource: AnyObject, Sendable {
    func info() -> ExportInfoValue
    func nextVideo() throws -> VideoFrameValue?
    func nextAudio(maxFrames: UInt32) throws -> AudioBlockValue?
    func nextGif() throws -> GifFrameValue?
    func restart()
    func cancel()
    func finish(error: String?)
    /// The cover's own file, once `finish` has made it.
    var coverURL: URL? { get }
}

nonisolated extension ExportFrameSource {
    var coverURL: URL? { nil }
}

nonisolated enum ExportKindValue: Sendable, Equatable {
    case video
    case gif
}

/// Mirror of the Rust `ExportInfo` record.
nonisolated struct ExportInfoValue: Sendable, Equatable {
    var kind: ExportKindValue
    var width: UInt32
    var height: UInt32
    var fps: UInt32
    var frames: UInt64
    var hasAudio: Bool
    var sampleRate: UInt32
    var channels: UInt32
    /// `"h264"` or `"hevc"` for video, `""` for GIF.
    var videoCodec: String
    /// Video bits per second; 0 lets the writer choose.
    var bitrate: UInt64
    /// `"mp4"`, `"mov"` or `"gif"`.
    var container: String
}

/// Mirror of the Rust `VideoFrame` record: NV12, Y plane then interleaved CbCr, BT.709 limited
/// range, rows tightly packed.
nonisolated struct VideoFrameValue: Sendable, Equatable {
    var index: UInt64
    var nv12: Data
}

/// Mirror of the Rust `AudioBlock` record: interleaved little-endian f32.
nonisolated struct AudioBlockValue: Sendable, Equatable {
    var firstFrame: UInt64
    var pcmF32le: Data
}

/// Mirror of the Rust `GifFrame` record: RGBA8, rows tightly packed.
nonisolated struct GifFrameValue: Sendable, Equatable {
    var index: UInt64
    var delayMs: UInt32
    var rgba: Data
}

nonisolated struct ExportWriteProgress: Sendable, Equatable {
    var framesDone: UInt64
    var framesTotal: UInt64
    /// How many times the writer started again from frame 0 (docs/PLAN.md D.6).
    var restarts: Int

    var fraction: Double {
        framesTotal == 0 ? 0 : min(1, Double(framesDone) / Double(framesTotal))
    }
}

nonisolated enum ExportWriterError: Error, Equatable, LocalizedError {
    case cancelled
    case unsupported(String)
    case badFrame(String)
    case source(String)
    case writer(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: "The export was cancelled."
        case .unsupported(let what): "This export format is not supported: \(what)."
        case .badFrame(let what): "The export produced a frame that could not be written: \(what)."
        case .source(let what): "The export could not render: \(what)"
        case .writer(let what): "The export could not be written: \(what)"
        }
    }

    /// The text handed to `ExportFrameSource.finish(error:)`.
    var message: String { errorDescription ?? "\(self)" }
}
