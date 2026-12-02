import Foundation
import UIKit

/// The lifecycle rules of docs/PLAN.md D.6 that belong to the app as a whole.
///
/// UIKit's application notifications are used instead of SwiftUI's `scenePhase`, because
/// `willResignActive` is posted synchronously on the main thread before the app stops being
/// active, while a `scenePhase` change arrives later through a view update. The app has one
/// scene (`UIApplicationSupportsMultipleScenes` is false), so the two are the same events.
///
/// - will resign active: `set_active(false)`, synchronously (it returns once the render thread is
///   parked, playback is paused and autosave is flushed; trap 16).
/// - became active: `set_active(true)`, `audio_reset()`, then `.scReattachPreview`.
/// - memory warning: `memory_warning()`, then `.scDropImageCaches`.
/// - interruption ended, route changed: `audio_reset()` (through `AudioSessionCoordinator`).
///
/// Recording (finalize in the background) and export (stop pulling while inactive) follow their
/// own rules in their streams.
@MainActor
final class AppLifecycle {
    private let client: any LifecycleEngine
    private var observers: [any NSObjectProtocol] = []
    /// What the lifecycle did, oldest first (Lab and tests).
    private(set) var log: [String] = []

    private func record(_ what: String) {
        log.append(what)
        if log.count > 100 { log.removeFirst(log.count - 100) }
    }

    init(client: any LifecycleEngine) {
        self.client = client
    }

    func start(center: NotificationCenter = .default) {
        guard observers.isEmpty else { return }
        AudioSessionCoordinator.shared.onReset = { [weak self] in self?.audioReset() }
        AudioSessionCoordinator.shared.configureForPlayback()
        observe(UIApplication.willResignActiveNotification, center) { $0.willResignActive() }
        observe(UIApplication.didBecomeActiveNotification, center) { $0.didBecomeActive() }
        observe(UIApplication.didReceiveMemoryWarningNotification, center) { $0.memoryWarning() }
    }

    func stop(center: NotificationCenter = .default) {
        for o in observers { center.removeObserver(o) }
        observers.removeAll()
    }

    func willResignActive() {
        record("inactive")
        client.setActive(false)
    }

    func didBecomeActive() {
        record("active")
        client.setActive(true)
        audioReset()
        NotificationCenter.default.post(name: .scReattachPreview, object: nil)
    }

    func memoryWarning() {
        record("memory")
        client.memoryWarning()
        NotificationCenter.default.post(name: .scDropImageCaches, object: nil)
    }

    func audioReset() {
        record("audio-reset")
        let client = client
        Task { await client.audioReset() }
    }

    /// UIKit posts these on the main thread; with `queue: nil` the block runs synchronously
    /// there, which `willResignActive` relies on.
    private func observe(
        _ name: Notification.Name, _ center: NotificationCenter,
        _ action: @escaping @MainActor (AppLifecycle) -> Void
    ) {
        observers.append(
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    action(self)
                }
            })
    }
}

/// The engine calls the lifecycle makes (`EngineClient`; a recorder in tests).
nonisolated protocol LifecycleEngine: Sendable {
    /// Synchronous and main-thread safe (docs/FFI.md `set_active`).
    nonisolated func setActive(_ active: Bool)
    nonisolated func memoryWarning()
    func audioReset() async
}

extension EngineClient: LifecycleEngine {}
