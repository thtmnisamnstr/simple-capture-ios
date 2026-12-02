import AVFoundation
import Foundation

/// The one place that touches `AVAudioSession` (docs/PLAN.md D.6, trap 18). Rust's audio output
/// (cpal) never configures the session; it only plays into whatever route the session has.
///
/// - At launch `configureForPlayback()` sets category `.playback` (mode `.default`), so the
///   editor plays sound with the ring/silent switch on. The session is not activated here: the
///   first sound activates it, so opening the app never stops someone else's music.
/// - The recorder calls `beginRecording()` before starting capture (category `.playAndRecord`,
///   mode `.videoRecording`) and `endRecording()` after the take is finalized or discarded, which
///   returns to `.playback`. "Add yourself afterward" uses the same two calls.
/// - Interruption ended and route changes call `onReset` (the app wires it to
///   `EditorSession.audio_reset()`); category changes are this class's own and are skipped.
///
/// Main actor only. Notifications from AVFAudio arrive on arbitrary threads and are hopped here.
@MainActor
final class AudioSessionCoordinator {
    static let shared = AudioSessionCoordinator()

    enum Mode: Equatable, Sendable {
        case playback
        case recording
    }

    private(set) var mode: Mode = .playback
    /// Called when the audio output must be rebuilt.
    var onReset: (() -> Void)?

    private var observers: [any NSObjectProtocol] = []

    private init() {}

    /// Sets the playback category and starts listening for interruptions and route changes.
    /// Safe to call more than once.
    func configureForPlayback() {
        setCategory(for: .playback)
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil)
            {
                note in
                let ended =
                    (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                    .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .ended
                guard ended else { return }
                Task { @MainActor in AudioSessionCoordinator.shared.reset() }
            })
        observers.append(
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: nil) {
                note in
                let reason =
                    (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                    .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
                Task { @MainActor in AudioSessionCoordinator.shared.routeChanged(reason) }
            })
        observers.append(
            center.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: nil
            ) {
                _ in
                Task { @MainActor in
                    let c = AudioSessionCoordinator.shared
                    c.setCategory(for: c.mode)
                    c.reset()
                }
            })
    }

    /// Switches to `.playAndRecord` for a take. Throws when the session refuses the category.
    func beginRecording() throws {
        try applyCategory(for: .recording)
        try AVAudioSession.sharedInstance().setActive(true)
        mode = .recording
    }

    /// Returns to `.playback` after a take (finished, discarded or failed).
    func endRecording() {
        mode = .playback
        setCategory(for: .playback)
        reset()
    }

    /// True when the current output is headphones (wired or Bluetooth), so a clip can play aloud
    /// while the microphone records (docs/PLAN.md D.7, add yourself afterward).
    var headphonesConnected: Bool {
        let ports: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { ports.contains($0.portType) }
    }

    // MARK: internals

    private func setCategory(for mode: Mode) {
        try? applyCategory(for: mode)
    }

    private func applyCategory(for mode: Mode) throws {
        let session = AVAudioSession.sharedInstance()
        switch mode {
        case .playback:
            try session.setCategory(.playback, mode: .default, options: [])
        case .recording:
            try session.setCategory(
                .playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        }
    }

    private func routeChanged(_ reason: AVAudioSession.RouteChangeReason?) {
        // Category changes come from this class, which resets after them where needed.
        if reason == .categoryChange { return }
        reset()
    }

    private func reset() {
        onReset?()
    }
}
