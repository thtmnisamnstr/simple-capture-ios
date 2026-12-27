import PhotosUI
import SwiftUI

/// The output frame (docs/PLAN.md M4.2), the desktop inspector's Frame tab
/// (engine/ui/src/components/editor/Inspector.svelte): frame shape, Fit or Fill for the whole
/// video, Fit or Fill (and the crop position) for the section under the playhead, and the
/// background: a colour, a gradient, or a picture from the photo picker stored with the session's
/// `background_image` action.
struct FramePanel: View {
    let model: EditorModel
    @State private var stream: EditStream
    @State private var picked: PhotosPickerItem?
    @State private var importing = false
    @State private var imageError: String?
    @AppStorage(SocialGuide.key) private var guide = ""

    init(model: EditorModel) {
        self.model = model
        _stream = State(initialValue: EditStream(model: model))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let doc = model.doc {
                let canvas = doc.output.canvas
                shape(canvas)
                if FrameEdits.isTall(canvas), model.hasCamera { above(canvas) }
                room
                section(doc)
                background(canvas)
                around(canvas)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Sheets do not inherit the debug `-scTextSize xxxl` argument (screenshots).
        .launchStyle(model.app.launch)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task { await useImage(item) }
        }
    }

    /// Changes the canvas as it is when the edit is sent.
    private func canvasEdit(_ make: @escaping (ProjectCanvas) -> EditOp) {
        stream.push { [model] in model.doc.map { make($0.output.canvas) } }
    }

    // MARK: Shape and fit

    @ViewBuilder private func shape(_ canvas: ProjectCanvas) -> some View {
        PanelHeading("Frame Shape")
        ChoiceGrid(
            items: FrameEdits.aspects, minWidth: 76, label: FrameEdits.label,
            spoken: { "Frame \(FrameEdits.spoken($0))" },
            isOn: { $0 == canvas.aspect }, id: { "frame-aspect-\(FrameEdits.label($0).lowercased())" },
            pick: { a in canvasEdit { FrameEdits.setAspect($0, a) } })
        Text("Picture").font(.subheadline.weight(.semibold))
        ChoiceGrid(
            items: [Fit.contain, .cover], minWidth: 96, label: { $0 == .cover ? "Fill" : "Fit" },
            spoken: { $0 == .cover ? "Fill the frame" : "Fit inside the frame" },
            isOn: { $0 == canvas.fit }, id: { "frame-fit-\($0.rawValue)" },
            pick: { f in canvasEdit { FrameEdits.setFit($0, f) } })
        PanelNote(FrameEdits.fitCaption(canvas.fit))
    }

    // MARK: What the apps cover

    @ViewBuilder private var room: some View {
        let apps = model.state?.social ?? []
        if let px = model.frame?.canvas_px, SocialGuide.fits(px), !apps.isEmpty {
            PanelHeading("Room for the App")
            MenuRow(
                title: "Show what covers it", selection: guide,
                choices: [("", "Nothing")] + apps.map { ($0.id, $0.name) } + [
                    (SocialGuide.all, "All of Them")
                ],
                id: "frame-guide"
            ) { guide = $0 }
            PanelNote(
                "Marks where the app puts its own buttons and captions. You see it here only; it is never in the video."
            )
        }
    }

    // MARK: The screen above the camera

    @ViewBuilder private func above(_ canvas: ProjectCanvas) -> some View {
        Toggle(
            "Screen Above Camera",
            isOn: Binding(
                get: { FrameEdits.isStacked(canvas) },
                set: { on in
                    canvasEdit { FrameEdits.setScreenAbove($0, on ? FrameEdits.screenAboveStart : nil) }
                })
        )
        .frame(minHeight: 44)
        .accessibilityHint("The camera fills the space below the screen")
        .accessibilityIdentifier("frame-screen-above")
        if let share = canvas.screen_above {
            EditSlider(
                title: "Screen height", value: share, range: FrameEdits.screenAbove, step: 0.01,
                format: CameraPanel.percent, id: "frame-screen-height",
                onChange: { v in
                    stream.push(coalesce: "screen-above") { [model] in
                        model.doc.map { FrameEdits.setScreenAbove($0.output.canvas, v) }
                    }
                }, onEnd: stream.end)
        }
    }

