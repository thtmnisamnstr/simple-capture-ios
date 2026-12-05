import Foundation
import Testing

@testable import SimpleCapture

/// M11.1: the app bundle carries the privacy manifest App Store Connect reads, with no tracking,
/// no collected data and the required-reason APIs the binary uses (docs/adr-drafts/l3-m11-*.md).
/// The in-app policy says what the store listing and docs/PRIVACY.md say.
@Suite struct PrivacyManifestTests {
    private func manifest() throws -> [String: Any] {
        let url = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let data = try Data(contentsOf: url)
        return try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test func noTrackingAndNoCollectedData() throws {
        let m = try manifest()
        #expect(m["NSPrivacyTracking"] as? Bool == false)
        #expect((m["NSPrivacyTrackingDomains"] as? [Any])?.isEmpty == true)
        #expect((m["NSPrivacyCollectedDataTypes"] as? [Any])?.isEmpty == true)
    }

    @Test func requiredReasonAPIsAndTheirReasons() throws {
        let entries = try #require(try manifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var reasons: [String: [String]] = [:]
        for e in entries {
            let type = try #require(e["NSPrivacyAccessedAPIType"] as? String)
            reasons[type] = try #require(e["NSPrivacyAccessedAPITypeReasons"] as? [String])
        }
        #expect(
            reasons == [
                "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1"],
                "NSPrivacyAccessedAPICategoryDiskSpace": ["E174.1", "85F4.1"],
                "NSPrivacyAccessedAPICategorySystemBootTime": ["35F9.1"],
                "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
            ])
    }

    @Test func exportComplianceAnswerIsInTheInfoPlist() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "ITSAppUsesNonExemptEncryption") as? Bool == false)
    }

    @Test func inAppPolicyStatesTheNetworkAndBackupRules() {
        let text = PrivacyPolicyView.sections.map { "\($0.title) \($0.body)" }.joined(separator: " ")
        #expect(text.contains("never connects to the internet"))
        #expect(text.contains("only your local network"))
        #expect(text.contains("leave the device only when you export or copy them yourself"))
        #expect(text.contains("in your device backups"))
        #expect(text.contains("Screen Broadcast sheet"))
        #expect(text.contains("encrypted"))
        #expect(text.contains("Recently Deleted for 30 days"))
        #expect(text.contains("Download from Apple"))
        #expect(text.contains("Continuity"))
    }
}
