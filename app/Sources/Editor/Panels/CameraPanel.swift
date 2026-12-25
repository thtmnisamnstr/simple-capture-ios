import SwiftUI

/// The camera bubble's options (docs/PLAN.md M4.1), the desktop inspector's Camera tab
/// (engine/ui/src/components/editor/Inspector.svelte): show, shape, corners, size, position,
/// zoom, mirror, border, shadow, keyframes at the playhead, and the screen/camera link (the chain
/// on the desktop timeline) with sliding for a selected camera clip once unlinked. Every control
/// edits the keyframe in effect at the playhead with `set_camera_key`; slider drags coalesce
/// into one undo step.
struct CameraPanel: View {
    let model: EditorModel
    @State private var stream: EditStream
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    init(model: EditorModel) {
        self.model = model
        _stream = State(initialValue: EditStream(model: model))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                model.takeRequested = .camera
            } label: {
                // The Mac's "Record Camera…" (desktop Editor.svelte), for a first take or another.
                Label("Record Camera\u{2026}", systemImage: "video.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Records your camera from the playhead while the video plays.")
            .accessibilityIdentifier("camera-record-take")
            if let t = model.cameraTarget {
                options(t)
                keyframes(t)
                tracks
            } else {
                Text("This recording has no camera yet.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("camera-none")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Sheets do not inherit the debug `-scTextSize xxxl` argument (screenshots).
        .launchStyle(model.app.launch)
    }

    // MARK: Editing

    /// Changes the keyframe in effect when the edit is sent, so it lands on top of earlier ones.
    private func edit(_ coalesce: String? = nil, _ change: @escaping (CameraKey) -> CameraKey) {
        stream.push(coalesce: coalesce) { [model] in
            model.cameraTarget.map { CameraEdits.set($0.overlay, change($0.key)) }
        }
    }

    private func toggle(
        _ title: String, id: String, isOn: Bool, _ change: @escaping (CameraKey, Bool) -> CameraKey
    )
        -> some View
    {
        Toggle(title, isOn: Binding(get: { isOn }, set: { on in edit { change($0, on) } }))
            .frame(minHeight: 44)
            .accessibilityIdentifier(id)
    }

    // MARK: Options

    @ViewBuilder private func options(_ t: CameraTarget) -> some View {
        let k = t.key
        toggle("Show Camera", id: "camera-visible", isOn: k.visible) { k, on in
            var k = k
            k.visible = on
            return k
        }
        if stacked {
            zoomSlider(k)
            keep(k, "Keep, left to right", \.x, "Left", "Right", id: "camera-keep-x")
            keep(k, "Keep, top to bottom", \.y, "Top", "Bottom", id: "camera-keep-y")
            zoomReset(k)
            mirror(k)
            PanelNote(
                "The camera fills the space below the screen. Turn that off under Frame to use a bubble.")
        } else {
            bubble(k)
        }
    }

    /// The camera fills the space below the screen, so its shape, size and place don't apply
    /// (desktop ADR-110).
    private var stacked: Bool { model.doc.map { FrameEdits.isStacked($0.output.canvas) } ?? false }

    private func keep(
        _ k: CameraKey, _ title: String, _ axis: WritableKeyPath<PointF, Double> & Sendable,
        _ from: String, _ to: String, id: String
    ) -> some View {
        EditSlider(
            title: title, value: k.pan_norm[keyPath: axis], range: -1...1, step: 0.02,
            format: { CameraPanel.percent(($0 + 1) / 2) }, minLabel: from, maxLabel: to, id: id,
            onChange: { v in
                edit(id) {
                    var k = $0
                    k.pan_norm[keyPath: axis] = v
                    return k
                }
            }, onEnd: stream.end)
    }

    private func zoomSlider(_ k: CameraKey) -> some View {
        EditSlider(
            title: "Zoom", value: k.zoom, range: 1...Geo.cameraZoomMax, step: 0.01,
            format: { String(format: "%.1f×", $0) }, id: "camera-zoom",
            onChange: { v in edit("cam-zoom") { CameraEdits.zoomed($0, v) } }, onEnd: stream.end)
    }

    private func zoomReset(_ k: CameraKey) -> some View {
        Button("Reset Zoom") { edit { CameraEdits.zoomReset($0) } }
            .frame(minHeight: 44)
            .disabled(k.zoom == 1 && k.pan_norm == PointF(x: 0, y: 0))
            .accessibilityIdentifier("camera-zoom-reset")
    }

    private func mirror(_ k: CameraKey) -> some View {
        toggle("Mirror", id: "camera-mirror", isOn: k.mirror) { k, on in
            var k = k
            k.mirror = on
            return k
        }
    }

    @ViewBuilder private func bubble(_ k: CameraKey) -> some View {
        Text("Shape").font(.subheadline.weight(.semibold))
        ChoiceGrid(
            items: CameraEdits.shapes.map(\.shape), minWidth: 100,
            label: { s in CameraEdits.shapes.first { $0.shape == s }?.label ?? s.rawValue },
            spoken: { s in "Shape " + (CameraEdits.shapes.first { $0.shape == s }?.title ?? s.rawValue) },
            isOn: { $0 == k.shape }, id: { "camera-shape-\($0.rawValue)" },
            pick: { s in edit { CameraEdits.shapeChange($0, s) } })
        if k.shape == .rounded {
            EditSlider(
                title: "Corners", value: k.corner_radius, range: 0.05...1, step: 0.01, format: Self.percent,
                id: "camera-corners",
                onChange: { v in
                    edit("cam-radius") {
                        var k = $0
                        k.corner_radius = v
                        return k
                    }
                }, onEnd: stream.end)
        }
        Text("Size").font(.subheadline.weight(.semibold))
        ChoiceGrid(
            items: Array(Geo.cameraSizePresets.indices), minWidth: 64,
            label: { ["S", "M", "L"][$0] }, spoken: { ["Small", "Medium", "Large"][$0] },
            isOn: { CameraEdits.preset(of: k) == $0 }, id: { "camera-size-\(["s", "m", "l"][$0])" },
            pick: { i in edit { CameraEdits.sized($0, Geo.cameraSizePresets[i]) } })
        EditSlider(
            title: "Size", value: k.size_norm, range: Geo.cameraSizeMin...Geo.cameraSizeMax, step: 0.01,
            format: Self.percent, id: "camera-size",
            onChange: { v in edit("cam-size") { CameraEdits.sized($0, v) } }, onEnd: stream.end)
        Text("Position").font(.subheadline.weight(.semibold))
        position
        zoomSlider(k)
        zoomReset(k)
        mirror(k)
        toggle("Border", id: "camera-border", isOn: k.border != nil) { CameraEdits.bordered($0, $1) }
        EditSlider(
            title: "Shadow", value: k.shadow?.strength ?? 0, range: 0...1, step: 0.05, format: Self.percent,
            id: "camera-shadow",
            onChange: { v in edit("cam-shadow") { CameraEdits.shadowed($0, v) } }, onEnd: stream.end)
    }

    private var position: some View {
        let corners: [(GeoCorner, String, String)] = [
            (.topLeft, "arrow.up.left", "Top left"), (.topRight, "arrow.up.right", "Top right"),
            (.bottomLeft, "arrow.down.left", "Bottom left"),
            (.bottomRight, "arrow.down.right", "Bottom right"),
        ]
        return EqualColumns(minWidth: 56 * textScale) {
            ForEach(corners, id: \.0) { c in
                Button {
                    let canvas = model.canvasPx
                    edit { CameraEdits.corner($0, canvasPx: canvas, c.0) }
                } label: {
                    Image(systemName: c.1)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Move to \(c.2.lowercased())")
                .accessibilityIdentifier("camera-corner-\(c.0.rawValue)")
            }
        }
    }

    // MARK: Keyframes

    @ViewBuilder private func keyframes(_ t: CameraTarget) -> some View {
        let n = t.overlay.keyframes.count
        PanelHeading("Keyframes")
        Text("^[\(n) keyframe](inflect: true). Changes apply to the one in effect at the playhead.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("camera-key-count")
        ViewThatFits(in: .horizontal) {
            HStack { keyButtons(t) }
            VStack(alignment: .leading) { keyButtons(t) }
        }
    }

    @ViewBuilder private func keyButtons(_ t: CameraTarget) -> some View {
        Button("Add at Playhead") {
            stream.push { [model] in
                model.cameraTarget.map { CameraEdits.addKey($0.overlay, $0.key, at: $0.rec) }
            }
        }
        .buttonStyle(.bordered)
        .frame(minHeight: 44)
        .disabled(t.keyHere)
        .accessibilityIdentifier("camera-key-add")
        Button(role: .destructive) {
            stream.push { [model] in
                model.cameraTarget.flatMap { CameraEdits.deleteKey($0.overlay, $0.key, at: $0.rec) }
            }
        } label: {
            Text("Delete").foregroundStyle(Color.destructiveLabel)
        }
        .buttonStyle(.bordered)
        .frame(minHeight: 44)
        .disabled(CameraEdits.deleteKey(t.overlay, t.key, at: t.rec) == nil)
        .accessibilityLabel("Delete Keyframe")
        .accessibilityIdentifier("camera-key-delete")
        Button("Use Everywhere") {
            stream.push { [model] in
                model.cameraTarget.flatMap { CameraEdits.useEverywhere($0.overlay, $0.key) }
            }
        }
        .buttonStyle(.bordered)
        .frame(minHeight: 44)
        .disabled(t.overlay.keyframes.count < 2)
        .accessibilityIdentifier("camera-key-everywhere")
    }

    // MARK: Tracks

    @ViewBuilder private var tracks: some View {
        let linked = model.doc?.linked ?? true
        PanelHeading("Camera Track")
        Toggle(
            "Follow the Screen",
            isOn: Binding(
                get: { linked },
                set: { on in
                    stream.push(CameraEdits.setLinked(on))
                    model.show(notice: CameraEdits.linkNotice(on))
                })
        )
        .frame(minHeight: 44)
        .accessibilityIdentifier("camera-linked")
        Text(
            linked
                ? "Cuts and moves apply to the screen and the camera together. Turn off to edit the camera on its own."
                : "Cuts and moves apply to one track. Drag a camera clip on the timeline to slide it in time. Turning this on again closes the gaps in the screen."
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        if let doc = model.doc, let clip = CameraEdits.slidable(doc: doc, selection: model.selection) {
            slide(clip)
        }
    }

    private func slide(_ clip: Clip) -> some View {
        let frameNs = 1_000_000_000 / Int64(max(model.fps, 1))
        let steps: [(Int64, String, String, String)] = [
            (-1_000_000_000, "−1 s", "Slide earlier by 1 second", "earlier-1s"),
            (-frameNs, "−1 frame", "Slide earlier by 1 frame", "earlier-frame"),
            (frameNs, "+1 frame", "Slide later by 1 frame", "later-frame"),
            (1_000_000_000, "+1 s", "Slide later by 1 second", "later-1s"),
        ]
        return VStack(alignment: .leading, spacing: 6) {
            Text("Slide the selected camera clip").font(.subheadline.weight(.semibold))
            EqualColumns(minWidth: 80 * textScale) {
                ForEach(steps, id: \.3) { s in
                    Button {
                        stream.push(CameraEdits.slide(clip, byNs: s.0))
                    } label: {
                        Text(s.1).monospacedDigit().frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(s.2)
                    .accessibilityIdentifier("camera-slide-\(s.3)")
                }
            }
        }
    }

    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
}
