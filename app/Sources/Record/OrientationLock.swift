import UIKit

/// Locks the interface orientation while a take records (docs/PLAN.md D.8 Record row).
protocol OrientationLocking: AnyObject {
    /// Locks to the current interface orientation. Locking twice keeps the first lock.
    func lock()
    func unlock()
    var isLocked: Bool { get }
}

/// Where the lock is applied: the window scene, or a fake in tests.
protocol OrientationTarget: AnyObject {
    var currentOrientation: UIInterfaceOrientation { get }
    /// Asks the system to re-read the supported orientations; with a mask, also to rotate into it.
    func apply(_ mask: UIInterfaceOrientationMask?)
}

/// The app-wide orientation lock. `supportedOrientations(default:)` is what the app delegate's
/// `application(_:supportedInterfaceOrientationsFor:)` returns (`OrientationLockAppDelegate`).
///
/// iPadOS ignores orientation requests for resizable windows; the take is upright regardless,
/// because `CameraCaptureSource` freezes the capture rotation while recording.
final class OrientationLock: OrientationLocking {
    static let shared = OrientationLock()

    private(set) var lockedMask: UIInterfaceOrientationMask?
    let target: any OrientationTarget

    init(target: any OrientationTarget = WindowSceneOrientationTarget()) {
        self.target = target
    }

    var isLocked: Bool { lockedMask != nil }

    func lock() {
        guard lockedMask == nil else { return }
        let mask = Self.mask(for: target.currentOrientation)
        lockedMask = mask
        target.apply(mask)
    }

    func unlock() {
        guard lockedMask != nil else { return }
        lockedMask = nil
        target.apply(nil)
    }

    func supportedOrientations(default fallback: UIInterfaceOrientationMask) -> UIInterfaceOrientationMask {
        lockedMask ?? fallback
    }

    /// The single-orientation mask for an interface orientation; an unknown orientation locks
    /// to portrait.
    static func mask(for orientation: UIInterfaceOrientation) -> UIInterfaceOrientationMask {
        switch orientation {
        case .portrait: .portrait
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        default: .portrait
        }
    }

    /// The orientations Info.plist allows (the default when unlocked). The bundle already
    /// resolves the `~ipad` variant on an iPad.
    static func infoPlistMask(bundle: Bundle = .main) -> UIInterfaceOrientationMask {
        mask(
            names: bundle.object(forInfoDictionaryKey: "UISupportedInterfaceOrientations") as? [String] ?? [])
    }

    static func mask(names: [String]) -> UIInterfaceOrientationMask {
        var m: UIInterfaceOrientationMask = []
        for n in names {
            switch n {
            case "UIInterfaceOrientationPortrait": m.insert(.portrait)
            case "UIInterfaceOrientationPortraitUpsideDown": m.insert(.portraitUpsideDown)
            case "UIInterfaceOrientationLandscapeLeft": m.insert(.landscapeLeft)
            case "UIInterfaceOrientationLandscapeRight": m.insert(.landscapeRight)
            default: break
            }
        }
        return m.isEmpty ? .allButUpsideDown : m
    }

    /// The interface orientation of the app's foreground window scene.
    static func currentInterfaceOrientation() -> UIInterfaceOrientation {
        WindowSceneOrientationTarget.scene()?.effectiveGeometry.interfaceOrientation ?? .portrait
    }
}

/// Applies the lock to the app's foreground window scene.
final class WindowSceneOrientationTarget: OrientationTarget {
    static func scene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    var currentOrientation: UIInterfaceOrientation {
        Self.scene()?.effectiveGeometry.interfaceOrientation ?? .portrait
    }

    func apply(_ mask: UIInterfaceOrientationMask?) {
        guard let scene = Self.scene() else { return }
        for w in scene.windows {
            w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        if let mask {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
    }
}

/// The app delegate that makes the lock hold: install it in `SimpleCaptureApp` with
/// `@UIApplicationDelegateAdaptor(OrientationLockAppDelegate.self) var appDelegate`.
final class OrientationLockAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationLock.shared.supportedOrientations(default: OrientationLock.infoPlistMask())
    }

    /// Quick Actions arrive through this scene delegate (ADR-063).
    func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = QuickActionSceneDelegate.self
        return config
    }
}
