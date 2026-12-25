import ActivityKit
import CoreMedia
import Foundation
import ReplayKit
import UserNotifications

/// The broadcast upload extension (ADR-058): iOS hands it the whole screen, the apps' sound and
/// the microphone while a screen recording started from simple-capture (or from Control Center)
/// runs. Everything is written by `BroadcastTake`; the app imports it afterwards.
final class SampleHandler: RPBroadcastSampleHandler, @unchecked Sendable {
    private var take: BroadcastTake?
    private var ended = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        guard let container = BroadcastShared.containerURL() else {
            stop("simple-capture can't save screen recordings on this device.")
            return
        }
        let inbox = container.appendingPathComponent(BroadcastShared.inboxName, isDirectory: true)
        let request = try? BroadcastShared.read(
            BroadcastRequest.self, from: container.appendingPathComponent(BroadcastShared.requestName))
        do {
            take = try BroadcastTake.start(inbox: inbox, request: request)
        } catch {
            stop("The screen recording could not start: \(error.localizedDescription)")
        }
    }

    override func processSampleBuffer(
        _ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType
    ) {
        switch sampleBufferType {
        case .video:
            let orientation =
                CMGetAttachment(
                    sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil)
                as? NSNumber
            take?.append(sampleBuffer, kind: .video, orientation: orientation?.uint32Value)
            if take?.failure != nil {
                end()
                stop(
                    "The screen recording stopped because it couldn't be saved any more. Open simple-capture for what was recorded until then."
                )
            }
        case .audioApp:
            take?.append(sampleBuffer, kind: .appAudio)
        case .audioMic:
            take?.append(sampleBuffer, kind: .mic)
        @unknown default:
            break
        }
    }

    override func broadcastPaused() {
        take?.pause()
    }

    override func broadcastResumed() {
        take?.resume()
    }

    override func broadcastFinished() { end() }

    private func end() {
        guard !ended else { return }
        ended = true
        let manifest = take?.finish()
        take = nil
        if manifest?.state == .finished { Self.notifySaved() }
        Self.endLiveActivity(saved: manifest?.state == .finished)
    }

    /// Turns the Dynamic Island's timer into "Screen recording saved" (ADR-064). The app also
    /// ends it when it next comes to the front, in case iOS does not let an extension do this.
    private static func endLiveActivity(saved: Bool) {
        let sem = DispatchSemaphore(value: 0)
        Task {
            for a in Activity<SimpleCaptureActivityAttributes>.activities
            where a.attributes.kind == .recording {
                let state = SimpleCaptureActivityAttributes.ContentState(
                    title: saved ? "Screen recording saved" : "Screen recording stopped",
                    startedAt: a.content.state.startedAt, progress: nil, finished: true)
                await a.end(
                    .init(state: state, staleDate: nil),
                    dismissalPolicy: .after(Date().addingTimeInterval(300)))
            }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 1)
    }

    /// "Screen recording saved": tapping it opens simple-capture, which imports the recording
    /// and opens the editor (ADR-063). Shown only if the user allowed notifications.
    private static func notifySaved() {
        let content = UNMutableNotificationContent()
        content.title = "Screen recording saved"
        content.body = "Tap to edit it in simple-capture."
        content.sound = nil
        let request = UNNotificationRequest(identifier: "broadcast-saved", content: content, trigger: nil)
        let sem = DispatchSemaphore(value: 0)
        UNUserNotificationCenter.current().add(request) { _ in sem.signal() }
        _ = sem.wait(timeout: .now() + 2)
    }

    private func stop(_ message: String) {
        finishBroadcastWithError(
            NSError(
                domain: "com.simplecapture.broadcast", code: 1, userInfo: [NSLocalizedDescriptionKey: message]
            ))
    }
}
