import SwiftUI

/// Zooms (desktop ADR-099): part of the screen shown larger for a while. The preview pans the
/// selected one (`ZoomPanLayer`); its timing is on the Zoom lane.
struct ZoomPanel: View {
    let model: EditorModel

    private var session: PreviewEditSession { .of(model) }
    private var zoom: Zoom? { ZoomEdits.selected(model.selection, in: model.doc) }
    private var zooms: [Zoom] { model.doc?.zooms ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveStack { buttons }
            if let zoom {
                selected(zoom)
            } else {
                PanelNote(
                    model.hasClicks
                        ? "A zoom shows part of the screen larger for a while. \(toWhat) makes them from \(model.knowsClicks ? "the clicks" : "where the pointer stops") in this recording and keeps the ones you add or change."
                        : "A zoom shows part of the screen larger for a while.")
                RecordingSpanList(
                    model: model, items: zooms, kind: .zoom, label: ZoomEdits.label,
                    symbol: { _ in "plus.magnifyingglass" })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What the pointer log of the recording tells: its clicks, or only where it stopped.
    private var toWhat: String { model.knowsClicks ? "Zoom to Clicks" : "Zoom to Pointer" }

    @ViewBuilder private var buttons: some View {
        Button {
            ZoomPanel.add(model: model)
        } label: {
            Label("Add Zoom", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent).tint(.accentFill)
        .disabled(model.phase != .ready)
        .accessibilityHint("Zooms in on the screen from the playhead")
        .accessibilityIdentifier("zoom-add")
        if model.hasClicks {
            Button {
                Task { await model.zoomToClicks() }
            } label: {
                Label(
                    zooms.contains(where: \.auto) ? "Redo \(toWhat)" : toWhat,
                    systemImage: model.knowsClicks ? "cursorarrow.click" : "cursorarrow"
                )
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(model.phase != .ready)
            .accessibilityIdentifier("zoom-clicks")
        }
    }

    static func add(model: EditorModel) {
        guard let doc = model.doc else { return }
        guard let zoom = ZoomEdits.add(id: TextEdits.newID(), doc: doc, playheadNs: model.playheadNs) else {
            model.show(notice: "There is a zoom here already, or no room for one.")
            return
        }
        if model.playing { Task { await model.pause() } }
        model.selection = [.zoom(zoom.id)]
        PreviewEditSession.of(model).live.push(.upsertZoom(item: zoom))
    }

    private func selected(_ zoom: Zoom) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                model.selection = []
            } label: {
                Label("All Zooms", systemImage: "list.bullet").frame(minHeight: 44)
            }
            .accessibilityIdentifier("zoom-all")
            PanelHeading(ZoomEdits.label(zoom))
            EditSlider(
                title: "Size", value: zoom.scale, range: ZoomEdits.scales, step: 0.1, format: ZoomEdits.size,
                id: "zoom-size",
                onChange: { v in change(zoom.id, "scale") { $0.scale = v } }, onEnd: session.live.end)
            place(zoom, "Across", \.x, id: "zoom-across")
            place(zoom, "Down", \.y, id: "zoom-down")
            if let span = model.doc.flatMap({ RecordingSpans.first(zoom, doc: $0) }) { ShowsRow(span: span) }
            PanelNote(
                "Drag the picture in the preview to choose what shows, and the zoom’s ends on the Zoom lane to change when."
            )
            Button(role: .destructive) {
                model.selection = []
                session.live.push(.deleteZooms(ids: [zoom.id]))
            } label: {
                Label("Delete Zoom", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(Color.destructiveLabel)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("zoom-delete")
        }
    }

    private func place(
        _ zoom: Zoom, _ title: String, _ axis: WritableKeyPath<PointF, Double> & Sendable, id: String
    ) -> some View {
        EditSlider(
            title: title, value: zoom.focus_norm[keyPath: axis], range: 0...1, step: 0.01,
            format: CameraPanel.percent, id: id,
            onChange: { v in change(zoom.id, id) { $0.focus_norm[keyPath: axis] = v } },
            onEnd: session.live.end)
    }

    private func change(_ id: String, _ control: String, _ f: (inout Zoom) -> Void) {
        guard var z = model.doc?.zooms.first(where: { $0.id == id }) else { return }
        f(&z)
        session.live.push(ZoomEdits.upsert(z), coalesce: "zoom-\(control)-\(id)")
    }
}
