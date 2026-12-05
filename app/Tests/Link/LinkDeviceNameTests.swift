import Foundation
import Testing
import UIKit

@testable import SimpleCapture

/// ADR-081: the name other devices see is the one typed in Your Devices, else the model name.
@MainActor
struct LinkDeviceNameTests {
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "link-name-test-\(UUID().uuidString)")!
    }

    @Test func theDefaultIsWhatIOSReports() {
        let d = defaults()
        #expect(LinkDeviceDescription.name(defaults: d) == UIDevice.current.name)
    }

    @Test func aTypedNameIsKeptTrimmedAndEmptyGoesBack() {
        let d = defaults()
        LinkDeviceDescription.setName("  Studio iPad \n", defaults: d)
        #expect(LinkDeviceDescription.name(defaults: d) == "Studio iPad")
        LinkDeviceDescription.setName("   ", defaults: d)
        #expect(LinkDeviceDescription.name(defaults: d) == UIDevice.current.name)
        #expect(d.string(forKey: LinkDeviceDescription.nameKey) == nil)
        // Typing the default stores nothing, so it keeps following the model name.
        LinkDeviceDescription.setName(UIDevice.current.name, defaults: d)
        #expect(d.string(forKey: LinkDeviceDescription.nameKey) == nil)
    }

    /// Bonjour service names are at most 63 UTF-8 bytes; a long name is cut at a whole
    /// character, never inside one.
    @Test func longNamesFitBonjour() throws {
        let long = String(repeating: "a", count: 80)
        #expect(LinkDeviceDescription.normalized(long) == String(repeating: "a", count: 63))
        let emoji = String(repeating: "📱", count: 20)  // 4 bytes each
        let cut = try #require(LinkDeviceDescription.normalized(emoji))
        #expect(cut == String(repeating: "📱", count: 15))
        #expect(cut.utf8.count <= LinkDeviceDescription.maxNameBytes)
        #expect(LinkDeviceDescription.normalized("") == nil)
    }
}
