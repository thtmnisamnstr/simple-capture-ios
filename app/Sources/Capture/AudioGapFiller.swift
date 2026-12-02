import Foundation

/// Port of the desktop `GapFiller` (engine/crates/record/src/session/gapfill.rs, ADR-035 there),
/// in recording time instead of host time. A track's audio is laid out by sample count from the
/// first buffer: a late buffer gets silence in front, an early one loses its overlapping leading
/// samples. The engine's audio reader ignores in-file timestamps, so the sample count is what
/// keeps the sound in sync after a pause or a dropped buffer.
nonisolated struct AudioGapFiller: Equatable, Sendable {
    struct Step: Equatable, Sendable {
        /// Silence to write before the buffer, starting at sample `silenceStart`.
        var silenceFrames: Int64 = 0
        var silenceStart: Int64 = 0
        /// Sample index (in the file's sample-rate timescale) of the buffer's first written
        /// sample; `skipFrames` leading samples of the buffer are not written.
        var bufferStart: Int64 = 0
        var skipFrames: Int64 = 0
        var drop = false
        fileprivate var recNs: Int64 = 0
        fileprivate var advance: Int64 = 0
    }

    /// Two milliseconds, as the desktop's `RecordTuning::gap_threshold_ns`.
    static let defaultThresholdNs: Int64 = 2_000_000

    let rate: Int64
    let thresholdNs: Int64
    private(set) var anchorSample: Int64?
    private(set) var written: Int64 = 0

    init(rate: Int, thresholdNs: Int64 = AudioGapFiller.defaultThresholdNs) {
        self.rate = Int64(max(rate, 1))
        self.thresholdNs = max(thresholdNs, 0)
    }

    static func nsToFrames(_ ns: Int64, rate: Int64) -> Int64 {
        let n = Int64(max(ns, 0))
        return Int64((Double(n) * Double(rate) / 1e9).rounded())
    }

    static func framesToNs(_ frames: Int64, rate: Int64) -> Int64 {
        Int64((Double(frames) * 1e9 / Double(max(rate, 1))).rounded())
    }

    /// Sample index where the next buffer is expected.
    var nextSample: Int64? { anchorSample.map { $0 + written } }

    func plan(recNs: Int64, frames: Int64) -> Step {
        var s = Step()
        s.recNs = recNs
        s.advance = frames
        guard let next = nextSample else {
            s.bufferStart = Self.nsToFrames(recNs, rate: rate)
            return s
        }
        let expectedNs = Self.framesToNs(next, rate: rate)
        let diff = recNs - expectedNs
        if diff > thresholdNs {
            let silence = max(1, Self.nsToFrames(diff, rate: rate))
            s.silenceFrames = silence
            s.silenceStart = next
            s.bufferStart = next + silence
        } else if diff < -thresholdNs {
            let overlap = Self.nsToFrames(-diff, rate: rate)
            if overlap >= frames || overlap > written {
                s.drop = true
                s.advance = 0
            } else {
                s.skipFrames = overlap
                s.bufferStart = next
                s.advance = frames - overlap
            }
        } else {
            s.bufferStart = next
        }
        return s
    }

    mutating func commit(_ s: Step) {
        if anchorSample == nil {
            anchorSample = Self.nsToFrames(s.recNs, rate: rate)
        }
        written += s.silenceFrames + s.advance
    }
}
