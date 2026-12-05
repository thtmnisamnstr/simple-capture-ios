import QuickLook
import SwiftUI

/// The device's kept exports (ADR-059): made for the Mac, or sent from the Mac to post from here.
/// Each can be played, shared, saved to Photos or deleted.
struct ExportsScreen: View {
    let app: AppModel
    @State private var items: [ExportsFolder.Item] = []
    @State private var message: String?
    @State private var deleting: ExportsFolder.Item?
    @State private var previewing: URL?
    @State private var sending: ExportsFolder.Item?
    @Environment(\.dismiss) private var dismiss

    private var folder: ExportsFolder { ExportsFolder(projects: app.paths.projects) }

    var body: some View {
        NavigationStack {
            List {
                if items.isEmpty {
                    ContentUnavailableView {
                        Label("No Exports Here", systemImage: "tray")
                    } description: {
                        Text(
                            "Export a project to Exports, or send a video from your Mac or another device, "
                                + "and it appears here.")
                    }
                    .accessibilityIdentifier("exports.empty")
                }
                ForEach(items) { item in
                    row(item)
                }
            }
            .navigationTitle("Exports")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("exports.done")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let message {
                    Text(message)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(.regularMaterial)
                        .accessibilityIdentifier("exports.message")
                        .task(id: message) {
                            try? await Task.sleep(for: .seconds(5))
                            self.message = nil
                        }
                }
            }
            .refreshable { reload() }
            .onAppear { reload() }
            .confirmationDialog(
                "Delete \u{201C}\(deleting?.name ?? "")\u{201D}?", isPresented: deleteBinding,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    if let d = deleting { remove(d) }
                }
            } message: {
                Text("The file is removed from this device. Copies in Photos or on your Mac are kept.")
            }
            .sheet(item: $sending) { item in
                SendToDeviceSheet(app: app, item: .video(path: item.url.path))
            }
            .quickLookPreview($previewing, in: items.map(\.url))
        }
        .accessibilityIdentifier("exports.screen")
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private func row(_ item: ExportsFolder.Item) -> some View {
        Button {
            previewing = item.url
        } label: {
            rowLabel(item)
        }
        .foregroundStyle(.primary)
        .contextMenu { actions(item) }
        .draggable(ExportFile(url: item.url))
        .accessibilityHint(item.isGIF ? "Shows the GIF." : "Plays the video.")
        .accessibilityActions { actions(item) }
        .accessibilityIdentifier("exports.item.\(item.name)")
    }

    private func rowLabel(_ item: ExportsFolder.Item) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.isGIF ? "photo" : "film")
                .font(.title2)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.headline).lineLimit(3)
                Text(
                    ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file) + " · "
                        + item.modified.formatted(date: .abbreviated, time: .shortened)
                )
                .font(.subheadline)
                .foregroundStyle(Color(uiColor: .label).opacity(0.72))
            }
            Spacer(minLength: 0)
            Menu {
                actions(item)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Actions for \(item.name)")
            .accessibilityIdentifier("exports.actions.\(item.name)")
        }
        .contentShape(.rect)
    }

    @ViewBuilder
    private func actions(_ item: ExportsFolder.Item) -> some View {
        Button {
            previewing = item.url
        } label: {
            Label(item.isGIF ? "Show" : "Play", systemImage: "play")
        }
        ShareLink(item: item.url) {
            Label("Share…", systemImage: "square.and.arrow.up.on.square")
        }
        Button {
            ExportClipboard.copy(item.url)
            message = "\u{201C}\(item.name)\u{201D} is copied. Paste it in another app."
            Announce.say("Copied.")
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
        if app.deviceLinks != nil {
            Button {
                sending = item
            } label: {
                Label("Send to Device…", systemImage: "paperplane")
            }
        }
        Button {
            Task { await saveToPhotos(item) }
        } label: {
            Label("Save to Photos", systemImage: "photo.on.rectangle")
        }
        if !item.isGIF {
            Button {
                app.router.present(.importFile(path: item.url.path))
            } label: {
                Label("Edit as New Project", systemImage: "film.stack")
            }
        }
        Button(role: .destructive) {
            deleting = item
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func reload() {
        folder.ensure()
        items = folder.items()
    }

    private func saveToPhotos(_ item: ExportsFolder.Item) async {
        do {
            try await PhotosExportDestination.save(item.url)
            message = "\u{201C}\(item.name)\u{201D} is in Photos."
        } catch {
            message = error.localizedDescription
        }
    }

    private func remove(_ item: ExportsFolder.Item) {
        do {
            try folder.delete(item)
            message = nil
        } catch {
            message = "The file could not be deleted: \(error.localizedDescription)"
        }
        deleting = nil
        reload()
    }
}
