import Foundation
import Testing

@testable import SimpleCapture

/// iOS ADR-070, desktop ADR-086 §5 "Phone live mapping L": continuous, slewed at most 200 ppm
/// away from the model's own rate, increasing.
@Suite struct LinkedTimebaseTests {
    static let s: Int64 = 1_000_000_000
    static let ms: Int64 = 1_000_000
    /// Phone host time is far from Mac host time, as on real devices.
    static let phone0: Int64 = 7_000 * s

    static func model(offsetMs: Int64, skewPpm: Double = 0) -> LinkedClockModel {
        // Phone = Mac + 6000 s + offset.
        LinkedClockModel(anchorMacNs: 1_000 * s, offsetNs: 6_000 * s + offsetMs * ms, skewPpm: skewPpm)
    }

    @Test func noMappingBeforeTheFirstModel() {
        let tb = LinkedTimebase()
        #expect(!tb.isSynced)
        #expect(tb.macNs(phoneNs: Self.phone0) == nil)
    }

    @Test func theFirstModelIsTakenAsIs() {
        var tb = LinkedTimebase()
        let m = Self.model(offsetMs: 0, skewPpm: 40)
        let applied = tb.apply(m, atPhoneNs: Self.phone0)
        #expect(applied)
        for dt in [-Self.s, 0, Self.s, 60 * Self.s] {
            let h = Self.phone0 + dt
            #expect(tb.macNs(phoneNs: h) == m.macNs(phoneNs: h))
        }
        #expect(tb.segments.count == 1)
        #expect(abs(tb.segments[0].slope - 1 / 1.00004) < 1e-12)
    }

    @Test func theModelMatchesTheMacsInverse() {
        // ClockFit::mac_of_phone: M = M̄ + (P − M̄ − a) / (1 + s).
        let m = LinkedClockModel(anchorMacNs: 1_000 * Self.s, offsetNs: 5 * Self.s, skewPpm: 50)
        let p = 1_605 * Self.s
        let expected = 1_000 * Self.s + Int64((Double(600 * Self.s) / 1.00005).rounded())
        #expect(abs(m.macNs(phoneNs: p) - expected) <= 1)
    }

    @Test func anUpdateIsContinuousAndSlewsAtMost200ppm() {
        var tb = LinkedTimebase()
        tb.apply(Self.model(offsetMs: 0), atPhoneNs: Self.phone0)
        let u = Self.phone0 + 15 * Self.s
        let before = tb.macNs(phoneNs: u)!
        // The phone was 1 ms further ahead than thought: T′ is 1 ms earlier.
        let next = Self.model(offsetMs: 1)
        tb.apply(next, atPhoneNs: u)
        #expect(tb.macNs(phoneNs: u) == before, "no jump at the update")
        // 1 ms over 10 s is 100 ppm, inside the bound: L meets T′ 10 s later.
        let slope = (Double(tb.macNs(phoneNs: u + Self.s)! - before)) / Double(Self.s)
        #expect(abs(slope - (1 - 100e-6)) < 1e-9)
        #expect(tb.macNs(phoneNs: u + 10 * Self.s) == next.macNs(phoneNs: u + 10 * Self.s))
        #expect(tb.macNs(phoneNs: u + 100 * Self.s) == next.macNs(phoneNs: u + 100 * Self.s))
        #expect(tb.segments.map(\.at_phone_ns) == [Self.phone0, u, u + 10 * Self.s])
    }

    @Test func aLargeErrorIsSlewedAtTheBound() {
        var tb = LinkedTimebase()
        tb.apply(Self.model(offsetMs: 0), atPhoneNs: Self.phone0)
        let u = Self.phone0 + Self.s
        let before = tb.macNs(phoneNs: u)!
        let next = Self.model(offsetMs: -50)  // 50 ms behind: L must run faster.
        tb.apply(next, atPhoneNs: u)
        let after10s = tb.macNs(phoneNs: u + 10 * Self.s)!
        #expect(after10s - before == 10 * Self.s + 2 * Self.ms, "200 ppm × 10 s = 2 ms")
        // 50 ms at 200 ppm takes 250 s; then L is T′.
        #expect(tb.macNs(phoneNs: u + 249 * Self.s)! < next.macNs(phoneNs: u + 249 * Self.s))
        #expect(tb.macNs(phoneNs: u + 250 * Self.s) == next.macNs(phoneNs: u + 250 * Self.s))
        #expect(tb.macNs(phoneNs: u + 400 * Self.s) == next.macNs(phoneNs: u + 400 * Self.s))
    }

