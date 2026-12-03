import CoreGraphics
import Foundation

/// What the app and its broadcast upload extension share through the App Group (ADR-058): the
/// request the app writes before it opens the system broadcast sheet, and the folder per
/// recording the extension writes (`Broadcasts/<id>/`, with `manifest.json` and the track
/// files). Compiled into both targets.
nonisolated enum BroadcastShared {
    static let appGroup = "group.com.simplecapture.desktop"
    static let extensionBundleID = "com.simplecapture.desktop.broadcast"
    static let manifestName = "manifest.json"
    static let requestName = "request.json"
    static let inboxName = "Broadcasts"
    /// A request older than this is ignored (the user started the recording from Control Center
    /// long after leaving the Record screen): the whole screen is recorded.
    static let requestMaxAgeS: TimeInterval = 600
    /// A recording whose manifest says `recording` but has not been touched for this long was
    /// cut off (the extension was stopped by the system); what it wrote is imported.
    static let staleAfterS: TimeInterval = 20

    /// Darwin notifications (no payload; the files carry the facts).
    static let startedNotification = "com.simplecapture.desktop.broadcast.started"
    static let finishedNotification = "com.simplecapture.desktop.broadcast.finished"
    /// From the app: the Record screen's Stop. The extension saves the recording and ends the
    /// broadcast itself, so iOS shows `stoppedMessage` instead of its broadcast sheet.
    static let stopNotification = "com.simplecapture.desktop.broadcast.stop"
    static let stoppedMessage = "Your recording is saved in simple-capture."

    /// The App Group container, or nil when the entitlement is missing.
    static func containerURL() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    static func post(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    static func write<T: Encodable>(_ value: T, to url: URL) throws {
        try encoder().encode(value).write(to: url, options: .atomic)
    }

    static func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        try decoder().decode(type, from: Data(contentsOf: url))
    }
}

/// What the user chose on the Record screen, written before the broadcast sheet opens.
nonisolated struct BroadcastRequest: Codable, Equatable, Sendable {
    enum Camera: String, Codable, Sendable, CaseIterable {
        case front
        case back
    }

    /// A camera bubble was asked for (Screen + Camera).
    var camera: Camera?
    /// The camera is recorded live by the app during the broadcast (only where iOS lets the
    /// camera run while another app is on screen); otherwise it is recorded right after.
    var liveCamera: Bool
    /// The selection, normalized to the upright screen (0...1, top-left origin); nil for the
    /// whole screen.
    var region: CGRect?
    /// Frames per second of the project's picture.
    var fps: Int
    var requestedAt: Date
}

/// One recording's facts, written by the extension.
nonisolated struct BroadcastManifest: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        case recording
        case finished
        case failed
    }

    struct Track: Codable, Equatable, Sendable {
        var file: String
        var firstSampleRecNs: Int64
        var frames: Int64
        var dropped: Int64
    }

    static let currentVersion = 1
    /// Track keys.
    static let screen = "screen"
    static let mic = "mic"
    static let appAudio = "app_audio"

    var version = currentVersion
    var id: String
    var state: State
    var startedAt: Date
    /// Updated while recording; a stale one means the extension was stopped.
    var touchedAt: Date
    var request: BroadcastRequest?
    /// Host time of the first screen frame (G.3 `t0`).
    var t0HostNs: Int64?
    /// `CGImagePropertyOrientation` raw value of the first frame (ReplayKit's
    /// `RPVideoSampleOrientationKey`); 1 (up) when absent.
    var orientation: UInt32?
    var tracks: [String: Track] = [:]
    var error: String?
}
