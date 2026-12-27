import PhotosUI
import SwiftUI

/// The picture that stands for the video: in Photos, in Files and on the places it goes to (desktop
/// ADR-133). It is part of the project, so only the open editor can change it.
struct ExportCoverSection: View {
    @Bindable var model: ExportSheetModel
    var editor: EditorModel?
    @State private var choosing = false
    @State private var picked: PhotosPickerItem?

    private var cover: Cover? { editor?.doc?.output.cover }

    private var name: String {
        if cover?.file != nil { return "A picture you chose" }
        if let at = cover?.at_tl_ns { return "The frame at \(TimelineMath.formatTime(at))" }
        return "Chosen by the app"
    }

    var body: some View {
        Section {
            HStack(spacing: 12) {
                if let image = model.cover {
                    Image(uiImage: image).resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 112, maxHeight: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                }
                if editor != nil {
                    Text(name)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Cover: \(name)")
                        .accessibilityIdentifier("export-cover-name")
                }
            }
            if let editor {
                Button("Use the Frame at the Playhead") {
                    set(Cover(at_tl_ns: editor.playheadNs), in: editor)
                }
                .accessibilityIdentifier("export-cover-frame")
                Button("Choose a Picture\u{2026}") { choosing = true }
                    .accessibilityIdentifier("export-cover-picture")
                if cover != nil {
                    Button("Let the App Choose") { set(nil, in: editor) }
                        .accessibilityIdentifier("export-cover-reset")
                }
            }
            if model.canSaveCover {
                Toggle("Also Save the Cover as a Picture", isOn: $model.settings.cover_file)
                    .accessibilityIdentifier("export-cover-file")
            }
        } header: {
            Text("Cover")
        }
        .task(id: cover) { await model.loadCover() }
        .photosPicker(isPresented: $choosing, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in
            guard let item, let editor else { return }
            picked = nil
            Task {
                let file = await editor.addAsset {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw BackgroundImageFile.Failure.notAnImage
                    }
                    return data
                }
                if let file { set(Cover(file: file), in: editor) } else { model.notice = editor.errorMessage }
            }
        }
    }

    private func set(_ cover: Cover?, in editor: EditorModel) {
        Task { await editor.send(.setCover(cover: cover)) }
    }
}