    @Test func aNewUpdateReplacesAPendingMeetingPoint() {
        var tb = LinkedTimebase()
        tb.apply(Self.model(offsetMs: 0), atPhoneNs: Self.phone0)
        tb.apply(Self.model(offsetMs: -50), atPhoneNs: Self.phone0 + Self.s)
        let u = Self.phone0 + 20 * Self.s
        let before = tb.macNs(phoneNs: u)!
        let next = Self.model(offsetMs: 0, skewPpm: 30)
        tb.apply(next, atPhoneNs: u)
        #expect(tb.macNs(phoneNs: u) == before)
        #expect(tb.segments.allSatisfy { $0.at_phone_ns <= u || $0.slope == next.slope })
        #expect(tb.segments.map(\.at_phone_ns) == tb.segments.map(\.at_phone_ns).sorted())
        // The meeting point falls between two whole nanoseconds here, and T′ is itself rounded to
        // the nanosecond, so L lands on it within 1 ns.
        let late = u + 1_000 * Self.s
        #expect(abs(tb.macNs(phoneNs: late)! - next.macNs(phoneNs: late)) <= 1)
    }

    @Test func slopesStayWithinTheBoundOfTheirModel() {
        var tb = LinkedTimebase()
        let updates: [(Int64, Double)] = [(0, 0), (30, 20), (-80, -150), (5, 199), (400, -199), (-3, 0)]
        for (i, (off, skew)) in updates.enumerated() {
            let m = Self.model(offsetMs: off, skewPpm: skew)
            let u = Self.phone0 + Int64(i) * 15 * Self.s
            tb.apply(m, atPhoneNs: u)
            for seg in tb.segments where seg.at_phone_ns >= u {
                #expect(abs(seg.slope - m.slope) <= LinkedTimebase.maxSlewRate + 1e-12)
            }
        }
    }

    @Test func theMappingIsMonotonicAndContinuousAcrossUpdates() {
        var tb = LinkedTimebase()
        var u = Self.phone0
        var rng = SplitMix(seed: 7)
        tb.apply(Self.model(offsetMs: 0), atPhoneNs: u)
        var samples: [Int64] = []
        for _ in 0..<40 {
            let step = Int64(rng.next() % UInt64(20 * Self.s)) + 1
            u += step
            let before = tb.macNs(phoneNs: u)!
            let off = Int64(rng.next() % 200) - 100
            let skew = Double(Int64(rng.next() % 400) - 200)
            tb.apply(Self.model(offsetMs: off, skewPpm: skew), atPhoneNs: u)
            #expect(tb.macNs(phoneNs: u) == before, "continuous at \(u)")
        }
        var h = Self.phone0 - Self.s
        while h < u + 300 * Self.s {
            samples.append(tb.macNs(phoneNs: h)!)
            h += 33 * Self.ms
        }
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 < $1 }, "frame times only move forward")
    }

    @Test func anImpossibleSkewIsRefused() {
        var tb = LinkedTimebase()
        let tooFast = tb.apply(Self.model(offsetMs: 0, skewPpm: 500), atPhoneNs: Self.phone0)
        let notANumber = tb.apply(Self.model(offsetMs: 0, skewPpm: .nan), atPhoneNs: Self.phone0)
        #expect(!tooFast && !notANumber)
        #expect(!tb.isSynced)
        tb.apply(Self.model(offsetMs: 0), atPhoneNs: Self.phone0)
        let before = tb.segments
        let tooSlow = tb.apply(Self.model(offsetMs: 9, skewPpm: -201), atPhoneNs: Self.phone0 + Self.s)
        #expect(!tooSlow)
        #expect(tb.segments == before)
    }

    @Test func resetStartsOverAtTheModel() {
        var tb = LinkedTimebase()
        tb.apply(Self.model(offsetMs: 0), atPhoneNs: Self.phone0)
        let m = Self.model(offsetMs: 40)
        tb.reset(to: m, atPhoneNs: Self.phone0 + Self.s)
        #expect(tb.segments.count == 1)
        #expect(tb.macNs(phoneNs: Self.phone0 + Self.s) == m.macNs(phoneNs: Self.phone0 + Self.s))
    }
}

/// A small deterministic generator for test data.
struct SplitMix {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
