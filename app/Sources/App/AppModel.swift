import Foundation
import Observation

/// App-wide state: where things live, the one `EngineClient`, and the event hub. Created once by
/// `SimpleCaptureApp` and passed to every screen.
@Observable
final class AppModel {
    let paths: AppPaths
    let launch: LaunchArguments
    private(set) var client: EngineClient?
    private(set) var startupError: String?

    var hub: EngineEventHub { EngineEventHub.shared }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    init(paths: AppPaths = .standard(), launch: LaunchArguments = .current) {
        self.paths = paths
        self.launch = launch
        do {
            client = try EngineClient(paths: paths, appVersion: Self.appVersion)
        } catch {
            startupError = error.localizedDescription
        }
    }
}
