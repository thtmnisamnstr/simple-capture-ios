import Foundation

/// The camera bubble's edits as pure functions (docs/PLAN.md M4.1), each returning the `EditOp`
/// the desktop sends for the same control: the inspector's Camera tab
/// (engine/ui/src/components/editor/Inspector.svelte, lib/camera.ts) and the preview drag
/// (routes/Editor.svelte `camMove`). Panels and the preview overlay send what these return.
nonisolated enum CameraEdits {
    /// The shapes in the desktop's order, with a short label and the spoken title.
    static let shapes: [(shape: CameraShape, label: String, title: String)] = [
        (.circle, "Circle", "Circle"),
        (.rounded, "Rounded", "Rounded square"),
        (.square, "Square", "Square"),
        (.rect16x9, "16:9", "Wide, 16 by 9"),
        (.rect4x3, "4:3", "4 by 3"),
        (.rect3x4, "3:4", "3 by 4"),
        (.rect9x16, "9:16", "Tall, 9 by 16"),
    ]

    /// Rounded square's corners when first picked (desktop `ROUNDED_RADIUS`).
    static let roundedRadius = 0.35

    /// A new border (desktop: 6 px at 1080p, white).
    static let newBorder = CameraBorder(width_px_1080: 6, color: Rgba(1, 1, 1, 1))

    static func shapeAspect(_ shape: CameraShape) -> Ratio {
        switch shape {
        case .rect4x3: Geo.ratio(4, 3)
        case .rect16x9: Geo.ratio(16, 9)
        case .rect3x4: Geo.ratio(3, 4)
        case .rect9x16: Geo.ratio(9, 16)
        case .circle, .square, .rounded: Geo.ratio(1, 1)
        }
    }

    /// Picking a shape: Rounded gets rounded corners if it had none, Square none (desktop
    /// `shapeChange`).
    static func shapeChange(_ k: CameraKey, _ shape: CameraShape) -> CameraKey {
        var out = k
        out.shape = shape
        if shape == .rounded && k.corner_radius == 0 { out.corner_radius = roundedRadius }
        if shape == .square { out.corner_radius = 0 }
        return out
    }

    /// The keyframe in effect at recording time `rec`: the last one at or before it, else the
    /// first (desktop `keyAt`).
    static func keyAt(_ keys: [CameraKey], _ rec: Int64) -> CameraKey? {
        guard var k = keys.first else { return nil }
        for x in keys where x.t_rec_ns <= rec { k = x }
        return k
    }

    /// The camera's recording time under the playhead (desktop `camRecNs`): the frame's when
    /// there is one, else found from the clips.
    static func recNs(doc: Doc, frame: EditorFrame?, playheadNs: Int64) -> Int64 {
        func locate(_ edl: Edl) -> Int64? {
            let clips = EditorTimelineMapping.clips(edl)
            let st = TimelineMath.starts(clips)
            let duration = st.last ?? 0
            return TimelineMath.locate(clips, st, min(playheadNs, duration - 1))?.recNs
        }
        let screen = frame?.rec_ns ?? locate(doc.edl) ?? 0
        if doc.linked { return screen }
        return frame?.camera_rec_ns ?? locate(doc.cameraClips) ?? screen
    }

    /// The camera overlay the editor edits: the one placing the camera shown now (a take's, when a
    /// take plays at the playhead; desktop ADR-080), else the first.
    static func overlay(_ doc: Doc?, showing id: String? = nil) -> CameraOverlay? {
        if let id, let o = doc?.camera_layout.overlays.first(where: { $0.id == id }) { return o }
        return doc?.camera_layout.overlays.first
    }

    /// True when a keyframe sits within a millisecond of `rec`.
    static func keyHere(_ overlay: CameraOverlay, _ rec: Int64) -> Bool {
        overlay.keyframes.contains { abs($0.t_rec_ns - rec) < 1_000_000 }
    }

    /// Changes the keyframe in effect (`key` keeps its time, so it replaces that keyframe).
    static func set(_ overlay: CameraOverlay, _ key: CameraKey) -> EditOp {
        .setCameraKey(overlay_id: overlay.id, key: key)
    }

    /// Add at Playhead: the key in effect, copied to `rec` with linear easing.
    static func addKey(_ overlay: CameraOverlay, _ key: CameraKey, at rec: Int64) -> EditOp {
        var k = key
        k.t_rec_ns = rec
        k.easing = .linear
        return .setCameraKey(overlay_id: overlay.id, key: k)
    }

    /// Delete: only a keyframe at the playhead, and never the last one.
    static func deleteKey(_ overlay: CameraOverlay, _ key: CameraKey, at rec: Int64) -> EditOp? {
        guard keyHere(overlay, rec), overlay.keyframes.count >= 2 else { return nil }
        return .deleteCameraKey(overlay_id: overlay.id, t_rec_ns: key.t_rec_ns)
    }

    /// Use Everywhere: one placement for the whole video.
    static func useEverywhere(_ overlay: CameraOverlay, _ key: CameraKey) -> EditOp? {
        guard overlay.keyframes.count >= 2 else { return nil }
        return .setCameraStatic(overlay_id: overlay.id, key: key)
    }

    /// One of the four corner positions, a margin in from the frame's edges.
    static func corner(_ key: CameraKey, canvasPx: GeoSize, _ corner: GeoCorner) -> CameraKey {
        var k = key
        k.center_norm = Geo.cornerCenter(canvasPx, shapeAspect(key.shape), key.size_norm, corner)
        return k
    }

    /// A size from the S/M/L presets or the slider.
    static func sized(_ key: CameraKey, _ size: Double) -> CameraKey {
        var k = key
        k.size_norm = Geo.clamp(size, Geo.cameraSizeMin, Geo.cameraSizeMax)
        return k
    }

    static func zoomed(_ key: CameraKey, _ zoom: Double) -> CameraKey {
        var k = key
        k.zoom = Geo.clamp(zoom, 1, Geo.cameraZoomMax)
        return k
    }

    /// Reset next to Zoom: no zoom, no pan.
    static func zoomReset(_ key: CameraKey) -> CameraKey {
        var k = key
        k.zoom = 1
        k.pan_norm = PointF(x: 0, y: 0)
        return k
    }

    static func bordered(_ key: CameraKey, _ on: Bool) -> CameraKey {
        var k = key
        k.border = on ? newBorder : nil
        return k
    }

    /// Shadow strength; zero removes the shadow.
    static func shadowed(_ key: CameraKey, _ strength: Double) -> CameraKey {
        var k = key
        k.shadow = strength > 0 ? CameraShadow(strength: strength) : nil
        return k
    }

    /// The size nearest a preset, or nil (for the S/M/L buttons' selected state).
    static func preset(of key: CameraKey) -> Int? {
        Geo.cameraSizePresets.firstIndex { abs(key.size_norm - $0) < 0.005 }
    }

    /// Where the bubble is, in words (the corner it sits nearest, or the middle).
    static func placeName(_ key: CameraKey) -> String {
        let x = key.center_norm.x
        let y = key.center_norm.y
        let h = x < 0.34 ? "left" : x > 0.66 ? "right" : "centre"
        let v = y < 0.34 ? "top" : y > 0.66 ? "bottom" : "middle"
        if h == "centre" && v == "middle" { return "Centre" }
        if h == "centre" { return v.capitalized }
        if v == "middle" { return h.capitalized }
        return "\(v.capitalized) \(h)"
    }

    // MARK: Tracks

    /// The chain on the desktop timeline: linked edits move the screen and camera together.
    static func setLinked(_ linked: Bool) -> EditOp { .setLinked(linked: linked) }

    /// The notice the desktop shows after linking or unlinking.
    static func linkNotice(_ linked: Bool) -> String {
        linked
            ? "Linked: the camera follows the screen again"
            : "Screen and camera can now be edited separately"
    }

    /// The selected camera clip that can slide: the camera unlinked, one camera clip selected,
    /// and it is not a gap.
    static func slidable(doc: Doc, selection: Set<TimelineItemRef>) -> Clip? {
        guard !doc.linked, let cam = doc.camera_edl else { return nil }
        let ids = selection.filter { $0.kind == .cameraClip || $0.kind == .clip }.map(\.id)
        let clips = cam.clips.filter { ids.contains($0.id) && !$0.hidden }
        return clips.count == 1 && ids.count == 1 ? clips.first : nil
    }

    /// Slides a camera clip along its track; Rust stops it at its neighbours and at zero.
    static func slide(_ clip: Clip, byNs: Int64) -> EditOp { .slideClip(id: clip.id, by_tl_ns: byNs) }
}

