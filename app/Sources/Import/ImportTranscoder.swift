import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Re-encodes a picked clip into the project's track files (docs/PLAN.md D.7, M7.1).
///
/// One `AVAssetReader` with two outputs:
/// - video through an `AVVideoComposition` that applies the clip's rotation (trap 9), renders at a
///   constant frame rate and converts to 8-bit SDR BT.709 (`420v`; HDR is tone-mapped by the
///   composition because its colour properties are BT.709, trap 10);
/// - every audio track mixed by `AVAssetReaderAudioMixOutput` to 48 kHz stereo float LPCM.
///
/// Both feed the recorder's `TrackWriter`s, so imported tracks have exactly the settings of
/// recorded ones. Timestamps are re-based so the first video frame is at file time zero (G.3:
/// file time is recording time). Samples are taken from the two outputs in time order, which
/// keeps the reader's buffers balanced. All work runs on the transcoder's own serial queue.
nonisolated final class ImportTranscoder: @unchecked Sendable {
    struct Result: Equatable, Sendable {
        var video: TrackWriter.Finished
        var audio: TrackWriter.Finished?
    }

    /// How long a writer may stay "not ready" before the import gives up.
    static let stallTimeoutS = 30.0

    let source: URL
    let info: ImportClipInfo
    private let queue = DispatchQueue(label: "com.simplecapture.import", qos: .userInitiated)
    private let lock = NSLock()
    private var cancelledValue = false
    private let makeReader: @Sendable (AVAsset) throws -> AVAssetReader

    init(
        source: URL, info: ImportClipInfo,
        makeReader: @escaping @Sendable (AVAsset) throws -> AVAssetReader = { try AVAssetReader(asset: $0) }
    ) {
        self.source = source
        self.info = info
        self.makeReader = makeReader
    }

    var isCancelled: Bool { lock.withLock { cancelledValue } }

    /// Stops the transcode; `run` then throws `ImportError.cancelled`. Only the flag is set here:
    /// `run` cancels the reader itself once the read loop (which checks the flag before every
    /// sample) has stopped, because `AVAssetReader` crashes when cancelled from another thread
    /// while `startReading` runs.
    func cancel() {
        lock.withLock { cancelledValue = true }
    }

    /// Writes the upright video to `videoURL` and, when the clip has sound and `audioURL` is
    /// given, the mixed audio to `audioURL`. `progress` (0...1) is called on the transcoder's
    /// queue.
    func run(videoURL: URL, audioURL: URL?, progress: @escaping @Sendable (Double) -> Void) async throws
        -> Result
    {
        let asset = AVURLAsset(url: source)
        let videoTrack = try await asset.loadTracks(withMediaType: .video).first
        guard let videoTrack else { throw ImportError.noVideo }
        let audioTracks = audioURL == nil ? [] : try await asset.loadTracks(withMediaType: .audio)
        let end = HostTime.cmTime(ns: info.durationNs)
        let composition = Self.composition(track: videoTrack, info: info, end: end)

        let reader: AVAssetReader
        do {
            reader = try makeReader(asset)
        } catch {
            throw ImportError.failed(error.localizedDescription)
        }
        reader.timeRange = CMTimeRange(start: .zero, end: end)
        let videoOut = AVAssetReaderVideoCompositionOutput(
            videoTracks: [videoTrack],
            videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: SampleBuffers.pixelFormat420v,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ])
        videoOut.videoComposition = composition
        videoOut.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOut) else { throw ImportError.failed("The video could not be read.") }
        reader.add(videoOut)
        var audioOut: AVAssetReaderAudioMixOutput?
        if audioURL != nil, !audioTracks.isEmpty {
            let out = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: Self.audioSettings)
            out.alwaysCopiesSampleData = false
            if reader.canAdd(out) {
                reader.add(out)
                audioOut = out
            }
        }

        let videoWriter = try TrackWriter(
            url: videoURL, media: .video(width: info.width, height: info.height, fps: info.fps))
        var audioWriter: TrackWriter?
        if audioOut != nil, let audioURL {
            do {
                audioWriter = try TrackWriter(
                    url: audioURL,
                    media: .audio(
                        sampleRate: ImportClipInfo.audioSampleRate, channels: ImportClipInfo.audioChannels))
            } catch {
                videoWriter.cancel()
                throw error
            }
        }
        guard !isCancelled, reader.startReading() else {
            videoWriter.cancel()
            audioWriter?.cancel()
            if isCancelled { throw ImportError.cancelled }
            throw ImportError.failed(reader.error?.localizedDescription ?? "Reading did not start.")
        }
        let pump = Pump(
            reader: reader, videoOut: videoOut, audioOut: audioOut, videoWriter: videoWriter,
            audioWriter: audioWriter, durationNs: info.durationNs,
            isCancelled: { [weak self] in
                self?.isCancelled ?? true
            }, progress: progress)
        do {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
                queue.async { cont.resume(with: Swift.Result { try pump.run() }) }
            }
        } catch {
            reader.cancelReading()
            videoWriter.cancel()
            audioWriter?.cancel()
            try? FileManager.default.removeItem(at: videoURL)
            if let audioURL { try? FileManager.default.removeItem(at: audioURL) }
            throw isCancelled ? ImportError.cancelled : error
        }
        let video = try await videoWriter.finish()
        let audio = try await audioWriter?.finish()
        if isCancelled { throw ImportError.cancelled }
        guard video.frames > 0 else { throw ImportError.noVideo }
        progress(1)
        return Result(video: video, audio: audio)
    }

    static var audioSettings: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Double(ImportClipInfo.audioSampleRate),
            AVNumberOfChannelsKey: ImportClipInfo.audioChannels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
    }

    /// Upright, constant frame rate, BT.709 SDR.
    static func composition(track: AVAssetTrack, info: ImportClipInfo, end: CMTime) -> AVVideoComposition {
        var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: track)
        layer.setTransform(info.renderTransform, at: .zero)
        let instruction = AVVideoCompositionInstruction(
            configuration: .init(
                layerInstructions: [AVVideoCompositionLayerInstruction(configuration: layer)],
                timeRange: CMTimeRange(start: .zero, end: end)))
        return AVVideoComposition(
            configuration: .init(
                colorPrimaries: AVVideoColorPrimaries_ITU_R_709_2,
                colorTransferFunction: AVVideoTransferFunction_ITU_R_709_2,
                colorYCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2,
                frameDuration: CMTime(value: 1, timescale: CMTimeScale(info.fps)),
                instructions: [instruction],
                renderSize: CGSize(width: info.width, height: info.height)))
    }
}

