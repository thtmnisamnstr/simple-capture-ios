import SwiftUI

@main
struct SimpleCaptureApp: App {
    /// Holds the Record screen's orientation lock (docs/PLAN.md D.8 Record row).
    @UIApplicationDelegateAdaptor(OrientationLockAppDelegate.self) private var appDelegate
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
                .preferredColorScheme(app.launch.appearance)
                .launchTextSize(app.launch.largestText)
        }
        .commands { EditorCommands() }
    }
}

extension View {
    /// `-scTextSize xxxl` forces the largest accessibility size; otherwise the user's setting
    /// applies untouched.
    @ViewBuilder func launchTextSize(_ largest: Bool) -> some View {
        if largest {
            dynamicTypeSize(.accessibility5)
        } else {
            self
        }
    }
}
