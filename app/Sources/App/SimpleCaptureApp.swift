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
        .commands {
            EditorCommands()
            // The Mac's ⌘L (app menu › Library). Not over a sheet, recording or Add Yourself.
            CommandGroup(after: .newItem) {
                Button("Library") { app.router.showLibrary() }
                    .keyboardShortcut("l", modifiers: .command)
                    .disabled(app.router.cover != nil || app.router.sheet != nil)
            }
        }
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
