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
        let state = SimpleCaptureActivityAttributes.ContentState(
            title: title, startedAt: Date(), progress: fraction ?? 0)
        if let id = copying?.id {
            guard Date().timeIntervalSince(lastCopyUpdate) >= 1 else { return }
            lastCopyUpdate = Date()
            Task {
                for a in Activity<SimpleCaptureActivityAttributes>.activities where a.id == id {
                    await a.update(.init(state: state, staleDate: nil))
                }
            }
        } else {
            copying = try? Activity.request(
                attributes: .init(kind: .copying), content: .init(state: state, staleDate: nil))
            lastCopyUpdate = Date()
        }
    }

    func copyEnded() {
        endAll(kind: .copying)
        copying = nil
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
