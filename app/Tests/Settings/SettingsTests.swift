import Foundation
import Testing

@testable import SimpleCapture

/// Settings storage (docs/PLAN.md M8.5): recording defaults in UserDefaults, the storage
/// summary, and the bundled licence list.
@Suite struct SettingsTests {
    private func scratchDefaults() throws -> (UserDefaults, String) {
        let name = "settings-tests-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func recordingDefaultsWhenNothingIsStored() throws {
        let (d, name) = try scratchDefaults()
        defer { d.removePersistentDomain(forName: name) }
        let r = RecordingDefaults.load(from: d)
        #expect(r == RecordingDefaults(mode: .both, microphone: true, fps: 30))
    }

    @Test func recordingDefaultsRoundTripUnderTheDocumentedKeys() throws {
        let (d, name) = try scratchDefaults()
        defer { d.removePersistentDomain(forName: name) }
        RecordingDefaults(mode: .front, microphone: false, fps: 60).save(to: d)
        #expect(d.string(forKey: "recording.mode") == "front")
        #expect(d.object(forKey: "recording.microphone") as? Bool == false)
        #expect(d.integer(forKey: "recording.fps") == 60)
        let r = RecordingDefaults.load(from: d)
        #expect(r == RecordingDefaults(mode: .front, microphone: false, fps: 60))
        var more = r
        more.limit = .quarterMinute
        more.steadiness = .strong
        more.save(to: d)
        #expect(RecordingDefaults.load(from: d) == more)
    }

    @Test func unknownStoredValuesReadAsDefaults() throws {
        let (d, name) = try scratchDefaults()
        defer { d.removePersistentDomain(forName: name) }
        d.set("sideways", forKey: RecordingDefaults.Keys.mode)
        d.set(24, forKey: RecordingDefaults.Keys.fps)
        d.set("yes", forKey: RecordingDefaults.Keys.microphone)
        #expect(RecordingDefaults.load(from: d) == RecordingDefaults())
        #expect(RecordingDefaults().countdown == 3, "the Mac's default countdown")
    }

    private func item(_ title: String, bytes: Int64) -> ProjectSummary {
        ProjectSummary(
            dir: "/p/\(title).sc", title: title, created_at: "2026-12-01T10:00:00+00:00", state: .finalized,
            duration_ns: 1, edited_ns: 0, bytes: bytes, has_camera: false, modified_s: 0)
    }

    @Test func storageSummaryTotalsAndOrders() {
        let s = StorageSummary(
            items: [item("Small", bytes: 10), item("Big", bytes: 3_000), item("Also big", bytes: 3_000)],
            freeBytes: 5_000_000_000)
        #expect(s.rows.map(\.title) == ["Also big", "Big", "Small"])
        #expect(s.totalBytes == 6_010)
        #expect(s.freeBytes == 5_000_000_000)
        #expect(StorageSummary(items: [], freeBytes: Int64.max).freeBytes == nil, "unknown free space")
        #expect(StorageSummary(items: [item("Odd", bytes: -1)], freeBytes: nil).totalBytes == 0)
        #expect(!StorageSummary.format(1_500_000).isEmpty)
    }

    @Test func licenceListIsBundledWithFontsAndUniFFIButNoFFmpeg() throws {
        let catalog = try LicenseCatalog.load()
        #expect(catalog.crates.count > 50)
        #expect(
            Set(catalog.components.map(\.id)).count == catalog.components.count,
            "a crate under two licences has a row for each")
        #expect(catalog.crates.contains { $0.name == "uniffi" && $0.license == "MPL-2.0" })
        #expect(catalog.crates.contains { $0.name == "serde" })
        let fonts = Set(catalog.fonts.map(\.name))
        #expect(fonts.isSuperset(of: ["Inter", "Noto Color Emoji", "Special Elite"]))
        #expect(catalog.fonts.first { $0.name == "Special Elite" }?.license == "Apache-2.0")
        #expect(catalog.fonts.first { $0.name == "Inter" }?.license == "OFL-1.1")
        #expect(!catalog.components.contains { $0.name.lowercased().contains("ffmpeg") })
        #expect(!catalog.components.contains { $0.name.lowercased().contains("gifski") })
        for c in catalog.components {
            let text = try #require(catalog.text(for: c), "\(c.name) has a licence text")
            #expect(!text.text.isEmpty)
        }
    }
}
