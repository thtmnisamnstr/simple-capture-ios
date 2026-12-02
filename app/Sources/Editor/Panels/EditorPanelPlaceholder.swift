import SwiftUI

/// What a tool panel shows until its stream builds it.
struct EditorPanelPlaceholder: View {
    let tool: EditorTool
    var message: String

    var body: some View {
        ContentUnavailableView {
            Label(tool.title, systemImage: tool.symbol)
        } description: {
            Text(message)
        }
        .accessibilityIdentifier("panel-placeholder-\(tool.rawValue)")
    }
}
