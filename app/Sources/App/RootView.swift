import SwiftUI

/// The root of the app. STUB: the Library stream replaces this with the NavigationStack, the
/// launch-argument router and the scene lifecycle of docs/PLAN.md D.6.
struct RootView: View {
    let app: AppModel

    var body: some View {
        if app.launch.screen == .export {
            ExportDebugHost(app: app)
        } else {
            LibraryScreen(app: app)
        }
    }
}
