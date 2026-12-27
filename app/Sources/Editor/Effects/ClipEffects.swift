import SwiftUI

/// The clips the crop, filter and green screen tools change: the selected ones, or with none
/// selected the one at the playhead.
nonisolated struct EffectClips: Hashable, Sendable {
    var clips: [Clip] = []
    /// Only clips of the camera's own track are selected; those have no picture of their own to
    /// change (the camera's is under Camera).
    var onlyCamera = false
    /// The recording time to show: the playhead's, or the first clip's start when that is elsewhere.
    var rec: Int64 = 0
    /// Where the playhead is in the first clip, 0 to 1.
    var at: Double?

    var ids: [String] { clips.map(\.id) }
    var first: Clip? { clips.first }

    init(doc: Doc, selection: Set<TimelineItemRef>, playheadNs: Int64) {
        let chosen = EditorEdits.selectedClips(doc: doc, selection: selection).filter { !$0.hidden }
        clips = chosen.filter { EditorEdits.track(of: $0.id, in: doc) == .screen }
        onlyCamera = clips.isEmpty && !chosen.isEmpty
        let main = EditorTimelineMapping.clips(doc.edl)
        let st = TimelineMath.starts(main)
        let here = TimelineMath.locate(main, st, min(playheadNs, (st.last ?? 0) - 1))
        if chosen.isEmpty, let here, !main[here.index].hidden { clips = [doc.edl.clips[here.index]] }
        guard let first else { return }
        if let here, main[here.index].id == first.id {
            rec = here.recNs
            let length = Double(max(TimelineMath.tlLen(main[here.index]), 1))
            at = Double(playheadNs - st[here.index]) / length
        } else {
            rec = first.reversed ? max(first.src_out_rec_ns - 1, 0) : first.src_in_rec_ns
        }
    }
}

extension EditorModel {
    var effectClips: EffectClips {
        doc.map { EffectClips(doc: $0, selection: selection, playheadNs: playheadNs) } ?? EffectClips()
    }

    /// Every clip on the timeline that shows something.
    var allClipIDs: [String] { (doc?.edl.clips ?? []).filter { !$0.hidden }.map(\.id) }

    /// The thumbnail of `lane` at `rec`, once it is there.
    func still(_ lane: EditorMediaLoader.Lane, at rec: Int64) -> EffectStore.LookSource? {
        let thumbs =
            switch lane {
            case .screen: media.thumbs
            case .camera: media.cameraThumbs
            case .take(let id): media.takeThumbs[id]
            }
        guard let thumbs, thumbs.stepMs > 0 else { return nil }
        let i = Int(max(rec, 0) / 1_000_000) / thumbs.stepMs
        return thumbs.ready.contains(i) ? .lane(lane, stepMs: thumbs.stepMs, index: i) : nil
    }
}

extension EffectClips {
    init() {}
}

/// What the three tools share: which clips they change, and the edits.
private struct ClipEffectPanel<Rows: View>: View {
    let model: EditorModel
    let empty: String
    @ViewBuilder let rows: (EffectClips, Clip) -> Rows

    var body: some View {
        let target = model.effectClips
        VStack(alignment: .leading, spacing: 10) {
            if let first = target.first {
                Text(heading(target))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("effect-clips")
                rows(target, first).id(first.id)
            } else if target.onlyCamera {
                PanelNote("The camera’s colours, turn and background are under Camera.")
            } else {
                PanelNote(empty)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .launchStyle(model.app.launch)
    }

    private func heading(_ t: EffectClips) -> String {
        if t.clips.count > 1 { return "\(t.clips.count) clips" }
        return model.selectedClipIDs.isEmpty ? "The clip at the playhead" : "The selected clip"
    }
}

/// Crop, turn, mirror and straighten the recorded picture (desktop ADR-127).
struct CropPanel: View {
    let model: EditorModel
    @State private var stream: EditStream

    init(model: EditorModel) {
        self.model = model
        _stream = State(initialValue: EditStream(model: model))
    }

    private var store: EffectStore { .of(model) }

    var body: some View {
        ClipEffectPanel(model: model, empty: "Move the playhead onto a clip to crop or turn its picture.") {
            target, clip in
            let ids = target.ids
            CropRows(
                crop: clip.crop, picture: store.whole?.image, id: "crop",
                onChange: { key, crop in
                    stream.push(.setCrop(ids: ids, crop: crop), coalesce: key.map { "\($0)-\(clip.id)" })
                }, onEnd: stream.end,
                onAll: model.allClipIDs.count > ids.count
                    ? { stream.push { [model] in .setCrop(ids: model.allClipIDs, crop: clip.crop) } } : nil
            )
            .task(id: target.rec) { await showWhole(target.rec) }
        }
    }

    private func showWhole(_ rec: Int64) async {
        try? await Task.sleep(for: .milliseconds(250))
        if !Task.isCancelled { await store.loadWhole(rec) }
    }
}

/// Filters and colour of the recorded picture (desktop ADR-128).
struct FiltersPanel: View {
    let model: EditorModel
    @State private var stream: EditStream

    init(model: EditorModel) {
        self.model = model
        _stream = State(initialValue: EditStream(model: model))
    }

    var body: some View {
        ClipEffectPanel(model: model, empty: "Move the playhead onto a clip to change its colours.") {
            target, clip in
            let ids = target.ids
            LookRows(
                model: model, look: clip.look, source: model.still(.screen, at: target.rec), id: "look",
                onChange: { key, change in
                    stream.push(coalesce: key.map { "look-\($0)-\(clip.id)" }) { [model] in
                        .setLook(ids: ids, look: change(model.clip(clip.id)?.look))
                    }
                }, onEnd: stream.end,
                onAll: model.allClipIDs.count > ids.count
                    ? { stream.push { [model] in .setLook(ids: model.allClipIDs, look: clip.look) } } : nil)
        }
    }
}

/// Takes the background out of the recorded picture (desktop ADR-128).
struct GreenScreenPanel: View {
    let model: EditorModel
    @State private var stream: EditStream

    init(model: EditorModel) {
        self.model = model
        _stream = State(initialValue: EditStream(model: model))
    }

    private var store: EffectStore { .of(model) }

    var body: some View {
        ClipEffectPanel(model: model, empty: "Move the playhead onto a clip to replace its background.") {
            target, clip in
            let ids = target.ids
            CutoutRows(
                model: model, cutout: clip.cutout, picture: store.whole?.image,
                under: "The frame’s background", id: "cutout",
                onChange: { key, change in
                    stream.push(coalesce: key.map { "\($0)-\(clip.id)" }) { [model] in
                        .setCutout(ids: ids, cutout: change(model.clip(clip.id)?.cutout))
                    }
                }, onEnd: stream.end,
                onAll: model.allClipIDs.count > ids.count
                    ? { stream.push { [model] in .setCutout(ids: model.allClipIDs, cutout: clip.cutout) } }
                    : nil
            )
            .task(id: clip.cutout?.by == Cutout.wall ? target.rec : -1) {
                guard clip.cutout?.by == Cutout.wall else { return }
                try? await Task.sleep(for: .milliseconds(250))
                if !Task.isCancelled { await store.loadWhole(target.rec) }
            }
        }
    }
}

extension EditorModel {
    func clip(_ id: String) -> Clip? { doc?.edl.clips.first { $0.id == id } }
}
