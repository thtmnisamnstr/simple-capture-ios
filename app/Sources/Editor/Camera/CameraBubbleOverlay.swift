import SwiftUI

/// The camera bubble on the preview (docs/PLAN.md M4.1; desktop routes/Editor.svelte `.cam`):
/// while paused, an outline with corner handles sits on the camera where the engine drew it
/// (`editor-frame` `camera`). Drag the bubble to move it (it snaps to the margins and centre
/// lines), drag a corner or pinch to resize it, tap to select it (a selected bubble takes pinches
/// from a larger area). Each gesture is one undo step: its edits go out with the `cam-drag`
/// coalescing key and the run is sealed when the fingers lift. VoiceOver users adjust the size
/// and move it to a corner with actions on the same element.
///
/// Mounted once over the editor preview (EditorScreen: `.overlay { CameraBubbleOverlay(model:) }`).
struct CameraBubbleOverlay: View {
    let model: EditorModel
    @State private var stream: EditStream
    @State private var selected = false
    /// The key being dragged, drawn until the engine's next frame catches up.
    @State private var live: CameraKey?
    @State private var drag: Drag?
    @State private var pinchStart: CameraKey?

    private struct Drag {
        var start: CameraKey
        var hit: CameraBubbleGeometry.Hit
        var moved = false
        var cancelled = false
    }

    private static let space = "camera-bubble-overlay"

    init(model: EditorModel) {
        self.model = model
        _stream = State(initialValue: EditStream(model: model))
    }

    private var mapping: PreviewMapping? {
        model.frame.map { PreviewMapping(frame: $0, scale: Double(model.previewScale)) }
    }

    /// Where the bubble is drawn, in the preview's points.
    private func shownRect(_ m: PreviewMapping) -> CGRect? {
        if let live { return m.rect(fromCanvasPx: CameraBubbleGeometry.dst(live, canvasPx: m.canvasPx)) }
        return model.frame?.camera.map { m.rect(fromCanvasPx: $0) }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if model.phase == .ready, !model.playing, let t = model.cameraTarget,
                t.key.visible || live != nil,
                let m = mapping, let r = shownRect(m)
            {
                bubble(t, live ?? t.key, r, m)
            }
            #if DEBUG
                CameraFrameSoundDebug(model: model, selected: selected)
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
        .onChange(of: model.playing) { _, playing in if playing { selected = false } }
        .onChange(of: model.selection) { selected = false }
        .onChange(of: model.frame) { if drag == nil, pinchStart == nil, !stream.busy { live = nil } }
    }

    // MARK: Drawing

