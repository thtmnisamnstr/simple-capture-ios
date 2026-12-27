import CoreGraphics
import Foundation
import Observation

/// Zoom, focus, exposure, light and steadying of the running camera (iOS ADR-113). It starts
/// afresh with every camera; only the steadying is remembered.
@Observable
final class CameraPanelModel {
    /// Where the camera was told to focus, in points of the preview.
    struct Mark: Equatable {
        var point: CGPoint
        var locked: Bool
    }

    /// How long the mark stays after the last tap or change of exposure.
    static let markStays: Duration = .seconds(4)

    private(set) var abilities = CameraAbilities()
    private(set) var zoom = 1.0
    private(set) var exposure = 0.0
    private(set) var mark: Mark?
    private(set) var lightOn = false
    /// What was asked for; a camera without it uses `appliedSteadiness`.
    var steadiness = Steadiness.off

    /// A point of the preview as a point of the sensor; set by the preview of a real camera.
    @ObservationIgnored var sensorPoint: ((CGPoint) -> CGPoint)?
    @ObservationIgnored var setScreenBright: (Bool) -> Void = { _ in }
    @ObservationIgnored private var controls: (any CameraControls)?
    @ObservationIgnored private var pinchedFrom: Double?
    @ObservationIgnored private var hiding: Task<Void, Never>?

    /// The screen itself is the light: a bright edge around the preview.
    var lightsWithScreen: Bool { lightOn && abilities.light == .screen }

    /// Two cameras at once can't be steadied strongly.
    var appliedSteadiness: Steadiness {
        let has = abilities.steadiness
        return has.contains(steadiness) ? steadiness : has.contains(.standard) ? .standard : .off
    }

    func connect(_ c: (any CameraControls)?) async {
        controls = c
        reset()
        guard let c else { return }
        c.setZoom(1, smoothly: false)
        c.setExposure(0)
        c.focusAutomatically()
        c.onSceneChange { [weak self] in
            Task { @MainActor in self?.sceneChanged() }
        }
        abilities = c.abilities
        if appliedSteadiness != .off { await c.setSteadiness(appliedSteadiness) }
    }

    func disconnect() async {
        await setLight(false)
        controls?.onSceneChange(nil)
        controls = nil
        sensorPoint = nil
        reset()
    }

    private func reset() {
        abilities = CameraAbilities()
        zoom = 1
        exposure = 0
        mark = nil
        lightOn = false
        hiding?.cancel()
    }

    // MARK: Zoom

    func setZoom(_ z: Double, smoothly: Bool = true) {
        guard !abilities.zoomStops.isEmpty else { return }
        zoom = min(max(z, abilities.zoom.lowerBound), abilities.zoom.upperBound)
        controls?.setZoom(zoom, smoothly: smoothly)
    }

    func pinch(_ magnification: Double) {
        let from = pinchedFrom ?? zoom
        pinchedFrom = from
        setZoom(from * magnification, smoothly: false)
    }

    func endPinch() { pinchedFrom = nil }

    /// The button whose lens is in use: the last one not above the zoom.
    var currentStop: Double? {
        abilities.zoomStops.last { $0 <= zoom + 0.05 } ?? abilities.zoomStops.first
    }

    static func zoomText(_ z: Double) -> String {
        let tenths = (z * 10).rounded() / 10
        return tenths == tenths.rounded() ? "\(Int(tenths))×" : String(format: "%.1f×", tenths)
    }

    // MARK: Focus and exposure

    /// Focuses at `point` of a preview of `size`.
    func focus(at point: CGPoint, in size: CGSize, locked: Bool = false) {
        guard abilities.focuses, size.width > 0, size.height > 0 else { return }
        let sensor = sensorPoint?(point) ?? CGPoint(x: point.x / size.width, y: point.y / size.height)
        mark = Mark(point: point, locked: locked)
        exposure = 0
        controls?.setExposure(0)
        controls?.focus(at: sensor, locked: locked)
        hideMarkLater()
    }

    func focusAutomatically() {
        mark = nil
        exposure = 0
        controls?.setExposure(0)
        controls?.focusAutomatically()
    }

    func setExposure(_ stops: Double) {
        let r = abilities.exposure
        guard r.upperBound > r.lowerBound else { return }
        exposure = min(max(stops, r.lowerBound), r.upperBound)
        controls?.setExposure(exposure)
        hideMarkLater()
    }

    private func sceneChanged() {
        guard mark?.locked != true else { return }
        focusAutomatically()
    }

    /// The mark of a locked focus stays, as that is how it is let go again.
    private func hideMarkLater() {
        hiding?.cancel()
        guard let shown = mark, !shown.locked else { return }
        hiding = Task { [weak self] in
            try? await Task.sleep(for: Self.markStays)
            guard !Task.isCancelled, let self, self.mark == shown else { return }
            self.mark = nil
        }
    }

    static func exposureText(_ stops: Double) -> String {
        let tenths = (stops * 10).rounded() / 10
        return tenths == 0 ? "Normal" : String(format: "%+.1f", tenths)
    }

    // MARK: Light and steadying

    func setLight(_ on: Bool) async {
        switch abilities.light {
        case .none:
            lightOn = false
        case .torch:
            lightOn = await controls?.setLight(on) ?? false
        case .screen:
            lightOn = on
            setScreenBright(on)
        }
    }

    func setSteadiness(_ s: Steadiness) async {
        guard abilities.steadiness.contains(s), s != steadiness else { return }
        steadiness = s
        await controls?.setSteadiness(s)
        // Steadying crops, which can change how far the camera zooms.
        if let now = controls?.abilities { abilities = now }
    }
}
