import SwiftUI

/// Ready-made looks for the captions (desktop CaptionsPanel.svelte, ADR-132). New captions take the
/// chosen one, and those that are there change with it.
struct CaptionLookGrid: View {
    let model: EditorModel
    @State private var stream: EditStream
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    init(model: EditorModel) {
        self.model = model
        _stream = State(initialValue: EditStream(model: model))
    }

    static let plain = "classic"

    /// `own` for one taken from a caption that was styled by hand.
    private var chosen: String {
        guard let look = model.doc?.output.captions?.look else { return Self.plain }
        return look.id ?? "own"
    }

    var body: some View {
        let store = EffectStore.of(model)
        VStack(alignment: .leading, spacing: 8) {
            PanelHeading("Look")
            EqualColumns(minWidth: 104 * textScale) {
                ForEach(store.lists.caption_looks) { look in
                    let on = chosen == look.id
                    Button {
                        stream.push(.setCaptionLook(id: look.id))
                    } label: {
                        VStack(spacing: 4) {
                            CaptionLookSample(style: look.style)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 8))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(
                                            on ? Color.accentColor : .white.opacity(0.12),
                                            lineWidth: on ? 3 : 1)
                                }
                            Text(look.name)
                                .font(.footnote)
                                .fontWeight(on ? .semibold : .regular)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Look \(look.name)")
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("captions-look-\(look.id)")
                }
            }
            if let error = store.error { PanelNote(error) }
            PanelNote(
                chosen == "own"
                    ? "Every caption has the style of one you changed."
                    : "To make your own, select a caption, change it under Text and use it for all captions.")
        }
        .task {
            BundledFonts.registerOnce()
            await store.loadLists()
        }
    }
}

/// Two words in the look, the second being said.
private struct CaptionLookSample: View {
    let style: TextStyle

    var body: some View {
        HStack(spacing: 5) {
            word("Say it", spoken: nil)
            word("word", spoken: style.spoken)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background {
            if let b = style.background {
                RoundedRectangle(cornerRadius: 4).fill(Color(rgba: b.color))
            }
        }
        .shadow(color: shade, radius: style.glow == nil ? 1 : 4, y: style.glow == nil ? 1 : 0)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .padding(4)
    }

    private var shade: Color {
        if let glow = style.glow { return Color(rgba: glow.color) }
        if let o = style.outline { return Color(rgba: o.color) }
        return style.shadow.map { Color(rgba: $0.color) } ?? .clear
    }

    private func word(_ text: String, spoken: SpokenWord?) -> some View {
        let kind = spoken?.kind
        let own = style.fill.color
        let color =
            switch kind {
            case nil, "alone": own
            case "box": spoken?.ink ?? own
            default: spoken?.color ?? own
            }
        return Text(style.uppercase ? text.uppercased() : text)
            .font(.custom(style.font_family, size: 15, relativeTo: .body).weight(cssFontWeight(style.weight)))
            .foregroundStyle(Color(rgba: color))
            .padding(.horizontal, kind == "box" ? 3 : 0)
            .background {
                if kind == "box", let spoken {
                    RoundedRectangle(cornerRadius: 3).fill(Color(rgba: spoken.color))
                }
            }
            .scaleEffect(kind == "grow" ? 1.15 : 1)
    }
}
