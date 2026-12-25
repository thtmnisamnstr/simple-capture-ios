import SwiftUI
import UIKit

/// Markers and Chapters (desktop MarkersPanel.svelte, ADR-111): the recording's markers to go to,
/// name and delete, and the named ones as chapter lines for a video's description.
struct MarkersPanel: View {
    let model: EditorModel
    @FocusState private var naming: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveStack { buttons }
            if model.markers.isEmpty {
                PanelNote("No markers yet. Add one at the playhead to name that place or find it again.")
                    .accessibilityIdentifier("markers-empty")
            } else {
                ForEach(Array(model.markers.enumerated()), id: \.offset) { i, m in
                    MarkerRow(model: model, marker: m, index: i, naming: $naming)
                    Divider()
                }
            }
            PanelNote(chapterNote).accessibilityIdentifier("markers-chapters")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: model.namingMarker) {
            guard let id = model.namingMarker else { return }
            naming = id
            model.namingMarker = nil
        }
    }

    @ViewBuilder private var buttons: some View {
        Button {
            Task { await model.addMarker() }
        } label: {
            Label("Add at Playhead", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent).tint(.accentFill)
        .disabled(model.phase != .ready)
        .accessibilityIdentifier("markers-add")
        Button {
            UIPasteboard.general.string = model.chapters.text
            Announce.say("Copied.")
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        } label: {
            Label(copied ? "Copied" : "Copy Chapters", systemImage: copied ? "checkmark" : "doc.on.doc")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(model.chapters.text.isEmpty)
        .accessibilityHint("Puts the named markers on the clipboard as chapter lines")
        .accessibilityIdentifier("markers-copy")
    }

    private var chapterNote: String {
        if model.chapters.text.isEmpty {
            return "Named markers become chapters you can paste into a video’s description."
        }
        return model.chapters.youtube
            ? "Paste the chapters into the video’s description."
            : "YouTube shows chapters when there are at least three, each 10 seconds or longer."
    }
}

private struct MarkerRow: View {
    let model: EditorModel
    let marker: TimelineMarkerItem
    let index: Int
    var naming: FocusState<String?>.Binding
    @State private var name = ""

    private var time: String { TimelineMath.formatTime(marker.tl_ns) }

    var body: some View {
        AdaptiveStack {
            Button {
                model.seek(marker.tl_ns, done: true)
            } label: {
                Text(time).monospacedDigit().frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Go to the marker at \(time)")
            .accessibilityIdentifier("marker-go-\(index)")
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.done)
                .focused(naming, equals: marker.id)
                .onSubmit(rename)
                .onChange(of: naming.wrappedValue) { was, _ in if was == marker.id { rename() } }
                .onChange(of: name) { _, n in if n.count > 100 { name = String(n.prefix(100)) } }
                .frame(minHeight: 44)
                .accessibilityLabel("Name of the marker at \(time)")
                .accessibilityIdentifier("marker-name-\(index)")
            Button(role: .destructive) {
                Task { await model.deleteMarker(marker.id) }
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(Color.destructiveLabel)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Delete the marker at \(time)")
            .accessibilityIdentifier("marker-delete-\(index)")
        }
        .onAppear { name = marker.label ?? "" }
        .onChange(of: marker.label) { _, label in name = label ?? "" }
    }

    private func rename() {
        Task { await model.renameMarker(marker.id, name) }
    }
}
