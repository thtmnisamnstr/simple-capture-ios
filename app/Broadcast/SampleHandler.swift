import CoreMedia
import Foundation
import ReplayKit

/// The broadcast upload extension (ADR-058): iOS hands it the whole screen, the apps' sound and
/// the microphone while a screen recording started from simple-capture (or from Control Center)
/// runs. Everything is written by `BroadcastTake`; the app imports it afterwards.
final class SampleHandler: RPBroadcastSampleHandler, @unchecked Sendable {
    private var take: BroadcastTake?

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
            observeStop()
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

    override func broadcastFinished() {
        take?.finish()
        take = nil
        removeStopObserver()
    }

    /// The app's Stop button: save everything, then end the broadcast with a message iOS shows
    /// in place of its sheet.
    private func stopFromApp() {
        guard let t = take else { return }
        t.finish()
        removeStopObserver()
        finishBroadcastWithError(
            NSError(
                domain: "com.simplecapture.broadcast", code: 0,
                userInfo: [
                    NSLocalizedDescriptionKey: BroadcastShared.stoppedMessage,
                    NSLocalizedFailureReasonErrorKey: BroadcastShared.stoppedMessage,
                ]))
    }

    private func observeStop() {
        let me = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), me,
            { _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<SampleHandler>.fromOpaque(observer).takeUnretainedValue().stopFromApp()
            }, BroadcastShared.stopNotification as CFString, nil, .deliverImmediately)
    }

    private func removeStopObserver() {
        CFNotificationCenterRemoveEveryObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque())
    }

    private func stop(_ message: String) {
        finishBroadcastWithError(
            NSError(
                domain: "com.simplecapture.broadcast", code: 1, userInfo: [NSLocalizedDescriptionKey: message]
            ))
    }
}
