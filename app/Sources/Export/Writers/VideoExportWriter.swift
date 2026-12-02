import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// Pulls NV12 frames and float audio from an `ExportFrameSource` into an AVAssetWriter
/// (docs/PLAN.md D.7 "Export", G.2 "Export runner"). Each input has its own serial queue and a
/// `requestMediaDataWhenReady` loop; control work (start, restart, finish, cancel) runs on a third
/// serial queue. `pause()` stops pulling while the scene is inactive; if the writer fails in an
/// attempt that was paused, the partial file is deleted, the source restarts and the export
/// starts again from frame 0 (D.6).
nonisolated final class VideoExportWriter: @unchecked Sendable {
    static let audioBlockFrames: UInt32 = 4_800
    static let defaultAudioBitrate = 160_000
    static let defaultMaxRestarts = 8

    let outputURL: URL
    private let source: any ExportFrameSource
    private let info: ExportInfoValue
    private let audioBitrate: Int
    private let maxRestarts: Int
    private let progress: @Sendable (ExportWriteProgress) -> Void
    private let completion: @Sendable (Result<URL, ExportWriterError>) -> Void

    private let gate = ExportPullGate()
    private let control = DispatchQueue(label: "simple-capture.export.control", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "simple-capture.export.video", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "simple-capture.export.audio", qos: .userInitiated)

    private let lock = NSLock()
    private var current: VideoExportAttempt?
    private var restarts = 0
    private var done = false
    private var cancelRequested = false
    private var started = false

    // Control queue only.
    private var restartPending = false
    private var watchdog: DispatchSourceTimer?

    init(
        source: any ExportFrameSource,
        outputURL: URL,
        audioBitrate: Int = VideoExportWriter.defaultAudioBitrate,
        maxRestarts: Int = VideoExportWriter.defaultMaxRestarts,
        progress: @escaping @Sendable (ExportWriteProgress) -> Void = { _ in },
        completion: @escaping @Sendable (Result<URL, ExportWriterError>) -> Void
    ) {
        self.source = source
        self.info = source.info()
        self.outputURL = outputURL
        self.audioBitrate = audioBitrate
        self.maxRestarts = maxRestarts
        self.progress = progress
        self.completion = completion
    }

    /// How many times the export started again from frame 0.
    var restartCount: Int { lock.withLock { restarts } }

    var isPaused: Bool { gate.isPaused }

    /// The AVAssetWriter attempt being written; a restart replaces it.
    var currentAttempt: VideoExportAttempt? { lock.withLock { current } }

    /// Rises when an attempt begins and again when a restart starts tearing the old one down.
    var attemptGeneration: Int { gate.generation }

    func start() {
        control.async { self.startOnControl() }
    }

    /// Stops pulling frames. Returns once no frame is being rendered or appended.
    func pause() {
        gate.pause()
    }

    func resume() {
        gate.resume()
        control.async { self.afterResume() }
    }

    /// Stops the export, deletes the partial file and completes with `.cancelled`.
    func cancel() {
        let first = lock.withLock { () -> Bool in
            guard !done, !cancelRequested else { return false }
            cancelRequested = true
            return true
        }
        guard first else { return }
        source.cancel()
        control.async { self.cancelOnControl() }
    }

    // MARK: Control queue

    private func startOnControl() {
        let go = lock.withLock { () -> Bool in
            guard !started, !done, !cancelRequested else { return false }
            started = true
            return true
        }
        guard go else { return }
        if let problem = Self.validate(info) {
            finishFailure(.unsupported(problem))
            return
        }
        startWatchdog()
        beginAttempt()
    }

    static func validate(_ info: ExportInfoValue) -> String? {
        guard info.kind == .video else { return "a GIF export needs the GIF writer" }
        guard info.width > 0, info.height > 0, info.fps > 0, info.frames > 0 else {
            return "\(info.width)x\(info.height) at \(info.fps) fps, \(info.frames) frames"
        }
        guard ["h264", "hevc"].contains(info.videoCodec) else { return "codec \(info.videoCodec)" }
        guard ["mp4", "mov"].contains(info.container) else { return "container \(info.container)" }
        if info.hasAudio {
            guard info.sampleRate > 0, (1...2).contains(info.channels) else {
                return "audio \(info.sampleRate) Hz, \(info.channels) channels"
            }
        }
        return nil
    }

    private func beginAttempt() {
        let generation = gate.beginGeneration()
        try? FileManager.default.removeItem(at: outputURL)
        let attempt: VideoExportAttempt
        do {
            attempt = try VideoExportAttempt(
                generation: generation, info: info, url: outputURL, audioBitrate: audioBitrate)
        } catch let error as ExportWriterError {
            finishFailure(error)
            return
        } catch {
            finishFailure(.writer(error.localizedDescription))
            return
        }
        let live = lock.withLock { () -> Bool in
            guard !done, !cancelRequested else { return false }
            current = attempt
            return true
        }
        guard live else {
            attempt.writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            return
        }
        attempt.videoInput.requestMediaDataWhenReady(on: videoQueue) { [self] in
            pumpVideo(attempt)
        }
        if let audio = attempt.audioInput {
            audio.requestMediaDataWhenReady(on: audioQueue) { [self] in
                pumpAudio(attempt)
            }
        }
    }

    private func isCurrent(_ attempt: VideoExportAttempt) -> Bool {
        lock.withLock { current === attempt && !done && !cancelRequested }
    }

    private func inputFinished(_ attempt: VideoExportAttempt, video: Bool) {
        guard isCurrent(attempt) else { return }
        if video { attempt.videoDone = true } else { attempt.audioDone = true }
        guard attempt.videoDone, attempt.audioDone, !attempt.finishing else { return }
        attempt.finishing = true
        let end = max(attempt.videoEndIndex, 1)
        attempt.writer.endSession(atSourceTime: CMTime(value: Int64(end), timescale: Int32(info.fps)))
        attempt.writer.finishWriting { [self] in
            control.async { self.finishedWriting(attempt) }
        }
    }

    private func finishedWriting(_ attempt: VideoExportAttempt) {
        guard isCurrent(attempt) else { return }
        guard attempt.status == .completed else {
            handleWriterFailure(attempt)
            return
        }
        lock.withLock { done = true }
        stopWatchdog()
        gate.stop()
        source.finish(error: nil)
        completion(.success(outputURL))
    }

    private func handleWriterFailure(_ attempt: VideoExportAttempt) {
        guard isCurrent(attempt), !attempt.failureHandled else { return }
        attempt.failureHandled = true
        let away = gate.wasAwayThisGeneration
        let canRestart = lock.withLock { restarts < maxRestarts }
        guard away, canRestart else {
            finishFailure(.writer(attempt.failureReason))
            return
        }
        if gate.isPaused {
            restartPending = true
        } else {
            restartNow()
        }
    }

    private func restartNow() {
        guard let old = lock.withLock({ current }), isCurrent(old) else { return }
        gate.beginGeneration()
        gate.waitIdle()
        if old.writer.status == .writing { old.writer.cancelWriting() }
        try? FileManager.default.removeItem(at: outputURL)
        lock.withLock { restarts += 1 }
        source.restart()
        beginAttempt()
    }

    private func afterResume() {
        if restartPending {
            restartPending = false
            restartNow()
        } else {
            checkFailed()
        }
    }

    private func checkFailed() {
        guard !gate.isPaused, let attempt = lock.withLock({ current }), isCurrent(attempt) else { return }
        if attempt.status == .failed { handleWriterFailure(attempt) }
    }

    private func finishFailure(_ error: ExportWriterError) {
        if lock.withLock({ cancelRequested }) {
            cancelOnControl()
            return
        }
        let first = lock.withLock { () -> Bool in
            guard !done else { return false }
            done = true
            return true
        }
        guard first else { return }
        stopWatchdog()
        gate.stop()
        let attempt = lock.withLock { current }
        if let attempt, attempt.writer.status == .writing { attempt.writer.cancelWriting() }
        try? FileManager.default.removeItem(at: outputURL)
        source.finish(error: error.message)
        completion(.failure(error))
    }

    private func cancelOnControl() {
        let first = lock.withLock { () -> Bool in
            guard !done else { return false }
            done = true
            return true
        }
        guard first else { return }
        stopWatchdog()
        gate.stop()
        let attempt = lock.withLock { current }
        if let attempt, attempt.writer.status == .writing { attempt.writer.cancelWriting() }
        try? FileManager.default.removeItem(at: outputURL)
        completion(.failure(.cancelled))
    }

    /// A writer that fails while no input is asking for data never calls the pull blocks again,
    /// so the control queue also polls the status.
    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: control)
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250))
        timer.setEventHandler { [weak self] in self?.checkFailed() }
        timer.resume()
        watchdog = timer
    }

    private func stopWatchdog() {
        watchdog?.cancel()
        watchdog = nil
    }

    // MARK: Pull loops

    private func pumpVideo(_ attempt: VideoExportAttempt) {
        while attempt.videoInput.isReadyForMoreMediaData {
            guard gate.enter(generation: attempt.generation) else { return }
            let step = videoStep(attempt)
            gate.leave()
            switch step {
            case .wrote(let done):
                progress(
                    ExportWriteProgress(
                        framesDone: done, framesTotal: info.frames, restarts: restartCount))
            case .stop:
                return
            }
        }
    }

    private enum Step {
        case wrote(UInt64)
        case stop
    }

    private func videoStep(_ attempt: VideoExportAttempt) -> Step {
        guard attempt.status == .writing else {
            control.async { self.handleWriterFailure(attempt) }
            return .stop
        }
        let frame: VideoFrameValue?
        do {
            frame = try source.nextVideo()
        } catch {
            control.async { self.finishFailure(.source("\(error)")) }
            return .stop
        }
        guard attempt.status == .writing else {
            control.async { self.handleWriterFailure(attempt) }
            return .stop
        }
        guard let frame else {
            attempt.videoInput.markAsFinished()
            control.async { self.inputFinished(attempt, video: true) }
            return .stop
        }
        let buffer: CVPixelBuffer
        do {
            buffer = try NV12PixelBuffer.make(
                frame.nv12, width: Int(info.width), height: Int(info.height),
                pool: attempt.adaptor.pixelBufferPool)
        } catch let error as ExportWriterError {
            control.async { self.finishFailure(error) }
            return .stop
        } catch {
            control.async { self.finishFailure(.badFrame("\(error)")) }
            return .stop
        }
        let pts = CMTime(value: Int64(frame.index), timescale: Int32(info.fps))
        guard attempt.adaptor.append(buffer, withPresentationTime: pts) else {
            control.async { self.handleWriterFailure(attempt) }
            return .stop
        }
        attempt.framesWritten += 1
        attempt.videoEndIndex = max(attempt.videoEndIndex, frame.index + 1)
        return .wrote(attempt.framesWritten)
    }

    private func pumpAudio(_ attempt: VideoExportAttempt) {
        guard let input = attempt.audioInput, let format = attempt.audioFormat else { return }
        while input.isReadyForMoreMediaData {
            guard gate.enter(generation: attempt.generation) else { return }
            let keepGoing = audioStep(attempt, input: input, format: format)
            gate.leave()
            if !keepGoing { return }
        }
    }

    private func audioStep(
        _ attempt: VideoExportAttempt, input: AVAssetWriterInput, format: CMAudioFormatDescription
    ) -> Bool {
        guard attempt.status == .writing else {
            control.async { self.handleWriterFailure(attempt) }
            return false
        }
        let block: AudioBlockValue?
        do {
            block = try source.nextAudio(maxFrames: Self.audioBlockFrames)
        } catch {
            control.async { self.finishFailure(.source("\(error)")) }
            return false
        }
        guard attempt.status == .writing else {
            control.async { self.handleWriterFailure(attempt) }
            return false
        }
        guard let block else {
            input.markAsFinished()
            control.async { self.inputFinished(attempt, video: false) }
            return false
        }
        let sample: CMSampleBuffer?
        do {
            sample = try PCMSampleBuffer.make(
                block, format: format, sampleRate: Int32(info.sampleRate), channels: Int(info.channels))
        } catch let error as ExportWriterError {
            control.async { self.finishFailure(error) }
            return false
        } catch {
            control.async { self.finishFailure(.badFrame("\(error)")) }
            return false
        }
        guard let sample else { return true }
        guard input.append(sample) else {
            control.async { self.handleWriterFailure(attempt) }
            return false
        }
        return true
    }
}

