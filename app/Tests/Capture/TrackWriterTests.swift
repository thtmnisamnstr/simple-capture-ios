import AVFoundation
import CoreMedia
import Foundation
import Testing
import VideoToolbox

@testable import SimpleCapture

/// docs/PLAN.md M2.3: the writer settings mirror engine/crates/av-apple/src/writer.rs, and a
/// three-second synthetic take opens with the expected codec, size, duration and fragments.
@Suite struct TrackWriterTests {
    static let fps = 30
    static let width = 320
    static let height = 180

    @Test func videoSettingsMirrorTheDesktopWriter() throws {
        let s = TrackWriter.videoSettings(width: 1920, height: 1080, fps: 30, codec: .hevc)
        #expect(s[AVVideoCodecKey] as? AVVideoCodecType == .hevc)
        #expect(s[AVVideoWidthKey] as? Int == 1920)
        #expect(s[AVVideoHeightKey] as? Int == 1080)
        let c = try #require(s[AVVideoCompressionPropertiesKey] as? [String: Any])
        #expect(c[AVVideoAverageBitRateKey] as? Double == 1920 * 1080 * 30 * 0.05)
        #expect(c[AVVideoMaxKeyFrameIntervalKey] as? Int == 30)
        #expect(c[AVVideoMaxKeyFrameIntervalDurationKey] as? Double == 1.0)
        #expect(c[AVVideoAllowFrameReorderingKey] as? Bool == false)
        #expect(c[AVVideoExpectedSourceFrameRateKey] as? Double == 30)
        #expect(c[AVVideoProfileLevelKey] as? String == "HEVC_Main_AutoLevel")
        let color = try #require(s[AVVideoColorPropertiesKey] as? [String: String])
        #expect(color[AVVideoColorPrimariesKey] == AVVideoColorPrimaries_ITU_R_709_2)
        #expect(color[AVVideoTransferFunctionKey] == AVVideoTransferFunction_ITU_R_709_2)
        #expect(color[AVVideoYCbCrMatrixKey] == AVVideoYCbCrMatrix_ITU_R_709_2)

        let h264 = TrackWriter.videoSettings(width: 320, height: 180, fps: 30, codec: .h264)
        let hc = try #require(h264[AVVideoCompressionPropertiesKey] as? [String: Any])
        #expect(hc[AVVideoProfileLevelKey] as? String == AVVideoProfileLevelH264HighAutoLevel)
        #expect(hc[AVVideoAverageBitRateKey] as? Double == 100_000, "the 100 kbit/s floor")
    }

    @Test func audioSettingsMirrorTheDesktopWriter() {
        let s = TrackWriter.audioSettings(sampleRate: 48_000, channels: 1)
        #expect(s[AVFormatIDKey] as? AudioFormatID == kAudioFormatMPEG4AAC)
        #expect(s[AVSampleRateKey] as? Double == 48_000)
        #expect(s[AVNumberOfChannelsKey] as? Int == 1)
        #expect(s[AVEncoderBitRateKey] as? Int == 96_000)
        #expect(TrackWriter.aacBitrate(sampleRate: 48_000, channels: 2) == 192_000)
        #expect(TrackWriter.aacBitrate(sampleRate: 44_100, channels: 1) == 88_200)
        #expect(TrackWriter.aacBitrate(sampleRate: 8_000, channels: 1) == 32_000)
    }

    @Test func everyVideoTrackIsHEVC() {
        #expect(TrackWriter.videoCodec == .hevc)
    }

    /// Appends `frames` synthetic frames at 30 fps, waiting for the input like a real-time
    /// source that never outruns the encoder.
    static func writeVideo(_ w: TrackWriter, frames: Int, firstIndex: Int = 0) async throws {
        let pool = try SampleBuffers.pool420v(width: width, height: height)
        let frameNs = Int64(1e9 / Double(fps))
        for i in 0..<frames {
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            let buffer = try #require(pb)
            SyntheticFrameCode.fill(buffer, index: firstIndex + i)
            while !w.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            #expect(w.appendVideo(buffer, recNs: Int64(i) * frameNs) == .written)
        }
    }

