import CoreMedia
import Foundation

/// Host-clock helpers. Every capture timestamp is converted to integer nanoseconds of the host
/// clock (`CMClockGetHostTimeClock`, the mach clock) before it reaches `RecordingClock`.
nonisolated enum HostTime {
    static let nsPerSecond: Int64 = 1_000_000_000

    static func nowNs() -> Int64 {
        ns(CMClockGetTime(CMClockGetHostTimeClock()))
    }

    static func ns(_ t: CMTime) -> Int64 {
        guard t.isValid, t.timescale > 0 else { return 0 }
        if t.timescale == 1_000_000_000 { return t.value }
        return CMTimeConvertScale(t, timescale: 1_000_000_000, method: .roundHalfAwayFromZero).value
    }

    static func cmTime(ns: Int64) -> CMTime {
        CMTime(value: ns, timescale: 1_000_000_000)
    }
}

/// The recording timing contract (docs/PLAN.md G.3). One clock per take.
///
/// - `t0` is the host time of the first accepted main-video frame.
/// - For a sample at host time `h`: `rec = h − t0 − pausedBefore(h)`.
/// - A sample is dropped when `rec < 0`, when it falls inside a pause, or at or after the stop.
/// - An audio buffer `[h, h + d)` is kept only when it lies wholly outside every pause and
///   wholly before the stop.
nonisolated struct RecordingClock: Equatable, Sendable {
    struct Pause: Equatable, Sendable {
        var startHostNs: Int64
        var endHostNs: Int64?
    }

    private(set) var t0HostNs: Int64?
    private(set) var pauses: [Pause] = []
    private(set) var stopHostNs: Int64?

    init() {}

    var isStarted: Bool { t0HostNs != nil }

    var isPaused: Bool { pauses.last.map { $0.endHostNs == nil } ?? false }

    /// Offers the host time of a main-video frame. The first one that is not inside a pause and
    /// not after the stop becomes `t0`. Returns true when `t0` is set (now or before).
    @discardableResult
    mutating func offerMainVideo(hostNs h: Int64) -> Bool {
        if t0HostNs != nil { return true }
        if let stop = stopHostNs, h >= stop { return false }
        if pauses.contains(where: { Self.contains($0, h) }) { return false }
        t0HostNs = h
        return true
    }

    mutating func pause(atHostNs h: Int64) {
        guard !isPaused, stopHostNs == nil else { return }
        pauses.append(Pause(startHostNs: h, endHostNs: nil))
    }

    mutating func resume(atHostNs h: Int64) {
        guard isPaused, let last = pauses.indices.last else { return }
        pauses[last].endHostNs = max(h, pauses[last].startHostNs)
    }

    /// Samples at or after `h` are dropped. A pause still open at the stop is closed there.
    mutating func stop(atHostNs h: Int64) {
        guard stopHostNs == nil else { return }
        if isPaused, let last = pauses.indices.last {
            pauses[last].endHostNs = max(h, pauses[last].startHostNs)
        }
        stopHostNs = h
    }

    /// Total paused time that ended at or before `h`, counting only time after `t0`.
    func pausedBefore(_ h: Int64) -> Int64 {
        guard let t0 = t0HostNs else { return 0 }
        var total: Int64 = 0
        for p in pauses {
            guard let end = p.endHostNs, end <= h else { continue }
            total += max(0, end - max(p.startHostNs, t0))
        }
        return total
    }

    /// Recording time of a video sample, or nil when it must be dropped.
    func recNs(hostNs h: Int64) -> Int64? {
        guard let t0 = t0HostNs else { return nil }
        if let stop = stopHostNs, h >= stop { return nil }
        if pauses.contains(where: { Self.contains($0, h) }) { return nil }
        let rec = h - t0 - pausedBefore(h)
        return rec < 0 ? nil : rec
    }

    /// Recording time of an audio buffer's first sample, or nil when the buffer must be dropped.
    func audioRecNs(hostNs h: Int64, durationNs d: Int64) -> Int64? {
        guard let t0 = t0HostNs, h >= t0 else { return nil }
        let end = h + max(d, 0)
        if let stop = stopHostNs, end > stop { return nil }
        for p in pauses {
            let pe = p.endHostNs ?? Int64.max
            if h < pe && end > p.startHostNs { return nil }
        }
        let rec = h - t0 - pausedBefore(h)
        return rec < 0 ? nil : rec
    }

    /// Recording time at host time `h` for the elapsed-time display: frozen while paused and
    /// after the stop.
    func elapsedNs(atHostNs h: Int64) -> Int64 {
        guard let t0 = t0HostNs else { return 0 }
        var at = h
        if let stop = stopHostNs { at = min(at, stop) }
        if let open = pauses.last, open.endHostNs == nil { at = min(at, open.startHostNs) }
        for p in pauses where Self.contains(p, at) { at = p.startHostNs }
        return max(0, at - t0 - pausedBefore(at))
    }

    private static func contains(_ p: Pause, _ h: Int64) -> Bool {
        h >= p.startHostNs && h < (p.endHostNs ?? Int64.max)
    }
}
