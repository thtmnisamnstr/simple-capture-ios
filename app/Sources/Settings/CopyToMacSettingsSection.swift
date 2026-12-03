import SwiftUI

/// The Copy to Mac row of Settings (docs/PLAN.md D.8): whether it is on and how many Macs are
/// paired; it opens `CopyToMacScreen`.
struct CopyToMacSettingsSection: View {
    let link: LinkService?

    var body: some View {
        Section("Copy to Mac") {
            if let link {
                NavigationLink {
                    CopyToMacScreen(link: link)
                } label: {
                    LabeledContent {
                        Text(Self.summary(enabled: link.enabled, macs: link.macs.count))
                            .accessibilityIdentifier("settings-copy-to-mac-value")
                    } label: {
                        Label("Copy to Mac", systemImage: "laptopcomputer.and.iphone")
                    }
                }
                .accessibilityIdentifier("settings-copy-to-mac")
            } else {
                Label("Copy to Mac is unavailable", systemImage: "laptopcomputer.slash")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings-copy-to-mac")
            }
        }
    }

    static func summary(enabled: Bool, macs: Int) -> String {
        guard enabled else { return "Off" }
        switch macs {
        case 0: return "On"
        case 1: return "On, 1 Mac"
        default: return "On, \(macs) Macs"
        }
    }
}
