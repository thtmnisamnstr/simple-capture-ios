import AVKit
import SwiftUI

/// The device's kept exports (ADR-059): made for the Mac, or sent from the Mac to post from here.
/// Each can be played, shared, saved to Photos or deleted.
struct ExportsScreen: View {
    let app: AppModel
    @State private var items: [ExportsFolder.Item] = []
    @State private var message: String?
    @State private var deleting: ExportsFolder.Item?
    @State private var playing: ExportsFolder.Item?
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
                            "Export a project to Mac, or send a video from simple-capture on your Mac, "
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
            .sheet(item: $playing) { item in
                VideoPlayer(player: AVPlayer(url: item.url))
                    .ignoresSafeArea()
                    .accessibilityLabel("Playing \(item.name)")
            }
        }
        .accessibilityIdentifier("exports.screen")
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private func row(_ item: ExportsFolder.Item) -> some View {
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
        .onTapGesture { if !item.isGIF { playing = item } }
        .contextMenu { actions(item) }
        .accessibilityElement(children: .combine)
        .accessibilityActions { actions(item) }
        .accessibilityIdentifier("exports.item.\(item.name)")
    }

    @ViewBuilder
    private func actions(_ item: ExportsFolder.Item) -> some View {
        if !item.isGIF {
            Button {
                playing = item
            } label: {
                Label("Play", systemImage: "play")
            }
        }
        ShareLink(item: item.url) {
            Label("Share", systemImage: "square.and.arrow.up")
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
