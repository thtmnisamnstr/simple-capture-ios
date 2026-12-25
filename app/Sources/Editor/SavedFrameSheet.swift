import SwiftUI

/// A frame of the video saved as a picture (desktop ADR-112).
nonisolated struct SavedFrame: Identifiable, Equatable, Sendable {
    let url: URL
    var id: String { url.path }
}

/// The saved frame, to put in Photos or share.
struct SavedFrameSheet: View {
    let frame: SavedFrame
    @State private var image: UIImage?
    @State private var saving = false
    @State private var saved = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 420)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .accessibilityLabel("The frame at the playhead")
                            .accessibilityIdentifier("frame-picture")
                    } else {
                        ProgressView().frame(height: 200)
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("frame-error")
                    }
                    Button {
                        Task { await save() }
                    } label: {
                        Label(
                            saved ? "Saved to Photos" : "Save to Photos",
                            systemImage: saved ? "checkmark" : "photo.badge.plus"
                        )
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).tint(.accentFill)
                    .disabled(saving || saved)
                    .accessibilityIdentifier("frame-save-photos")
                    ShareLink(item: frame.url) {
                        Label("Share…", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("AirDrop, Files, or another app.")
                    .accessibilityIdentifier("frame-share")
                }
                .padding(16)
            }
            .navigationTitle("Saved Frame")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("frame-done")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationSizing(.form)
        .task {
            let url = frame.url
            image = await Task.detached { UIImage(contentsOfFile: url.path) }.value
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await PhotosExportDestination.save(frame.url)
            saved = true
            error = nil
            Announce.say("Saved to Photos.")
        } catch {
            self.error = error.localizedDescription
        }
    }
}
