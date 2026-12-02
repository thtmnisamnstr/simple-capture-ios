import SwiftUI

/// A labelled slider for a document value. While the finger is down it shows its own value (the
/// document catches up a moment later); every change goes to `onChange`, and `onEnd` runs when the
/// finger lifts, where the caller seals the undo step. The title sits above the slider so it
/// never clips at the largest text sizes.
struct EditSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    /// What VoiceOver and the trailing label say for a value.
    var format: (Double) -> String = { String(format: "%.2f", $0) }
    var minLabel: String? = nil
    var maxLabel: String? = nil
    var id: String
    var onChange: (Double) -> Void
    var onEnd: () -> Void

    @State private var draft: Double?

    var body: some View {
        let shown = draft ?? value
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                Spacer(minLength: 8)
                Text(format(shown))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
            HStack(spacing: 8) {
                if let minLabel {
                    Text(minLabel).font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                slider(shown)
                if let maxLabel {
                    Text(maxLabel).font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder private func slider(_ shown: Double) -> some View {
        let binding = Binding(
            get: { shown },
            set: { v in
                draft = v
                onChange(v)
            })
        Group {
            if let step {
                Slider(value: binding, in: range, step: step) {
                    Text(title)
                } onEditingChanged: {
                    ended($0)
                }
            } else {
                Slider(value: binding, in: range) {
                    Text(title)
                } onEditingChanged: {
                    ended($0)
                }
            }
        }
        .frame(minHeight: 44)
        .accessibilityLabel(title)
        .accessibilityValue(format(shown))
        .accessibilityIdentifier(id)
    }

    private func ended(_ editing: Bool) {
        guard !editing else { return }
        draft = nil
        onEnd()
    }
}

/// A grid of choice buttons, the chosen one filled (and marked selected for VoiceOver).
struct ChoiceGrid<Item: Hashable>: View {
    let items: [Item]
    var minWidth: CGFloat = 72
    let label: (Item) -> String
    var spoken: ((Item) -> String)? = nil
    let isOn: (Item) -> Bool
    let id: (Item) -> String
    let pick: (Item) -> Void

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: minWidth), spacing: 8)], alignment: .leading, spacing: 8
        ) {
            ForEach(items, id: \.self) { item in
                let on = isOn(item)
                Button {
                    pick(item)
                } label: {
                    Text(label(item))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(on ? AnyButtonStyle(.borderedProminent) : AnyButtonStyle(.bordered))
                .accessibilityLabel(spoken?(item) ?? label(item))
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier(id(item))
            }
        }
    }
}

/// A panel section heading.
struct PanelHeading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.headline)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }
}
