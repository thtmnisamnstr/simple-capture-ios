import PhotosUI
import SwiftUI

/// Pictures, videos and stickers over the video (desktop ADR-121, ADR-130, ADR-134), the desktop inspector's Picture tab
/// (engine/ui/src/components/editor/PictureInspector.svelte). The preview overlay moves, resizes
/// and turns the same picture; its timing is on the Pictures lane.
struct PicturePanel: View {
    let model: EditorModel
    @State private var picked: PhotosPickerItem?
    @State private var choosingFile = false
    @State private var choosingSticker = false
    @State private var file: UIImage?

    private var store: EffectStore { .of(model) }
    private var session: PreviewEditSession { .of(model) }
    private var picture: Picture? { PictureEdits.selected(model.selection, in: model.doc) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 8) {
                AdaptiveStack { addButtons }
                stickerButton
            }
            .disabled(model.phase != .ready || model.adding != nil)
            if let adding = model.adding, [.picture, .video, .sticker].contains(adding) {
                HStack(spacing: 8) {
                    if let done = model.addingFraction {
                        ProgressView(value: done).frame(maxWidth: 120)
                            .accessibilityLabel(adding.status)
                    } else {
                        ProgressView()
                    }
                    Text(adding.status).foregroundStyle(.secondary)
                    if model.addingFraction != nil {
                        Button("Cancel") { model.cancelAdding() }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("picture-adding-cancel")
                    }
                }
            }
            if let picture {
                selected(picture).id(picture.id)
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .launchStyle(model.app.launch)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task {
                let types = item.supportedContentTypes
                if types.contains(where: { $0.conforms(to: .movie) }),
                    !types.contains(where: { $0.conforms(to: .image) })
                {
                    return await model.addVideo {
                        guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                            throw ImportError.noVideo
                        }
                        return movie
                    }
                }
                await model.addPicture {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw BackgroundImageFile.Failure.notAnImage
                    }
                    return data
                }
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image, .movie]) { result in
            guard case .success(let url) = result else { return }
            Task {
                if UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true {
                    await model.addVideo { try await Task.detached { try PickedMovie(copying: url) }.value }
                } else {
                    await model.addPicture { try await PicturePanel.read(url) }
                }
            }
        }
        .sheet(isPresented: $choosingSticker) { StickerSheet(model: model) }
        .task(id: picture?.file) {
            file = nil
            if let name = picture?.file { file = await store.asset(name) }
        }
        .task { await store.loadLists() }
    }

    nonisolated private static func read(_ url: URL) async throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    @ViewBuilder private var addButtons: some View {
        PhotosPicker(
            selection: $picked, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current
        ) {
            Label("From Photos", systemImage: "photo.on.rectangle")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Add a picture or a video from Photos")
        .accessibilityIdentifier("picture-photos")
        Button {
            choosingFile = true
        } label: {
            Label("From Files", systemImage: "folder").frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Add a picture or a video from Files")
        .accessibilityIdentifier("picture-files")
    }

    private var stickerButton: some View {
        Button {
            choosingSticker = true
        } label: {
            Label("Sticker\u{2026}", systemImage: "face.smiling").frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Add a sticker or an emoji")
        .accessibilityIdentifier("picture-sticker")
    }

    @ViewBuilder private var list: some View {
        let items = (model.doc?.pictures ?? []).sorted { ($0.start_tl_ns, $0.id) < ($1.start_tl_ns, $1.id) }
        if items.isEmpty {
            PanelNote("Put a logo, a photo, another video, a sticker or an emoji over the video.")
        } else {
            PanelHeading("On the Timeline")
            ForEach(Array(items.enumerated()), id: \.element.id) { i, p in
                let at = TimelineMath.formatTime(p.start_tl_ns)
                let name = PictureEdits.name(p)
                Button {
                    model.selection = [.picture(p.id)]
                } label: {
                    HStack {
                        Image(
                            systemName: p.film != nil ? "film" : p.sticker != nil ? "face.smiling" : "photo"
                        )
                        .accessibilityHidden(true)
                        Text(name)
                        Spacer()
                        Text(at).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name), at \(at)")
                .accessibilityHint("Selects it")
                .accessibilityIdentifier("picture-row-\(i)")
                Divider()
            }
        }
    }

    // MARK: One picture

    /// Changes the newest version of the picture.
    private func change(_ p: Picture, _ coalesce: String? = nil, _ f: (inout Picture) -> Void) {
        guard var next = session.current(p, in: model) else { return }
        f(&next)
        session.change(next, coalesce: coalesce.map { "picture-\($0)-\(p.id)" })
    }

    /// Changes where it is at the playhead.
    private func place(_ p: Picture, _ coalesce: String? = nil, _ f: (inout ItemSpot) -> Void) {
        change(p, coalesce) { $0 = $0.placed(at: model.playheadNs, f) }
    }

    private var canvas: CGSize {
        let px = model.frame?.canvas_px ?? SizePx(w: 1920, h: 1080)
        return CGSize(width: px.w, height: px.h)
    }

    @ViewBuilder private func selected(_ p: Picture) -> some View {
        let spot = p.spot(at: model.playheadNs)
        Button {
            model.selection = []
        } label: {
            Label("All of Them", systemImage: "list.bullet").frame(minHeight: 44)
        }
        .accessibilityIdentifier("picture-all")
        slider(
            p, "Size", min(spot.size, PictureEdits.sizes.upperBound), PictureEdits.sizes, id: "size",
            shown: { _ in CameraPanel.percent(spot.size) }
        ) { $0.size = $1 }
        VStack(alignment: .leading, spacing: 4) {
            Text("Position").accessibilityHidden(true)
            EqualColumns(minWidth: 52, maxWidth: 72) {
                ForEach(PictureEdits.places, id: \.self) { place in
                    Button {
                        var sized = p
                        sized.size_norm = spot.size
                        self.place(p) { $0.center = PictureEdits.placed(sized, on: canvas, at: place) }
                    } label: {
                        Image(systemName: place.symbol).frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                    .accessibilityLabel(place.label)
                    .accessibilityIdentifier(
                        "picture-place-\(place.label.lowercased().replacingOccurrences(of: " ", with: "-"))")
                }
            }
        }
        slider(
            p, "Turn", spot.rotationDeg, -180...180, step: 1, id: "turn", shown: { "\(Int($0.rounded()))°" }
        ) {
            $0.rotationDeg = $1
        }
        slider(
            p, "Opacity", spot.opacity, (p.motion.isEmpty ? 0.05 : 0)...1, id: "opacity",
            shown: CameraPanel.percent
        ) {
            $0.opacity = $1
        }
        EditSlider(
            title: "Round corners", value: p.corner_radius, range: 0...1, step: 0.01,
            format: CameraPanel.percent, id: "picture-corners",
            onChange: { v in change(p, "corners") { $0.corner_radius = v } }, onEnd: session.live.end)
        Toggle(
            "Fade in and out",
            isOn: Binding(
                get: { p.fade_ns > 0 },
                set: { on in change(p) { $0.fade_ns = on ? PictureEdits.fadeNs : 0 } })
        )
        .frame(minHeight: 44)
        .accessibilityIdentifier("picture-fade")
        ShowsRow(span: (p.start_tl_ns, p.end_tl_ns))
        if let film = p.film {
            SpeedGrid(speed: film.speed, id: "picture") { speed in
                change(p) { $0 = PictureEdits.respeed($0, speed) }
            }
            if film.sound_id != nil { PanelNote("How loud it plays is under Audio.") }
        } else {
            PanelButton(title: "Show for the Whole Video", id: "picture-whole") {
                change(p) { $0 = PictureEdits.shown($0, from: 0, to: model.durationNs) }
            }
            .disabled(p.start_tl_ns == 0 && p.end_tl_ns == model.durationNs)
        }
        effects(p)
        PanelNote(
            "Drag it on the preview to move it, or its corners to resize it. Drag its ends on the Pictures lane to change when it shows."
        )
        actions(p)
    }

    @ViewBuilder private func effects(_ p: Picture) -> some View {
        PanelSection(title: "Movement", summary: MotionRows<Picture>.summary(p), id: "picture-motion") {
            MotionRows(model: model, item: p, id: "picture")
        }
        PanelSection(
            title: "Crop and Turn", summary: p.crop?.changesAnything == true ? "Changed" : "",
            id: "picture-crop"
        ) {
            CropRows(
                crop: p.crop, picture: file, px: p.px, straighten: false, id: "picture-crop",
                onChange: { key, crop in change(p, key) { $0.crop = crop } }, onEnd: session.live.end)
        }
        if p.film != nil {
            PanelSection(
                title: "Filters and Colour", summary: Look.name(p.look, filters: store.lists.filters),
                id: "picture-look"
            ) {
                LookRows(
                    model: model, look: p.look, source: .asset(p.file), id: "picture-look",
                    onChange: { key, look in
                        change(p, key.map { "look-\($0)" }) { $0.look = look($0.look) }
                    }, onEnd: session.live.end)
            }
            PanelSection(title: "Green Screen", summary: Cutout.name(p.cutout), id: "picture-cutout") {
                CutoutRows(
                    model: model, cutout: p.cutout, picture: file, under: "What it lies on",
                    id: "picture-cutout",
                    onChange: { key, cutout in change(p, key) { $0.cutout = cutout($0.cutout) } },
                    onEnd: session.live.end)
            }
        }
    }

    @ViewBuilder private func actions(_ p: Picture) -> some View {
        button("Duplicate", "plus.square.on.square", id: "duplicate") {
            Task { await model.duplicateKey() }
        }
        if let doc = model.doc, doc.pictures.count > 1 {
            AdaptiveStack {
                ForEach([1, -1], id: \.self) { dir in
                    button(
                        dir > 0 ? "Bring to Front" : "Send to Back",
                        dir > 0 ? "square.3.layers.3d.top.filled" : "square.3.layers.3d.bottom.filled",
                        id: dir > 0 ? "front" : "back"
                    ) {
                        guard let doc = model.doc, let cur = session.current(p, in: model),
                            let next = PictureEdits.order(cur, dir: dir, in: doc)
                        else { return }
                        session.change(next)
                    }
                }
            }
        }
        Button(role: .destructive) {
            Task { await model.deleteKey() }
        } label: {
            Label("Delete", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(Color.destructiveLabel)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("picture-delete")
    }

    private func button(_ title: String, _ symbol: String, id: String, _ action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("picture-\(id)")
    }

    private func slider(
        _ p: Picture, _ title: String, _ value: Double, _ range: ClosedRange<Double>, step: Double = 0.01,
        id: String, shown: @escaping (Double) -> String, set: @escaping (inout ItemSpot, Double) -> Void
    ) -> some View {
        EditSlider(
            title: title, value: value, range: range, step: step, format: shown, id: "picture-\(id)",
            onChange: { v in place(p, id) { set(&$0, v) } }, onEnd: session.live.end)
    }
}
