import Observation
import UIKit

/// Home Screen Quick Actions (touch and hold the app icon, ADR-063): Record Screen, Record
/// Camera, Import, Your Devices. Declared in Info.plist (`UIApplicationShortcutItems`); the
/// scene delegate hands the chosen one here and `RootView` routes it.
@Observable
final class QuickActions {
    enum Action: String, CaseIterable {
        case recordScreen = "com.simplecapture.record-screen"
        case recordCamera = "com.simplecapture.record-camera"
        case importVideo = "com.simplecapture.import"
        case devices = "com.simplecapture.devices"
    }

    static let shared = QuickActions()

    /// The action waiting to be routed.
    var pending: Action?

    func handle(_ item: UIApplicationShortcutItem) -> Bool {
        guard let a = Action(rawValue: item.type) else { return false }
        pending = a
        return true
    }

    /// Routes and clears the pending action.
    func route(_ router: AppRouter) {
        guard let a = pending else { return }
        pending = nil
        switch a {
        case .recordScreen, .recordCamera:
            var d = ScreenRecordingDefaults.load()
            d.source = a == .recordScreen ? .screen : .camera
            d.save()
            router.showLibrary()
            router.present(.record)
        case .importVideo:
            router.showLibrary()
            router.present(.importer)
        case .devices:
            router.present(.link)
        }
    }
}

/// Receives Quick Actions at launch and while running.
final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(
        _ scene: UIScene, willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let item = connectionOptions.shortcutItem { _ = QuickActions.shared.handle(item) }
    }

    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem
    ) async -> Bool {
        QuickActions.shared.handle(shortcutItem)
    }
}
