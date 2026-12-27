import SwiftUI

/// A labelled slider for a document value. While the finger is down it shows its own value (the
/// document catches up a moment later); every change goes to `onChange`. The title sits above the
/// slider so it never clips at the largest text sizes.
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
    /// Ends the undo step before a change.
    var onEnd: () -> Void = {}

    @State private var draft: Double?
    @State private var editing = false
    @State private var steps = SliderSteps()

    var body: some View {
        let shown = draft ?? value
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                    Spacer(minLength: 8)
                    Text(format(shown)).monospacedDigit().foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                    Text(format(shown)).monospacedDigit().foregroundStyle(.secondary)
                }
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

    /// The range to show, and whether there is anything to choose in it: a very short text leaves
    /// its duration less than one step, and SwiftUI stops the app on such a range.
    nonisolated static func track(_ range: ClosedRange<Double>, step: Double?) -> (
        range: ClosedRange<Double>, canChange: Bool
    ) {
        let low = range.lowerBound
        let least = step ?? 1e-9
        if range.upperBound - low >= least { return (range, true) }
        return (low...(low + 2 * least), false)
    }

    /// Where the filled part starts when a value goes both ways from 0.
    nonisolated static func middle(_ range: ClosedRange<Double>) -> Double? {
        range.lowerBound == -range.upperBound ? 0 : nil
    }

    /// `v` on the slider's steps. The slider isn't told about them: iOS draws a tick for each,
    /// which makes a grey line of a hundred.
    nonisolated static func snapped(_ v: Double, step: Double?, in range: ClosedRange<Double>) -> Double {
        guard let step, step > 0 else { return v }
        let n = ((v - range.lowerBound) / step).rounded()
        return min(range.lowerBound + n * step, range.upperBound)
    }

    private func slider(_ shown: Double) -> some View {
        let track = Self.track(range, step: step)
        let binding = Binding(
            get: { shown },
            set: { v in
                let v = Self.snapped(v, step: step, in: track.range)
                if editing, v == draft { return }
                if steps.change(dragging: editing) { onEnd() }
                if editing { draft = v }
                onChange(v)
            })
        return Slider(value: binding, in: track.range, neutralValue: Self.middle(track.range)) {
            Text(title)
        } onEditingChanged: {
            editingChanged($0)
        }
        .disabled(!track.canChange)
        .frame(minHeight: 44)
        .accessibilityLabel(title)
        .accessibilityValue(format(shown))
        .accessibilityIdentifier(id)
    }

    private func editingChanged(_ now: Bool) {
        if steps.change(dragging: editing) { onEnd() }
        editing = now
        if !now { draft = nil }
    }
}

/// Which of a slider's changes start an undo step: those after a pause. The end of a drag doesn't
/// tell: after a flick iOS reports each value the slider glides through as a drag of its own, and
/// a last value can come after the end.
nonisolated struct SliderSteps {
    static let pause: Duration = .milliseconds(500)
    private var last: ContinuousClock.Instant?

    /// `dragging`: the finger was already down, so however long it rested the step goes on.
    mutating func change(dragging: Bool, at now: ContinuousClock.Instant = .now) -> Bool {
        defer { last = now }
        guard !dragging, let last else { return !dragging }
        return now - last > Self.pause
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
    /// Wider columns as the text grows, so a label never breaks inside a word.
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    var body: some View {
        EqualColumns(minWidth: minWidth * textScale) {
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
                .tint(on ? Color.accentFill : Color.accentColor)
                .accessibilityLabel(spoken?(item) ?? label(item))
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier(id(item))
            }
        }
    }
}

/// Equal-width columns at least `minWidth` wide, as many as fit, rows as tall as their tallest
/// item. Unlike `LazyVGrid` every item exists at once, so VoiceOver and UI tests find the ones
/// scrolled out of view.
struct EqualColumns: Layout {
    var minWidth: CGFloat
    var maxWidth: CGFloat = .infinity
    var spacing: CGFloat = 8

    private func columns(_ width: CGFloat, _ count: Int) -> (Int, CGFloat) {
        let n = max(1, min(count, Int((width + spacing) / (minWidth + spacing))))
        return (n, min(max(0, (width - spacing * CGFloat(n - 1)) / CGFloat(n)), maxWidth))
    }

    private func rows(_ subviews: Subviews, _ n: Int, _ w: CGFloat) -> [CGFloat] {
        stride(from: 0, to: subviews.count, by: n).map { start in
            subviews[start..<min(start + n, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: w, height: nil)).height }.max() ?? 0
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minWidth * CGFloat(max(subviews.count, 1))
        let (n, w) = columns(width, subviews.count)
        let heights = rows(subviews, n, w)
        return CGSize(
            width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (n, w) = columns(bounds.width, subviews.count)
        let heights = rows(subviews, n, w)
        var y = bounds.minY
        for (r, h) in heights.enumerated() {
            for c in 0..<n {
                let i = r * n + c
                guard i < subviews.count else { break }
                subviews[i].place(
                    at: CGPoint(x: bounds.minX + CGFloat(c) * (w + spacing), y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: w, height: h))
            }
            y += h + spacing
        }
    }
}
