import AVFoundation

/// The audio session while the Record screen is open (docs/PLAN.md D.6: only Swift touches
/// `AVAudioSession`).
protocol RecordAudioSessionControlling: AnyObject {
    /// `.playAndRecord` with the `.videoRecording` mode, active. Idempotent.
    func begin() throws
    /// Returns the session to playback.
    func end()
    /// Calls `handler` when iOS interrupts the audio session while it is begun (a phone call),
    /// with the reason as a capture's `interrupted:<reason>` says it (iOS ADR-071). nil stops.
    func onInterruption(_ handler: (@MainActor (String) -> Void)?)
}

extension RecordAudioSessionControlling {
    func onInterruption(_ handler: (@MainActor (String) -> Void)?) {}
}

/// The capture session records through the app's audio session
/// (`CameraCaptureSource.useAppAudioSession`), so the microphone works only while this is begun.
/// `AudioSessionCoordinator` is the one owner of `AVAudioSession` (trap 18); after `end()` it
/// returns to playback and resets the engine's audio output.
final class RecordAudioSession: RecordAudioSessionControlling {
    private var begun = false
    private var handler: (@MainActor (String) -> Void)?
    private var observer: (any NSObjectProtocol)?

    func begin() throws {
        guard !begun else { return }
        try AudioSessionCoordinator.shared.beginRecording()
        begun = true
    }

    func end() {
        guard begun else { return }
        begun = false
        AudioSessionCoordinator.shared.endRecording()
    }

    func onInterruption(_ handler: (@MainActor (String) -> Void)?) {
        self.handler = handler
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard handler != nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let reason = Self.interruptionReason(note.userInfo)
            MainActor.assumeIsolated {
                guard let self, self.begun, let reason else { return }
                self.handler?(reason)
            }
        }
    }

    /// The reason for an `AVAudioSession.interruptionNotification`, or nil when it is not the
    /// start of an interruption that took the microphone: `call` for an ordinary interruption
    /// (a phone or FaceTime call, an alarm, Siri), `mic_muted` when the built-in microphone was
    /// muted (an iPad's case closed).
    nonisolated static func interruptionReason(_ userInfo: [AnyHashable: Any]?) -> String? {
        guard let raw = (userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue,
            AVAudioSession.InterruptionType(rawValue: raw) == .began
        else { return nil }
        let reason = (userInfo?[AVAudioSessionInterruptionReasonKey] as? NSNumber)
            .flatMap { AVAudioSession.InterruptionReason(rawValue: $0.uintValue) }
        switch reason {
        case .builtInMicMuted: return "mic_muted"
        default: return "call"
        }
    }
}

/// The synthetic source makes its own sound, so the simulator and UI tests leave the audio
/// session (and the microphone prompt it could raise) alone.
final class NoAudioSession: RecordAudioSessionControlling {
    func begin() throws {}
    func end() {}
}
