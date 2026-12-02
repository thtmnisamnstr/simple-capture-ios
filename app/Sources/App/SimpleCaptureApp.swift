import EngineFFI
import SwiftUI

@main
struct SimpleCaptureApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 12) {
                Text("simple-capture")
                    .font(.largeTitle.bold())
                Text(engineVersion())
                    .font(.body.monospaced())
                    .accessibilityIdentifier("engine-version")
            }
            .padding()
        }
    }
}
