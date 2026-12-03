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
                + "yourself, for example by saving an export to Photos or Files, or sharing it."
        ),
        (
            "Network",
            "simple-capture never connects to the internet. A feature that copies a project to your own "
                + "Mac uses only your local network, never the internet, and only when you start it "
                + "yourself. Nothing goes through a server, and the developer never receives it."
        ),
        (
            "Backups",
            "iOS includes the app's documents, and so your recordings, in your device backups: iCloud "
                + "Backup when it is on, and backups you make with a computer. Apple handles iCloud "
                + "Backup under its own privacy policy."
        ),
        (
            "Permissions",
            "iOS asks before the app can use the camera and the microphone, which it uses only while you "
                + "record, and before it adds an export to your photo library. Choosing a video to import "
                + "uses the system photo picker, which gives the app only the video you pick. You can turn "
                + "any permission off at any time in the Settings app."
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
            "Delete a project from the Library, or delete the app to remove everything it saved."
        ),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Self.sections, id: \.title) { s in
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
