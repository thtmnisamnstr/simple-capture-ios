import SwiftUI

/// STUB with the fixed initializer other screens use; its stream replaces the body.
struct ExportSheet: View {
    let app: AppModel
    let projectDir: String
    var onDone: () -> Void

    var body: some View {
        Text("Export")
    }
}
