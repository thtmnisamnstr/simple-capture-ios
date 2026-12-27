import SwiftUI

/// Settings > About > Privacy Policy: the phone's version of the desktop policy
/// (engine/docs/PRIVACY.md).
struct PrivacyPolicyView: View {
    static let sections: [(title: String, body: String)] = [
        (
            "In short",
            "simple-capture collects no data. It has no account, no ads, no analytics and no tracking, "
                + "and it never connects to the internet, so nothing you record or do in the app is sent "
                + "to the developer or to anyone else."
        ),
        (
            "What stays on your device",
            "Your recordings, edits and exports are saved in the app's folder on this device, which you "
                + "can see in the Files app. They leave the device only when you export or copy them "
                + "yourself, for example by saving an export to Photos or Files, sharing it, or copying it "
                + "to one of your devices, or when you choose one of your devices for new recordings to be "
                + "copied to. A deleted project stays in Recently Deleted for 30 days. "
                + "Project titles are added to Spotlight on this device only."
        ),
        (
            "Network",
            "simple-capture never connects to the internet. Your Devices uses only your local network, "
                + "and only when you turn it on: it finds your paired iPhones, iPads and Macs with Bonjour, "
                + "and copies projects and videos, runs the Remote and records for your Mac directly "
                + "between your devices, encrypted with a key they agreed on when you paired them. While "
                + "Record for This Mac is on with the camera, also before the recording starts, the Mac you "
                + "chose gets small, low-rate preview pictures that neither device stores. Nothing goes through a server, and the developer never "
                + "receives it. Handoff passes a project's title and identifier between your devices "
                + "through Apple's Continuity."
        ),
        (
            "Backups",
            "iOS includes the app's documents, and so your recordings, in your device backups: iCloud "
                + "Backup when it is on, and backups you make with a computer. Apple handles iCloud "
                + "Backup under its own privacy policy."
        ),
        (
            "Permissions",
            "Every screen recording starts from iOS's own Screen Broadcast sheet, and the broadcast "
                + "extension writes it only to files on this device. iOS asks before the app can use the "
                + "camera and the microphone, which it uses to show you the picture before you record and "
                + "while you record (also when you record for your Mac), before it adds an export to your photo library, before it uses the "
                + "local network, and before it shows a notification that a recording was saved. "
                + "Choosing a video to import uses the system photo picker, which gives the app only the "
                + "video you pick. You can turn any permission off at any time in the Settings app."
        ),
        (
            "Text to speech",
            "The voice that reads your text is part of the app and runs on this device. The text and the "
                + "sound are never sent anywhere. Both are kept in the project and deleted with it."
        ),
        (
            "Captions",
            "Captions are made on this device by iOS's speech recognition; your audio is never sent "
                + "anywhere. If a language's speech model is missing, iOS downloads it from Apple only "
                + "after you tap Download from Apple or choose a language marked \u{201C}download from "
                + "Apple\u{201D}. Captions for new recordings are off until you choose a language for them."
        ),
        (
            "Apple",
            "When you get simple-capture from the App Store, Apple handles the download under its own "
                + "privacy policy. If you share analytics with app developers, Apple may share anonymous "
                + "crash reports with the developer. You control that in Settings › Privacy & Security › "
                + "Analytics & Improvements."
        ),
        (
            "Deleting your data",
            "Delete a project from the Library (it stays in Recently Deleted for 30 days), forget a "
                + "device in Your Devices to delete its key, or delete the app to remove everything it saved."
        ),
        (
            "Contact",
            "This is a summary. The full policy is at \(SettingsScreen.privacyAddress). Questions about "
                + "privacy: open an issue at \(SettingsScreen.supportAddress). Issues are public, so don't "
                + "attach recordings or personal information."
        ),
    ]

    /// Shown only by a build that offers iCloud (ADR-098).
    static let cloud = (
        title: "iCloud",
        body: "Copying through iCloud is off until you turn it on. Then the projects you choose, with their "
            + "titles, lengths and dates, this device's name and a random identifier made for it, are kept "
            + "in your own iCloud Drive under Apple's privacy policy. The developer has no access to them. "
            + "A copy is deleted when one of your devices adds it, when you remove it, or after 30 days, "
            + "the next time the device that made it opens simple-capture with iCloud on. Turning iCloud "
            + "off leaves the copies there."
    )

    static func sections(cloud offered: Bool) -> [(title: String, body: String)] {
        guard offered, let network = sections.firstIndex(where: { $0.title == "Network" }) else {
            return sections
        }
        var all = sections
        all.insert(cloud, at: network + 1)
        return all
    }

    var offersCloud = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Self.sections(cloud: offersCloud), id: \.title) { s in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(s.title)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text(s.body)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Privacy Policy")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings-privacy")
    }
}