/// One AVAssetWriter and its inputs. A restart throws the attempt away and builds a new one.
nonisolated final class VideoExportAttempt: @unchecked Sendable {
    let generation: Int
    let writer: AVAssetWriter
    let videoInput: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    let audioInput: AVAssetWriterInput?
    let audioFormat: CMAudioFormatDescription?

    // Control queue only.
    var videoDone = false
    var audioDone: Bool
    var finishing = false
    var failureHandled = false

    // Video queue only until the video input is finished; read on the control queue after.
    var framesWritten: UInt64 = 0
    var videoEndIndex: UInt64 = 0

    private let failureLock = NSLock()
    private var forcedFailure: String?

    /// The writer's status, or `.failed` once `forceFailure(_:)` was called.
    var status: AVAssetWriter.Status {
        failureLock.withLock { forcedFailure } == nil ? writer.status : .failed
    }

    var failureReason: String {
        failureLock.withLock { forcedFailure }
            ?? writer.error?.localizedDescription ?? "writer status \(writer.status.rawValue)"
    }

    /// Treats the attempt as failed from now on, as AVAssetWriter reports a failure it hits on its
    /// own threads (an encoder or media-services error while the app is away). Tests use it to fail
    /// a writer at a chosen moment; a backwards timestamp only fails it some frames later.
    func forceFailure(_ reason: String) {
        failureLock.withLock { forcedFailure = forcedFailure ?? reason }
    }

    init(generation: Int, info: ExportInfoValue, url: URL, audioBitrate: Int) throws {
        self.generation = generation
        let fileType: AVFileType = info.container == "mp4" ? .mp4 : .mov
        let writer = try AVAssetWriter(outputURL: url, fileType: fileType)
        writer.shouldOptimizeForNetworkUse = true

        let video = AVAssetWriterInput(
            mediaType: .video, outputSettings: Self.videoSettings(info))
        video.expectsMediaDataInRealTime = false
        guard writer.canAdd(video) else {
            throw ExportWriterError.unsupported(
                "\(info.videoCodec) at \(info.width)x\(info.height) in \(info.container)")
        }
        writer.add(video)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: video,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: Int(info.width),
                kCVPixelBufferHeightKey as String: Int(info.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ])

        var audioInput: AVAssetWriterInput?
        var audioFormat: CMAudioFormatDescription?
        if info.hasAudio {
            let format = try PCMSampleBuffer.formatDescription(
                sampleRate: Double(info.sampleRate), channels: Int(info.channels))
            let audio = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: Double(info.sampleRate),
                    AVNumberOfChannelsKey: Int(info.channels),
                    AVEncoderBitRateKey: audioBitrate,
                ],
                sourceFormatHint: format)
            audio.expectsMediaDataInRealTime = false
            guard writer.canAdd(audio) else {
                throw ExportWriterError.unsupported("AAC \(info.sampleRate) Hz in \(info.container)")
            }
            writer.add(audio)
            audioInput = audio
            audioFormat = format
        }

        guard writer.startWriting() else {
            throw ExportWriterError.writer(writer.error?.localizedDescription ?? "the writer did not start")
        }
        writer.startSession(atSourceTime: .zero)

        self.writer = writer
        self.videoInput = video
        self.adaptor = adaptor
        self.audioInput = audioInput
        self.audioFormat = audioFormat
        self.audioDone = !info.hasAudio
    }

    /// When the plan gives no bitrate: about 0.1 bit per pixel per frame (H.264), 0.07 (HEVC).
    static func videoBitrate(_ info: ExportInfoValue) -> Int {
        if info.bitrate > 0 { return Int(clamping: info.bitrate) }
        let bpp = info.videoCodec == "hevc" ? 0.07 : 0.1
        return max(500_000, Int(Double(info.width) * Double(info.height) * Double(info.fps) * bpp))
    }

    static func videoSettings(_ info: ExportInfoValue) -> [String: Any] {
        let hevc = info.videoCodec == "hevc"
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: videoBitrate(info),
            AVVideoExpectedSourceFrameRateKey: Int(info.fps),
            AVVideoMaxKeyFrameIntervalKey: Int(info.fps) * 2,
            AVVideoProfileLevelKey: hevc
                ? kVTProfileLevel_HEVC_Main_AutoLevel as String : AVVideoProfileLevelH264HighAutoLevel,
        ]
        return [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(info.width),
            AVVideoHeightKey: Int(info.height),
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
    }
}