/// The camera overlay, the keyframe in effect at the playhead and the camera's recording time:
/// what every camera control edits.
nonisolated struct CameraTarget: Hashable, Sendable {
    var overlay: CameraOverlay
    var key: CameraKey
    var rec: Int64

    init?(doc: Doc?, frame: EditorFrame?, playheadNs: Int64) {
        guard let doc, let overlay = CameraEdits.overlay(doc, showing: frame?.camera_overlay) else {
            return nil
        }
        let rec = CameraEdits.recNs(doc: doc, frame: frame, playheadNs: playheadNs)
        guard let key = CameraEdits.keyAt(overlay.keyframes, rec) else { return nil }
        self.overlay = overlay
        self.key = key
        self.rec = rec
    }

    var keyHere: Bool { CameraEdits.keyHere(overlay, rec) }
}

extension EditorModel {
    /// What the camera controls edit right now.
    var cameraTarget: CameraTarget? { CameraTarget(doc: doc, frame: frame, playheadNs: playheadNs) }

    /// The canvas size the camera presets are measured on (the desktop falls back to 1920×1080).
    var canvasPx: GeoSize {
        frame.map { GeoSize(w: Double($0.canvas_px.w), h: Double($0.canvas_px.h)) }
            ?? GeoSize(w: 1920, h: 1080)
    }
}
