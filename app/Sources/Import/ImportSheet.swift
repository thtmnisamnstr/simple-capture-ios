import PhotosUI
import SwiftUI

/// Import from Photos (docs/PLAN.md D.8 Import row, M7.2): two choices, "Screen recording" and
/// "Video", each opening the system photo picker with that filter (no Photos permission), then
/// progress while the clip is prepared, with Cancel. `onDone` gets the new project's folder (the
/// presenter opens the editor), or nil when the user closes the sheet.
struct ImportSheet: View {
    let app: AppModel
    /// A file to import at once (Exports › Edit as New Project) instead of offering choices.
    var fileURL: URL? = nil
    /// Called with the new project's folder, or nil when the user cancels.
    var onDone: (String?) -> Void

    @State private var model: ImportModel?
    @State private var screenItem: PhotosPickerItem?
    @State private var videoItem: PhotosPickerItem?
    @State private var choosingFile = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Import")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if model?.stage.isBusy != true {
                            Button("Close") { onDone(nil) }
                                .accessibilityIdentifier("import-close")
                        }
                    }
                }
        }
        // At accessibility text sizes the choices do not fit a half-height sheet.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .interactiveDismissDisabled(model?.stage.isBusy == true)
        .onAppear {
            if model == nil {
                let m = ImportModel(app: app)
                model = m
                if let fileURL { m.start(fileURL: fileURL) { dir in onDone(dir) } }
            }
        }
        .onChange(of: screenItem) { _, item in picked(item, as: .screenRecording) }
        .onChange(of: videoItem) { _, item in picked(item, as: .video) }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.movie]) { result in
            if case .success(let url) = result {
                model?.start(fileURL: url) { dir in onDone(dir) }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model?.interrupt() }
        }
    }

    private func picked(_ item: PhotosPickerItem?, as kind: ImportKind) {
        guard let item, let model else { return }
        screenItem = nil
        videoItem = nil
        model.start(item: item, chosen: kind) { dir in onDone(dir) }
    }

    @ViewBuilder private var content: some View {
        switch model?.stage ?? .choose {
        case .choose:
            ImportChoices(screenItem: $screenItem, videoItem: $videoItem) { choosingFile = true }
        case .fetching(let fraction):
            ImportProgressView(
                title: "Getting the clip from Photos…", fraction: fraction, onCancel: { model?.cancel() })
        case .copying:
            ImportProgressView(title: "Copying the video…", fraction: nil, onCancel: { model?.cancel() })
        case .preparing(let fraction):
            ImportProgressView(
                title: "Preparing the clip…", fraction: fraction, onCancel: { model?.cancel() })
        case .finishing:
            ImportProgressView(title: "Finishing…", fraction: nil, onCancel: nil)
        case .failed(let message):
            ImportFailedView(message: message, onRetry: { model?.reset() }, onClose: { onDone(nil) })
        }
    }
}

/// The two choices. Side by side in a regular-width window, stacked otherwise or at
/// accessibility text sizes.
private struct ImportChoices: View {
    @Binding var screenItem: PhotosPickerItem?
    @Binding var videoItem: PhotosPickerItem?
    var chooseFile: () -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(
                    "Choose what to import. The clip is copied into a new project; the original stays where it is."
                )
                .font(.body)
                .foregroundStyle(Color.primary.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
                let layout =
                    sizeClass == .regular && !typeSize.isAccessibilitySize
                    ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                    : AnyLayout(VStackLayout(spacing: 12))
                layout {
                    PhotosPicker(
                        selection: $screenItem, matching: .screenRecordings, preferredItemEncoding: .current,
                        photoLibrary: .shared()
                    ) {
                        ImportChoiceLabel(
                            title: "Screen recording", detail: "A recording of your iPhone or iPad screen.",
                            symbol: "record.circle")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Screen recording")
                    .accessibilityHint("Opens your photo library showing screen recordings.")
                    .accessibilityIdentifier("import-choice-screen-recording")

                    PhotosPicker(
                        selection: $videoItem, matching: .videos, preferredItemEncoding: .current,
                        photoLibrary: .shared()
                    ) {
                        ImportChoiceLabel(
                            title: "Video", detail: "Any video in your photo library, such as a camera clip.",
                            symbol: "video")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Video")
                    .accessibilityHint("Opens your photo library showing videos.")
                    .accessibilityIdentifier("import-choice-video")

                    Button(action: chooseFile) {
                        ImportChoiceLabel(
                            title: "From Files", detail: "A video in the Files app, iCloud Drive or a drive.",
                            symbol: "folder")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("From Files")
                    .accessibilityHint("Opens the Files browser showing videos.")
                    .accessibilityIdentifier("import-choice-files")
                }
            }
            .padding()
        }
    }
}

private struct ImportChoiceLabel: View {
    let title: String
    let detail: String
    let symbol: String
    @ScaledMetric(relativeTo: .title2) private var iconWidth = 34.0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility text sizes the icon sits above the words so they get the full width.
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                // Not `.secondary`: on the card's fill that is under 4.5:1 (the audit's contrast check).
                Text(detail).font(.subheadline).foregroundStyle(Color.primary.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        // Opaque: text on a translucent material failed the contrast audit.
        .background(
            Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.separator, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct ImportProgressView: View {
    let title: String
    /// nil shows an indeterminate spinner.
    let fraction: Double?
    let onCancel: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let fraction {
                    ProgressView(value: fraction) {
                        Text(title).font(.headline)
                    } currentValueLabel: {
                        Text(fraction, format: .percent.precision(.fractionLength(0)))
                    }
                    .accessibilityIdentifier("import-progress")
                } else {
                    ProgressView {
                        Text(title).font(.headline)
                    }
                    .accessibilityIdentifier("import-progress")
                }
                Label("Keep simple-capture open until this finishes.", systemImage: "iphone")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let onCancel {
                    Button(role: .cancel, action: onCancel) {
                        Text("Cancel").frame(minWidth: 120, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Cancel the import")
                    .accessibilityIdentifier("import-cancel")
                }
            }
            .padding()
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct ImportFailedView: View {
    let message: String
    let onRetry: () -> Void
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Label {
                    Text(message)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("import-error")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Error")
                }
                .font(.body)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { buttons }
                    VStack(spacing: 12) { buttons }
                }
            }
            .padding()
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var buttons: some View {
        Button(action: onRetry) {
            Text("Choose Another Clip").frame(minHeight: 44)
        }
        .buttonStyle(.borderedProminent).tint(.accentFill)
        .accessibilityIdentifier("import-retry")
        Button(action: onClose) {
            Text("Close").frame(minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("import-error-close")
    }
}
