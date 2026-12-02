import Foundation

/// The text item model of the desktop editor as pure functions: defaults, presets, the
/// animation lists the text engine knows and every style change the text panel makes, ported
/// from engine/ui/src/lib/text.ts and components/editor/TextInspector.svelte. Each function
/// returns the next `TextItem` or `TextStyle`; `TextEdits` turns those into `EditOp`s.
nonisolated enum TextStyling {
    static let defaultTextNs: Int64 = 3_000_000_000

    static let white = Rgba(1, 1, 1, 1)
    static let black = Rgba(0, 0, 0, 1)

    /// `[kind, label]` lists (text.ts `IN_ANIMS`, `OUT_ANIMS`, `EMPHASIS`, `EASINGS`, `WEIGHTS`).
    static let inAnims: [(kind: String, label: String)] = [
        ("fade", "Fade"),
        ("pop", "Pop"),
        ("slide_up", "Slide up"),
        ("slide_down", "Slide down"),
        ("slide_left", "Slide from left"),
        ("slide_right", "Slide from right"),
        ("typewriter", "Typewriter"),
        ("words", "Word by word"),
        ("bounce", "Bounce"),
    ]
    static let outAnims: [(kind: String, label: String)] = [
        ("fade", "Fade"),
        ("pop", "Pop"),
        ("slide_up", "Slide up"),
        ("slide_down", "Slide down"),
        ("slide_left", "Slide left"),
        ("slide_right", "Slide right"),
    ]
    static let emphases: [(kind: EmphasisKind, label: String)] = [
        (.pulse, "Pulse"),
        (.wiggle, "Wiggle"),
        (.float, "Float"),
    ]
    static let easings: [(kind: String, label: String)] = [
        ("ease_out", "Ease out"),
        ("ease_in_out", "Ease in and out"),
        ("ease_in", "Ease in"),
        ("linear", "Linear"),
        ("back", "Overshoot"),
    ]
    static let weights: [(weight: Int, label: String)] = [
        (100, "Thin"),
        (200, "Extra Light"),
        (300, "Light"),
        (400, "Regular"),
        (500, "Medium"),
        (600, "Semibold"),
        (700, "Bold"),
        (800, "Heavy"),
        (900, "Black"),
    ]

    /// The solid colours of the desktop's `SOLID_PALETTE` (engine/ui/src/lib/backgrounds.ts).
    static let solidPalette = [
        "#121214", "#ffffff", "#1f2937", "#2563eb", "#7c3aed", "#db2777", "#ea580c", "#16a34a", "#f5f0e6",
    ]
    /// Text colour swatches (the palette plus yellow, pink and green).
    static let textSwatches = solidPalette + ["#ffd60a", "#ff2d55", "#32d74b"]
    /// Background box swatches (black and white first).
    static let backgroundSwatches =
        ["#000000", "#ffffff"] + solidPalette.filter { $0 != "#000000" && $0 != "#ffffff" } + ["#ffd60a"]

    static let defaultShadow = TextShadow(
        blur_1080: 6, offset_1080: PointF(x: 0, y: 3), color: Rgba(0, 0, 0, 0.45))

    static func defaultStyle() -> TextStyle {
        TextStyle(
            font_family: "Inter", size_1080: 72, weight: 800, italic: false, uppercase: false, align: .center,
            line_height: 1.15, letter_spacing: 0, opacity: 1, fill: .solid(white), outline: nil,
            shadow: defaultShadow, glow: nil, background: nil)
    }

    /// A new item `defaultTextNs` long from `start` (text.ts `newTextItem`).
    static func newItem(id: String, start: Int64, style: TextStyle? = nil) -> TextItem {
        TextItem(
            id: id, start_tl_ns: start, end_tl_ns: start + defaultTextNs, layer: 0, content: "Your text",
            style: style ?? defaultStyle(),
            transform: TextTransform(center_norm: PointF(x: 0.5, y: 0.78), scale: 1, rotation_deg: 0),
            anim: TextAnim(
                in_: Anim(kind: "pop", duration_s: 0.35, easing: "ease_out"),
                out: Anim(kind: "fade", duration_s: 0.25, easing: "ease_out")))
    }

    /// Text added at the playhead (desktop `addText`): it starts at the playhead, or 0.1 s
    /// before the end, and runs three seconds or to the end of the timeline.
    static func itemForAdding(id: String, playheadNs: Int64, durationNs: Int64, style: TextStyle?) -> TextItem
    {
        let at = min(max(0, playheadNs), max(0, durationNs - 100_000_000))
        var item = newItem(id: id, start: at, style: style)
        item.end_tl_ns = min(item.end_tl_ns, max(durationNs, at + 100_000_000))
        return item
    }

    // MARK: Presets

    nonisolated struct Preset: Sendable {
        var name: String
        var apply: @Sendable (inout TextStyle) -> Void
        var anim: TextAnim?
        /// How the preset's button draws its name.
        var swatch: Swatch

        nonisolated struct Swatch: Sendable {
            var family: String
            var weight: Int
            var italic = false
            var color: String
            var background: String?
            var outline: String?
            var glow: String?
        }
    }

    /// The desktop's `PRESETS`. Each sets the keys its desktop `style` object names and keeps
    /// the rest of the style.
    static let presets: [Preset] = [
        Preset(
            name: "Classic",
            apply: {
                $0.font_family = "Inter"
                $0.weight = 800
                $0.fill = .solid(white)
                $0.shadow = defaultShadow
                $0.outline = nil
                $0.glow = nil
                $0.background = nil
                $0.uppercase = false
            }, swatch: .init(family: "Inter", weight: 800, color: "#ffffff")),
        Preset(
            name: "Outline",
            apply: {
                $0.font_family = "Montserrat"
                $0.weight = 900
                $0.fill = .solid(white)
                $0.outline = TextOutline(width_1080: 6, color: black)
                $0.shadow = nil
                $0.glow = nil
                $0.background = nil
            }, swatch: .init(family: "Montserrat", weight: 900, color: "#ffffff", outline: "#000000")),
        Preset(
            name: "Box",
            apply: {
                $0.font_family = "Inter"
                $0.weight = 700
                $0.fill = .solid(black)
                $0.outline = nil
                $0.shadow = nil
                $0.glow = nil
                $0.background = TextBackground(
                    kind: .merged, color: white, radius_1080: 16, padding_1080: PointF(x: 22, y: 6))
            }, swatch: .init(family: "Inter", weight: 700, color: "#000000", background: "#ffffff")),
        Preset(
            name: "Inverted",
            apply: {
                $0.font_family = "Inter"
                $0.weight = 800
                $0.fill = .solid(white)
                $0.outline = nil
                $0.shadow = nil
                $0.glow = nil
                $0.background = TextBackground(
                    kind: .merged, color: Rgba(1, 0.18, 0.33, 1), radius_1080: 16,
                    padding_1080: PointF(x: 22, y: 6))
            }, swatch: .init(family: "Inter", weight: 800, color: "#ffffff", background: "#ff2d55")),
        Preset(
            name: "Neon",
            apply: {
                $0.font_family = "Tilt Neon"
                $0.weight = 400
                $0.fill = .solid(Rgba(1, 0.36, 0.85, 1))
                $0.glow = TextGlow(radius_1080: 14, color: Rgba(1, 0.36, 0.85, 1))
                $0.outline = nil
                $0.shadow = nil
                $0.background = nil
            }, swatch: .init(family: "Tilt Neon", weight: 400, color: "#ff5cd9", glow: "#ff5cd9")),
        Preset(
            name: "Headline",
            apply: {
                $0.font_family = "Bebas Neue"
                $0.weight = 400
                $0.size_1080 = 110
                $0.uppercase = true
                $0.fill = .solid(white)
                $0.shadow = defaultShadow
                $0.outline = nil
                $0.glow = nil
                $0.background = nil
            }, swatch: .init(family: "Bebas Neue", weight: 400, color: "#ffffff")),
        Preset(
            name: "Typewriter",
            apply: {
                $0.font_family = "Courier Prime"
                $0.weight = 700
                $0.fill = .solid(white)
                $0.shadow = nil
                $0.outline = nil
                $0.glow = nil
                $0.background = TextBackground(
                    kind: .perLine, color: Rgba(0, 0, 0, 0.7), radius_1080: 6,
                    padding_1080: PointF(x: 14, y: 4))
            },
            anim: TextAnim(
                in_: Anim(kind: "typewriter", duration_s: 1.2, easing: "linear"),
                out: Anim(kind: "fade", duration_s: 0.25, easing: "ease_out")),
            swatch: .init(family: "Courier Prime", weight: 700, color: "#ffffff", background: "#000000")),
        Preset(
            name: "Handwritten",
            apply: {
                $0.font_family = "Caveat"
                $0.weight = 700
                $0.size_1080 = 90
                $0.fill = .solid(Rgba(1, 0.84, 0.04, 1))
                $0.shadow = defaultShadow
                $0.outline = nil
                $0.glow = nil
                $0.background = nil
            }, swatch: .init(family: "Caveat", weight: 700, color: "#ffd60a")),
        Preset(
            name: "Elegant",
            apply: {
                $0.font_family = "Playfair Display"
                $0.weight = 700
                $0.italic = true
                $0.fill = .solid(white)
                $0.shadow = defaultShadow
                $0.outline = nil
                $0.glow = nil
                $0.background = nil
            }, swatch: .init(family: "Playfair Display", weight: 700, italic: true, color: "#ffffff")),
        Preset(
            name: "Marker",
            apply: {
                $0.font_family = "Sedgwick Ave Display"
                $0.weight = 400
                $0.fill = .solid(Rgba(1, 0.84, 0.04, 1))
                $0.outline = TextOutline(width_1080: 4, color: black)
                $0.shadow = nil
                $0.glow = nil
                $0.background = nil
            },
            swatch: .init(family: "Sedgwick Ave Display", weight: 400, color: "#ffd60a", outline: "#000000")),
    ]

    /// The item with a preset's style (and its animations, when it has them).
    static func applyPreset(_ item: TextItem, _ p: Preset) -> TextItem {
        var next = item
        p.apply(&next.style)
        if let a = p.anim { next.anim = a }
        return next
    }

    // MARK: Fonts and weights

    static func font(named family: String, in fonts: [FontInfo]) -> FontInfo? {
        fonts.first { $0.name.lowercased() == family.lowercased() }
    }

    /// The weights the panel offers for a family: its range when variable, its static weights
    /// otherwise, every weight for a family the phone does not have.
    static func weightChoices(for font: FontInfo?) -> [(weight: Int, label: String)] {
        guard let f = font else { return weights }
        return weights.filter { w in
            f.variable
                ? w.weight >= (f.weights.first ?? 100) && w.weight <= (f.weights.last ?? 900)
                : f.static_weights.contains(w.weight)
        }
    }

    /// A new family (desktop `setFamily`): the weight is clamped to what it has, and italic is
    /// turned off when the family has none.
    static func setFamily(_ style: TextStyle, _ name: String, fonts: [FontInfo]) -> TextStyle {
        var s = style
        let f = fonts.first { $0.name == name }
        if let f {
            if f.variable {
                s.weight = min(max(style.weight, f.weights.first ?? 100), f.weights.last ?? 900)
            } else if !f.static_weights.contains(style.weight) {
                s.weight = f.default_weight
            }
            if !f.italic { s.italic = false }
        }
        s.font_family = name
        return s
    }

    // MARK: Colour

    static func fillColor(_ f: TextFill) -> Rgba { f.color }

    /// The fill colour, or the gradient's first stop (desktop `setColor`).
    static func setColor(_ style: TextStyle, _ c: Rgba) -> TextStyle {
        var s = style
        switch style.fill {
        case .solid: s.fill = .solid(c)
        case .linear(var l):
            l.stops = [c, l.stops.count > 1 ? l.stops[1] : c]
            s.fill = .linear(l)
        }
        return s
    }

    static let gradientEnd = Rgba(0.04, 0.52, 1, 1)

    /// Gradient on (from the fill colour to blue, at 0°) or off (the first colour, solid).
    static func setGradient(_ style: TextStyle, _ on: Bool) -> TextStyle {
        var s = style
        let c = style.fill.color
        s.fill = on ? .linear(TextLinearFill(stops: [c, gradientEnd], angle_deg: 0)) : .solid(c)
        return s
    }

    static func setGradientEnd(_ style: TextStyle, _ c: Rgba) -> TextStyle {
        guard case .linear(var l) = style.fill else { return style }
        var s = style
        l.stops = [l.stops.first ?? c, c]
        s.fill = .linear(l)
        return s
    }

    static func setGradientAngle(_ style: TextStyle, _ deg: Double) -> TextStyle {
        guard case .linear(var l) = style.fill else { return style }
        var s = style
        l.angle_deg = deg
        s.fill = .linear(l)
        return s
    }

    // MARK: Effects

    static func setOutline(_ style: TextStyle, _ on: Bool) -> TextStyle {
        var s = style
        s.outline = on ? TextOutline(width_1080: 5, color: black) : nil
        return s
    }

    static func setShadow(_ style: TextStyle, _ on: Bool) -> TextStyle {
        var s = style
        s.shadow =
            on ? TextShadow(blur_1080: 6, offset_1080: PointF(x: 0, y: 3), color: Rgba(0, 0, 0, 0.5)) : nil
        return s
    }

    /// The glow starts in the fill colour.
    static func setGlow(_ style: TextStyle, _ on: Bool) -> TextStyle {
        var s = style
        s.glow = on ? TextGlow(radius_1080: 14, color: style.fill.color) : nil
        return s
    }

    /// The shadow's new colour keeps the shadow's own opacity.
    static func setShadowColor(_ style: TextStyle, _ c: Rgba) -> TextStyle {
        guard var sh = style.shadow else { return style }
        var s = style
        sh.color = Rgba(c.r, c.g, c.b, sh.color.a)
        s.shadow = sh
        return s
    }

    // MARK: Background box

    /// The box choice the panel shows: none, per line or merged (an `inverted` box is merged).
    enum BoxChoice: String, CaseIterable, Sendable {
        case none
        case perLine
        case merged

        var label: String {
            switch self {
            case .none: "None"
            case .perLine: "Lines"
            case .merged: "Merged"
            }
        }
    }

    static func boxChoice(_ style: TextStyle) -> BoxChoice {
        switch style.background?.kind {
        case nil: .none
        case .perLine: .perLine
        case .merged, .inverted: .merged
        }
    }

    /// A box kind keeps the box's colour, corners and padding (or starts dark, 14 corners).
    static func setBox(_ style: TextStyle, _ choice: BoxChoice) -> TextStyle {
        var s = style
        let b = style.background
        switch choice {
        case .none:
            s.background = nil
        case .perLine, .merged:
            s.background = TextBackground(
                kind: choice == .perLine ? .perLine : .merged, color: b?.color ?? Rgba(0, 0, 0, 0.75),
                radius_1080: b?.radius_1080 ?? 14, padding_1080: b?.padding_1080 ?? PointF(x: 20, y: 6))
        }
        return s
    }

    /// The box's new colour keeps the box's own opacity.
    static func setBoxColor(_ style: TextStyle, _ c: Rgba) -> TextStyle {
        guard var b = style.background else { return style }
        var s = style
        b.color = Rgba(c.r, c.g, c.b, b.color.a)
        s.background = b
        return s
    }

    static func setBoxOpacity(_ style: TextStyle, _ a: Double) -> TextStyle {
        guard var b = style.background else { return style }
        var s = style
        b.color.a = a
        s.background = b
        return s
    }

    // MARK: Animation

    enum AnimSlot: String, Sendable {
        case `in`
        case out

        var label: String { self == .in ? "In" : "Out" }
        var choices: [(kind: String, label: String)] {
            self == .in ? TextStyling.inAnims : TextStyling.outAnims
        }
    }

    static func anim(_ a: TextAnim, _ slot: AnimSlot) -> Anim? { slot == .in ? a.in_ : a.out }

    /// Picks an animation (nil: none), keeping the slot's duration and easing (desktop `setAnim`;
    /// a new typewriter runs 1.2 s, anything else 0.35 s).
    static func setAnim(_ item: TextItem, _ slot: AnimSlot, kind: String?) -> TextItem {
        var next = item
        let cur = anim(item.anim, slot)
        let a = kind.map {
            Anim(
                kind: $0, duration_s: cur?.duration_s ?? ($0 == "typewriter" ? 1.2 : 0.35),
                easing: cur?.easing ?? "ease_out")
        }
        if slot == .in { next.anim.in_ = a } else { next.anim.out = a }
        return next
    }

    static func patchAnim(_ item: TextItem, _ slot: AnimSlot, duration: Double? = nil, easing: String? = nil)
        -> TextItem
    {
        guard var a = anim(item.anim, slot) else { return item }
        if let duration { a.duration_s = duration }
        if let easing { a.easing = easing }
        var next = item
        if slot == .in { next.anim.in_ = a } else { next.anim.out = a }
        return next
    }

    static func setEmphasis(_ item: TextItem, _ kind: EmphasisKind?) -> TextItem {
        var next = item
        next.anim.emphasis = kind.map { Emphasis(kind: $0, period_s: item.anim.emphasis?.period_s ?? 1.2) }
        return next
    }

    /// Seconds the item shows.
    static func lengthS(_ item: TextItem) -> Double {
        max(0, Double(item.end_tl_ns - item.start_tl_ns) / 1e9)
    }

    /// Seconds the in and out animations run on an item `lenS` long (sc_text::anim::durations_ns).
    static func animDurations(_ a: TextAnim, lenS: Double) -> (in: Double, out: Double) {
        let i = a.in_.map { max($0.duration_s, 0.01) } ?? 0
        let o = a.out.map { max($0.duration_s, 0.01) } ?? 0
        let k = i + o > lenS && lenS > 0 ? lenS / (i + o) : 1
        return (i * k, o * k)
    }

    /// When in and out together are longer than the item, the times they share it in.
    static func sharedAnim(_ item: TextItem) -> (in: Double, out: Double)? {
        let len = lengthS(item)
        guard let i = item.anim.in_, let o = item.anim.out, i.duration_s + o.duration_s > len else {
            return nil
        }
        return animDurations(item.anim, lenS: len)
    }

    // MARK: Position and layers

    /// The panel's Top, Middle and Bottom places.
    static let places: [(label: String, y: Double)] = [("Top", 0.18), ("Middle", 0.5), ("Bottom", 0.8)]

    static func setPlace(_ item: TextItem, x: Double, y: Double) -> TextItem {
        var next = item
        next.transform.center_norm = PointF(x: x, y: y)
        return next
    }

    /// The layer that draws `item` above (`dir` 1) or below (-1) every other text, or nil when
    /// it is the only text or already there (desktop `orderText`).
    static func layer(toward dir: Int, of item: TextItem, among all: [TextItem]) -> Int? {
        let others = all.filter { $0.id != item.id }.map(\.layer)
        guard let hi = others.max(), let lo = others.min() else { return nil }
        let layer = dir > 0 ? hi + 1 : lo - 1
        return layer == item.layer ? nil : layer
    }

    /// A copy right after the item, as long as it (desktop `duplicateText`).
    static func duplicate(_ item: TextItem, id: String) -> TextItem {
        var copy = item
        copy.id = id
        copy.caption = nil
        let len = item.end_tl_ns - item.start_tl_ns
        copy.start_tl_ns = item.end_tl_ns
        copy.end_tl_ns = item.end_tl_ns + len
        return copy
    }

    // MARK: Preview snapping (text.ts)

    /// Snaps an angle to 0°, ±15°, ±90° and 180° within `within` degrees.
    static func snapAngle(_ deg: Double, within: Double = 3) -> Double {
        let norm =
            (((deg + 180).truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
            - 180
        for t in [0.0, 15, -15, 90, -90, 180, -180] where abs(norm - t) <= within {
            return t == -180 ? 180 : t
        }
        return norm
    }

    /// Snaps a normalized position to the centre, thirds and 5% safe margins within `within`.
    static func snapPos(_ v: Double, within: Double) -> (v: Double, guide: Double?) {
        for g in [0.5, 1.0 / 3, 2.0 / 3, 0.05, 0.95] where abs(v - g) <= within { return (g, g) }
        return (v, nil)
    }

    // MARK: Colours as hex (backgrounds.ts)

    static func hexToRgba(_ hex: String) -> Rgba {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let n = UInt32(s, radix: 16) else { return Rgba(0, 0, 0, 1) }
        return Rgba(Double((n >> 16) & 255) / 255, Double((n >> 8) & 255) / 255, Double(n & 255) / 255, 1)
    }

    static func rgbaToHex(_ c: Rgba) -> String {
        func h(_ v: Double) -> String {
            let b = Int((min(max(v, 0), 1) * 255).rounded())
            return String(format: "%02x", b)
        }
        return "#\(h(c.r))\(h(c.g))\(h(c.b))"
    }

    /// Spoken names of the swatch colours (VoiceOver reads these instead of hex codes).
    static func colorName(_ hex: String) -> String {
        switch hex.lowercased() {
        case "#121214": "Near black"
        case "#000000": "Black"
        case "#ffffff": "White"
        case "#1f2937": "Slate"
        case "#2563eb": "Blue"
        case "#7c3aed": "Violet"
        case "#db2777": "Pink"
        case "#ea580c": "Orange"
        case "#16a34a": "Green"
        case "#f5f0e6": "Cream"
        case "#ffd60a": "Yellow"
        case "#ff2d55": "Red"
        case "#32d74b": "Bright green"
        default: hex
        }
    }
}
