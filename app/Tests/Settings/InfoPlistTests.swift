import Foundation
import Testing

@testable import SimpleCapture

/// The Info.plist keys App Review reads and iOS needs before it shows a prompt (ADR-075): a
/// missing usage string terminates the app when the prompt would appear.
@Suite struct InfoPlistTests {
    private func string(_ key: String) -> String? {
        Bundle.main.object(forInfoDictionaryKey: key) as? String
    }

    @Test func everyUsageStringIsThereAndSaysWhatItIsFor() throws {
        let expected: [String: [String]] = [
            "NSCameraUsageDescription": ["camera", "Record for This Mac"],
            "NSMicrophoneUsageDescription": ["microphone", "Record for This Mac"],
            "NSPhotoLibraryAddUsageDescription": ["photo library"],
            "NSLocalNetworkUsageDescription": ["local network", "your own"],
            "NSSpeechRecognitionUsageDescription": ["captions", "on this device"],
        ]
        for (key, words) in expected {
            let text = try #require(string(key), "\(key) is missing")
            #expect(text.hasPrefix("simple-capture "), "\(key): \(text)")
            for w in words { #expect(text.contains(w), "\(key) should mention \(w): \(text)") }
        }
    }

    @Test func bonjourAndBackgroundModesAreOnlyWhatTheLinkAndCameraNeed() {
        #expect(
            Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String] == [
                "_simplecapture._tcp"
            ])
        #expect(Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] == ["audio"])
        #expect(
            Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] == [
                ContinuedCopy.idPrefix + "*"
            ])
        #expect(Bundle.main.object(forInfoDictionaryKey: "UIRequiresFullScreen") == nil)
    }

    @Test func versionsFollowTheMacNumbering() throws {
        let version = try #require(string("CFBundleShortVersionString"))
        #expect(version.split(separator: ".").count == 3, "\(version)")
        let build = try #require(string("CFBundleVersion"))
        #expect(Int(build) != nil, "\(build)")
    }
}
