import SwiftUI

/// iCloud (ADR-098): what is there, with Copy Here and Remove, and the switch for the whole
/// feature. Copy to iCloud in the Library opens it with the project to copy.
struct CloudScreen: View {
    let cloud: CloudCopies
    var projectDir: String?

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var removing: CloudItem?

    var body: some View {
        NavigationStack {
            Form {
                if cloud.isOn { on } else { off }
            }
            .navigationTitle(CloudCopies.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("cloud-done")
                }
            }
        }
        .confirmationDialog(
            "Remove \u{201C}\(removing?.title ?? "")\u{201D}?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { item in
            Button("Delete from iCloud", role: .destructive) { Task { await cloud.remove(item) } }
                .accessibilityIdentifier("cloud-remove-confirm")
        } message: { _ in
            Text(CloudCopies.removeQuestion)
        }
        .outcomeFeedback(outcome)
        .task(id: cloud.isOn) {
            guard cloud.isOn else { return }
            if let projectDir, !copied {
                copied = true
                await cloud.put(projectDir)
            }
            await cloud.follow()
        }
        .accessibilityIdentifier("cloud-screen")
    }

    private var outcome: OutcomeFeedback.Outcome? {
        guard let last = cloud.status?.last, let text = CloudCopies.text(last) else { return nil }
        return last.ok ? .success(text) : .failure(text)
    }

    private var off: some View {
        Section {
            Text(CloudCopies.about)
            Button("Turn On") { Task { await cloud.turn(on: true) } }
                .accessibilityIdentifier("cloud-turn-on")
        } footer: {
            Text(CloudCopies.kept)
        }
    }

    @ViewBuilder private var on: some View {
        if let problem = cloud.problem {
            warning(problem).accessibilityIdentifier("cloud-problem")
        }
        if let s = cloud.status {
            if !s.ready {
                warning(CloudCopies.signedOut).accessibilityIdentifier("cloud-signed-out")
            }
            if let r = s.running { running(r) }
            if s.running == nil, let last = s.last, let text = CloudCopies.text(last) {
                if last.ok {
                    Label(text, systemImage: "checkmark.circle").accessibilityIdentifier("cloud-outcome")
                } else {
                    warning(text).accessibilityIdentifier("cloud-outcome")
                }
            }
            if s.ready { copies(s) }
        } else if cloud.problem == nil {
            ProgressView().accessibilityLabel("Looking in iCloud")
        }
        Section {
            Button("Turn Off") { Task { await cloud.turn(on: false) } }
                .accessibilityIdentifier("cloud-turn-off")
        } footer: {
            Text("Copies that are in iCloud stay there when you turn it off.")
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
    }

    private func running(_ r: CloudRunning) -> some View {
        Section {
            ProgressView(
                value: r.total_bytes > 0 ? Double(r.done_bytes) / Double(r.total_bytes) : nil
            ) {
                Text("Copying \u{201C}\(r.title)\u{201D}")
            } currentValueLabel: {
                if r.total_bytes > 0 {
                    Text("\(CloudCopies.bytes(r.done_bytes)) of \(CloudCopies.bytes(r.total_bytes))")
                }
            }
            .accessibilityIdentifier("cloud-running")
            Button("Cancel") { Task { await cloud.cancel() } }
                .accessibilityIdentifier("cloud-cancel")
        }
    }

    private func copies(_ s: CloudStatus) -> some View {
        Section {
            if s.items.isEmpty {
                Text(
                    "Nothing is waiting in iCloud. To copy a project, touch and hold it in the Library and choose Copy to iCloud."
                )
                .accessibilityIdentifier("cloud-empty")
            }
            ForEach(s.items) { row($0, busy: s.running != nil) }
        } header: {
            Text("In iCloud")
        } footer: {
            Text(CloudCopies.kept)
        }
    }

    private func row(_ item: CloudItem, busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.semibold))
                if let at = item.created_at {
                    Text(LibraryFormat.when(at)).font(.footnote).foregroundStyle(.secondary)
                }
                Text(CloudCopies.detail(item)).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let other = item.other?.text {
                    Text(other).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("cloud-item-\(item.title)")
            AdaptiveStack(spacing: 12) {
                if item.usable && !item.in_library {
                    Button {
                        Task { await cloud.take(item) }
                    } label: {
                        Text("Copy Here").frame(minHeight: 30)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.accentFill)
                    .accessibilityLabel("Copy \u{201C}\(item.title)\u{201D} here")
                    .accessibilityIdentifier("cloud-copy-here")
                }
                Button {
                    if item.in_library { Task { await cloud.remove(item) } } else { removing = item }
                } label: {
                    Text("Remove").frame(minHeight: 30)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Remove \u{201C}\(item.title)\u{201D} from iCloud")
                .accessibilityIdentifier("cloud-remove")
            }
            .disabled(busy)
        }
        .padding(.vertical, 4)
    }
}

/// The switch in Settings.
struct CloudSettingsSection: View {
    let cloud: CloudCopies

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { cloud.isOn }, set: { on in Task { await cloud.turn(on: on) } })) {
                Label("Copy Through iCloud", systemImage: "icloud")
            }
            .accessibilityIdentifier("settings-cloud")
        } footer: {
            Text(CloudCopies.about + " " + CloudCopies.kept)
        }
    }
}
