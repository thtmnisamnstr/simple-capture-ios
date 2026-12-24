import SwiftUI

/// Under the editor's top bar while a recording of the camera waits to be added.
struct KeptTakeBar: View {
    let model: EditorModel
    let take: KeptTake
    @State private var asking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(take.message, systemImage: "person.crop.circle.badge.exclamationmark")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("kept-take")
            HStack(spacing: 12) {
                Button(model.addingKept ? "Adding…" : "Add to Video") { Task { await model.addKept() } }
                    .buttonStyle(.borderedProminent).tint(.accentFill)
                    .accessibilityIdentifier("kept-take-add")
                Button("Delete…", role: .destructive) { asking = true }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("kept-take-delete")
                    .confirmationDialog(
                        "Delete this recording?", isPresented: $asking, titleVisibility: .visible
                    ) {
                        Button("Delete Recording", role: .destructive) { model.deleteKept() }
                    }
            }
            .controlSize(.small)
            .disabled(model.addingKept)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground))
    }
}
