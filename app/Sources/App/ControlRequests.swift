import ActivityKit
import Foundation
import Observation

/// Requests from outside the app's screens (ADR-064): the Record control and the Live
/// Activity's Stop open Record and bring up the system sheet at once.
@Observable
final class ControlRequests {
    static let shared = ControlRequests()

    /// Record should open the system sheet as soon as it appears.
    private(set) var openSheetOnRecord = false

    func openRecord() {
        openSheetOnRecord = true
        QuickActions.shared.pending = .recordScreen
    }

    /// Read once by the Record screen.
    func takeOpenSheet() -> Bool {
        defer { openSheetOnRecord = false }
        return openSheetOnRecord
    }

    func handle(_ url: URL) -> Bool {
        guard url.scheme == SimpleCaptureLinks.scheme else { return false }
        if url.host == "record" { openRecord() }
        return true
    }
}

/// Starts, updates and ends the Live Activities (ADR-064). A Live Activity can only start while
/// the app is in front, which it is when a recording or copy begins from it.
@Observable
final class LiveActivities {
    static let shared = LiveActivities()

    private var recording: Activity<SimpleCaptureActivityAttributes>?
    private var copying: Activity<SimpleCaptureActivityAttributes>?
    private var lastCopyUpdate = Date.distantPast
    private var copyClock = CopyActivityClock()

    var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func recordingStarted(at start: Date) {
        guard enabled, recording == nil else { return }
        let state = SimpleCaptureActivityAttributes.ContentState(
            title: "Recording your screen", startedAt: start, progress: nil)
        recording = try? Activity.request(
            attributes: .init(kind: .recording), content: .init(state: state, staleDate: nil))
    }

    func recordingEnded() {
        endAll(kind: .recording)
        recording = nil
    }

    func copying(_ title: String, fraction: Double?) {
        guard enabled else { return }
        if let id = copying?.id {
            guard Date().timeIntervalSince(lastCopyUpdate) >= 1 else { return }
            lastCopyUpdate = Date()
            let content = copyClock.content(title: title, fraction: fraction)
            Task {
                for a in Activity<SimpleCaptureActivityAttributes>.activities where a.id == id {
                    await a.update(content)
                }
            }
        } else {
            copyClock.reset()
            copying = try? Activity.request(
                attributes: .init(kind: .copying),
                content: copyClock.content(title: title, fraction: fraction))
            lastCopyUpdate = Date()
        }
    }

    func copyEnded() {
        endAll(kind: .copying)
        copying = nil
        copyClock.reset()
    }

    /// Ends every activity of `kind`, including ones left by an earlier launch.
    private func endAll(kind: SimpleCaptureActivityAttributes.Kind) {
        Task {
            for a in Activity<SimpleCaptureActivityAttributes>.activities where a.attributes.kind == kind {
                await a.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}

/// The copy activity's content (ADR-078): the start time stays the activity's first, and every
/// update goes stale a minute later, so a copy iOS suspended reads as paused on the Lock Screen
/// instead of showing old progress as if it were still running.
nonisolated struct CopyActivityClock {
    /// Updates come about once a second while bytes move; a minute without one means the app
    /// stopped.
    static let staleAfter: TimeInterval = 60

    private(set) var startedAt: Date?

    mutating func content(title: String, fraction: Double?, now: Date = Date())
        -> ActivityContent<SimpleCaptureActivityAttributes.ContentState>
    {
        let start = startedAt ?? now
        startedAt = start
        return ActivityContent(
            state: .init(title: title, startedAt: start, progress: fraction ?? 0),
            staleDate: now.addingTimeInterval(Self.staleAfter))
    }

    /// The next copy starts a new activity with its own time.
    mutating func reset() { startedAt = nil }
}
