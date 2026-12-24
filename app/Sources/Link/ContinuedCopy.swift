import BackgroundTasks
import UIKit

/// Keeps copies going after the phone locks or the app is left (ADR-090): while anything is being
/// copied it holds one iOS continued processing task, which shows its own progress with a Stop
/// button. When iOS does not give one, a copy gets the short time it always had.
final class ContinuedCopy {
    /// A running task, as this class uses it.
    protocol Running: AnyObject {
        func show(title: String, subtitle: String, fraction: Double?)
        func finish(success: Bool)
    }

    /// Asks iOS for a task. `launched` runs when it starts and `expired` when iOS or the person
    /// stops it, both on the main actor. Returns false when iOS refuses at once.
    struct Starter {
        var start:
            (
                _ id: String, _ title: String, _ subtitle: String,
                _ launched: @escaping @MainActor (any Running) -> Void,
                _ expired: @escaping @MainActor () -> Void
            ) -> Bool
        var cancel: (_ id: String) -> Void
        var inFront: () -> Bool
    }

    /// `BGTaskSchedulerPermittedIdentifiers` has this with `*`. An id can be registered only once
    /// in the life of the app, so each task gets its own.
    nonisolated static let idPrefix = "com.simplecapture.desktop.copy."

    private let starter: Starter
    /// Between two projects sent one after another nothing is copying for a moment, and a new
    /// task can't start from the background.
    private let linger: Duration
    private var id: String?
    private var running: (any Running)?
    private var ending: Task<Void, Never>?
    /// iOS refused or stopped this run's task: it is not asked again until every copy has ended.
    private var gaveUp = false
    /// iOS or the person stopped the task.
    var onStopped: (() -> Void)?

    init(starter: Starter = .system, linger: Duration = .seconds(3)) {
        self.starter = starter
        self.linger = linger
    }

    /// The app may keep copying in the background.
    var isRunning: Bool { running != nil }

    /// Something is being copied; `title` is its line, such as "Sending “Walk”…".
    func copying(_ title: String, fraction: Double?) {
        ending?.cancel()
        ending = nil
        let subtitle = fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "Starting…"
        if let running {
            running.show(title: title, subtitle: subtitle, fraction: fraction)
            return
        }
        guard id == nil, !gaveUp, starter.inFront() else { return }
        let new = Self.idPrefix + UUID().uuidString.lowercased()
        id = new
        let accepted = starter.start(
            new, title, subtitle,
            { [weak self] task in
                guard let self, self.id == new else { return task.finish(success: true) }
                self.running = task
                task.show(title: title, subtitle: subtitle, fraction: fraction)
            },
            { [weak self] in self?.stopped(new) })
        if !accepted {
            id = nil
            gaveUp = true
        }
    }

    /// Nothing is being copied now.
    func idle() {
        gaveUp = false
        guard id != nil, ending == nil else { return }
        let wait = linger
        ending = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.end(success: true)
        }
    }

    private func end(success: Bool) {
        ending = nil
        if let running { running.finish(success: success) } else if let id { starter.cancel(id) }
        running = nil
        id = nil
    }

    private func stopped(_ which: String) {
        guard id == which else { return }
        ending?.cancel()
        gaveUp = true
        end(success: false)
        onStopped?()
    }
}

extension ContinuedCopy.Starter {
    static var system: Self {
        .init(
            start: { id, title, subtitle, launched, expired in
                let registered = BGTaskScheduler.shared.register(
                    forTaskWithIdentifier: id, using: .main
                ) { task in
                    guard let task = task as? BGContinuedProcessingTask else {
                        return task.setTaskCompleted(success: false)
                    }
                    // iOS calls this on a queue of its own.
                    task.expirationHandler = { @Sendable in
                        Task { @MainActor in expired() }
                    }
                    launched(SystemContinuedTask(task))
                }
                guard registered else { return false }
                let request = BGContinuedProcessingTaskRequest(
                    identifier: id, title: title, subtitle: subtitle)
                request.strategy = .fail
                do {
                    try BGTaskScheduler.shared.submit(request)
                    return true
                } catch {
                    return false
                }
            },
            cancel: { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: $0) },
            inFront: { UIApplication.shared.applicationState != .background })
    }
}

private final class SystemContinuedTask: ContinuedCopy.Running {
    private static let units: Int64 = 1000
    private let task: BGContinuedProcessingTask
    private var shown: (title: String, at: Date)?

    init(_ task: BGContinuedProcessingTask) {
        self.task = task
        task.progress.totalUnitCount = Self.units
    }

    func show(title: String, subtitle: String, fraction: Double?) {
        if let fraction {
            // A full bar would end the task's progress before the last file is checked and landed.
            task.progress.completedUnitCount = min(Self.units - 1, Int64(fraction * Double(Self.units)))
        }
        if let shown, shown.title == title, Date().timeIntervalSince(shown.at) < 1 { return }
        shown = (title, Date())
        task.updateTitle(title, subtitle: subtitle)
    }

    func finish(success: Bool) {
        if success { task.progress.completedUnitCount = Self.units }
        task.setTaskCompleted(success: success)
    }
}
