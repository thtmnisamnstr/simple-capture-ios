import SwiftUI

/// STUB with the fixed initializer other screens use; its stream replaces the body.
struct AddYourselfScreen: View {
    let app: AppModel
    let projectDir: String
    /// Called with the project folder after the new tracks were added, or nil when cancelled.
    var onDone: (String?) -> Void

    var body: some View {
        Text("Add Yourself")
    }
}
