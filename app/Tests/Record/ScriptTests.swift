import Foundation
import Testing

@testable import SimpleCapture

/// ADR-102: the script beside the camera.
@MainActor @Suite struct ScriptTests {
    private static func place() throws -> (UserDefaults, URL) {
        let name = "script-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        return (defaults, FileManager.default.temporaryDirectory.appendingPathComponent("\(name)/script.txt"))
    }

    @Test func itIsKeptWithItsSizeAndSpeed() throws {
        let (defaults, file) = try Self.place()
        let first = Script(defaults: defaults, file: file)
        #expect(!first.shown && first.isEmpty && first.size == 28 && first.speed == 24)
        first.text = "Hello.\nThis is what I say."
        first.size = 40
        first.speed = 30
        first.shown = true
        first.save()
        let again = Script(defaults: defaults, file: file)
        #expect(again.text == first.text && again.size == 40 && again.speed == 30 && again.shown)
    }

    @Test func aSizeOrSpeedOutOfRangeIsIgnored() throws {
        let (defaults, file) = try Self.place()
        defaults.set(500.0, forKey: Script.Keys.size)
        defaults.set(-1.0, forKey: Script.Keys.speed)
        let s = Script(defaults: defaults, file: file)
        #expect(s.size == 28 && s.speed == 24)
    }

    /// The desktop's `notes.test.ts` cases.
    @Test func itScrollsByLinesAMinuteAndFollowsAHand() {
        func roll(_ at: Double, _ seen: Double, _ ms: Double) -> Double {
            Script.roll(from: at, seen: seen, ms: ms, size: 20, speed: 60)
        }
        // 60 lines a minute of 29 points each: 29 points a second.
        #expect(abs(roll(0, 0, 100) - 2.9) < 1e-9)
        #expect(abs(roll(100, 99, 100) - 102.9) < 1e-9)
        #expect(abs(roll(100, 400, 100) - 402.9) < 1e-9)
        // After a pause of the app it goes on, it does not jump.
        #expect(abs(roll(0, 0, 60_000) - 7.25) < 1e-9)
    }
}
