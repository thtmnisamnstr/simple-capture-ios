import SwiftUI

/// How the picture gets from one clip to the next, and the whole video's fades (desktop ADR-123;
/// engine/ui/src/components/editor/TransitionRows.svelte and the Whole Video rows of
/// Inspector.svelte).
struct TransitionsPanel: View {
    let model: EditorModel
    @State private var stream: EditStream

    init(model: EditorModel) {
        self.model = model
        _stream = State(initialValue: EditStream(model: model))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let doc = model.doc {
                transition(doc)
                fades(doc.fades)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .launchStyle(model.app.launch)
    }

    @ViewBuilder private func transition(_ doc: Doc) -> some View {
        let all = TransitionEdits.cuts(doc.edl.clips)
        let cuts = TransitionEdits.here(
            doc.edl.clips, selected: Set(model.selectedClipIDs), playheadNs: model.playheadNs)
        if cuts.isEmpty {
            PanelHeading("Between Clips")
            PanelNote("There is nothing to change over from yet. Split the video, or join a recording.")
        } else {
            let shown = TransitionEdits.shown(cuts)
            PanelHeading(cuts.count == 1 ? "At \(time(cuts[0], doc))" : "At \(cuts.count) Cuts")
            choices(cuts, shown)
            if let t = cuts.first?.transition, case .one = shown {
                EditSlider(
                    title: "Length", value: Double(t.len_ns) / 1e9, range: TransitionEdits.lengths, step: 0.1,
                    format: { String(format: "%.1f s", $0) }, id: "transition-length",
                    onChange: { v in
                        let next = Transition(kind: t.kind, len_ns: TransitionEdits.ns(v), extra: t.extra)
                        stream.push(TransitionEdits.set(cuts, next), coalesce: "transition-len")
                    }, onEnd: stream.end)
            }
            if all.count > 1 {
                let one = cuts.first?.transition
                Button {
                    stream.push(TransitionEdits.set(all, one))
                } label: {
                    Text("Apply to All Cuts").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .disabled(shown == .mixed || all.allSatisfy { $0.transition == one })
                .accessibilityIdentifier("transition-all")
            }
            PanelNote(
                model.selectedClipIDs.isEmpty
                    ? "This is the cut nearest to the playhead. Select a clip to change how it comes in."
                    : "This is how the selected clip comes in after the one before it.")
        }
    }

    private func choices(_ cuts: [Clip], _ shown: TransitionEdits.Shown) -> some View {
        let options = [TransitionEdits.Shown.none] + TransitionEdits.kinds.map { .one($0.kind) }
        return VStack(alignment: .leading, spacing: 6) {
            ChoiceGrid(
                items: options, minWidth: 108, label: label, spoken: { "Transition: \(label($0))" },
                isOn: { $0 == shown },
                id: {
                    guard case .one(let kind) = $0 else { return "transition-none" }
                    return "transition-\(kind)"
                },
                pick: { pick in
                    guard case .one(let kind) = pick else {
                        stream.push(TransitionEdits.set(cuts, nil))
                        return
                    }
                    let len = cuts.first?.transition?.len_ns ?? TransitionEdits.startNs
                    stream.push(TransitionEdits.set(cuts, Transition(kind: kind, len_ns: len)))
                })
            if shown == .mixed {
                PanelNote("These cuts have different ones.")
            } else if !shown.known {
                PanelNote("This one was made with a newer version and shows as a cut here.")
            }
        }
    }

    private func label(_ s: TransitionEdits.Shown) -> String {
        guard case .one(let kind) = s else { return "None" }
        return TransitionEdits.name(kind)
    }

    private func time(_ clip: Clip, _ doc: Doc) -> String {
        let clips = EditorTimelineMapping.clips(doc.edl)
        let i = clips.firstIndex { $0.id == clip.id } ?? 0
        return TimelineMath.formatTime(TimelineMath.starts(clips)[i])
    }

    @ViewBuilder private func fades(_ f: Fades) -> some View {
        PanelHeading("Whole Video")
        fade("Fade in from black", f.in_ns, id: "in") { .setFades(in_ns: $1, out_ns: $0.out_ns) }
        fade("Fade out to black", f.out_ns, id: "out") { .setFades(in_ns: $0.in_ns, out_ns: $1) }
    }

    private func fade(
        _ title: String, _ value: Int64, id: String, _ make: @escaping (Fades, Int64) -> EditOp
    ) -> some View {
        EditSlider(
            title: title, value: Double(value) / 1e9, range: TransitionEdits.fades, step: 0.1,
            format: TransitionEdits.fade, id: "fade-\(id)",
            onChange: { v in
                stream.push(coalesce: "fades-\(id)") { [model] in
                    model.doc.map { make($0.fades, TransitionEdits.ns(v)) }
                }
            }, onEnd: stream.end)
    }
}
