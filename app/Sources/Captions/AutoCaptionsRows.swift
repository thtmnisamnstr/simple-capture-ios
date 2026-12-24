import SwiftUI

/// "Caption new recordings", in Settings and in the editor's Captions panel (desktop
/// `AutoCaptions.svelte`).
struct AutoCaptionsRows: View {
    let auto: AutoCaptions
    var showsAbout = true

    @State private var picked: String?

    var body: some View {
        Group {
            Picker(selection: $picked) {
                Text("Off").tag(String?.none)
                if let id = picked, !auto.languages.contains(where: { $0.id == id }) {
                    Text(CaptionsModel.languageName(id)).tag(String?.some(id))
                }
                ForEach(auto.languages, id: \.id) { l in
                    Text(
                        CaptionsModel.languageName(l.id) + (l.installed ? "" : " (download from Apple)")
                    )
                    .tag(String?.some(l.id))
                }
            } label: {
                Label(AutoCaptions.title, systemImage: "captions.bubble")
            }
            .frame(minHeight: showsAbout ? 44 : nil)
            .disabled(auto.downloading != nil)
            .accessibilityIdentifier("auto-captions")
            if let f = auto.downloading {
                ProgressView(value: f) {
                    Text("Downloading from Apple… \(Int((f * 100).rounded())) %").font(.footnote)
                }
                .accessibilityIdentifier("auto-captions-downloading")
            } else if let problem = auto.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("auto-captions-problem")
            } else if showsAbout {
                PanelNote(AutoCaptions.about)
            }
        }
        .task {
            picked = auto.locale
            await auto.loadLanguages()
        }
        .onChange(of: picked) { _, id in
            guard id != auto.locale else { return }
            Task {
                await auto.choose(id)
                picked = auto.locale
            }
        }
        .onChange(of: auto.locale) { _, id in picked = id }
    }
}
