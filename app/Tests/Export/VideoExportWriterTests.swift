import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
import UniformTypeIdentifiers

@testable import SimpleCapture

/// docs/PLAN.md M0.10 and M6.2: AVAssetWriter output checked with AVURLAsset.
@Suite(.serialized, .timeLimit(.minutes(3)))
struct VideoExportWriterTests {
    @Test func h264MP4MatchesThePlan() async throws {
        let source = SyntheticFrameSource.video(
            width: 640, height: 360, fps: 30, frames: 30, codec: "h264", container: "mp4", bitrate: 4_000_000)
        let url = try await export(source, to: scratchURL("h264.mp4"))
        try await checkVideoFile(url, source: source, codec: kCMVideoCodecType_H264)
        #expect(source.finishes == [nil])
        try? FileManager.default.removeItem(at: url)
    }

    @Test func hevcMOVMatchesThePlan() async throws {
        let source = SyntheticFrameSource.video(
            width: 640, height: 360, fps: 24, frames: 24, codec: "hevc", container: "mov")
        let url = try await export(source, to: scratchURL("hevc.mov"))
        try await checkVideoFile(url, source: source, codec: kCMVideoCodecType_HEVC)
        let fileType = try url.resourceValues(forKeys: [.contentTypeKey]).contentType
        #expect(fileType == .quickTimeMovie)
        try? FileManager.default.removeItem(at: url)
    }

    @Test func videoWithoutAudioHasNoAudioTrack() async throws {
        let source = SyntheticFrameSource.video(
            width: 320, height: 180, fps: 30, frames: 15, codec: "h264", container: "mp4", hasAudio: false)
        let url = try await export(source, to: scratchURL("silent.mp4"))
        let asset = AVURLAsset(url: url)
        #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        try? FileManager.default.removeItem(at: url)
    }

    @Test func progressReachesTheLastFrame() async throws {
        let source = SyntheticFrameSource.video(
            width: 320, height: 180, fps: 30, frames: 30, codec: "h264", container: "mp4")
        let box = ExportCompletionBox()
        let url = scratchURL("progress.mp4")
        let writer = VideoExportWriter(
            source: source, outputURL: url, progress: { box.report($0) }, completion: { box.complete($0) })
        writer.start()
        let result = try #require(await box.wait())
        #expect((try? result.get()) == url)
        let last = try #require(box.progress)
        #expect(last.framesDone == 30)
        #expect(last.framesTotal == 30)
        #expect(last.fraction == 1)
        try? FileManager.default.removeItem(at: url)
    }

    @Test func cancelLeavesNoFile() async throws {
        let source = SyntheticFrameSource.video(
            width: 320, height: 180, fps: 30, frames: 300, codec: "h264", container: "mp4", pullDelay: 0.01)
        let box = ExportCompletionBox()
        let url = scratchURL("cancel.mp4")
        let writer = VideoExportWriter(source: source, outputURL: url, completion: { box.complete($0) })
        writer.start()
        #expect(await waitUntil { source.videoPulls >= 5 })
        writer.cancel()
        let result = try #require(await box.wait())
        #expect(result == .failure(.cancelled))
        try await Task.sleep(for: .milliseconds(200))
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(source.cancels == 1)
        #expect(source.finishes.isEmpty)
        #expect(box.callCount == 1)
    }

    @Test func pauseStopsPullingAndResumeCompletes() async throws {
        let source = SyntheticFrameSource.video(
            width: 320, height: 180, fps: 30, frames: 90, codec: "h264", container: "mp4", pullDelay: 0.005)
        let box = ExportCompletionBox()
        let url = scratchURL("pause.mp4")
        let writer = VideoExportWriter(source: source, outputURL: url, completion: { box.complete($0) })
        writer.start()
        #expect(await waitUntil { source.videoPulls >= 10 })
        writer.pause()
        let atPause = source.videoPulls
        try await Task.sleep(for: .milliseconds(300))
        #expect(source.videoPulls == atPause)
        #expect(box.callCount == 0)
        writer.resume()
        let result = try #require(await box.wait())
        #expect((try? result.get()) == url)
        #expect(writer.restartCount == 0)
        try await checkVideoFile(url, source: source, codec: kCMVideoCodecType_H264)
        try? FileManager.default.removeItem(at: url)
    }

