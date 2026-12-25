import CoreMedia
import Foundation
import Testing

@testable import SimpleCapture

@Suite struct PreviewFeedTests {
    @Test func theMeterMapsMinusSixtyToZeroDecibels() {
        #expect(AudioLevel.meter(peak: 0) == 0)
        #expect(AudioLevel.meter(peak: 1) == 1)
        #expect(AudioLevel.meter(peak: 0.0005) == 0, "below -60 dBFS is empty")
        #expect(abs(AudioLevel.meter(peak: Float(pow(10, -30.0 / 20))) - 0.5) < 0.001)
    }

    @Test func peaksAreReadFromFloatAndIntegerBuffers() throws {
        let fmt = try SampleBuffers.floatFormat(sampleRate: 48_000, channels: 1)
        let sb = try SampleBuffers.pcmBuffer(format: fmt, frames: 480, pts: .zero) { raw in
            let f = raw.bindMemory(to: Float.self)
            f[10] = -0.5
            f[20] = 0.25
        }
        #expect(AudioLevel.peak(of: sb) == 0.5)
        let ints: [Int16] = [0, -16_384, 100]
        let peak = ints.withUnsafeBufferPointer { AudioLevel.peak(int16s: $0) }
        #expect(peak == 0.5)
    }

    @Test func aBufferInPiecesIsNotReadPastItsFirstPiece() throws {
        let n = 480
        let bytes = n * MemoryLayout<Float>.size
        var samples = [Float](repeating: 0.25, count: n) + [Float](repeating: 1, count: n)
        samples += [Float](repeating: 0.25, count: n)
        let fmt = try SampleBuffers.floatFormat(sampleRate: 48_000, channels: 1)
        try samples.withUnsafeMutableBytes { raw in
            var made: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: raw.baseAddress, blockLength: raw.count,
                blockAllocator: kCFAllocatorNull, customBlockSource: nil, offsetToData: 0, dataLength: bytes,
                flags: 0, blockBufferOut: &made)
            let block = try #require(made)
            CMBlockBufferAppendMemoryBlock(
                block, memoryBlock: raw.baseAddress, length: raw.count, blockAllocator: kCFAllocatorNull,
                customBlockSource: nil, offsetToData: 2 * bytes, dataLength: bytes, flags: 0)
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: block, formatDescription: fmt, sampleCount: 2 * n,
                presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample)
            #expect(AudioLevel.peak(of: try #require(sample)) == 0.25)
        }
    }

    @Test func theLevelFallsAfterAPeak() throws {
        #expect(PreviewFeed.fallen(1, sinceNs: 0) == 1)
        #expect(abs(PreviewFeed.fallen(1, sinceNs: 200_000_000) - 0.7) < 1e-9)
        #expect(PreviewFeed.fallen(1, sinceNs: 2_000_000_000) == 0)

        let feed = PreviewFeed()
        let fmt = try SampleBuffers.floatFormat(sampleRate: 48_000, channels: 1)
        let loud = try SampleBuffers.pcmBuffer(format: fmt, frames: 480, pts: .zero) { raw in
            raw.bindMemory(to: Float.self)[0] = 1
        }
        feed.captureAudio(loud, trackID: RecordingTrackID.mic, hostNs: 0)
        #expect(feed.level > 0.9)
        feed.resetLevel()
        #expect(feed.level == 0)
    }
}
