import SwiftUI
import UIKit

/// TEMPORARY TEST HARNESS (editor worktree only, never committed): routes -scScreen editor and
/// stands in for the app-wide lifecycle handler of docs/PLAN.md D.6.
struct RootView: View {
    let app: AppModel

    var body: some View {
        Group {
            if app.launch.screen == .editor {
                EditorLaunchRoute(app: app)
            } else {
                LibraryScreen(app: app)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            app.client?.setActive(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            guard let c = app.client else { return }
            c.setActive(true)
            Task {
                await c.audioReset()
                NotificationCenter.default.post(name: .engineDidBecomeActive, object: nil)
            }
        }
    }
}
