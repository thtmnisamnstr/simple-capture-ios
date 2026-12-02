import Testing

@testable import SimpleCapture

/// The Swift port of the desktop gap filler (engine/crates/record/src/session/gapfill.rs).
@Suite struct AudioGapFillerTests {
    static let rate = 48_000
    static func ns(frames: Int64) -> Int64 { AudioGapFiller.framesToNs(frames, rate: Int64(rate)) }

    @Test func firstBufferAnchorsAtItsRecordingTime() {
        var g = AudioGapFiller(rate: Self.rate)
        let s = g.plan(recNs: 5_000_000, frames: 1024)
        #expect(s.bufferStart == 240)
        #expect(s.silenceFrames == 0)
        #expect(s.skipFrames == 0)
        #expect(!s.drop)
        g.commit(s)
        #expect(g.nextSample == Int64(240 + 1024))
    }

    @Test func contiguousBuffersNeedNoFill() {
        var g = AudioGapFiller(rate: Self.rate)
        var rec: Int64 = 0
        for _ in 0..<10 {
            let s = g.plan(recNs: rec, frames: 1024)
            #expect(s.silenceFrames == 0 && s.skipFrames == 0 && !s.drop)
            g.commit(s)
            rec += Self.ns(frames: 1024)
        }
        #expect(g.written == 10 * 1024)
    }

    @Test func jitterUnderTheThresholdIsIgnored() {
        var g = AudioGapFiller(rate: Self.rate)
        g.commit(g.plan(recNs: 0, frames: 1024))
        let s = g.plan(recNs: Self.ns(frames: 1024) + 1_500_000, frames: 1024)
        #expect(s.silenceFrames == 0)
        #expect(s.bufferStart == 1024)
    }

    @Test func aLateBufferGetsSilenceInFront() {
        var g = AudioGapFiller(rate: Self.rate)
        g.commit(g.plan(recNs: 0, frames: 1024))
        let s = g.plan(recNs: Self.ns(frames: 1024 + 1920), frames: 1024)
        #expect(s.silenceFrames == 1920)
        #expect(s.silenceStart == 1024)
        #expect(s.bufferStart == 1024 + 1920)
        g.commit(s)
        #expect(g.written == 1024 + 1920 + 1024)
    }

    @Test func anEarlyBufferLosesItsOverlap() {
        var g = AudioGapFiller(rate: Self.rate)
        g.commit(g.plan(recNs: 0, frames: 4800))
        let s = g.plan(recNs: Self.ns(frames: 4800 - 480), frames: 1024)
        #expect(s.skipFrames == 480)
        #expect(s.bufferStart == 4800)
        g.commit(s)
        #expect(g.written == 4800 + 1024 - 480)
    }

    @Test func aBufferWhollyInsideWrittenAudioIsDropped() {
        var g = AudioGapFiller(rate: Self.rate)
        g.commit(g.plan(recNs: 0, frames: 4800))
        let s = g.plan(recNs: Self.ns(frames: 1000), frames: 1024)
        #expect(s.drop)
        g.commit(s)
        #expect(g.written == 4800)
    }
}
