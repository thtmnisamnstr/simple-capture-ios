import Foundation

/// The clock of a capture for a Mac recording (desktop ADR-086 §5, iOS ADR-070). Every instant is
/// in Mac host time: a sample at phone host time `h` is at `L(h)` (`LinkedTimebase`), and its
/// recording time is `L(h) − S`, where `S` is the Mac's start. As on the Mac, pauses stay in
/// recording time as gaps: a sample inside a Mac pause `[a, b)` is dropped but the pause is not
/// subtracted, so the Mac's EDL cuts the same spans out of every track.
///
/// The Mac's commands may arrive late or twice (a reconnect replays them): `start` keeps the
/// first instant, a pause or resume already heard is ignored, and the first stop wins. A late
/// pause leaks media that is never played; a late resume or start loses up to the delay at that
/// edge.
nonisolated struct LinkedRecordingClock: Equatable, Sendable {
    struct Pause: Equatable, Sendable {
        var startMacNs: Int64
        var endMacNs: Int64?
    }

    private(set) var timebase = LinkedTimebase()
    private(set) var startMacNs: Int64?
    private(set) var pauses: [Pause] = []
    private(set) var stopMacNs: Int64?

    init() {}

    /// A fresh clock that keeps an existing mapping (a take discarded before it started again).
    init(timebase: LinkedTimebase) {
        self.timebase = timebase
    }

    var isStarted: Bool { startMacNs != nil }

    var isPaused: Bool { pauses.last.map { $0.endMacNs == nil } ?? false }

    var isStopped: Bool { stopMacNs != nil }

    /// The pauses for `capture.json` (`pauses_mac`); one still open is left out.
    var pausesMac: [[Int64]] {
        pauses.compactMap { p in p.endMacNs.map { [p.startMacNs, $0] } }
    }

    /// Applies a `cap_sync` model at phone time `u`. Until the recording starts no sample has been
    /// stamped, so the mapping simply moves to the new model; afterwards it slews.
    @discardableResult
    mutating func sync(_ model: LinkedClockModel, atPhoneNs u: Int64) -> Bool {
        if startMacNs == nil {
            return timebase.reset(to: model, atPhoneNs: u)
        }
        return timebase.apply(model, atPhoneNs: u)
    }

    /// `L(h)`, or nil before the first `cap_sync`.
    func macNs(hostNs h: Int64) -> Int64? {
        timebase.macNs(phoneNs: h)
    }

    mutating func start(atMac s: Int64) {
        guard startMacNs == nil, stopMacNs == nil else { return }
        startMacNs = s
    }

    mutating func pause(atMac a: Int64) {
        guard let start = startMacNs, stopMacNs == nil, !isPaused, a >= start else { return }
        if let last = pauses.last, let end = last.endMacNs, a < end || last.startMacNs == a { return }
        pauses.append(Pause(startMacNs: a, endMacNs: nil))
    }

    mutating func resume(atMac b: Int64) {
        guard isPaused, let last = pauses.indices.last else { return }
        pauses[last].endMacNs = max(b, pauses[last].startMacNs)
    }

    /// Samples at or after `s` are dropped. A pause still open at the stop is closed there.
    mutating func stop(atMac s: Int64) {
        guard stopMacNs == nil else { return }
        if isPaused, let last = pauses.indices.last {
            pauses[last].endMacNs = max(s, pauses[last].startMacNs)
        }
        stopMacNs = s
    }

    /// Stops at `L(h)`; without a mapping, at the start (no sample was kept without one).
    mutating func stop(atHostNs h: Int64) {
        stop(atMac: macNs(hostNs: h) ?? startMacNs ?? Int64.min)
    }

    /// Recording time of a video sample, or nil when it must be dropped.
    func recNs(hostNs h: Int64) -> Int64? {
        guard let start = startMacNs, let m = macNs(hostNs: h) else { return nil }
        if let stop = stopMacNs, m >= stop { return nil }
        if pauses.contains(where: { Self.contains($0, m) }) { return nil }
        let rec = m - start
        return rec < 0 ? nil : rec
    }

    /// Recording time of an audio buffer's first sample, or nil when the buffer must be dropped:
    /// it must start at or after the start and lie wholly outside every pause and before the stop.
    func audioRecNs(hostNs h: Int64, durationNs d: Int64) -> Int64? {
        guard let start = startMacNs, let m = macNs(hostNs: h), m >= start,
            let end = macNs(hostNs: h + max(d, 0))
        else { return nil }
        if let stop = stopMacNs, end > stop { return nil }
        for p in pauses {
            let pe = p.endMacNs ?? Int64.max
            if m < pe && end > p.startMacNs { return nil }
        }
        return m - start
    }

    /// Recording time at phone host time `h` for the elapsed-time display, without the pauses
    /// (as the Mac's timer shows it): frozen while paused and after the stop.
    func elapsedNs(atHostNs h: Int64) -> Int64 {
        guard let start = startMacNs, var at = macNs(hostNs: h) else { return 0 }
        if let stop = stopMacNs { at = min(at, stop) }
        if let open = pauses.last, open.endMacNs == nil { at = min(at, open.startMacNs) }
        for p in pauses where Self.contains(p, at) { at = p.startMacNs }
        var paused: Int64 = 0
        for p in pauses {
            guard let end = p.endMacNs, end <= at else { continue }
            paused += max(0, end - max(p.startMacNs, start))
        }
        return max(0, at - start - paused)
    }

    private static func contains(_ p: Pause, _ m: Int64) -> Bool {
        m >= p.startMacNs && m < (p.endMacNs ?? Int64.max)
    }
}
