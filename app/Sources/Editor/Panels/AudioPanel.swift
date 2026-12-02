import SwiftUI

/// The sound (volume and mute per track) panel. PLACEHOLDER: its stream replaces this body; keep the initializer.
struct AudioPanel: View {
    let model: EditorModel

    var body: some View {
        EditorPanelPlaceholder(tool: .audio, message: "Track volume is not available yet.")
    }
}
