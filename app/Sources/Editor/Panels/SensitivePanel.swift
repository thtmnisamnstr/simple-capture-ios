import SwiftUI

/// Find Text to Hide, inside the Blur panel (desktop SensitivePanel.svelte, ADR-113): looks through
/// the recording for private text, lists what it found, and hides the chosen ones.
struct SensitivePanel: View {
    let model: EditorModel
    var onDone: () -> Void
    @State private var search = SensitiveSearch()

    private var session: PreviewEditSession { .of(model) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanelHeading("Find Text to Hide")
            if search.looking {
                ProgressView(value: model.findingFraction) {
                    Text(
                        model.findingFraction == 0
                            ? "Getting ready. The first time takes a minute."
                            : "Looking for email addresses, card numbers, access keys and passwords."
                    )
                    .font(.callout)
                }
                .accessibilityIdentifier("sensitive-progress")
            } else if let found = search.suggestions {
                if found.isEmpty {
                    PanelNote(
                        "Found no email addresses, card numbers, access keys or passwords. That doesn’t mean there are none, so watch the video before you share it."
                    )
                    .accessibilityIdentifier("sensitive-none")
                } else {
                    PanelNote(
                        "These are suggestions. Something may be missing, so watch the video before you share it."
                    )
                    list(found)
                    ChoiceRow(
                        title: "Look", choices: [(RedactStyle.pixelate, "Blur"), (.black, "Black")],
                        selected: search.style, id: { "sensitive-style-\($0.rawValue)" }
                    ) { search.style = $0 }
                }
            }
            if let error = search.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("sensitive-error")
            }
            AdaptiveStack { buttons }
        }
        .task {
            if await !search.look(model) { onDone() }
        }
        .onDisappear {
            session.looked = nil
            if search.looking { model.stopFindingSensitive() }
        }
    }

    @ViewBuilder private var buttons: some View {
        let count = search.chosenCount
        let total = search.suggestions?.count ?? 0
        if total > 0 {
            Button {
                Task { if await search.hide(model) { onDone() } }
            } label: {
                Text(count == total ? "Hide All" : "Hide \(count)").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(.accentFill)
            .disabled(count == 0 || search.adding)
            .accessibilityIdentifier("sensitive-hide")
        }
        Button(action: onDone) {
            Text(search.suggestions?.isEmpty == true ? "Back" : "Cancel")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("sensitive-close")
    }

    private func list(_ found: [SensitiveSearch.Suggestion]) -> some View {
        ForEach(Array(found.enumerated()), id: \.element.id) { i, s in
            HStack(spacing: 8) {
                Button {
                    search.suggestions?[i].chosen.toggle()
                } label: {
                    Image(systemName: s.chosen ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(s.chosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Hide \(s.found.text)")
                .accessibilityAddTraits(s.chosen ? .isSelected : [])
                .accessibilityIdentifier("sensitive-choose-\(i)")
                Button {
                    show(s)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.found.text).lineLimit(2).truncationMode(.middle)
                        Text(detail(s)).font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Shows it on the preview")
                .accessibilityIdentifier("sensitive-show-\(i)")
            }
            .buttonStyle(.plain)
            Divider()
        }
    }

    private func detail(_ s: SensitiveSearch.Suggestion) -> String {
        let places = s.found.places.count
        return "\(SensitiveSearch.label(s.found.kind)) · \(TimelineMath.formatTime(s.span.start))"
            + (places > 1 ? " · \(places) places" : "")
    }

    private func show(_ s: SensitiveSearch.Suggestion) {
        if model.playing { Task { await model.pause() } }
        session.looked = s.place
        model.seek((s.span.start + s.span.end) / 2, done: true)
    }
}
