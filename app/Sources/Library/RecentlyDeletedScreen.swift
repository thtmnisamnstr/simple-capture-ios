import SwiftUI

/// Recently Deleted (ADR-067): deleted projects wait here for 30 days, as on the Mac they wait in
/// the Trash. Restore puts one back in the Library; Delete Now and Delete All remove them for good.
struct RecentlyDeletedScreen: View {
    @State private var model: RecentlyDeletedModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmAll = false
    @State private var purging: DeletedProject?

    init(backend: any LibraryBackend, onChange: @escaping () -> Void = {}) {
        _model = State(initialValue: RecentlyDeletedModel(backend: backend, onChange: onChange))
    }

    var body: some View {
        NavigationStack {
            List {
                if let error = model.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .accessibilityIdentifier("deleted.error")
                }
                Section {
                    ForEach(model.items) { item in
                        row(item)
                            .swipeActions(edge: .trailing) {
                                Button("Delete Now", role: .destructive) { purging = item }
                                Button("Restore") { Task { await model.restore(item) } }
                                    .tint(.accentColor)
                            }
                            .contextMenu {
                                Button("Restore", systemImage: "arrow.uturn.backward") {
                                    Task { await model.restore(item) }
                                }
                                Button("Delete Now", systemImage: "trash", role: .destructive) {
                                    purging = item
                                }
                            }
                    }
                } footer: {
                    if !model.items.isEmpty {
                        Text("Projects are deleted for good 30 days after you delete them.")
                    }
                }
            }
            .overlay {
                if model.loaded && model.items.isEmpty && model.error == nil {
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
                        .disabled(model.items.isEmpty)
                        .accessibilityIdentifier("deleted.all")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("deleted.done")
                }
            }
            .confirmationDialog(
                "Delete all \(model.items.count) projects for good?", isPresented: $confirmAll,
                titleVisibility: .visible
            ) {
                Button("Delete All", role: .destructive) { Task { await model.purge(nil) } }
                    .accessibilityIdentifier("deleted.all.confirm")
            } message: {
                Text("This can’t be undone. Videos you exported are kept.")
            }
            .confirmationDialog(
                "Delete \u{201C}\(purging?.summary.title ?? "")\u{201D} for good?",
                isPresented: Binding(get: { purging != nil }, set: { if !$0 { purging = nil } }),
                titleVisibility: .visible, presenting: purging
            ) { item in
                Button("Delete Now", role: .destructive) { Task { await model.purge(item) } }
                    .accessibilityIdentifier("deleted.one.confirm")
            } message: { _ in
                Text("This can’t be undone. Videos you exported are kept.")
            }
            .task { await model.load() }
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
}

@Observable
final class RecentlyDeletedModel {
    private(set) var items: [DeletedProject] = []
    private(set) var loaded = false
    private(set) var error: String?
    private let backend: any LibraryBackend
    private let onChange: () -> Void

    init(backend: any LibraryBackend, onChange: @escaping () -> Void = {}) {
        self.backend = backend
        self.onChange = onChange
    }

    func load() async {
        do {
            items = try await backend.deleted()
            error = nil
        } catch {
            self.error = EngineErrorText.of(error)
        }
        loaded = true
    }

    func restore(_ item: DeletedProject) async {
        await change {
            try await backend.restore(name: item.summary.folderName)
            Announce.say("\u{201C}\(item.summary.title)\u{201D} is back in your Library.")
        }
    }

    /// Deletes one, or with nil every one, for good.
    func purge(_ item: DeletedProject?) async {
        await change { try await backend.purge(name: item?.summary.folderName) }
    }

    private func change(_ work: () async throws -> Void) async {
        var failure: String?
        do { try await work() } catch { failure = EngineErrorText.of(error) }
        await load()
        if let failure { error = failure }
        onChange()
    }
}
