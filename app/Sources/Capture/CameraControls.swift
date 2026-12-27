import CoreGraphics
import Foundation

/// What lights the scene: the flash beside a back camera, or the screen for the front one.
nonisolated enum CameraLight: Equatable, Sendable {
    case none
    case torch
    case screen
}

/// How much of the picture's edge goes to keep it still.
nonisolated enum Steadiness: String, CaseIterable, Sendable {
    case off
    case standard
    case strong

    var title: String {
        switch self {
        case .off: "Off"
        case .standard: "Standard"
        case .strong: "Strong"
        }
    }
}

/// What the main camera can do now (iOS ADR-113). Zoom factors are the ones people know: 1 is the
/// main camera, 0.5 the ultra wide one.
nonisolated struct CameraAbilities: Equatable, Sendable {
    var zoom: ClosedRange<Double> = 1...1
    /// The zooms offered as buttons.
    var zoomStops: [Double] = []
    var focuses = false
    /// In stops (EV); empty when the camera has none.
    var exposure: ClosedRange<Double> = 0...0
    var light = CameraLight.none
    var steadiness: [Steadiness] = [.off]

    /// The buttons for a camera: its widest, where it changes to another lens, 1 and 2.
    static func stops(in range: ClosedRange<Double>, lenses: [Double]) -> [Double] {
        guard range.upperBound > range.lowerBound else { return [] }
        var out: [Double] = []
        for z in ([range.lowerBound, 1, 2] + lenses).sorted()
        where range.contains(z) && !out.contains(where: { abs($0 - z) < 0.05 }) {
            out.append(z)
        }
        return out
    }
}

/// The controls of a source's main camera while it runs. Calls out of range are clamped; ones the
/// camera has no part for do nothing.
nonisolated protocol CameraControls: AnyObject, Sendable {
    var abilities: CameraAbilities { get }
    func setZoom(_ factor: Double, smoothly: Bool)
    /// Focuses and exposes at a point of the sensor (0…1, landscape). `locked` keeps both there
    /// when the scene changes.
    func focus(at point: CGPoint, locked: Bool)
    func focusAutomatically()
    func setExposure(_ stops: Double)
    /// Whether the light is on now.
    func setLight(_ on: Bool) async -> Bool
    func setSteadiness(_ s: Steadiness) async
    /// The rate the camera captures at: slow clips need more frames than the video shows.
    func setFrameRate(_ fps: Int) async
    /// Called when the scene changed after `focus(at:locked: false)`.
    func onSceneChange(_ handler: (@Sendable () -> Void)?)
}
