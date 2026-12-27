import SwiftUI

/// The parts the Zoom and Draw panels share: when an item shows, and the list to pick one from.
struct ShowsRow: View {
    var title = "Shows"
    let span: (Int64, Int64)

    var body: some View {
        SizeSwitch {
            HStack {
                Text(title)
                Spacer()
                times
            }
        } narrow: {
            VStack(alignment: .leading) {
                Text(title)
                times
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var times: some View {
        Text("\(TimelineMath.formatTime(span.0)) – \(TimelineMath.formatTime(span.1))")
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }
}

struct RecordingSpanList<T: RecordingSpan>: View {
    let model: EditorModel
    let items: [T]
    let kind: TimelineItemKind
    let label: (T) -> String
    let symbol: (T) -> String

    var body: some View {
        if !items.isEmpty {
            PanelHeading("On the Timeline")
            ForEach(Array(items.sorted { $0.start_rec_ns < $1.start_rec_ns }.enumerated()), id: \.element.id)
            {
                i, item in
                let at = model.doc.flatMap { RecordingSpans.first(item, doc: $0) }.map {
                    TimelineMath.formatTime($0.0)
                }
                Button {
                    model.selection = [TimelineItemRef(kind: kind, id: item.id)]
                } label: {
                    HStack {
                        Image(systemName: symbol(item)).accessibilityHidden(true)
                        Text(label(item))
                        Spacer()
                        Text(at ?? "Not on the timeline")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label(item)), \(at.map { "at \($0)" } ?? "not on the timeline")")
                .accessibilityHint("Selects it")
                .accessibilityIdentifier("\(kind.rawValue)-row-\(i)")
                Divider()
            }
        }
    }
}

struct PanelNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
