import SwiftUI

/// What a sentence on the timeline says, word by word: put a word at the playhead, make the
/// sentence end there, change the text, make captions of it (desktop SpeechRows.svelte).
struct SpeechRows: View {
    let model: EditorModel
    let stream: EditStream
    let sound: Sound
    let speech: Speech
    @State private var chosen: Int?
    @State private var status: SpeechStatus?

    var body: some View {
        let words = SpeechText.words(speech, in: sound)
        let word = chosen.flatMap { words.indices.contains($0) ? words[$0] : nil }
        VStack(alignment: .leading, spacing: 8) {
            WordFlow(spacing: 0) {
                ForEach(words.indices, id: \.self) { i in wordButton(i, words[i].word) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("What is said")
            button(
                word.map { "Say “\($0.word.text)” at Playhead" } ?? "Say a Word at Playhead",
                "arrow.down.to.line", id: "sync"
            ) {
                guard let word else { return }
                stream.push(
                    .syncSound(id: sound.id, src_ns: word.cutNs, at_tl_ns: model.playheadNs))
            }
            .disabled(word == nil)
            .accessibilityHint(
                word == nil
                    ? "Choose a word first"
                    : "Moves the sentence so that this word is heard at the playhead")
            AdaptiveStack {
                button("Go to Word", "arrow.right.circle", id: "go") {
                    if let word {
                        model.seek(SpeechText.heardAt(sound, word.word.start_ns), done: true)
                    }
                }
                .disabled(word == nil)
                button("End at Playhead", "arrow.right.to.line", id: "fit") {
                    stream.push(.fitSound(id: sound.id, end_tl_ns: model.playheadNs))
                }
                .disabled(model.playheadNs <= sound.start_tl_ns)
                .accessibilityHint("Makes it faster or slower, so that it ends at the playhead")
            }
            button("Change Text or Voice…", "text.bubble", id: "change") {
                model.askForSpeech(track: sound.track_id)
            }
            .disabled(model.adding != nil)
            if let over = SpeechText.overrun(end: sound.endTlNs, total: model.durationNs) {
                PanelNote(over).accessibilityIdentifier("speech-overrun")
            }
            if let status, status.words > 0 { captions(status) }
        }
        .onChange(of: sound.id) { chosen = nil }
        .task(id: model.revision) {
            status = (try? await model.request("speech_status", as: SpeechStatus.self)) ?? status
        }
    }

    private func wordButton(_ i: Int, _ w: SpeechWord) -> some View {
        let spoken =
            model.playheadNs >= SpeechText.heardAt(sound, w.start_ns)
            && model.playheadNs < SpeechText.heardAt(sound, w.end_ns)
        return Button {
            chosen = chosen == i ? nil : i
        } label: {
            Text(w.text)
                .underline(spoken)
                .foregroundStyle(chosen == i ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 5)
                .padding(.vertical, 4)
                .background(
                    chosen == i ? AnyShapeStyle(Color.accentFill) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .frame(minWidth: 24, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(SpeechText.bare(w.text))
        .accessibilityValue(TimelineMath.formatTime(SpeechText.heardAt(sound, w.start_ns)))
        .accessibilityAddTraits(chosen == i ? .isSelected : [])
        .accessibilityIdentifier("speech-heard-\(i)")
    }

    @ViewBuilder private func captions(_ status: SpeechStatus) -> some View {
        PanelNote(SpeechText.captions(status)).accessibilityIdentifier("speech-captions-status")
        AdaptiveStack {
            if status.count == 0 || status.stale {
                button(
                    status.count == 0 ? "Make Captions" : "Update Captions", "captions.bubble", id: "caption"
                ) { Task { await model.captionSpeech(true) } }
            }
            if status.count > 0 {
                button("Remove Captions", "trash", id: "uncaption") {
                    Task { await model.captionSpeech(false) }
                }
            }
        }
    }

    private func button(_ title: String, _ symbol: String, id: String, _ action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("speech-\(id)")
    }
}

/// Words in reading order, as many to a line as fit.
struct WordFlow: Layout {
    var spacing: CGFloat

    private func places(_ subviews: Subviews, _ width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var (x, y, line, widest) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        for s in subviews {
            let size = s.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                (x, y, line) = (0, y + line + spacing, 0)
            }
            points.append(CGPoint(x: x, y: y))
            widest = max(widest, x + size.width)
            x += size.width + spacing
            line = max(line, size.height)
        }
        return (points, CGSize(width: min(widest, width), height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        places(subviews, proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (s, p) in zip(subviews, places(subviews, bounds.width).points) {
            s.place(
                at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y),
                proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}
