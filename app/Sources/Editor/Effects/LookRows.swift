import SwiftUI

nonisolated extension Look {
    struct Adjustment: Identifiable, Sendable {
        let id: String
        let title: String
        let key: WritableKeyPath<Look, Double> & Sendable
        var least = -1.0
    }

    static let adjustments = [
        Adjustment(id: "brightness", title: "Brightness", key: \.brightness),
        Adjustment(id: "contrast", title: "Contrast", key: \.contrast),
        Adjustment(id: "saturation", title: "Colour", key: \.saturation),
        Adjustment(id: "warmth", title: "Warmth", key: \.warmth),
        Adjustment(id: "tint", title: "Tint", key: \.tint),
        Adjustment(id: "highlights", title: "Highlights", key: \.highlights),
        Adjustment(id: "shadows", title: "Shadows", key: \.shadows),
        Adjustment(id: "fade", title: "Fade", key: \.fade, least: 0),
        Adjustment(id: "vignette", title: "Dark edges", key: \.vignette, least: 0),
    ]

    private var isAdjusted: Bool { Self.adjustments.contains { self[keyPath: $0.key] != 0 } }

    /// `look` changed by `f`; nil once nothing is changed.
    static func changed(_ look: Look?, _ f: (inout Look) -> Void) -> Look? {
        var next = look ?? Look()
        f(&next)
        return next.filter != nil || next.isAdjusted ? next : nil
    }

    static func name(_ look: Look?, filters: [NamedEffect]) -> String {
        guard let look else { return "As recorded" }
        guard let id = look.filter else { return "Adjusted" }
        let name = EffectLists.name(id, in: filters) ?? "From a newer version"
        return look.isAdjusted ? "\(name), adjusted" : name
    }
}

/// Filters and colour of clips, the camera or a video over the video (desktop LookRows.svelte).
struct LookRows: View {
    let model: EditorModel
    let look: Look?
    let source: EffectStore.LookSource?
    let id: String
    /// A change, as one of the newest look.
    let onChange: (_ coalesce: String?, _ change: @escaping (Look?) -> Look?) -> Void
    let onEnd: () -> Void
    var onAll: (() -> Void)?

    private var store: EffectStore { .of(model) }

    var body: some View {
        let filters = store.lists.filters
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    tile(0, nil, "None")
                    ForEach(Array(filters.enumerated()), id: \.element.id) { i, f in
                        tile(i + 1, f.id, f.name)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("\(id)-filters")
            if let error = store.error { PanelNote(error) }
            if let f = look?.filter {
                if !filters.isEmpty, EffectLists.name(f, in: filters) == nil {
                    PanelNote("This filter is from a newer version. It is kept, but doesn't show here.")
                }
                slider("strength", "Filter strength", \.strength, 0...1, signed: false)
            }
            ForEach(Look.adjustments) { a in
                slider(a.id, a.title, a.key, a.least...1, signed: a.least < 0)
            }
            AdaptiveStack {
                PanelButton(title: "Reset", id: "\(id)-reset") { onChange(nil) { _ in nil } }
                    .disabled(look == nil)
                if let onAll { PanelButton(title: "Use on All Clips", id: "\(id)-all", action: onAll) }
            }
        }
        .task { await store.loadLists() }
        .task(id: source) {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { await store.loadStrip(source) }
        }
    }

    private func slider(
        _ key: String, _ title: String, _ path: WritableKeyPath<Look, Double> & Sendable,
        _ range: ClosedRange<Double>, signed: Bool
    ) -> some View {
        EditSlider(
            title: title, value: (look ?? Look())[keyPath: path], range: range, step: 0.01,
            format: { v in
                let n = Int((v * 100).rounded())
                return "\(signed && n > 0 ? "+" : "")\(n)".replacingOccurrences(of: "-", with: "−")
            }, id: "\(id)-\(key)",
            onChange: { v in onChange(key) { Look.changed($0) { $0[keyPath: path] = v } } }, onEnd: onEnd)
    }

    private func tile(_ i: Int, _ filter: String?, _ name: String) -> some View {
        let on = look?.filter == filter
        let cells = store.strip.flatMap { $0.source == source ? $0.cells : nil } ?? []
        return Button {
            onChange(nil) {
                Look.changed($0) {
                    $0.filter = filter
                    $0.strength = 1
                }
            }
        } label: {
            VStack(spacing: 4) {
                Group {
                    if cells.indices.contains(i) {
                        Image(uiImage: cells[i]).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(Color(.tertiarySystemFill))
                    }
                }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(on ? Color.accentColor : .clear, lineWidth: 3)
                }
                Text(name)
                    .font(.caption)
                    .fontWeight(on ? .semibold : .regular)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(filter == nil ? "No filter" : "Filter \(name)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("\(id)-filter-\(filter ?? "none")")
    }
}
