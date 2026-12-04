import SwiftUI

/// Recently Deleted (ADR-067): deleted projects wait here for 30 days, as on the Mac they wait in
/// the Trash. Restore puts one back in the Library; Delete Now and Delete All remove them for good.
struct RecentlyDeletedScreen: View {
    let backend: any LibraryBackend
    var onChange: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var items: [DeletedProject] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmAll = false
    @State private var purging: DeletedProject?

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .accessibilityIdentifier("deleted.error")
                }
                Section {
                    ForEach(items) { item in
                        row(item)
                            .swipeActions(edge: .trailing) {
                                Button("Delete Now", role: .destructive) { purging = item }
                                Button("Restore") { Task { await restore(item) } }
                                    .tint(.accentColor)
                            }
                            .contextMenu {
                                Button("Restore", systemImage: "arrow.uturn.backward") {
                                    Task { await restore(item) }
                                }
                                Button("Delete Now", systemImage: "trash", role: .destructive) {
                                    purging = item
                                }
                            }
                    }
                } footer: {
                    if !items.isEmpty {
                        Text("Projects are deleted for good 30 days after you delete them.")
                    }
                }
            }
            .overlay {
                if loaded && items.isEmpty {
                    ContentUnavailableView(
                        "No Recently Deleted Projects", systemImage: "trash",
                        description: Text("Deleted projects stay here for 30 days."))
                }
            }
            .navigationTitle("Recently Deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Delete All", role: .destructive) { confirmAll = true }
                        .disabled(items.isEmpty)
                        .accessibilityIdentifier("deleted.all")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("deleted.done")
                }
            }
            .confirmationDialog(
                "Delete all \(items.count) projects for good?", isPresented: $confirmAll,
                titleVisibility: .visible
            ) {
                Button("Delete All", role: .destructive) { Task { await purge(nil) } }
                    .accessibilityIdentifier("deleted.all.confirm")
            } message: {
                Text("This can’t be undone. Videos you exported are kept.")
            }
            .confirmationDialog(
                "Delete \u{201C}\(purging?.summary.title ?? "")\u{201D} for good?",
                isPresented: Binding(get: { purging != nil }, set: { if !$0 { purging = nil } }),
                titleVisibility: .visible, presenting: purging
            ) { item in
                Button("Delete Now", role: .destructive) { Task { await purge(item) } }
                    .accessibilityIdentifier("deleted.one.confirm")
            } message: { _ in
                Text("This can’t be undone. Videos you exported are kept.")
            }
            .task { await load() }
        }
        .accessibilityIdentifier("deleted.screen")
    }

    private func row(_ item: DeletedProject) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.summary.title).font(.body)
            Text(Self.remaining(item.deletedAt))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("deleted.item.\(item.summary.title)")
    }

    /// "29 days left", "1 day left", "Less than a day left".
    nonisolated static func remaining(_ deletedAt: Date, now: Date = Date()) -> String {
        let left = 30 - Int(now.timeIntervalSince(deletedAt) / 86_400)
        if left <= 0 { return "Less than a day left" }
        return left == 1 ? "1 day left" : "\(left) days left"
    }

    private func load() async {
        do {
            items = try await backend.deleted()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    private func restore(_ item: DeletedProject) async {
        do {
            try await backend.restore(name: item.summary.folderName)
            Announce.say("\u{201C}\(item.summary.title)\u{201D} is back in your Library.")
        } catch {
            self.error = error.localizedDescription
        }
        await load()
        onChange()
    }

    private func purge(_ item: DeletedProject?) async {
        do {
            try await backend.purge(name: item?.summary.folderName)
        } catch {
            self.error = error.localizedDescription
        }
        await load()
        onChange()
    }
}
