import CoreGraphics
import Foundation

/// What to record (ADR-058): the screen, a camera, or both. The Record screen and Settings
/// share these choices; camera details stay in `RecordingDefaults`.
nonisolated enum RecordSource: String, CaseIterable, Sendable {
    case screen
    case camera
    case screenCamera = "screen_camera"

    var title: String {
        switch self {
        case .screen: "Screen"
        case .camera: "Camera"
        case .screenCamera: "Screen + Camera"
        }
    }

    var symbol: String {
        switch self {
        case .screen: "rectangle.dashed"
        case .camera: "video"
        case .screenCamera: "rectangle.inset.bottomtrailing.filled"
        }
    }

    var recordsScreen: Bool { self != .camera }
}

/// The part of the screen a screen recording keeps.
nonisolated enum ScreenArea: String, CaseIterable, Sendable {
    case entireScreen = "screen"
    case selection

    var title: String {
        switch self {
        case .entireScreen: "Entire Screen"
        case .selection: "Selection"
        }
    }
}

nonisolated struct ScreenRecordingDefaults: Equatable, Sendable {
    enum Keys {
        /// String: `RecordSource.rawValue`.
        static let source = "recording.source"
        /// String: `ScreenArea.rawValue`.
        static let area = "recording.area"
        /// String `"x,y,w,h"`, normalized to the upright screen.
        static let selection = "recording.selection"
        /// String: `"front"` or `"back"`, the camera of Screen + Camera.
        static let screenCamera = "recording.screenCamera"
    }

    /// The selection a new user starts from: the middle of the screen.
    static let defaultSelection = CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6)

    var source: RecordSource = .screen
    var area: ScreenArea = .entireScreen
    var selection = ScreenRecordingDefaults.defaultSelection
    var camera: BroadcastRequest.Camera = .front

    static func load(from d: UserDefaults = .standard) -> ScreenRecordingDefaults {
        var out = ScreenRecordingDefaults()
        if let s = d.string(forKey: Keys.source).flatMap(RecordSource.init(rawValue:)) { out.source = s }
        if let a = d.string(forKey: Keys.area).flatMap(ScreenArea.init(rawValue:)) { out.area = a }
        if let r = d.string(forKey: Keys.selection).flatMap(Self.parseRect) { out.selection = r }
        if let c = d.string(forKey: Keys.screenCamera).flatMap(BroadcastRequest.Camera.init(rawValue:)) {
            out.camera = c
        }
        return out
    }

    func save(to d: UserDefaults = .standard) {
        d.set(source.rawValue, forKey: Keys.source)
        d.set(area.rawValue, forKey: Keys.area)
        d.set(Self.format(selection), forKey: Keys.selection)
        d.set(camera.rawValue, forKey: Keys.screenCamera)
    }

    static func format(_ r: CGRect) -> String {
        [r.minX, r.minY, r.width, r.height].map { String(format: "%.4f", Double($0)) }.joined(separator: ",")
    }

    static func parseRect(_ s: String) -> CGRect? {
        let v = s.split(separator: ",").compactMap { Double($0) }
        guard v.count == 4 else { return nil }
        return BroadcastGeometry.usableRegion(CGRect(x: v[0], y: v[1], width: v[2], height: v[3]))
    }
}
