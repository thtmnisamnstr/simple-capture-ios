import SwiftUI

/// Moving a text, a picture or a video while it shows (desktop MotionRows.svelte): keyframes, and
/// ready-made moves.
struct MotionRows<Item: LaidOver>: View {
    let model: EditorModel
    let item: Item
    /// `picture` or `text`.
    let id: String

    private var session: PreviewEditSession { .of(model) }

    static func summary(_ item: Item) -> String {
        switch item.motion.count {
        case 0: "Stays still"
        case 1: "1 keyframe"
        default: "\(item.motion.count) keyframes"
        }
    }

    private func set(_ f: (Item) -> [MotionKey]) {
        guard var next = session.current(item, in: model) else { return }
        next.motion = f(next)
        session.change(next)
    }

    var body: some View {
        let keys = item.motion
        let at = model.playheadNs - item.start_tl_ns
        let length = item.end_tl_ns - item.start_tl_ns
        let here = Movement.index(near: at, in: keys)
        let before = keys.indices.last { keys[$0].at_ns <= at && $0 != here }
        let after = keys.indices.first { keys[$0].at_ns > at && $0 != here }
        VStack(alignment: .leading, spacing: 10) {
            Menu {
                ForEach(Movement.Move.allCases) { move in
                    Button(move.rawValue) { set { move.keys(lengthNs: length, home: $0.ownSpot.center) } }
                        .accessibilityIdentifier("\(id)-move-\(move)")
                }
            } label: {
                Label("Ready-Made Moves", systemImage: "wand.and.stars")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("\(id)-moves")
            HStack(spacing: 8) {
                arrow("Previous keyframe", "chevron.left", before.map { keys[$0].at_ns })
                Button {
                    if let here {
                        set { it in it.motion.enumerated().filter { $0.offset != here }.map(\.element) }
                    } else {
                        add(at, length)
                    }
                } label: {
                    Text(here == nil ? "Add at Playhead" : "Delete Keyframe")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .disabled(!(0...length).contains(at) || here == nil && keys.count >= Movement.mostKeys)
                .accessibilityIdentifier("\(id)-key")
                arrow("Next keyframe", "chevron.right", after.map { keys[$0].at_ns })
            }
            if let governs = here ?? before, after != nil {
                ChoiceRow(
                    title: "To the next one",
                    choices: [
                        (value: Easing.easeInOut, label: "Smooth"), (value: .linear, label: "Even"),
                        (value: .step, label: "Jump"),
                    ], selected: keys[governs].easing, id: { "\(id)-easing-\($0.rawValue)" }
                ) { easing in
                    set {
                        var out = $0.motion
                        if out.indices.contains(governs) { out[governs].easing = easing }
                        return out
                    }
                }
            }
            PanelNote(
                keys.isEmpty
                    ? "Add a keyframe, go to another moment and move it there. It goes from one to the other by itself."
                    : "Go to another moment and move, resize or turn it there: that makes the next keyframe.")
            if !keys.isEmpty {
                PanelButton(title: "Keep It Still", id: "\(id)-still") { set { _ in [] } }
            }
        }
    }

    private func add(_ at: Int64, _ length: Int64) {
        set { it in
            let t = min(max(at, 0), length)
            let pose = Movement.pose(it.motion, at: t) ?? MotionKey(at_ns: t, center_norm: it.ownSpot.center)
            return Movement.setting(pose, at: t, in: it.motion)
        }
    }

    private func arrow(_ title: String, _ symbol: String, _ at: Int64?) -> some View {
        Button {
            if let at { model.seek(item.start_tl_ns + at, done: true) }
        } label: {
            Image(systemName: symbol).frame(minWidth: 32, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(at == nil)
        .accessibilityLabel(title)
        .accessibilityIdentifier("\(id)-key-\(symbol == "chevron.left" ? "previous" : "next")")
    }
}
