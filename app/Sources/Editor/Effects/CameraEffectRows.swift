import SwiftUI

/// The camera's turn, colours and background (desktop Inspector.svelte's Camera tab).
struct CameraEffectRows: View {
    let model: EditorModel
    let stream: EditStream
    let target: CameraTarget

    private var overlay: CameraOverlay { target.overlay }

    private var now: CameraOverlay? { model.doc?.camera_layout.overlays.first { $0.id == overlay.id } }

    private var lane: EditorMediaLoader.Lane {
        model.takeIDs.contains(overlay.track_id) ? .take(overlay.track_id) : .camera
    }

    var body: some View {
        let still = model.still(lane, at: target.rec)
        let filters = EffectStore.of(model).lists.filters
        VStack(alignment: .leading, spacing: 10) {
            ChoiceRow(
                title: "Turned", choices: (0..<4).map { (value: $0, label: "\($0 * 90)°") },
                selected: overlay.quarter_turns, id: { "camera-turned-\($0 * 90)" }
            ) { [id = overlay.id] q in
                stream.push(.setCameraTurn(overlay_id: id, quarter_turns: q))
            }
            PanelSection(
                title: "Filters and Colour", summary: Look.name(overlay.look, filters: filters),
                id: "camera-look"
            ) {
                LookRows(
                    model: model, look: overlay.look, source: still, id: "camera-look",
                    onChange: { key, change in
                        stream.push(coalesce: key.map { "camera-look-\($0)" }) {
                            [self] in .setCameraLook(overlay_id: overlay.id, look: change(now?.look))
                        }
                    }, onEnd: stream.end)
            }
            PanelSection(
                title: "Green Screen", summary: Cutout.name(overlay.cutout), id: "camera-cutout"
            ) {
                CutoutRows(
                    model: model, cutout: overlay.cutout, picture: still.flatMap(model.image),
                    under: "The screen", id: "camera-cutout",
                    onChange: { key, change in
                        stream.push(coalesce: key.map { "camera-\($0)" }) {
                            [self] in .setCameraCutout(overlay_id: overlay.id, cutout: change(now?.cutout))
                        }
                    }, onEnd: stream.end)
            }
        }
        .task { await EffectStore.of(model).loadLists() }
    }
}
