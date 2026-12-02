import AVFoundation

/// The audio session while the Record screen is open (docs/PLAN.md D.6: only Swift touches
/// `AVAudioSession`).
protocol RecordAudioSessionControlling: AnyObject {
    /// `.playAndRecord` with the `.videoRecording` mode, active. Idempotent.
    func begin() throws
    /// Deactivates and restores the category, mode and options from before `begin()`.
    func end()
}

/// The capture session records through the app's audio session
/// (`CameraCaptureSource.useAppAudioSession`), so the microphone works only while this is begun.
/// Written here because no app-wide audio session coordinator exists yet; the editor's playback
/// session takes over again after `end()`.
final class RecordAudioSession: RecordAudioSessionControlling {
    private struct Saved {
        var category: AVAudioSession.Category
        var mode: AVAudioSession.Mode
        var options: AVAudioSession.CategoryOptions
    }

    private var saved: Saved?

    func begin() throws {
        guard saved == nil else { return }
        let s = AVAudioSession.sharedInstance()
        let before = Saved(category: s.category, mode: s.mode, options: s.categoryOptions)
        try s.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker])
        try s.setActive(true)
        saved = before
    }

    func end() {
        guard let saved else { return }
        self.saved = nil
        let s = AVAudioSession.sharedInstance()
        try? s.setActive(false, options: .notifyOthersOnDeactivation)
        try? s.setCategory(saved.category, mode: saved.mode, options: saved.options)
    }
}

/// The synthetic source makes its own sound, so the simulator and UI tests leave the audio
/// session (and the microphone prompt it could raise) alone.
final class NoAudioSession: RecordAudioSessionControlling {
    func begin() throws {}
    func end() {}
}
