import PhotosUI
import SwiftUI

/// Pictures and logos over the video (desktop ADR-121), the desktop inspector's Picture tab
/// (engine/ui/src/components/editor/PictureInspector.svelte). The preview overlay moves, resizes
/// and turns the same picture; its timing is on the Pictures lane.
struct PicturePanel: View {
    let model: EditorModel
    @State private var picked: PhotosPickerItem?
    @State private var choosingFile = false

    private var session: PreviewEditSession { .of(model) }
    private var picture: Picture? { PictureEdits.selected(model.selection, in: model.doc) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveStack { addButtons }
                .disabled(model.phase != .ready || model.adding != nil)
            if model.adding == .picture {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Adding the picture…").foregroundStyle(.secondary)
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
                await model.addPicture {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw BackgroundImageFile.Failure.notAnImage
                    }
                    return data
                }
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            Task { await model.addPicture { try await PicturePanel.read(url) } }
        }
    }

    nonisolated private static func read(_ url: URL) async throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    @ViewBuilder private var addButtons: some View {
        PhotosPicker(selection: $picked, matching: .images, preferredItemEncoding: .current) {
            Label("From Photos", systemImage: "photo.on.rectangle")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Add a picture from Photos")
        .accessibilityIdentifier("picture-photos")
        Button {
            choosingFile = true
        } label: {
            Label("From Files", systemImage: "folder").frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Add a picture from Files")
        .accessibilityIdentifier("picture-files")
    }

    @ViewBuilder private var list: some View {
        let items = (model.doc?.pictures ?? []).sorted { ($0.start_tl_ns, $0.id) < ($1.start_tl_ns, $1.id) }
        if items.isEmpty {
            PanelNote("Put a logo, a photo or a screenshot over the video.")
        } else {
            PanelHeading("On the Timeline")
            ForEach(Array(items.enumerated()), id: \.element.id) { i, p in
                let at = TimelineMath.formatTime(p.start_tl_ns)
                Button {
                    model.selection = [.picture(p.id)]
                } label: {
                    HStack {
                        Image(systemName: "photo").accessibilityHidden(true)
                        Text("Picture")
                        Spacer()
                        Text(at).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Picture, at \(at)")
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

    private var canvas: CGSize {
        let px = model.frame?.canvas_px ?? SizePx(w: 1920, h: 1080)
        return CGSize(width: px.w, height: px.h)
    }

    @ViewBuilder private func selected(_ p: Picture) -> some View {
        Button {
            model.selection = []
        } label: {
            Label("All Pictures", systemImage: "list.bullet").frame(minHeight: 44)
        }
        .accessibilityIdentifier("picture-all")
        slider(
            p, "Size", min(p.size_norm, PictureEdits.sizes.upperBound), PictureEdits.sizes, id: "size",
            shown: { _ in CameraPanel.percent(p.size_norm) }
        ) { $0.size_norm = $1 }
        VStack(alignment: .leading, spacing: 4) {
            Text("Position").accessibilityHidden(true)
            EqualColumns(minWidth: 52, maxWidth: 72) {
                ForEach(PictureEdits.places, id: \.self) { place in
                    Button {
                        change(p) { $0.center_norm = PictureEdits.placed($0, on: canvas, at: place) }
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
        slider(p, "Turn", p.rotation_deg, -180...180, step: 1, id: "turn", shown: { "\(Int($0.rounded()))°" })
        {
            $0.rotation_deg = $1
        }
        slider(p, "Opacity", p.opacity, 0.05...1, id: "opacity", shown: CameraPanel.percent) {
            $0.opacity = $1
        }
        slider(p, "Round corners", p.corner_radius, 0...1, id: "corners", shown: CameraPanel.percent) {
            $0.corner_radius = $1
        }
        Toggle(
            "Fade in and out",
            isOn: Binding(
                get: { p.fade_ns > 0 },
                set: { on in change(p) { $0.fade_ns = on ? PictureEdits.fadeNs : 0 } })
        )
        .frame(minHeight: 44)
        .accessibilityIdentifier("picture-fade")
        ShowsRow(span: (p.start_tl_ns, p.end_tl_ns))
        Button {
            change(p) {
                $0.start_tl_ns = 0
                $0.end_tl_ns = model.durationNs
            }
        } label: {
            Text("Show for the Whole Video").frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(p.start_tl_ns == 0 && p.end_tl_ns == model.durationNs)
        .accessibilityIdentifier("picture-whole")
        PanelNote(
            "Drag it on the preview to move it, or its corners to resize it. Drag its ends on the Pictures lane to change when it shows."
        )
        actions(p)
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
            Label("Delete Picture", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 44)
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
        id: String, shown: @escaping (Double) -> String, set: @escaping (inout Picture, Double) -> Void
    ) -> some View {
        EditSlider(
            title: title, value: value, range: range, step: step, format: shown, id: "picture-\(id)",
            onChange: { v in change(p, id) { set(&$0, v) } }, onEnd: session.live.end)
    }
}