    private func bubble(_ t: CameraTarget, _ k: CameraKey, _ r: CGRect, _ m: PreviewMapping) -> some View {
        let area = CameraBubbleGeometry.touchArea(r, minSide: selected ? 120 : CameraBubbleGeometry.target)
        return ZStack(alignment: .topLeading) {
            outline(k, r)
                .stroke(.black.opacity(0.55), lineWidth: selected ? 4 : 3)
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
            outline(k, r)
                .stroke(
                    selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.white),
                    style: StrokeStyle(lineWidth: selected ? 2.5 : 1.5, dash: selected ? [] : [5, 4])
                )
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
            ForEach(0..<CameraBubbleGeometry.corners.count, id: \.self) { i in
                let c = CameraBubbleGeometry.corners[i]
                let p = CameraBubbleGeometry.corner(of: r, sx: c.sx, sy: c.sy)
                Circle()
                    .fill(.white)
                    .overlay(Circle().stroke(.black.opacity(0.6), lineWidth: 1))
                    .frame(width: 12, height: 12)
                    .offset(x: p.x - 6, y: p.y - 6)
            }
            Color.clear
                .contentShape(Rectangle())
                .frame(width: area.width, height: area.height)
                .offset(x: area.minX, y: area.minY)
                .gesture(dragGesture(t, m))
                .simultaneousGesture(pinchGesture(t, m))
                .accessibilityElement()
                .accessibilityLabel("Camera bubble")
                .accessibilityValue(
                    "\(CameraEdits.placeName(k)), size \(CameraPanel.percent(k.size_norm))\(selected ? ", selected" : "")"
                )
                .accessibilityHint("Drag to move, pinch to resize.")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { selected.toggle() }
                .accessibilityAdjustableAction { dir in
                    let step = dir == .increment ? 0.02 : -0.02
                    push(t, CameraBubbleGeometry.withSize(k, k.size_norm + step, mapping: m), coalesce: nil)
                }
                .accessibilityActions {
                    ForEach(GeoCorner.allCases, id: \.self) { c in
                        Button("Move to \(c.rawValue.replacingOccurrences(of: "_", with: " "))") {
                            push(t, CameraEdits.corner(k, canvasPx: m.canvasPx, c), coalesce: nil)
                        }
                    }
                }
                .accessibilityIdentifier("camera-bubble")
        }
        .allowsHitTesting(true)
    }

    private func outline(_ k: CameraKey, _ r: CGRect) -> AnyShape {
        switch k.shape {
        case .circle: AnyShape(Ellipse())
        case .rounded:
            AnyShape(
                RoundedRectangle(cornerRadius: Geo.clamp(k.corner_radius, 0, 1) * min(r.width, r.height) / 2))
        default: AnyShape(Rectangle())
        }
    }

    // MARK: Gestures

    private func push(_ t: CameraTarget, _ key: CameraKey, coalesce: String?) {
        let overlay = t.overlay
        live = key
        stream.push(CameraEdits.set(overlay, key), coalesce: coalesce)
    }

    private func dragGesture(_ t: CameraTarget, _ m: PreviewMapping) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { v in
                if drag == nil {
                    guard let r = shownRect(m),
                        let hit = CameraBubbleGeometry.hit(
                            v.startLocation, rect: r, minSide: selected ? 120 : CameraBubbleGeometry.target)
                    else { return }
                    drag = Drag(start: live ?? t.key, hit: hit, cancelled: pinchStart != nil)
                }
                guard var d = drag, !d.cancelled else { return }
                if !d.moved && hypot(v.translation.width, v.translation.height) < 4 { return }
                d.moved = true
                drag = d
                selected = true
                let k: CameraKey =
                    switch d.hit {
                    case .body: CameraBubbleGeometry.moved(d.start, by: v.translation, mapping: m)
                    case .corner(let sx, let sy):
                        CameraBubbleGeometry.resized(d.start, sx: sx, sy: sy, by: v.translation, mapping: m)
                    }
                push(t, k, coalesce: "cam-drag")
            }
            .onEnded { _ in
                guard let d = drag else { return }
                drag = nil
                if !d.moved && !d.cancelled {
                    selected.toggle()
                } else if d.moved {
                    stream.end()
                }
            }
    }

    private func pinchGesture(_ t: CameraTarget, _ m: PreviewMapping) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                if pinchStart == nil {
                    pinchStart = live ?? t.key
                    drag?.cancelled = true
                }
                guard let start = pinchStart else { return }
                selected = true
                push(
                    t, CameraBubbleGeometry.pinched(start, scale: v.magnification, mapping: m),
                    coalesce: "cam-drag")
            }
            .onEnded { _ in
                pinchStart = nil
                stream.end()
            }
    }
}

