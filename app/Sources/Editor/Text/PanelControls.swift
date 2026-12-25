import SwiftUI
import UIKit

/// Buttons for one choice out of a few, side by side when they fit and stacked when they do
/// not (the largest text sizes). The chosen one is filled and has the Selected trait.
struct ChoiceRow<T: Hashable>: View {
    let title: String
    let choices: [(value: T, label: String)]
    let selected: T?
    let id: (T) -> String
    let onPick: @MainActor (T) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !title.isEmpty {
                Text(title).accessibilityHidden(true)
            }
            AdaptiveStack { buttons }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    @ViewBuilder private var buttons: some View {
        ForEach(choices, id: \.value) { c in
            let on = c.value == selected
            Button {
                onPick(c.value)
            } label: {
                Text(c.label)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 44, minHeight: 32)
            }
            .buttonStyle(on ? AnyButtonStyle(.borderedProminent) : AnyButtonStyle(.bordered))
            .tint(on ? Color.accentFill : Color.accentColor)
            .frame(minHeight: 44)
            .accessibilityLabel(title.isEmpty ? c.label : "\(title): \(c.label)")
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier(id(c.value))
        }
    }
}

/// A row of colour swatches; the chosen one carries a check mark (not colour alone).
struct SwatchGrid: View {
    let title: String
    let colors: [String]
    let selectedHex: String?
    let idPrefix: String
    let onPick: @MainActor (String) -> Void

    var body: some View {
        EqualColumns(minWidth: 44, maxWidth: 52, spacing: 6) {
            ForEach(colors, id: \.self) { hex in
                let on = hex == selectedHex
                Button {
                    onPick(hex)
                } label: {
                    Circle()
                        .fill(Color(rgba: TextStyling.hexToRgba(hex)))
                        .overlay(Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 1))
                        .overlay {
                            if on {
                                Image(systemName: "checkmark")
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(contrast(hex))
                            }
                        }
                        .padding(5)
                        .overlay(Circle().strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title) \(TextStyling.colorName(hex))")
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("\(idPrefix)-\(hex.dropFirst())")
            }
        }
    }

    private func contrast(_ hex: String) -> Color {
        let c = TextStyling.hexToRgba(hex)
        return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b > 0.6 ? .black : .white
    }
}

/// The system colour picker (it has its own eyedropper, which stands in for the desktop's
/// screen colour picker) bound to an engine colour.
struct ColorWell: View {
    let title: String
    let color: Rgba
    let id: String
    let onChange: @MainActor (Rgba) -> Void

    var body: some View {
        ColorPicker(
            selection: Binding(
                get: { Color(rgba: color) }, set: { onChange(Rgba(color: $0, alpha: color.a)) }),
            supportsOpacity: false
        ) {
            Text(title)
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier(id)
    }
}

/// A switch that turns an effect on or off, with its controls under it while on.
struct EffectSection<Content: View>: View {
    let title: String
    let isOn: Bool
    let id: String
    let onToggle: @MainActor (Bool) -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { isOn }, set: { onToggle($0) })) { Text(title) }
                .frame(minHeight: 44)
                .accessibilityIdentifier(id)
            if isOn {
                content()
                    .padding(.leading, 12)
            }
        }
    }
}

/// A section heading in a tool panel.
struct PanelHeading: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.headline)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A title and a menu picker, side by side or stacked at large sizes.
struct MenuRow<T: Hashable>: View {
    let title: String
    let selection: T
    let choices: [(value: T, label: String)]
    let id: String
    let onPick: @MainActor (T) -> Void

    var body: some View {
        SizeSwitch {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                picker
            }
        } narrow: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                picker
            }
        }
        .frame(minHeight: 44)
    }

    private var picker: some View {
        Picker(title, selection: Binding(get: { selection }, set: onPick)) {
            ForEach(choices, id: \.value) { c in Text(c.label).tag(c.value) }
        }
        .pickerStyle(.menu)
        .frame(minHeight: 44)
        .accessibilityIdentifier(id)
    }
}

extension Color {
    init(rgba c: Rgba) {
        self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
    }
}

extension Rgba {
    /// A SwiftUI colour in sRGB, clamped to 0…1, with the given alpha.
    init(color: Color, alpha: Double) {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func c(_ v: CGFloat) -> Double { (min(max(Double(v), 0), 1) * 10000).rounded() / 10000 }
        self.init(c(r), c(g), c(b), alpha)
    }
}

/// Side by side at ordinary text sizes, stacked at the accessibility sizes. Chosen from the
/// text size rather than by measuring, so no candidate layout is ever drawn truncated.
struct AdaptiveStack<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: spacing) { content() }
        } else {
            HStack(spacing: spacing) { content() }
        }
    }
}

extension Color {
    /// Red text for destructive bordered buttons: the system red on the button's light red fill
    /// is under 4.5:1 (accessibility audit); this one is over it in light and dark.
    static let destructiveLabel = Color(
        uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 1, green: 0.47, blue: 0.45, alpha: 1)
                : UIColor(red: 0.66, green: 0.06, blue: 0.06, alpha: 1)
        })
}

/// `wide` at ordinary text sizes, `narrow` at the accessibility sizes (see `AdaptiveStack`).
struct SizeSwitch<Wide: View, Narrow: View>: View {
    @ViewBuilder var wide: () -> Wide
    @ViewBuilder var narrow: () -> Narrow
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize { narrow() } else { wide() }
    }
}