/// The read-append loop, run synchronously on the transcoder's queue.
private nonisolated final class Pump: @unchecked Sendable {
    let reader: AVAssetReader
    let videoOut: AVAssetReaderOutput
    let audioOut: AVAssetReaderOutput?
    let videoWriter: TrackWriter
    let audioWriter: TrackWriter?
    let durationNs: Int64
    let isCancelled: @Sendable () -> Bool
    let progress: @Sendable (Double) -> Void
    private var lastProgress = -1.0

    init(
        reader: AVAssetReader, videoOut: AVAssetReaderOutput, audioOut: AVAssetReaderOutput?,
        videoWriter: TrackWriter, audioWriter: TrackWriter?, durationNs: Int64,
        isCancelled: @escaping @Sendable () -> Bool, progress: @escaping @Sendable (Double) -> Void
    ) {
        self.reader = reader
        self.videoOut = videoOut
        self.audioOut = audioOut
        self.videoWriter = videoWriter
        self.audioWriter = audioWriter
        self.durationNs = durationNs
        self.isCancelled = isCancelled
        self.progress = progress
    }

    func run() throws {
        var video = next(videoOut)
        guard let first = video else { throw readError(ImportError.noVideo) }
        let origin = HostTime.ns(CMSampleBufferGetPresentationTimeStamp(first))
        var audio = audioOut.flatMap { next($0) }
        while video != nil || audio != nil {
            if isCancelled() { throw ImportError.cancelled }
            let takeVideo: Bool
            if let v = video, let a = audio {
                takeVideo =
                    CMTimeCompare(
                        CMSampleBufferGetPresentationTimeStamp(v), CMSampleBufferGetPresentationTimeStamp(a))
                    <= 0
            } else {
                takeVideo = video != nil
            }
            if takeVideo, let v = video {
                try appendVideo(v, origin: origin)
                video = next(videoOut)
            } else if let a = audio, let audioWriter, let audioOut {
                try appendAudio(a, origin: origin, writer: audioWriter)
                audio = next(audioOut)
            } else {
                audio = nil
            }
        }
        if reader.status == .failed { throw readError(ImportError.failed("Reading the clip failed.")) }
        if isCancelled() { throw ImportError.cancelled }
    }

    private func next(_ out: AVAssetReaderOutput) -> CMSampleBuffer? {
        guard reader.status == .reading else { return nil }
        return out.copyNextSampleBuffer()
    }

    private func readError(_ fallback: ImportError) -> ImportError {
        if isCancelled() { return .cancelled }
        if let e = reader.error { return .failed(e.localizedDescription) }
        return fallback
    }

    private func waitReady(_ w: TrackWriter) throws {
        let start = DispatchTime.now().uptimeNanoseconds
        while !w.isReadyForMoreMediaData {
            if isCancelled() { throw ImportError.cancelled }
            if let f = w.failed { throw ImportError.failed(f) }
            let waited = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
            if waited > ImportTranscoder.stallTimeoutS {
                throw ImportError.failed("The video encoder stopped responding.")
            }
            usleep(1_000)
        }
    }

    private func appendVideo(_ sb: CMSampleBuffer, origin: Int64) throws {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        let rec = HostTime.ns(CMSampleBufferGetPresentationTimeStamp(sb)) - origin
        guard rec >= 0 else { return }
        SampleBuffers.tagBT709(pb)
        try waitReady(videoWriter)
        if case .failed(let why) = videoWriter.appendVideo(pb, recNs: rec) { throw ImportError.failed(why) }
        report(rec)
    }

    private func appendAudio(_ sb: CMSampleBuffer, origin: Int64, writer: TrackWriter) throws {
        guard let asbd = SampleBuffers.asbd(of: sb), asbd.mSampleRate > 0 else { return }
        let rate = Int64(asbd.mSampleRate.rounded())
        let frames = Int64(CMSampleBufferGetNumSamples(sb))
        guard frames > 0 else { return }
        var buffer = sb
        var rec = HostTime.ns(CMSampleBufferGetPresentationTimeStamp(sb)) - origin
        if rec < 0 {
            let skip = AudioGapFiller.nsToFrames(-rec, rate: rate)
            guard skip < frames else { return }
            buffer = try SampleBuffers.dropping(sb, leadingFrames: Int(skip))
            rec = 0
        }
        try waitReady(writer)
        if case .failed(let why) = writer.appendAudio(buffer, recNs: rec) { throw ImportError.failed(why) }
    }

    private func report(_ recNs: Int64) {
        guard durationNs > 0 else { return }
        let p = min(max(Double(recNs) / Double(durationNs), 0), 0.99)
        if p - lastProgress >= 0.01 {
            lastProgress = p
            progress(p)
        }
    }
}