#if DEBUG
    /// The camera, frame and sound state as `key=value` pairs for UI tests (debug builds only),
    /// like the editor summary's: the keyframe in effect, the keyframe count, the link, the
    /// canvas, this section's framing and the mix.
    struct CameraFrameSoundDebug: View {
        let model: EditorModel
        let selected: Bool

        var body: some View {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel("Camera, frame and sound state")
                .accessibilityValue(text)
                .accessibilityIdentifier("m4-state")
        }

        var text: String {
            var p: [String] = []
            func f(_ v: Double) -> String { String(format: "%.3f", v) }
            if let t = model.cameraTarget {
                let k = t.key
                p += [
                    "cam=1", "cam_visible=\(k.visible ? 1 : 0)", "cam_shape=\(k.shape.rawValue)",
                    "cam_radius=\(f(k.corner_radius))", "cam_size=\(f(k.size_norm))",
                    "cam_cx=\(f(k.center_norm.x))",
                    "cam_cy=\(f(k.center_norm.y))", "cam_zoom=\(f(k.zoom))", "cam_mirror=\(k.mirror ? 1 : 0)",
                    "cam_border=\(k.border == nil ? 0 : 1)", "cam_shadow=\(f(k.shadow?.strength ?? 0))",
                    "cam_keys=\(t.overlay.keyframes.count)", "cam_key_here=\(t.keyHere ? 1 : 0)",
                    "cam_selected=\(selected ? 1 : 0)",
                ]
            } else {
                p.append("cam=0")
            }
            if let doc = model.doc {
                let c = doc.output.canvas
                p += [
                    "linked=\(doc.linked ? 1 : 0)",
                    "cam_edl=\((doc.camera_edl?.clips ?? []).map { "\($0.hidden ? "g" : "c")\(($0.src_out_rec_ns - $0.src_in_rec_ns) / 1_000_000)" }.joined(separator: ","))",
                    "takes=\((doc.camera_edl?.clips ?? []).compactMap(\.source).joined(separator: ","))",
                    "aspect=\(c.aspect.rawValue)", "fit=\(c.fit.rawValue)", "bg=\(Self.bg(c.background))",
                ]
                let seg = model.frame?.segment
                let own = FrameEdits.ownFraming(doc, segment: seg)
                p += [
                    "segment=\(seg ?? "none")", "framing=\(own?.fit.rawValue ?? "default")",
                    "focus_x=\(f(own?.focus_norm.x ?? 0.5))", "focus_y=\(f(own?.focus_norm.y ?? 0.5))",
                ]
                p += effects(doc)
                for t in AudioMixEdits.tracks(model.state?.tracks ?? [], in: doc) {
                    let m = AudioMixEdits.mix(doc, t.id)
                    if let effect = m.effect { p.append("voice_\(t.id)=\(effect)") }
                    p.append("gain_\(t.id)=\(Int(m.gain_db.rounded()))")
                    p.append("muted_\(t.id)=\(m.muted ? 1 : 0)")
                }
            }
            p.append("revision=\(model.revision)")
            return p.joined(separator: " ")
        }

        private func effects(_ doc: Doc) -> [String] {
            func flags(_ on: [(Bool, String)]) -> String { on.map { $0.0 ? $0.1 : "-" }.joined() }
            let overlay = model.cameraTarget?.overlay
            return [
                "clip_fx="
                    + doc.edl.clips.map {
                        flags([
                            ($0.reversed, "r"), ($0.ramp != nil, "s"), ($0.crop != nil, "c"),
                            ($0.look != nil, "l"), ($0.cutout != nil, "g"),
                        ])
                    }.joined(separator: ","),
                "look=\(doc.edl.clips.first?.look?.filter ?? "none")",
                "turned=\(doc.edl.clips.first?.crop?.quarter_turns ?? 0)",
                "cam_turned=\(overlay?.quarter_turns ?? 0)",
                "cam_look=\(overlay?.look?.filter ?? "none")", "cam_cutout=\(overlay?.cutout?.by ?? "none")",
                "over="
                    + doc.pictures.map {
                        ($0.film != nil ? "film" : $0.sticker != nil ? "sticker" : "picture")
                            + ":\($0.motion.count):\($0.crop == nil ? 0 : 1)"
                    }.joined(separator: ","),
                "sound_speeds=\(doc.sounds.map { "\($0.speed.num)/\($0.speed.den)" }.joined(separator: ","))",
                "caption_look=\(doc.output.captions?.look.map { $0.id ?? "own" } ?? "none")",
                "cover=\(doc.output.cover == nil ? 0 : 1)",
            ]
        }

        static func bg(_ b: Background) -> String {
            switch b {
            case .solid(let c): "solid:\(TextStyling.rgbaToHex(c))"
            case .linear(let stops, _):
                "linear:\(stops.map { TextStyling.rgbaToHex($0.color) }.joined(separator: "-"))"
            case .radial: "radial"
            case .image(let asset, _, _, _): "image:\(asset)"
            }
        }
    }
#endif
