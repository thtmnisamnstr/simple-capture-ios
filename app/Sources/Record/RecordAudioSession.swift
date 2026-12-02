import AVFoundation

/// The audio session while the Record screen is open (docs/PLAN.md D.6: only Swift touches
/// `AVAudioSession`).
protocol RecordAudioSessionControlling: AnyObject {
    /// `.playAndRecord` with the `.videoRecording` mode, active. Idempotent.
    func begin() throws
    /// Returns the session to playback.
    func end()
}

/// The capture session records through the app's audio session
/// (`CameraCaptureSource.useAppAudioSession`), so the microphone works only while this is begun.
/// `AudioSessionCoordinator` is the one owner of `AVAudioSession` (trap 18); after `end()` it
/// returns to playback and resets the engine's audio output.
final class RecordAudioSession: RecordAudioSessionControlling {
    private var begun = false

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
}

/// The synthetic source makes its own sound, so the simulator and UI tests leave the audio
/// session (and the microphone prompt it could raise) alone.
final class NoAudioSession: RecordAudioSessionControlling {
    func begin() throws {}
    func end() {}
}
