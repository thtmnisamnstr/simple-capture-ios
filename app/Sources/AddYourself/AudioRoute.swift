import AVFoundation
import Foundation

/// The headphone rule of "Add yourself afterward" (docs/PLAN.md D.7): without headphones the
/// clip plays muted, because the microphone would record it; with headphones it plays aloud.
/// This only reads the route; `AudioSessionCoordinator` is the one owner that changes the session
/// (trap 18).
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
}
