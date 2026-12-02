import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// One AVAssetWriter per track, with the settings of the desktop writer
/// (engine/crates/av-apple/src/writer.rs: `Common::new`, `VideoWriter::create`,
/// `AudioWriter::create`). The settings are listed in docs/adr-drafts/capture-track-writer.md.
///
/// Every writer starts its session at file time zero and every sample is appended with its
/// file time equal to its recording time (G.3). Not thread-safe: the recorder calls it from its
/// one serial queue.
nonisolated final class TrackWriter: @unchecked Sendable {
    enum Media: Equatable, Sendable {
        case video(width: Int, height: Int, fps: Int)
        case audio(sampleRate: Int, channels: Int)
    }

    enum Append: Equatable, Sendable {
        case written
        /// The input was not ready (real-time input) or the sample was out of order; counted
        /// as dropped.
        case dropped
        case failed(String)
    }

    struct Finished: Equatable, Sendable {
        var url: URL
        /// Video frames, or audio sample frames (silence fill included).
        var frames: Int64
        var dropped: Int64
        var firstSampleRecNs: Int64?
        var endNs: Int64?
    }

    /// `sc_av_apple::DEFAULT_BITS_PER_PIXEL`.
    static let defaultBitsPerPixel = 0.05
    /// `KEYFRAME_INTERVAL_S` in engine/crates/record/src/session/control.rs.
    static let keyframeIntervalS = 1.0
    /// `RecordTuning::fragment_interval_s` default; G.1 `fragment_interval_s: 1.0`.
    static let fragmentIntervalS = 1.0
    static let minVideoBitrate = 100_000.0

    /// HEVC 8-bit (Main profile) on devices and in the simulator, whose VideoToolbox encodes
    /// HEVC too, so no H.264 fallback is needed (docs/adr-drafts/capture-track-writer.md).
    static let videoCodec: AVVideoCodecType = .hevc

    /// `w × h × fps × bits_per_pixel`, at least 100 kbit/s.
    static func videoBitrate(width: Int, height: Int, fps: Int, bitsPerPixel: Double = defaultBitsPerPixel)
        -> Double
    {
        max(Double(width) * Double(height) * Double(fps) * bitsPerPixel, minVideoBitrate)
    }

    /// `AudioWriterSpec::aac_bitrate`: `clamp(rate × 2, 16 k, 96 k) × channels`, at least 32 k.
    static func aacBitrate(sampleRate: Int, channels: Int) -> Int {
        let perChannel = min(max(sampleRate * 2, 16_000), 96_000)
        return max(perChannel * min(max(channels, 1), 2), 32_000)
    }

    static func videoSettings(width: Int, height: Int, fps: Int, codec: AVVideoCodecType = videoCodec)
        -> [String: Any]
    {
        let hevc = codec == .hevc
        let profile: String =
            hevc ? (kVTProfileLevel_HEVC_Main_AutoLevel as String) : AVVideoProfileLevelH264HighAutoLevel
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: videoBitrate(width: width, height: height, fps: fps),
            AVVideoMaxKeyFrameIntervalKey: max(Int((Double(fps) * keyframeIntervalS).rounded()), 1),
            AVVideoMaxKeyFrameIntervalDurationKey: keyframeIntervalS,
            AVVideoAllowFrameReorderingKey: false,
            AVVideoExpectedSourceFrameRateKey: Double(fps),
            AVVideoProfileLevelKey: profile,
        ]
        return [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
    }

    static func audioSettings(sampleRate: Int, channels: Int) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Double(sampleRate),
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: aacBitrate(sampleRate: sampleRate, channels: channels),
        ]
    }

    let url: URL
    let media: Media
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private let frameNs: Int64
    private var samples: Int64 = 0
    private var droppedCount: Int64 = 0
    private var lastVideoNs: Int64?
    private var firstRecNs: Int64?
    private var endNs: Int64?
    private var filler: AudioGapFiller?
    private var silenceFormat: CMAudioFormatDescription?
    private var failure: String?
    private var finished = false

    init(url: URL, media: Media, videoCodec codec: AVVideoCodecType = TrackWriter.videoCodec) throws {
        self.url = url
        self.media = media
        try? FileManager.default.removeItem(at: url)
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        } catch {
            throw CaptureError.message(
                "AVAssetWriter \(url.lastPathComponent): \(error.localizedDescription)")
        }
        writer.movieFragmentInterval = CMTime(
            value: Int64(max(Self.fragmentIntervalS, 0.1) * 1e9), timescale: 1_000_000_000)
        writer.shouldOptimizeForNetworkUse = false
        let settings: [String: Any]
        let mediaType: AVMediaType
        switch media {
        case .video(let w, let h, let fps):
            guard w > 0, h > 0, fps > 0 else {
                throw CaptureError.message("a video writer needs a size and a frame rate")
            }
            settings = Self.videoSettings(width: w, height: h, fps: fps, codec: codec)
            mediaType = .video
            frameNs = Int64((1e9 / Double(fps)).rounded())
        case .audio(let rate, let channels):
            guard rate > 0, (1...2).contains(channels) else {
                throw CaptureError.message("audio tracks are mono or stereo with a sample rate")
            }
            settings = Self.audioSettings(sampleRate: rate, channels: channels)
            mediaType = .audio
            frameNs = 0
        }
        guard writer.canApply(outputSettings: settings, forMediaType: mediaType) else {
            throw CaptureError.message(
                "AVAssetWriter rejects the output settings for \(url.lastPathComponent)")
        }
        input = AVAssetWriterInput(mediaType: mediaType, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else {
            throw CaptureError.message("cannot add an input for \(url.lastPathComponent)")
        }
        writer.add(input)
        if case .video(let w, let h, _) = media {
            adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: SampleBuffers.pixelFormat420v,
                    kCVPixelBufferWidthKey as String: w,
                    kCVPixelBufferHeightKey as String: h,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                ])
        } else {
            adaptor = nil
        }
        guard writer.startWriting() else {
            throw CaptureError.message("startWriting \(url.lastPathComponent): \(errorText)")
        }
        writer.startSession(atSourceTime: .zero)
    }

    private var errorText: String {
        writer.error?.localizedDescription ?? "no error reported"
    }

    var framesWritten: Int64 { samples }
    var framesDropped: Int64 { droppedCount }
    var firstSampleRecNs: Int64? { firstRecNs }
    var failed: String? { failure }
    var isReadyForMoreMediaData: Bool { input.isReadyForMoreMediaData }

    private func checkWriting() -> String? {
        if let failure { return failure }
        if writer.status != .writing {
            let text = "writer for \(url.lastPathComponent) is not writing: \(errorText)"
            failure = text
            return text
        }
        return nil
    }

    /// Appends a 420v pixel buffer at recording time `recNs`.
    func appendVideo(_ pixelBuffer: CVPixelBuffer, recNs: Int64) -> Append {
        guard let adaptor else { return .failed("\(url.lastPathComponent) is an audio track") }
        if let text = checkWriting() { return .failed(text) }
        if let last = lastVideoNs, recNs <= last {
            droppedCount += 1
            return .dropped
        }
        guard input.isReadyForMoreMediaData else {
            droppedCount += 1
            return .dropped
        }
        guard adaptor.append(pixelBuffer, withPresentationTime: HostTime.cmTime(ns: recNs)) else {
            let text = "append video at \(recNs) ns to \(url.lastPathComponent): \(errorText)"
            failure = text
            return .failed(text)
        }
        samples += 1
        lastVideoNs = recNs
        if firstRecNs == nil { firstRecNs = recNs }
        endNs = max(endNs ?? 0, recNs + frameNs)
        return .written
    }

    /// Appends an LPCM buffer whose first sample is at recording time `recNs`. Gaps are filled
    /// with silence and overlaps trimmed (`AudioGapFiller`).
    func appendAudio(_ sampleBuffer: CMSampleBuffer, recNs: Int64) -> Append {
        guard adaptor == nil else { return .failed("\(url.lastPathComponent) is a video track") }
        if let text = checkWriting() { return .failed(text) }
        guard let asbd = SampleBuffers.asbd(of: sampleBuffer), asbd.mSampleRate > 0,
            let format = CMSampleBufferGetFormatDescription(sampleBuffer)
        else { return .failed("audio buffer without an LPCM format") }
        let rate = Int(asbd.mSampleRate.rounded())
        let frames = Int64(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0 else { return .written }
        if filler == nil || filler?.rate != Int64(rate) {
            filler = AudioGapFiller(rate: rate)
        }
        guard var filler else { return .dropped }
        let step = filler.plan(recNs: recNs, frames: frames)
        guard input.isReadyForMoreMediaData else {
            droppedCount += frames
            return .dropped
        }
        do {
            if step.silenceFrames > 0 {
                try appendSilence(
                    format: silenceFormat ?? format, start: step.silenceStart, frames: step.silenceFrames,
                    rate: rate)
            }
            if !step.drop {
                let trimmed = try SampleBuffers.dropping(sampleBuffer, leadingFrames: Int(step.skipFrames))
                let timed = try SampleBuffers.retimed(
                    trimmed, startSample: step.bufferStart, rate: Int32(rate))
                guard input.append(timed) else {
                    throw CaptureError.message(
                        "append audio at \(recNs) ns to \(url.lastPathComponent): \(errorText)")
                }
                let n = frames - step.skipFrames
                samples += n
                if firstRecNs == nil {
                    firstRecNs = AudioGapFiller.framesToNs(step.bufferStart, rate: Int64(rate))
                }
                endNs = max(
                    endNs ?? 0, AudioGapFiller.framesToNs(step.bufferStart + n, rate: Int64(rate)))
            } else {
                droppedCount += frames
            }
        } catch {
            let text = error.localizedDescription
            failure = text
            return .failed(text)
        }
        filler.commit(step)
        self.filler = filler
        silenceFormat = format
        return step.drop ? .dropped : .written
    }

    private func appendSilence(format: CMAudioFormatDescription, start: Int64, frames: Int64, rate: Int)
        throws
    {
        var at = start
        var left = frames
        while left > 0 {
            let n = min(left, Int64(rate))
            let sb = try SampleBuffers.pcmBuffer(
                format: format, frames: Int(n), pts: CMTime(value: at, timescale: Int32(rate)))
            let timed = try SampleBuffers.retimed(sb, startSample: at, rate: Int32(rate))
            guard input.append(timed) else {
                throw CaptureError.message("append silence to \(url.lastPathComponent): \(errorText)")
            }
            samples += n
            at += n
            left -= n
        }
    }

    /// Finishes the file. A writer that received no samples is cancelled and its file removed.
    func finish(completion: @escaping @Sendable (Result<Finished, any Error>) -> Void) {
        guard !finished else {
            completion(.failure(CaptureError.message("\(url.lastPathComponent) is already finished")))
            return
        }
        finished = true
        let result = Finished(
            url: url, frames: samples, dropped: droppedCount, firstSampleRecNs: firstRecNs, endNs: endNs)
        if samples == 0 {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            completion(.success(result))
            return
        }
        guard writer.status == .writing else {
            completion(.failure(CaptureError.message("finishWriting \(url.lastPathComponent): \(errorText)")))
            return
        }
        input.markAsFinished()
        if let endNs { writer.endSession(atSourceTime: HostTime.cmTime(ns: endNs)) }
        writer.finishWriting {
            if self.writer.status == .completed {
                completion(.success(result))
            } else {
                let text = "finishWriting \(self.url.lastPathComponent): \(self.errorText)"
                completion(.failure(CaptureError.message(text)))
            }
        }
    }

    func finish() async throws -> Finished {
        try await withCheckedThrowingContinuation { cont in
            finish { cont.resume(with: $0) }
        }
    }

    /// Abandons the file (discard, or a failed start).
    func cancel() {
        guard !finished else { return }
        finished = true
        writer.cancelWriting()
    }
}
