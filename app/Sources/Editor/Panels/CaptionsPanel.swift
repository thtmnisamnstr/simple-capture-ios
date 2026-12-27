import SCSpeech
import SwiftUI

/// The Captions panel (docs/PLAN.md M10.3, desktop D7.3 `CaptionsPanel.svelte`): language,
/// "Download from Apple" when the model is missing, Generate with progress, Regenerate when the
/// clips changed, Remove. Captions are ordinary text items, so the Text tool restyles them.
struct CaptionsPanel: View {
    let model: EditorModel
    @State private var captions: CaptionsModel?

    private var making: Bool { model.app.autoCaptions?.makingDir == model.projectDir }

    var body: some View {
        Group {
            if let captions {
                VStack(alignment: .leading, spacing: 14) {
                    CaptionsPanelContent(captions: captions, auto: model.app.autoCaptions, making: making)
                    if captions.supported && captions.hasSound || captions.count > 0 {
                        CaptionLookGrid(model: model).disabled(captions.busy)
                    }
                }
            } else {
                ProgressView("Checking captions…")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .task {
            guard captions == nil else { return }
            let c = CaptionsModel(engine: model)
            captions = c
            await c.load()
        }
        .onChange(of: model.revision) {
            guard let captions, !captions.busy else { return }
            Task { await captions.refreshStatus() }
        }
    }
}

struct CaptionsPanelContent: View {
    let captions: CaptionsModel
    var auto: AutoCaptions?
    /// This recording is getting its captions by itself.
    var making = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let spoken = captions.spoken { fromText(spoken) }
            Text(
                "Turns the speech in this recording into captions. Recognition runs on this device; your sound never leaves it."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if !captions.supported {
                notice("Captions need iOS 26 or later.", symbol: "exclamationmark.triangle")
            } else if captions.status != nil && !captions.hasSound {
                notice("This recording has no sound to caption.", symbol: "speaker.slash")
            } else {
                languagePicker
                modelRow
                actions
            }
            if captions.count > 0 { remove }

            if captions.busy {
                HStack(spacing: 10) {
                    if case .downloading(let f) = captions.step {
                        ProgressView(value: f)
                            .frame(maxWidth: 120)
                    } else {
                        ProgressView()
                    }
                    Text(captions.step.text)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("captions-progress")
            }

            if let error = captions.errorText {
                notice(error, symbol: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("captions-error")
            }

            summary

            if let auto, auto.supported {
                PanelHeading("New Recordings")
                AutoCaptionsRows(auto: auto)
                    .pickerStyle(.menu)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: captions.lastResult) { _, result in
            if let result { AccessibilityNotification.Announcement(result).post() }
        }
    }

    private var languagePicker: some View {
        Picker(
            "Language",
            selection: Binding(
                get: { captions.locale },
                set: { id in Task { await captions.select(locale: id) } })
        ) {
            if captions.languages.isEmpty && !captions.locale.isEmpty {
                Text(CaptionsModel.languageName(captions.locale)).tag(captions.locale)
            }
            ForEach(captions.languages, id: \.id) { l in
                Text(CaptionsModel.languageName(l.id) + (l.installed ? " (on this device)" : ""))
                    .tag(l.id)
            }
        }
        .pickerStyle(.menu)
        .frame(minHeight: 44)
        .disabled(captions.busy)
        .accessibilityIdentifier("captions-language")
    }

    @ViewBuilder
    private var modelRow: some View {
        switch captions.modelStatus {
        case .supported, .downloading:
            VStack(alignment: .leading, spacing: 8) {
                notice(
                    "The speech model for \(CaptionsModel.languageName(captions.locale)) isn't on this device yet. Apple provides it; your recording stays here.",
                    symbol: "arrow.down.circle")
                Button {
                    Task { await captions.download() }
                } label: {
                    Label("Download from Apple", systemImage: "icloud.and.arrow.down")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .disabled(captions.busy)
                .accessibilityIdentifier("captions-download")
            }
        case .unsupported:
            notice(
                "Captions aren't available in \(CaptionsModel.languageName(captions.locale)).",
                symbol: "exclamationmark.triangle")
        case .installed, nil:
            EmptyView()
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            if captions.showRegenerate {
                notice(
                    "You changed the clips since these captions were made.",
                    symbol: "arrow.triangle.2.circlepath")
                Button {
                    Task { await captions.regenerate() }
                } label: {
                    Label("Regenerate", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(.accentFill)
                .disabled(!captions.canRegenerate)
                .accessibilityHint("Places the captions through the clips as they are now")
                .accessibilityIdentifier("captions-regenerate")
            }
            Button {
                Task { await captions.generate() }
            } label: {
                Label(
                    captions.recognized > 0 ? "Generate Again" : "Generate Captions",
                    systemImage: "captions.bubble"
                )
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(.accentFill)
            .disabled(!captions.canGenerate || making)
            .accessibilityHint(captions.recognized > 0 ? "Replaces the captions it made before" : "")
            .accessibilityIdentifier("captions-generate")
        }
    }

    private var remove: some View {
        Button(role: .destructive) {
            Task { await captions.remove() }
        } label: {
            Label("Remove Captions", systemImage: "trash")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(captions.busy)
        .accessibilityIdentifier("captions-remove")
    }

    @ViewBuilder private func fromText(_ spoken: SpeechStatus) -> some View {
        PanelNote(SpeechText.captions(spoken)).accessibilityIdentifier("captions-from-text")
        if spoken.count == 0 || spoken.stale {
            Button {
                Task { await captions.captionSpeech() }
            } label: {
                Label(
                    spoken.count == 0 ? "Make from the Text" : "Update from the Text",
                    systemImage: "text.bubble"
                )
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(captions.busy)
            .accessibilityHint("Makes captions of the text that is spoken")
            .accessibilityIdentifier("captions-make-from-text")
        }
    }

    private var summary: some View {
        let n = captions.count
        let text =
            n == 0
            ? (captions.lastResult ?? "No captions yet.")
            : (n == 1 ? "1 caption." : "\(n) captions.") + " Edit or restyle them with the Text tool."
        return PanelNote(text)
            .accessibilityIdentifier("captions-summary")
            .accessibilityValue("count=\(n) regenerate=\(captions.showRegenerate ? 1 : 0)")
    }

    private func notice(_ text: String, symbol: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).accessibilityHidden(true)
        }
        .font(.callout)
    }
}
