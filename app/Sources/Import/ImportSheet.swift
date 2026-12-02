import SwiftUI

/// STUB with the fixed initializer other screens use; its stream replaces the body.
struct ImportSheet: View {
    let app: AppModel
    /// Called with the new project's folder, or nil when the user cancels.
    var onDone: (String?) -> Void

    var body: some View {
        Text("Import")
    }
}
