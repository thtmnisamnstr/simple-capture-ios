import SwiftUI

/// The text panel. PLACEHOLDER: its stream replaces this body; keep the initializer.
struct TextPanel: View {
    let model: EditorModel

    var body: some View {
        EditorPanelPlaceholder(tool: .text, message: "Adding and styling text is not available yet.")
    }
}
