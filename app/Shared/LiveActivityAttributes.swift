import ActivityKit
import Foundation

/// The Live Activity (Dynamic Island and Lock Screen) for a screen recording or a copy between
/// devices (ADR-064). Shared by the app, which starts and ends it, and the widget extension,
/// which draws it.
nonisolated struct SimpleCaptureActivityAttributes: ActivityAttributes {
    enum Kind: String, Codable, Hashable, Sendable {
        case recording
        case copying
    }

    struct ContentState: Codable, Hashable, Sendable {
        /// "Recording your screen", "Sending “Walk” to iPad", …
        var title: String
        /// When the recording started (the timer counts from it).
        var startedAt: Date
        /// 0…1 for a copy; nil for a recording.
        var progress: Double?
        var finished: Bool = false
    }

    var kind: Kind
}

/// Links the Live Activity and the control open (`simplecapture://…`).
nonisolated enum SimpleCaptureLinks {
    static let scheme = "simplecapture"
    /// Opens Record and shows the system sheet (start, or stop while recording).
    static let record = URL(string: "simplecapture://record")!
}
