import SwiftUI

/// The frame (aspect and background) panel. PLACEHOLDER: its stream replaces this body; keep the initializer.
struct FramePanel: View {
    let model: EditorModel

    var body: some View {
        EditorPanelPlaceholder(tool: .frame, message: "Frame options are not available yet.")
    }
}
