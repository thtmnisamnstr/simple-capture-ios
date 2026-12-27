import CoreMedia
import CoreVideo
import Foundation
import Testing

@testable import SimpleCapture

@Suite struct SyntheticCaptureSourceTests {
    @Test(arguments: [0, 1, 2, 3, 29, 30, 255, 1_000, 12_345, 65_535])
    func frameCodeRoundTrips(_ index: Int) throws {
        let pool = try SampleBuffers.pool420v(width: 64, height: 48)
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        let buffer = try #require(pb)
        SyntheticFrameCode.fill(buffer, index: index)
        #expect(SyntheticFrameCode.decode(buffer) == index)
    }

    @Test func aCopyShowsTheSamePictureFromItsOwnBuffer() throws {
        let pool = try SampleBuffers.pool420v(width: 288, height: 512)
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        let frame = try #require(made)
        SyntheticFrameCode.fill(frame, index: 1234)
        SampleBuffers.tagBT709(frame)
        let copy = try #require(SampleBuffers.copy(frame))
        SyntheticFrameCode.fill(frame, index: 1)
        #expect(copy !== frame)
        #expect(SyntheticFrameCode.decode(copy) == 1234)
        let matrix = CVBufferCopyAttachment(copy, kCVImageBufferYCbCrMatrixKey, nil) as? String
        #expect(matrix == kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)
    }

    @Test func grayCodeChangesOneBlockPerFrame() {
        for n in 0..<1_000 {
            #expect(SyntheticFrameCode.fromGray(SyntheticFrameCode.gray(n)) == n)
            #expect((SyntheticFrameCode.gray(n) ^ SyntheticFrameCode.gray(n + 1)).nonzeroBitCount == 1)
        }
    }

    @Test func clicksStartEverySecond() throws {
        let rate: Int64 = 48_000
        let fmt = try SampleBuffers.floatFormat(sampleRate: Int(rate), channels: 1)
        let sb = try SampleBuffers.pcmBuffer(format: fmt, frames: Int(rate) + 1_000, pts: .zero) { raw in
            SyntheticCaptureSource.clicks(into: raw, firstSample: 0, rate: rate)
        }
        let block = try #require(CMSampleBufferGetDataBuffer(sb))
        var floats = [Float](repeating: 0, count: Int(rate) + 1_000)
        _ = floats.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
        }
        let loud = floats.indices.filter { abs(floats[$0]) > 0.1 }
        let first = try #require(loud.first)
        #expect(first < 48, "the first click starts within 1 ms of sample 0")
        #expect(loud.contains { $0 >= Int(rate) && $0 < Int(rate) + 48 }, "a click at one second")
        #expect(!loud.contains { $0 >= 480 && $0 < Int(rate) }, "silence between clicks")
    }

    @Test func configurationListsTheTracks() {
        let two = SyntheticCaptureSource().configuration
        #expect(two.recordingCase == .twoCameras)
        #expect(
            two.tracks.map(\.id) == [RecordingTrackID.main, RecordingTrackID.camera, RecordingTrackID.mic])
        #expect(two.tracks[0].video == RecordingVideoSpec(width: 1920, height: 1080, fps: 30))
        var o = SyntheticCaptureSource.Options()
        o.cameraSize = nil
        o.microphone = false
        let one = SyntheticCaptureSource(options: o).configuration
        #expect(one.recordingCase == .oneCamera)
        #expect(one.tracks.map(\.id) == [RecordingTrackID.main])
    }

    @Test func deliversFramesAndAudioOnAHostClockGrid() async throws {
        var o = SyntheticCaptureSource.Options()
        o.mainWidth = 160
        o.mainHeight = 96
        o.cameraSize = (96, 64)
        let source = SyntheticCaptureSource(options: o)
        let sink = CollectingSink()
        let queue = DispatchQueue(label: "test.delivery")
        let before = HostTime.nowNs()
        try await source.start(sink: sink, queue: queue)
        try await Task.sleep(for: .milliseconds(500))
        await source.stop()
        let after = HostTime.nowNs()
        let got = sink.snapshot()
        try #require(got.main.count >= 5)
        #expect(got.main.count == got.camera.count)
        #expect(got.main.first! >= before)
        #expect(got.main.last! <= after)
        let frameNs = source.frameNs
        for (a, b) in zip(got.main, got.main.dropFirst()) { #expect(b - a == frameNs) }
        #expect(got.mainIndexes == Array(0..<got.main.count))
        try #require(!got.audio.isEmpty)
        #expect(got.audio[0].host == got.main[0], "audio and video start together")
        var sent: Int64 = 0
        for buffer in got.audio {
            #expect(
                buffer.host == got.audio[0].host + AudioGapFiller.framesToNs(sent, rate: 48_000), "contiguous"
            )
            sent += buffer.frames
        }
        let count = got.main.count
        try await Task.sleep(for: .milliseconds(100))
        #expect(sink.snapshot().main.count == count, "nothing arrives after stop")
    }
}

final class CollectingSink: CaptureSink, @unchecked Sendable {
    struct Snapshot {
        var main: [Int64] = []
        var camera: [Int64] = []
        var mainIndexes: [Int] = []
        var audio: [(host: Int64, frames: Int64)] = []
        var interruptions: [CaptureInterruption] = []
    }

    private let lock = NSLock()
    private var value = Snapshot()

    func snapshot() -> Snapshot { lock.withLock { value } }

    func captureVideo(_ pixelBuffer: CVPixelBuffer, trackID: String, hostNs: Int64) {
        let index = trackID == RecordingTrackID.main ? SyntheticFrameCode.decode(pixelBuffer) : nil
        lock.withLock {
            if trackID == RecordingTrackID.main {
                value.main.append(hostNs)
                if let index { value.mainIndexes.append(index) }
            } else {
                value.camera.append(hostNs)
            }
        }
    }

    func captureAudio(_ sampleBuffer: CMSampleBuffer, trackID: String, hostNs: Int64) {
        let n = Int64(CMSampleBufferGetNumSamples(sampleBuffer))
        lock.withLock { value.audio.append((hostNs, n)) }
    }

    func captureDropped(trackID: String, count: Int) {}

    func captureInterrupted(_ interruption: CaptureInterruption) {
        lock.withLock { value.interruptions.append(interruption) }
    }
}