    @Test func writerFailureAfterPauseRestartsFromFrameZero() async throws {
        let source = SyntheticFrameSource.video(
            width: 320, height: 180, fps: 30, frames: 90, codec: "h264", container: "mp4", pullDelay: 0.005)
        let box = ExportCompletionBox()
        let url = scratchURL("restart.mp4")
        let writer = VideoExportWriter(source: source, outputURL: url, completion: { box.complete($0) })
        writer.start()
        #expect(await waitUntil { source.videoPulls >= 10 })
        writer.pause()
        source.regressNextFrame()
        writer.resume()
        let result = try #require(await box.wait())
        #expect((try? result.get()) == url)
        #expect(writer.restartCount == 1)
        #expect(source.restarts == 1)
        #expect(source.finishes == [nil])
        try await checkVideoFile(url, source: source, codec: kCMVideoCodecType_H264)
        try? FileManager.default.removeItem(at: url)
    }

    /// D.6 on a device: the writer fails while a render is in flight as the scene resigns active,
    /// so the pull finds the failure while paused. Nothing restarts until `resume()`, then the
    /// export starts again from the source's frame 0.
    @Test func writerFailureFoundWhilePausedRestartsOnlyAfterResume() async throws {
        let source = SyntheticFrameSource.video(
            width: 320, height: 180, fps: 30, frames: 90, codec: "h264", container: "mp4", pullDelay: 0.005)
        let box = ExportCompletionBox()
        let url = scratchURL("restart-paused.mp4")
        let writer = VideoExportWriter(source: source, outputURL: url, completion: { box.complete($0) })
        writer.start()
        #expect(await waitUntil { source.videoPulls >= 10 })
        source.holdNextVideo()
        #expect(await waitUntil { source.isHolding })

        let paused = ExportFlag()
        DispatchQueue.global().async {
            writer.pause()
            paused.set()
        }
        #expect(await waitUntil { writer.isPaused })
        #expect(!paused.isSet)
        let attempt = try #require(writer.currentAttempt)
        attempt.forceFailure("encoder failed in the background")
        source.releaseHold()
        #expect(await waitUntil { paused.isSet })

        try await Task.sleep(for: .milliseconds(600))
        #expect(source.restarts == 0)
        #expect(writer.restartCount == 0)
        #expect(box.callCount == 0)
        #expect(writer.currentAttempt === attempt)

        writer.resume()
        let result = try #require(await box.wait())
        #expect((try? result.get()) == url)
        #expect(writer.restartCount == 1)
        #expect(source.restarts == 1)
        #expect(source.finishes == [nil])
        #expect(writer.currentAttempt !== attempt)
        try await checkVideoFile(url, source: source, codec: kCMVideoCodecType_H264)
        try? FileManager.default.removeItem(at: url)
    }

    /// The writer fails while paused with no pull running: neither the watchdog nor anything else
    /// restarts it while paused; `resume()` finds it and starts again from frame 0.
    @Test func writerFailureWhileIdleAndPausedIsFoundOnResume() async throws {
        let source = SyntheticFrameSource.video(
            width: 320, height: 180, fps: 30, frames: 90, codec: "h264", container: "mp4", pullDelay: 0.005)
        let box = ExportCompletionBox()
        let url = scratchURL("restart-idle.mp4")
        let writer = VideoExportWriter(source: source, outputURL: url, completion: { box.complete($0) })
        writer.start()
        #expect(await waitUntil { source.videoPulls >= 10 })
        writer.pause()
        let attempt = try #require(writer.currentAttempt)
        attempt.forceFailure("media services were reset")
        try await Task.sleep(for: .milliseconds(600))
        #expect(source.restarts == 0)
        #expect(box.callCount == 0)

        writer.resume()
        let result = try #require(await box.wait())
        #expect((try? result.get()) == url)
        #expect(writer.restartCount == 1)
        #expect(source.restarts == 1)
        try await checkVideoFile(url, source: source, codec: kCMVideoCodecType_H264)
        try? FileManager.default.removeItem(at: url)
    }

