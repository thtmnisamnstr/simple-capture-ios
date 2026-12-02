import SwiftUI

@main
struct SimpleCaptureApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
                .preferredColorScheme(app.launch.appearance)
                .dynamicTypeSize(app.launch.largestText ? .accessibility5 : .large)
        }
    }
}