    // MARK: This section

    @ViewBuilder private func section(_ doc: Doc) -> some View {
        if let segment = model.frame?.segment {
            let own = FrameEdits.ownFraming(doc, segment: segment)
            let count = model.state?.segments.count ?? 1
            PanelHeading(count > 1 ? "This Section" : "Picture Position")
            ChoiceGrid(
                items: FrameEdits.SectionFit.allCases, minWidth: 84, label: \.label,
                spoken: { "This section: \($0.label)" },
                isOn: { $0 == FrameEdits.sectionFit(own) }, id: { "frame-section-\($0.rawValue)" },
                pick: { fit in
                    stream.push { [model] in
                        let own = model.doc.flatMap { FrameEdits.ownFraming($0, segment: segment) }
                        return FrameEdits.setFraming(segment: segment, fit, own: own)
                    }
                })
            PanelNote(
                count > 1
                    ? "The part of the recording under the playhead, from one source to the next switch. Default follows the frame setting above."
                    : "Default follows the frame setting above."
            )
            if let own, own.fit == .cover {
                focusSlider(segment, own, horizontal: true)
                focusSlider(segment, own, horizontal: false)
            }
        }
    }

    private func focusSlider(_ segment: String, _ own: SegmentFraming, horizontal: Bool) -> some View {
        EditSlider(
            title: horizontal ? "Keep, left to right" : "Keep, top to bottom",
            value: horizontal ? own.focus_norm.x : own.focus_norm.y, range: 0...1, step: 0.01,
            format: CameraPanel.percent, minLabel: horizontal ? "Left" : "Top",
            maxLabel: horizontal ? "Right" : "Bottom", id: horizontal ? "frame-focus-x" : "frame-focus-y",
            onChange: { v in
                stream.push(coalesce: horizontal ? "focus-x" : "focus-y") { [model] in
                    guard let own = model.doc.flatMap({ FrameEdits.ownFraming($0, segment: segment) }) else {
                        return nil
                    }
                    var f = own.focus_norm
                    if horizontal { f.x = v } else { f.y = v }
                    return FrameEdits.setFraming(segment: segment, .cover, focus: f)
                }
            }, onEnd: stream.end)
    }

    // MARK: Background

    @ViewBuilder private func background(_ canvas: ProjectCanvas) -> some View {
        let bg = canvas.background
        PanelHeading("Background")
        PanelNote(FrameEdits.summary(bg))
            .accessibilityLabel("Background, \(FrameEdits.summary(bg))")
            .accessibilityIdentifier("frame-background-summary")
        swatches(
            FrameEdits.solids.map { ($0.name, FrameEdits.solid($0.hex), FrameEdits.isSolid(bg, $0.hex)) },
            prefix: "solid")
        swatches(
            FrameEdits.gradients.map {
                (
                    $0.name, FrameEdits.linear($0.from, $0.to),
                    FrameEdits.isGradient(bg, from: $0.from, to: $0.to)
                )
            }, prefix: "gradient")
        // By text size, not ViewThatFits (the audit reads the unused alternative as text that
        // does not grow).
        AdaptiveStack {
            imageButton
            imageCaption
        }
        if let imageError {
            Label(imageError, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.red)
                .accessibilityIdentifier("frame-image-error")
        }
    }

    @ViewBuilder private func around(_ canvas: ProjectCanvas) -> some View {
        PanelHeading("Around the Picture")
        frameSlider(canvas, "Space around", \.padding_1080, max: FrameEdits.maxPadding, id: "frame-space")
        frameSlider(canvas, "Round corners", \.radius_1080, max: FrameEdits.maxRadius, id: "frame-corners")
        frameSlider(canvas, "Shadow", \.shadow, max: 1, id: "frame-shadow")
    }