/// Copies tightly packed NV12 into a `420v` pixel buffer, honouring its row strides.
nonisolated enum NV12PixelBuffer {
    static func expectedSize(width: Int, height: Int) -> Int {
        width * height + chromaRowBytes(width) * chromaRows(height)
    }

    static func chromaRowBytes(_ width: Int) -> Int { (width + 1) / 2 * 2 }
    static func chromaRows(_ height: Int) -> Int { (height + 1) / 2 }

    static func make(_ nv12: Data, width: Int, height: Int, pool: CVPixelBufferPool?) throws -> CVPixelBuffer
    {
        let need = expectedSize(width: width, height: height)
        guard nv12.count >= need else {
            throw ExportWriterError.badFrame(
                "\(nv12.count) bytes of NV12, \(need) needed for \(width)x\(height)")
        }
        var out: CVPixelBuffer?
        var status: CVReturn
        if let pool {
            status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        } else {
            let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
            status = CVPixelBufferCreate(
                nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                attrs as CFDictionary, &out)
        }
        guard status == kCVReturnSuccess, let buffer = out else {
            throw ExportWriterError.writer("no pixel buffer (CoreVideo \(status))")
        }
        guard CVPixelBufferGetPlaneCount(buffer) == 2,
            CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == height
        else {
            throw ExportWriterError.writer("the pixel buffer pool does not match \(width)x\(height)")
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let lumaSize = width * height
        let cRow = chromaRowBytes(width)
        nv12.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            guard let base = src.baseAddress else { return }
            copyPlane(buffer, plane: 0, from: base, rowBytes: width, rows: height)
            copyPlane(buffer, plane: 1, from: base + lumaSize, rowBytes: cRow, rows: chromaRows(height))
        }
        tagBT709(buffer)
        return buffer
    }

    static func tagBT709(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(
            buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2,
            .shouldPropagate)
        CVBufferSetAttachment(
            buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2,
            .shouldPropagate)
        CVBufferSetAttachment(
            buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }

    private static func copyPlane(
        _ buffer: CVPixelBuffer, plane: Int, from src: UnsafeRawPointer, rowBytes: Int, rows: Int
    ) {
        guard let dst = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { return }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
        let planeRows = min(rows, CVPixelBufferGetHeightOfPlane(buffer, plane))
        let copy = min(rowBytes, stride)
        if stride == rowBytes {
            dst.copyMemory(from: src, byteCount: rowBytes * planeRows)
            return
        }
        for row in 0..<planeRows {
            (dst + row * stride).copyMemory(from: src + row * rowBytes, byteCount: copy)
        }
    }
}

/// Wraps interleaved little-endian f32 blocks in LPCM `CMSampleBuffer`s.
nonisolated enum PCMSampleBuffer {
    static func formatDescription(sampleRate: Double, channels: Int) throws -> CMAudioFormatDescription {
        let bytesPerFrame = UInt32(4 * channels)
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: bytesPerFrame,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0)
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = channels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
        var out: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &asbd, layoutSize: MemoryLayout<AudioChannelLayout>.size, layout: &layout,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &out)
        guard status == noErr, let out else {
            throw ExportWriterError.writer("no audio format (CoreMedia \(status))")
        }
        return out
    }

    /// Returns nil for an empty block.
    static func make(
        _ block: AudioBlockValue, format: CMAudioFormatDescription, sampleRate: Int32, channels: Int
    ) throws -> CMSampleBuffer? {
        let bytesPerFrame = 4 * channels
        guard block.pcmF32le.count % bytesPerFrame == 0 else {
            throw ExportWriterError.badFrame(
                "an audio block of \(block.pcmF32le.count) bytes is not whole \(channels)-channel f32 frames")
        }
        let frames = block.pcmF32le.count / bytesPerFrame
        guard frames > 0 else { return nil }
        let length = block.pcmF32le.count
        var blockBuffer: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: length,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &blockBuffer)
        guard status == kCMBlockBufferNoErr, let blockBuffer else {
            throw ExportWriterError.writer("no audio block buffer (CoreMedia \(status))")
        }
        status = block.pcmF32le.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> OSStatus in
            guard let base = src.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: base, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: length)
        }
        guard status == kCMBlockBufferNoErr else {
            throw ExportWriterError.writer("copying audio failed (CoreMedia \(status))")
        }
        var sample: CMSampleBuffer?
        status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: blockBuffer, formatDescription: format, sampleCount: frames,
            presentationTimeStamp: CMTime(value: Int64(block.firstFrame), timescale: sampleRate),
            packetDescriptions: nil, sampleBufferOut: &sample)
        guard status == noErr, let sample else {
            throw ExportWriterError.writer("no audio sample buffer (CoreMedia \(status))")
        }
        return sample
    }
}