    /// A writer that fails while no pull is running (the only input is stuck in a slow render) is
    /// found by the control queue's watchdog, which restarts the export once the render returns.
    @Test func watchdogFindsAFailureNoPullSees() async throws {
        let source = SyntheticFrameSource.video(
            width: 320, height: 180, fps: 30, frames: 90, codec: "h264", container: "mp4", hasAudio: false,
            pullDelay: 0.005)
        let box = ExportCompletionBox()
        let url = scratchURL("watchdog.mp4")
        let writer = VideoExportWriter(source: source, outputURL: url, completion: { box.complete($0) })
        writer.start()
        #expect(await waitUntil { source.videoPulls >= 5 })
        writer.pause()
        writer.resume()
        let resumedAt = source.videoPulls
        #expect(await waitUntil { source.videoPulls >= resumedAt + 5 })
        source.holdNextVideo()
        #expect(await waitUntil { source.isHolding })

        let attempt = try #require(writer.currentAttempt)
        let generation = writer.attemptGeneration
        attempt.forceFailure("encoder failed")
        #expect(await waitUntil(seconds: 3) { writer.attemptGeneration > generation })
        #expect(source.isHolding)
        source.releaseHold()

        let result = try #require(await box.wait())
        #expect((try? result.get()) == url)
        #expect(writer.restartCount == 1)
        #expect(source.restarts == 1)
        #expect(source.finishes == [nil])
        try await checkVideoFile(url, source: source, codec: kCMVideoCodecType_H264)
        try? FileManager.default.removeItem(at: url)
    }

