import Foundation

/// The Mac's clock fit as `cap_sync` carries it (desktop `sc_core::clocksync::ClockFit`): phone
/// time `P = M + offset + s·(M − anchor)` for Mac time `M`, with `s = skew_ppm / 1e6`.
nonisolated struct LinkedClockModel: Equatable, Sendable {
    var anchorMacNs: Int64
    var offsetNs: Int64
    var skewPpm: Double

    /// The Mac refuses a larger skew as an anomaly (`clocksync::MAX_SKEW`); the phone does too.
    static let maxSkewPpm = 200.0

    var isUsable: Bool { skewPpm.isFinite && abs(skewPpm) <= Self.maxSkewPpm }

    /// Mac host time per phone host-time nanosecond: `1 / (1 + s)`.
    var slope: Double { 1 / (1 + skewPpm / 1e6) }

    /// `T(P) = anchor + (P − anchor − offset) / (1 + s)` (`ClockFit::mac_of_phone`).
    func macNs(phoneNs p: Int64) -> Int64 {
        anchorMacNs + Int64((Double(p - anchorMacNs - offsetNs) * slope).rounded())
    }
}

/// The phone's live mapping `L` from its host time to Mac host time (desktop ADR-086 §5, iOS
/// ADR-070). `L` is piecewise linear, continuous and increasing: the first model is taken as is,
/// and each later one is reached by slewing, never by a jump. On an update at phone time `u` the
/// slope becomes `1/(1+s′) + clamp((T′(u) − L(u)) / 10 s, ±200 ppm)` until `L` meets `T′`, then
/// `1/(1+s′)`. Every segment is kept, as `capture.json` `applied`.
nonisolated struct LinkedTimebase: Equatable, Sendable {
    static let slewWindowNs: Int64 = 10_000_000_000
    static let maxSlewRate = 200e-6

    /// The segments of `L`, in increasing `at_phone_ns`. A segment may start in the future: where
    /// a slew meets its target.
    private(set) var segments: [CaptureAppliedSync] = []
    /// The latest model applied.
    private(set) var model: LinkedClockModel?

    init() {}

    var isSynced: Bool { !segments.isEmpty }

    /// `L(h)`, or nil before the first model. Before the first segment, it is extended backwards.
    func macNs(phoneNs h: Int64) -> Int64? {
        guard let first = segments.first else { return nil }
        let seg = segments.last { $0.at_phone_ns <= h } ?? first
        return seg.macNs(phoneNs: h)
    }

    /// Slews `L` towards `model` from phone time `u`. Returns false (and changes nothing) for a
    /// model with an impossible skew.
    @discardableResult
    mutating func apply(_ model: LinkedClockModel, atPhoneNs u: Int64) -> Bool {
        guard model.isUsable else { return false }
        guard let now = macNs(phoneNs: u) else { return reset(to: model, atPhoneNs: u) }
        self.model = model
        segments.removeAll { $0.at_phone_ns >= u }
        let base = model.slope
        let error = model.macNs(phoneNs: u) - now
        let rate = min(max(Double(error) / Double(Self.slewWindowNs), -Self.maxSlewRate), Self.maxSlewRate)
        let span = rate == 0 ? 0 : Int64((Double(error) / rate).rounded())
        guard span > 0 else {
            segments.append(CaptureAppliedSync(at_phone_ns: u, at_mac_ns: now, slope: base))
            return true
        }
        let slewing = CaptureAppliedSync(at_phone_ns: u, at_mac_ns: now, slope: base + rate)
        segments.append(slewing)
        let meet = u + span
        segments.append(
            CaptureAppliedSync(at_phone_ns: meet, at_mac_ns: slewing.macNs(phoneNs: meet), slope: base))
        return true
    }

    /// Starts `L` over at `T(u)`, dropping every earlier segment. Only safe while no sample has
    /// been stamped (before the recording starts).
    @discardableResult
    mutating func reset(to model: LinkedClockModel, atPhoneNs u: Int64) -> Bool {
        guard model.isUsable else { return false }
        self.model = model
        segments = [
            CaptureAppliedSync(at_phone_ns: u, at_mac_ns: model.macNs(phoneNs: u), slope: model.slope)
        ]
        return true
    }
}
