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
            AdaptiveStack(spacing: 12) {
                Button {
                    Task { await model.addKept() }
                } label: {
                    Text(model.addingKept ? "Adding…" : "Add to Video").frame(minHeight: 30)
                }
                .buttonStyle(.borderedProminent).tint(.accentFill)
                .accessibilityIdentifier("kept-take-add")
                Button(role: .destructive) {
                    asking = true
                } label: {
                    Text("Delete…").foregroundStyle(Color.destructiveLabel).frame(minHeight: 30)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("kept-take-delete")
                .confirmationDialog(
                    "Delete this recording?", isPresented: $asking, titleVisibility: .visible
                ) {
                    Button("Delete Recording", role: .destructive) { model.deleteKept() }
                }
            }
            .disabled(model.addingKept)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Larger text would push the editor's own bars off the screen.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer()
        .background(Color(.secondarySystemBackground))
    }
}