    @Test func forcedFailureWithoutPauseIsAnError() async throws {
        let source = SyntheticFrameSource.video(
            width: 320, height: 180, fps: 30, frames: 90, codec: "h264", container: "mp4", pullDelay: 0.005)
        let box = ExportCompletionBox()
        let url = scratchURL("forced.mp4")
        let writer = VideoExportWriter(source: source, outputURL: url, completion: { box.complete($0) })
        writer.start()
        #expect(await waitUntil { source.videoPulls >= 10 })
        try #require(writer.currentAttempt).forceFailure("encoder failed")
        let result = try #require(await box.wait())
        #expect(result == .failure(.writer("encoder failed")))
        #expect(source.restarts == 0)
        #expect(source.finishes == [ExportWriterError.writer("encoder failed").message])
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func writerFailureWithoutPauseIsAnError() async throws {
        let source = SyntheticFrameSource.video(
            width: 320, height: 180, fps: 30, frames: 90, codec: "h264", container: "mp4", pullDelay: 0.005)
        let box = ExportCompletionBox()
        let url = scratchURL("fail.mp4")
        let writer = VideoExportWriter(source: source, outputURL: url, completion: { box.complete($0) })
        writer.start()
        #expect(await waitUntil { source.videoPulls >= 10 })
        source.regressNextFrame()
        let result = try #require(await box.wait())
        guard case .failure(.writer) = result else {
            Issue.record("expected a writer failure, got \(result)")
            return
        }
        #expect(writer.restartCount == 0)
        #expect(source.restarts == 0)
        #expect(source.finishes.count == 1)
        #expect(source.finishes.first.flatMap { $0 } != nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func unsupportedFormatsAreRefused() async throws {
        for (codec, container) in [("vp9", "mp4"), ("h264", "webm"), ("prores", "mov")] {
            let source = SyntheticFrameSource.video(
                width: 320, height: 180, fps: 30, frames: 10, codec: codec, container: container)
            let box = ExportCompletionBox()
            let writer = VideoExportWriter(
                source: source, outputURL: scratchURL("bad.\(container)"), completion: { box.complete($0) })
            writer.start()
            let result = try #require(await box.wait())
            guard case .failure(.unsupported) = result else {
                Issue.record("\(codec)/\(container): expected unsupported, got \(result)")
                continue
            }
            #expect(source.videoPulls == 0)
        }
    }

    @Test func nv12CopyHonoursRowStride() throws {
        let width = 202
        let height = 50
        let nv12 = SyntheticFrameSource.nv12(width: width, height: height)
        let buffer = try NV12PixelBuffer.make(nv12, width: width, height: height, pool: nil)
        #expect(CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let cStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        #expect(yStride >= width)
        let y = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)).assumingMemoryBound(
            to: UInt8.self)
        let c = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)).assumingMemoryBound(
            to: UInt8.self)
        var mismatches = 0
        for row in 0..<height {
            for col in 0..<width where y[row * yStride + col] != nv12[row * width + col] {
                mismatches += 1
            }
        }
        for row in 0..<(height / 2) {
            for col in 0..<width where c[row * cStride + col] != nv12[width * height + row * width + col] {
                mismatches += 1
            }
        }
        #expect(mismatches == 0)
        let primaries = CVBufferCopyAttachment(buffer, kCVImageBufferColorPrimariesKey, nil) as? String
        #expect(primaries == kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
        let matrix = CVBufferCopyAttachment(buffer, kCVImageBufferYCbCrMatrixKey, nil) as? String
        #expect(matrix == kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)
    }

    @Test func shortNV12IsRejected() {
        #expect(throws: ExportWriterError.self) {
            try NV12PixelBuffer.make(Data(count: 10), width: 64, height: 64, pool: nil)
        }
    }

    @Test func audioBlocksBecomeTimedLPCMSamples() throws {
        let format = try PCMSampleBuffer.formatDescription(sampleRate: 48_000, channels: 2)
        let pcm = [Float](repeating: 0.5, count: 4_800 * 2).withUnsafeBufferPointer { Data(buffer: $0) }
        let sample = try #require(
            try PCMSampleBuffer.make(
                AudioBlockValue(firstFrame: 9_600, pcmF32le: pcm), format: format, sampleRate: 48_000,
                channels: 2))
        #expect(CMSampleBufferGetNumSamples(sample) == 4_800)
        #expect(CMSampleBufferGetPresentationTimeStamp(sample).seconds == 0.2)
        #expect(abs(CMSampleBufferGetDuration(sample).seconds - 0.1) < 1e-9)
        #expect(
            try PCMSampleBuffer.make(
                AudioBlockValue(firstFrame: 0, pcmF32le: Data()), format: format, sampleRate: 48_000,
                channels: 2) == nil)
        #expect(throws: ExportWriterError.self) {
            try PCMSampleBuffer.make(
                AudioBlockValue(firstFrame: 0, pcmF32le: Data(count: 6)), format: format, sampleRate: 48_000,
                channels: 2)
        }
    }

    // MARK: Helpers

    private func export(_ source: SyntheticFrameSource, to url: URL) async throws -> URL {
        let box = ExportCompletionBox()
        let writer = VideoExportWriter(source: source, outputURL: url, completion: { box.complete($0) })
        writer.start()
        let result = try #require(await box.wait())
        return try result.get()
    }

    private func checkVideoFile(_ url: URL, source: SyntheticFrameSource, codec: CMVideoCodecType)
        async throws
    {
        let info = source.info()
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        #expect(videoTracks.count == 1)
        let video = try #require(videoTracks.first)
        let (formats, size, rate, videoRange) = try await video.load(
            .formatDescriptions, .naturalSize, .nominalFrameRate, .timeRange)
        let format = try #require(formats.first)
        #expect(CMFormatDescriptionGetMediaSubType(format) == codec)
        #expect(Int(size.width) == Int(info.width))
        #expect(Int(size.height) == Int(info.height))
        #expect(abs(Double(rate) - Double(info.fps)) < 0.01)

        let frame = 1 / Double(info.fps)
        let planned = Double(info.frames) / Double(info.fps)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - planned) <= frame, "duration \(duration) vs \(planned)")
        #expect(abs(videoRange.duration.seconds - planned) <= frame)

        #expect(
            extensionValue(format, kCMFormatDescriptionExtension_ColorPrimaries)
                == kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String)
        #expect(
            extensionValue(format, kCMFormatDescriptionExtension_TransferFunction)
                == kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String)
        #expect(
            extensionValue(format, kCMFormatDescriptionExtension_YCbCrMatrix)
                == kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String)

        if info.hasAudio {
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            #expect(audioTracks.count == 1)
            let audio = try #require(audioTracks.first)
            let (audioFormats, audioRange) = try await audio.load(.formatDescriptions, .timeRange)
            let audioFormat = try #require(audioFormats.first)
            let asbd = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(audioFormat)?.pointee)
            #expect(asbd.mFormatID == kAudioFormatMPEG4AAC)
            #expect(asbd.mSampleRate == 48_000)
            #expect(asbd.mChannelsPerFrame == 2)
            let gap = abs(audioRange.duration.seconds - videoRange.duration.seconds)
            #expect(
                gap <= 0.021,
                "audio \(audioRange.duration.seconds) s vs video \(videoRange.duration.seconds) s")
        }

        try await checkFrameZero(asset: asset, track: video, info: info)
    }

    private func extensionValue(_ format: CMFormatDescription, _ key: CFString) -> String? {
        CMFormatDescriptionGetExtension(format, extensionKey: key) as? String
    }

    /// Decodes the first frame to 420v and compares each quadrant's centre with the source's frame 0
    /// (the top-left luma would be at least 8 levels higher for any later frame).
    private func checkFrameZero(asset: AVURLAsset, track: AVAssetTrack, info: ExportInfoValue) async throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ])
        reader.add(output)
        #expect(reader.startReading())
        let sample = try #require(output.copyNextSampleBuffer())
        #expect(CMSampleBufferGetPresentationTimeStamp(sample).seconds == 0)
        let image = try #require(CMSampleBufferGetImageBuffer(sample))
        reader.cancelReading()
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let width = Int(info.width)
        let height = Int(info.height)
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let cStride = CVPixelBufferGetBytesPerRowOfPlane(image, 1)
        let y = try #require(CVPixelBufferGetBaseAddressOfPlane(image, 0)).assumingMemoryBound(to: UInt8.self)
        let c = try #require(CVPixelBufferGetBaseAddressOfPlane(image, 1)).assumingMemoryBound(to: UInt8.self)
        let centres = [
            (width / 4, height / 4), (3 * width / 4, height / 4), (width / 4, 3 * height / 4),
            (3 * width / 4, 3 * height / 4),
        ]
        for (i, (cx, cy)) in centres.enumerated() {
            var ySum = 0
            var cbSum = 0
            var crSum = 0
            for dy in -4..<4 {
                for dx in -4..<4 {
                    ySum += Int(y[(cy + dy) * yStride + cx + dx])
                }
            }
            for dy in -2..<2 {
                for dx in -2..<2 {
                    let row = (cy / 2 + dy) * cStride
                    let col = (cx / 2 + dx) * 2
                    cbSum += Int(c[row + col])
                    crSum += Int(c[row + col + 1])
                }
            }
            var want = SyntheticFrameSource.quadrants[i]
            if i == 0 { want.y = SyntheticFrameSource.markerY(0) }
            let got = (y: Double(ySum) / 64, cb: Double(cbSum) / 16, cr: Double(crSum) / 16)
            #expect(abs(got.y - Double(want.y)) <= 4, "quadrant \(i) Y \(got.y) vs \(want.y)")
            #expect(abs(got.cb - Double(want.cb)) <= 4, "quadrant \(i) Cb \(got.cb) vs \(want.cb)")
            #expect(abs(got.cr - Double(want.cr)) <= 4, "quadrant \(i) Cr \(got.cr) vs \(want.cr)")
        }
    }
}
