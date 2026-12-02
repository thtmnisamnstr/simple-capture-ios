import SwiftUI

/// STUB with the fixed initializer other screens use; its stream replaces the body.
struct RecordScreen: View {
    let app: AppModel
    /// Called with the finished take's project folder, or nil when the user cancels.
    var onDone: (String?) -> Void

    var body: some View {
        Text("Record")
    }
}