    private func frameSlider(
        _ canvas: ProjectCanvas, _ title: String, _ key: WritableKeyPath<FrameStyle, Double> & Sendable,
        max: Double, id: String
    ) -> some View {
        EditSlider(
            title: title, value: (canvas.frame?[keyPath: key] ?? 0) / max, range: 0...1, step: 0.01,
            format: CameraPanel.percent, id: id,
            onChange: { v in
                stream.push(coalesce: id) { [model] in
                    model.doc.map { FrameEdits.setFrame($0.output.canvas, key, v * max) }
                }
            }, onEnd: stream.end)
    }

    private func swatches(_ items: [(String, Background, Bool)], prefix: String) -> some View {
        EqualColumns(minWidth: 48) {
            ForEach(items, id: \.0) { name, bg, on in
                Button {
                    canvasEdit { FrameEdits.setBackground($0, bg) }
                } label: {
                    Swatch(background: bg, selected: on)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(prefix == "solid" ? "\(name) background" : "\(name) gradient background")
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("frame-\(prefix)-\(name.lowercased())")
            }
        }
    }

    private var imageButton: some View {
        let title = importing ? "Adding Picture…" : "Picture…"
        return PhotosPicker(selection: $picked, matching: .images, preferredItemEncoding: .current) {
            Label(title, systemImage: "photo")
                .frame(minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(importing)
        .accessibilityLabel("Choose a background picture")
        .accessibilityIdentifier("frame-image")
    }

    private var imageCaption: some View {
        Text("Fills the frame").font(.footnote).foregroundStyle(.secondary)
    }

    /// Copies the picked picture to a temporary PNG or JPEG, has the session store it in the
    /// project, then sets it as the background (desktop `chooseImage`).
    private func useImage(_ item: PhotosPickerItem) async {
        imageError = nil
        importing = true
        defer { importing = false }
        let dir = model.app.paths.tmp
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw BackgroundImageFile.Failure.notAnImage
            }
            let url = try await Task.detached { try BackgroundImageFile.write(data, in: dir) }.value
            defer { try? FileManager.default.removeItem(at: url) }
            let bg = try await model.request(
                "background_image", argsJSON: try EngineArgs.picture(path: url.path),
                as: Background.self)
            canvasEdit { FrameEdits.setBackground($0, bg) }
            await stream.drain()
        } catch {
            imageError = EngineErrorText.of(error)
        }
    }
}

/// One background choice drawn as itself, with a check mark when chosen (not colour alone).
struct Swatch: View {
    let background: Background
    let selected: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(fill)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.5), lineWidth: 1))
            .overlay {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.75))
                }
            }
            .padding(selected ? 0 : 3)
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 3) }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private var fill: AnyShapeStyle {
        switch background {
        case .solid(let c):
            AnyShapeStyle(Color(rgba: c))
        case .linear(let stops, let angle):
            AnyShapeStyle(
                LinearGradient(
                    stops: stops.map { .init(color: Color(rgba: $0.color), location: $0.at) },
                    startPoint: Self.unit(angle + 180), endPoint: Self.unit(angle)))
        case .radial(let stops, _, _):
            AnyShapeStyle(
                RadialGradient(
                    stops: stops.map { .init(color: Color(rgba: $0.color), location: $0.at) },
                    center: .center,
                    startRadius: 0, endRadius: 30))
        case .image:
            AnyShapeStyle(.gray.opacity(0.4))
        }
    }

    /// The point a CSS gradient angle points to (0° up, 90° right).
    static func unit(_ deg: Double) -> UnitPoint {
        let r = deg * .pi / 180
        return UnitPoint(x: 0.5 + 0.5 * sin(r), y: 0.5 - 0.5 * cos(r))
    }
}
