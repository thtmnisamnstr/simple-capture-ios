import AVFoundation
import Foundation

/// The headphone rule of "Add yourself afterward" (docs/PLAN.md D.7): without headphones the
/// clip plays muted, because the microphone would record it; with headphones it plays aloud.
/// Only Swift touches `AVAudioSession` (trap 18).
nonisolated enum AudioRoute {
    /// Outputs that keep the clip's sound out of the built-in microphone.
    static let headphonePorts: Set<AVAudioSession.Port> = [
        .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP,
    ]

    static func isHeadphones(_ outputs: [AVAudioSession.Port]) -> Bool {
        !outputs.isEmpty && outputs.allSatisfy { headphonePorts.contains($0) }
    }

    static var headphonesConnected: Bool {
        isHeadphones(AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType))
    }

    /// What the session was before Add Yourself changed it.
    struct Saved {
        var category: AVAudioSession.Category
        var mode: AVAudioSession.Mode
        var options: AVAudioSession.CategoryOptions
    }

    /// Play and record at once, sound to headphones (wired or Bluetooth A2DP), the built-in
    /// microphone for recording.
    static func beginRecording() throws -> Saved {
        let s = AVAudioSession.sharedInstance()
        let saved = Saved(category: s.category, mode: s.mode, options: s.categoryOptions)
        try s.setCategory(.playAndRecord, mode: .videoRecording, options: [.allowBluetoothA2DP])
        try s.setActive(true)
        return saved
    }

    static func end(_ saved: Saved?) {
        guard let saved else { return }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(saved.category, mode: saved.mode, options: saved.options)
    }
}
