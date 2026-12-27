import SwiftUI

/// A part of a panel that opens and closes (desktop Section.svelte), with what it is set to beside
/// its name.
struct PanelSection<Content: View>: View {
    let title: String
    var summary = ""
    let id: String
    @ViewBuilder var content: () -> Content
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                open.toggle()
            } label: {
                HStack(spacing: 8) {
                    SizeSwitch {
                        HStack {
                            Text(title).font(.headline)
                            Spacer(minLength: 8)
                            Text(summary).foregroundStyle(.secondary)
                        }
                    } narrow: {
                        VStack(alignment: .leading) {
                            Text(title).font(.headline)
                            if !summary.isEmpty { Text(summary).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(
                [summary, open ? "Open" : "Closed"].filter { !$0.isEmpty }.joined(separator: ", ")
            )
            .accessibilityAddTraits([.isButton, .isHeader])
            .accessibilityIdentifier("section-\(id)")
            if open { content() }
            Divider()
        }
    }
}

/// A wide bordered button of a panel.
struct PanelButton: View {
    let title: String
    var symbol: String?
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier(id)
    }
}
