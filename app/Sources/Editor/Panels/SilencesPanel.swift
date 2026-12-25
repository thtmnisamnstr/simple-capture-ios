import SwiftUI

/// Remove Silences (docs/PLAN.md M5.3): the desktop panel
/// (engine/ui/src/components/editor/SilencePanel.svelte) with the list of what it found. The
/// found ranges are shaded on the timeline (`EditorModel.marks`) while the panel is open.
struct SilencesPanel: View {
    let model: EditorModel

    @State private var search = SilencesSearch()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            level
            ChoiceRow(
                title: "For at least", choices: SilencesSearch.lengths.map { ($0.ms, $0.label) },
                selected: search.minMs, id: { "silences-min-\($0)" }
            ) { search.minMs = $0 }
            Text(search.summary)
                .font(.callout.monospacedDigit())
                .foregroundStyle(search.error == nil ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("silences-summary")
            Button {
                Task { await search.remove(model) }
            } label: {
                Label("Remove Silences", systemImage: "waveform.badge.minus")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(.accentFill)
            .disabled(!search.canRemove(revision: model.revision) || model.phase != .ready)
            .accessibilityIdentifier("silences-remove")
            list
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: search.key(revision: model.revision)) {
            guard model.phase == .ready else { return }
            await search.run(model)
        }
        .onDisappear { model.marks = [] }
    }

    private var level: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let t = search.threshold {
                EditSlider(
                    title: "Quieter than", value: t, range: SilencesSearch.levelRange, step: 1,
                    format: { "\(Int($0)) dB" }, id: "silences-level",
                    onChange: { search.threshold = $0 })
            } else {
                HStack {
                    Text("Quieter than")
                    Spacer()
                    ProgressView()
                }
                .frame(minHeight: 44)
            }
            if let s = search.suggestion {
                Button("Use the Suggested Level (\(Int(s)) dB)") { search.threshold = s }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("silences-auto")
            }
        }
    }

    @ViewBuilder private var list: some View {
        if let f = search.found, !f.ranges.isEmpty, f.removed_ns < f.duration_ns {
            PanelHeading("Found")
            ForEach(Array(f.ranges.enumerated()), id: \.offset) { i, r in
                Button {
                    model.seek(r.start_ns, done: true)
                } label: {
                    HStack {
                        Text("\(TimelineMath.formatTime(r.start_ns)) – \(TimelineMath.formatTime(r.end_ns))")
                            .monospacedDigit()
                        Spacer()
                        Text(TimelineMath.formatTime(r.end_ns - r.start_ns))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "Silence from \(TimelineMath.formatTime(r.start_ns)) to \(TimelineMath.formatTime(r.end_ns))"
                )
                .accessibilityHint("Moves the playhead there")
                .accessibilityIdentifier("silences-row-\(i)")
                Divider()
            }
        }
    }
}
