import SwiftUI

/// Earlier Versions (desktop VersionsPanel.svelte, ADR-115): the saves the engine kept while the
/// project was edited, to bring one back as an undoable edit.
struct VersionsPanel: View {
    let model: EditorModel
    @State private var versions: [ProjectVersion]?
    @State private var error: String?
    @State private var restoring = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let versions {
                if versions.isEmpty {
                    PanelNote(
                        "None yet. simple-capture keeps the recording as it was made, and versions along the way while you edit."
                    )
                    .accessibilityIdentifier("versions-empty")
                } else {
                    PanelNote("Restoring brings back the edits as they were then. You can undo it.")
                    ForEach(Array(versions.enumerated()), id: \.element.id) { i, v in
                        row(v, i)
                        Divider()
                    }
                }
            } else if error == nil {
                ProgressView().accessibilityLabel("Looking for earlier versions")
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("versions-error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: [model.phase == .ready ? 1 : 0, model.revision]) { await load() }
    }

    private func row(_ v: ProjectVersion, _ i: Int) -> some View {
        let when = v.date.formatted(date: .abbreviated, time: .shortened)
        return AdaptiveStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(when)
                Text(TimelineMath.formatTime(v.duration_ns))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button {
                Task { await restore(v) }
            } label: {
                Text("Restore").frame(minHeight: 30)
            }
            .buttonStyle(.bordered)
            .disabled(restoring)
            .accessibilityLabel("Restore the version of \(when)")
            .accessibilityIdentifier("version-restore-\(i)")
        }
    }

    private func load() async {
        guard model.phase == .ready else { return }
        if versions != nil { try? await Task.sleep(for: .milliseconds(700)) }
        guard !Task.isCancelled else { return }
        do {
            versions = try await model.versions()
            error = nil
        } catch {
            self.error = EngineErrorText.of(error)
        }
    }

    private func restore(_ v: ProjectVersion) async {
        restoring = true
        defer { restoring = false }
        guard await model.restore(v) else {
            error = model.errorMessage
            return
        }
        model.show(notice: "Restored")
        Announce.say("Restored.")
    }
}