    static func writeAudio(_ w: TrackWriter, seconds: Double, startNs: Int64 = 0) async throws {
        let rate: Int64 = 48_000
        let fmt = try SampleBuffers.floatFormat(sampleRate: Int(rate), channels: 1)
        let total = Int64(seconds * Double(rate))
        var at: Int64 = 0
        while at < total {
            let n = min(Int64(1024), total - at)
            let first = at
            let sb = try SampleBuffers.pcmBuffer(format: fmt, frames: Int(n), pts: .zero) { raw in
                SyntheticCaptureSource.clicks(into: raw, firstSample: first, rate: rate)
            }
            while !w.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            #expect(w.appendAudio(sb, recNs: startNs + AudioGapFiller.framesToNs(at, rate: rate)) == .written)
            at += n
        }
    }

    @Test func writesThreeSecondsOfVideo() async throws {
        let dir = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("screen-000.mov")
        let w = try TrackWriter(
            url: url, media: .video(width: Self.width, height: Self.height, fps: Self.fps))
        try await Self.writeVideo(w, frames: 3 * Self.fps)
        let fragmented = try await CaptureTestSupport.waitUntil(timeout: .seconds(20)) {
            let atoms = (try? CaptureTestSupport.topLevelAtoms(url)) ?? []
            return atoms.contains("moov") && atoms.contains("moof")
        }
        #expect(fragmented, "while writing, the file is a movie header plus one-second fragments")
        let done = try await w.finish()
        #expect(done.frames == 90)
        #expect(done.dropped == 0)
        #expect(done.firstSampleRecNs == 0)
        #expect(done.endNs == 89 * Int64(1e9 / 30) + Int64((1e9 / 30).rounded()))

        let info = try await CaptureTestSupport.videoInfo(url)
        #expect(info.codec == "hvc1")
        #expect(info.width == Self.width)
        #expect(info.height == Self.height)
        #expect(abs(info.durationS - 3.0) <= 1.0 / 30, "duration \(info.durationS)")

        let indexes = try await CaptureTestSupport.decodedIndexes(url, firstFrames: 4, fps: Self.fps)
        #expect(indexes == [0, 1, 2, 3])
    }

    @Test func writesThreeSecondsOfAudio() async throws {
        let dir = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("mic.mov")
        let w = try TrackWriter(url: url, media: .audio(sampleRate: 48_000, channels: 1))
        try await Self.writeAudio(w, seconds: 3)
        let done = try await w.finish()
        #expect(done.frames == 144_000)
        #expect(done.firstSampleRecNs == 0)
        #expect(done.endNs == 3_000_000_000)

        let info = try await CaptureTestSupport.audioInfo(url)
        #expect(info.codec == "aac ")
        #expect(info.sampleRate == 48_000)
        #expect(info.channels == 1)
        #expect(abs(info.durationS - 3.0) <= 0.03, "duration \(info.durationS)")
    }

    @Test func audioGapsAreFilledWithSilence() async throws {
        let dir = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("mic.mov")
        let w = try TrackWriter(url: url, media: .audio(sampleRate: 48_000, channels: 1))
        try await Self.writeAudio(w, seconds: 1)
        try await Self.writeAudio(w, seconds: 1, startNs: 1_500_000_000)
        let done = try await w.finish()
        #expect(done.frames == 48_000 * 2 + 24_000)
        #expect(done.endNs == 2_500_000_000)
        let info = try await CaptureTestSupport.audioInfo(url)
        #expect(abs(info.durationS - 2.5) <= 0.03, "duration \(info.durationS)")
    }

    @Test func outOfOrderVideoIsDropped() async throws {
        let dir = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let w = try TrackWriter(
            url: dir.appendingPathComponent("v.mov"),
            media: .video(width: Self.width, height: Self.height, fps: 30))
        let pool = try SampleBuffers.pool420v(width: Self.width, height: Self.height)
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        let buffer = try #require(pb)
        #expect(w.appendVideo(buffer, recNs: 100_000_000) == .written)
        #expect(w.appendVideo(buffer, recNs: 100_000_000) == .dropped)
        #expect(w.appendVideo(buffer, recNs: 50_000_000) == .dropped)
        let done = try await w.finish()
        #expect(done.frames == 1)
        #expect(done.dropped == 2)
        #expect(done.firstSampleRecNs == 100_000_000)
    }

    @Test func anEmptyWriterLeavesNoFile() async throws {
        let dir = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("camera.mov")
        let w = try TrackWriter(url: url, media: .video(width: Self.width, height: Self.height, fps: 30))
        let done = try await w.finish()
        #expect(done.frames == 0)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
