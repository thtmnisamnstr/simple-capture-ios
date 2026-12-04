import Foundation

/// The recording defaults Settings edits and the Record screen starts with (docs/PLAN.md D.8
/// "Settings", M8.5). Stored in `UserDefaults.standard` under `Keys`; a missing or unknown value
/// reads as the default. The choices are the ones the capture stack supports
/// (`CameraCaptureSource.Options`): cameras, microphone and frame rate. Video is always 1080p
/// (two cameras may record the front camera at 720p, M0.12), so resolution is not a setting.
nonisolated struct RecordingDefaults: Equatable, Sendable {
    enum Keys {
        /// String: `"both"`, `"back"` or `"front"` (`CameraCaptureSource.Mode.rawValue`).
        static let mode = "recording.mode"
        /// Bool.
        static let microphone = "recording.microphone"
        /// Int: one of `RecordingDefaults.frameRates`.
        static let fps = "recording.fps"
        /// Int: seconds before a camera take starts, one of `countdowns` (0 = off; 3 by default,
        /// as on the Mac, ADR-063 and ADR-066).
        static let countdown = "recording.countdown"
    }

    static let frameRates = [30, 60]
    static let countdowns = [0, 3, 5, 10]

    var mode: CameraCaptureSource.Mode = .both
    var microphone = true
    var fps = 30
    var countdown = 3

    static func load(from defaults: UserDefaults = .standard) -> RecordingDefaults {
        var out = RecordingDefaults()
        if let raw = defaults.string(forKey: Keys.mode), let mode = CameraCaptureSource.Mode(rawValue: raw) {
            out.mode = mode
        }
        if let mic = defaults.object(forKey: Keys.microphone) as? Bool {
            out.microphone = mic
        }
        if let fps = defaults.object(forKey: Keys.fps) as? Int, frameRates.contains(fps) {
            out.fps = fps
        }
        if let c = defaults.object(forKey: Keys.countdown) as? Int, countdowns.contains(c) {
            out.countdown = c
        }
        return out
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: Keys.mode)
        defaults.set(microphone, forKey: Keys.microphone)
        defaults.set(fps, forKey: Keys.fps)
        defaults.set(countdown, forKey: Keys.countdown)
    }

    /// What the Record screen passes to `CameraCaptureSource`.
    var cameraOptions: CameraCaptureSource.Options {
        CameraCaptureSource.Options(mode: mode, microphone: microphone, fps: fps)
    }

    static func modeTitle(_ mode: CameraCaptureSource.Mode) -> String {
        switch mode {
        case .both: "Both cameras"
        case .back: "Back camera"
        case .front: "Front camera"
        }
    }
}
