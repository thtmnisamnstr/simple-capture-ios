import Foundation

// Text items (sc_core::project::TextItem and friends), ported from engine/ui/src/lib/text.ts
// (`TextItemFull`, `TextStyle`, `TextAnim`, `FontInfo`), plus the caption key of docs/PLAN.md G.7.

nonisolated enum TextAlign: String, Codable, Hashable, Sendable, CaseIterable {
    case left
    case center
    case right
}

nonisolated struct TextLinearFill: Hashable, Sendable {
    /// Exactly two colours.
    var stops: [Rgba]
    var angle_deg: Double
    var extra: JSONObject = [:]
}

nonisolated extension TextLinearFill: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case stops, angle_deg }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stops = try c.decode([Rgba].self, forKey: .stops)
        guard stops.count == 2 else {
            throw DecodingError.dataCorruptedError(
                forKey: .stops, in: c, debugDescription: "a linear text fill has exactly two stops")
        }
        angle_deg = try c.decode(Double.self, forKey: .angle_deg)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "TextLinearFill")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(stops, forKey: .stops)
        try c.encode(angle_deg, forKey: .angle_deg)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// `{"solid": Rgba}` or `{"linear": {stops, angle_deg}}` (externally tagged).
nonisolated enum TextFill: Hashable, Sendable {
    case solid(Rgba)
    case linear(TextLinearFill)

    /// The colour to show for the fill in a swatch.
    var color: Rgba {
        switch self {
        case .solid(let c): c
        case .linear(let l): l.stops.first ?? Rgba(1, 1, 1, 1)
        }
    }
}

nonisolated extension TextFill: Codable {
    enum CodingKeys: String, CodingKey { case solid, linear }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try c.decodeIfPresent(Rgba.self, forKey: .solid) {
            self = .solid(v)
        } else if let v = try c.decodeIfPresent(TextLinearFill.self, forKey: .linear) {
            self = .linear(v)
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "a text fill is solid or linear"))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .solid(let v): try c.encode(v, forKey: .solid)
        case .linear(let v): try c.encode(v, forKey: .linear)
        }
    }
}

nonisolated struct TextOutline: Hashable, Sendable {
    var width_1080: Double
    var color: Rgba
    var extra: JSONObject = [:]
}

nonisolated extension TextOutline: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case width_1080, color }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        width_1080 = try c.decode(Double.self, forKey: .width_1080)
        color = try c.decode(Rgba.self, forKey: .color)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "TextOutline")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(width_1080, forKey: .width_1080)
        try c.encode(color, forKey: .color)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct TextShadow: Hashable, Sendable {
    var blur_1080: Double
    var offset_1080: PointF
    var color: Rgba
    var extra: JSONObject = [:]
}

nonisolated extension TextShadow: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case blur_1080, offset_1080, color }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        blur_1080 = try c.decode(Double.self, forKey: .blur_1080)
        offset_1080 = try c.decode(PointF.self, forKey: .offset_1080)
        color = try c.decode(Rgba.self, forKey: .color)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "TextShadow")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(blur_1080, forKey: .blur_1080)
        try c.encode(offset_1080, forKey: .offset_1080)
        try c.encode(color, forKey: .color)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct TextGlow: Hashable, Sendable {
    var radius_1080: Double
    var color: Rgba
    var extra: JSONObject = [:]
}

nonisolated extension TextGlow: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case radius_1080, color }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        radius_1080 = try c.decode(Double.self, forKey: .radius_1080)
        color = try c.decode(Rgba.self, forKey: .color)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "TextGlow")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(radius_1080, forKey: .radius_1080)
        try c.encode(color, forKey: .color)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated enum TextBackgroundKind: String, Codable, Hashable, Sendable, CaseIterable {
    case perLine = "per_line"
    case merged
    /// Saved by early desktop builds; drawn as `merged`.
    case inverted
}

nonisolated struct TextBackground: Hashable, Sendable {
    var kind: TextBackgroundKind
    var color: Rgba
    var radius_1080: Double
    var padding_1080: PointF
    var extra: JSONObject = [:]
}

nonisolated extension TextBackground: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case kind, color, radius_1080, padding_1080 }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(TextBackgroundKind.self, forKey: .kind)
        color = try c.decode(Rgba.self, forKey: .color)
        radius_1080 = try c.decode(Double.self, forKey: .radius_1080)
        padding_1080 = try c.decode(PointF.self, forKey: .padding_1080)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "TextBackground")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(color, forKey: .color)
        try c.encode(radius_1080, forKey: .radius_1080)
        try c.encode(padding_1080, forKey: .padding_1080)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct TextStyle: Hashable, Sendable {
    var font_family: String
    var size_1080: Double
    var weight: Int
    var italic: Bool
    var uppercase: Bool
    var align: TextAlign
    var line_height: Double
    var letter_spacing: Double
    var opacity: Double
    var fill: TextFill
    var outline: TextOutline? = nil
    var shadow: TextShadow? = nil
    var glow: TextGlow? = nil
    var background: TextBackground? = nil
    var spoken: SpokenWord? = nil
    var extra: JSONObject = [:]
}

/// How the word being said stands out in a caption (desktop ADR-132).
nonisolated struct SpokenWord: Hashable, Sendable {
    var kind: String
    /// Of the word, or of the box behind it.
    var color: Rgba
    /// Of the word on its box; the text's own when missing.
    var ink: Rgba? = nil
    var extra: JSONObject = [:]
}

nonisolated extension SpokenWord {
    static let kinds: [(value: String, label: String)] = [
        ("color", "Changes Colour"), ("said", "Fills Up"), ("box", "Gets a Box"), ("grow", "Grows"),
        ("alone", "Shows Alone"),
    ]

    /// `kind` with the colours it had before.
    static func choosing(_ kind: String, from word: SpokenWord?) -> SpokenWord {
        guard var next = word else {
            return SpokenWord(kind: kind, color: kind == "said" ? Rgba(1, 1, 1, 1) : Rgba(1, 0.84, 0.04, 1))
        }
        next.kind = kind
        return next
    }
}

nonisolated extension SpokenWord: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case kind, color, ink }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        color = try c.decode(Rgba.self, forKey: .color)
        ink = try c.decodeIfPresent(Rgba.self, forKey: .ink)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "SpokenWord")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(color, forKey: .color)
        try c.encodeIfPresent(ink, forKey: .ink)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated extension TextStyle: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case font_family, size_1080, weight, italic, uppercase, align, line_height, letter_spacing
        case opacity, fill, outline, shadow, glow, background, spoken
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        font_family = try c.decode(String.self, forKey: .font_family)
        size_1080 = try c.decode(Double.self, forKey: .size_1080)
        weight = try c.decode(Int.self, forKey: .weight)
        italic = try c.decode(Bool.self, forKey: .italic)
        uppercase = try c.decode(Bool.self, forKey: .uppercase)
        align = try c.decode(TextAlign.self, forKey: .align)
        line_height = try c.decode(Double.self, forKey: .line_height)
        letter_spacing = try c.decode(Double.self, forKey: .letter_spacing)
        opacity = try c.decode(Double.self, forKey: .opacity)
        fill = try c.decode(TextFill.self, forKey: .fill)
        outline = try c.decodeIfPresent(TextOutline.self, forKey: .outline)
        shadow = try c.decodeIfPresent(TextShadow.self, forKey: .shadow)
        glow = try c.decodeIfPresent(TextGlow.self, forKey: .glow)
        background = try c.decodeIfPresent(TextBackground.self, forKey: .background)
        spoken = try c.decodeIfPresent(SpokenWord.self, forKey: .spoken)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "TextStyle")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(font_family, forKey: .font_family)
        try c.encode(size_1080, forKey: .size_1080)
        try c.encode(weight, forKey: .weight)
        try c.encode(italic, forKey: .italic)
        try c.encode(uppercase, forKey: .uppercase)
        try c.encode(align, forKey: .align)
        try c.encode(line_height, forKey: .line_height)
        try c.encode(letter_spacing, forKey: .letter_spacing)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(fill, forKey: .fill)
        try c.encodeIfPresent(outline, forKey: .outline)
        try c.encodeIfPresent(shadow, forKey: .shadow)
        try c.encodeIfPresent(glow, forKey: .glow)
        try c.encodeIfPresent(background, forKey: .background)
        try c.encodeIfPresent(spoken, forKey: .spoken)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct TextTransform: Hashable, Sendable {
    var center_norm: PointF
    var scale: Double
    var rotation_deg: Double
    var extra: JSONObject = [:]
}

nonisolated extension TextTransform: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case center_norm, scale, rotation_deg }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        center_norm = try c.decode(PointF.self, forKey: .center_norm)
        scale = try c.decode(Double.self, forKey: .scale)
        rotation_deg = try c.decode(Double.self, forKey: .rotation_deg)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "TextTransform")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(center_norm, forKey: .center_norm)
        try c.encode(scale, forKey: .scale)
        try c.encode(rotation_deg, forKey: .rotation_deg)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// An in or out animation. `kind` and `easing` are the strings the text engine knows
/// (engine/crates/text/src/anim.rs; listed in engine/ui/src/lib/text.ts).
nonisolated struct Anim: Hashable, Sendable {
    var kind: String
    var duration_s: Double
    var easing: String
    var extra: JSONObject = [:]
}

nonisolated extension Anim: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case kind, duration_s, easing }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        duration_s = try c.decode(Double.self, forKey: .duration_s)
        easing = try c.decode(String.self, forKey: .easing)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Anim")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(duration_s, forKey: .duration_s)
        try c.encode(easing, forKey: .easing)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated enum EmphasisKind: String, Codable, Hashable, Sendable, CaseIterable {
    case pulse
    case wiggle
    case float
}

nonisolated struct Emphasis: Hashable, Sendable {
    var kind: EmphasisKind
    var period_s: Double
    var extra: JSONObject = [:]
}

nonisolated extension Emphasis: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case kind, period_s }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(EmphasisKind.self, forKey: .kind)
        period_s = try c.decode(Double.self, forKey: .period_s)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Emphasis")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(period_s, forKey: .period_s)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// `{in?, out?, emphasis?}`. `in` is a Swift keyword, so the property is `in_` (as in Rust).
nonisolated struct TextAnim: Hashable, Sendable {
    var in_: Anim? = nil
    var out: Anim? = nil
    var emphasis: Emphasis? = nil
    var extra: JSONObject = [:]
}

nonisolated extension TextAnim: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case in_ = "in"
        case out, emphasis
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        in_ = try c.decodeIfPresent(Anim.self, forKey: .in_)
        out = try c.decodeIfPresent(Anim.self, forKey: .out)
        emphasis = try c.decodeIfPresent(Emphasis.self, forKey: .emphasis)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "TextAnim")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(in_, forKey: .in_)
        try c.encodeIfPresent(out, forKey: .out)
        try c.encodeIfPresent(emphasis, forKey: .emphasis)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// One recognised word of a caption: `[start_ns, end_ns, "text"]`, times relative to the item.
nonisolated struct CaptionWord: Hashable, Sendable {
    var start_ns: Int64
    var end_ns: Int64
    var text: String
}

nonisolated extension CaptionWord: Codable {
    init(from decoder: any Decoder) throws {
        var c = try decoder.unkeyedContainer()
        start_ns = try c.decode(Int64.self)
        end_ns = try c.decode(Int64.self)
        text = try c.decode(String.self)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(start_ns)
        try c.encode(end_ns)
        try c.encode(text)
    }
}

/// The `caption` key a generated caption carries (docs/PLAN.md G.7); stored in the item's `extra`
/// by Rust, declared here so it survives every edit Swift sends back.
nonisolated struct Caption: Hashable, Sendable {
    var v: Int
    var track: String
    var locale: String
    var words: [CaptionWord]
    var extra: JSONObject = [:]
}

nonisolated extension Caption: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case v, track, locale, words }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decode(Int.self, forKey: .v)
        track = try c.decode(String.self, forKey: .track)
        locale = try c.decode(String.self, forKey: .locale)
        words = try c.decode([CaptionWord].self, forKey: .words)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Caption")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v, forKey: .v)
        try c.encode(track, forKey: .track)
        try c.encode(locale, forKey: .locale)
        try c.encode(words, forKey: .words)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// A text item on the edited timeline (TypeScript `TextItemFull`).
nonisolated struct TextItem: Hashable, Sendable, Identifiable {
    var id: String
    var start_tl_ns: Int64
    var end_tl_ns: Int64
    var layer: Int
    var content: String
    var style: TextStyle
    var transform: TextTransform
    var anim: TextAnim
    var motion: [MotionKey] = []
    var caption: Caption? = nil
    var extra: JSONObject = [:]
}

nonisolated extension TextItem: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, start_tl_ns, end_tl_ns, layer, content, style, transform, anim, motion, caption
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        start_tl_ns = try c.decode(Int64.self, forKey: .start_tl_ns)
        end_tl_ns = try c.decode(Int64.self, forKey: .end_tl_ns)
        layer = try c.decode(Int.self, forKey: .layer)
        content = try c.decode(String.self, forKey: .content)
        style = try c.decode(TextStyle.self, forKey: .style)
        transform = try c.decode(TextTransform.self, forKey: .transform)
        anim = try c.decode(TextAnim.self, forKey: .anim)
        motion = try c.decodeIfPresent([MotionKey].self, forKey: .motion) ?? []
        caption = try c.decodeIfPresent(Caption.self, forKey: .caption)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "TextItem")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(start_tl_ns, forKey: .start_tl_ns)
        try c.encode(end_tl_ns, forKey: .end_tl_ns)
        try c.encode(layer, forKey: .layer)
        try c.encode(content, forKey: .content)
        try c.encode(style, forKey: .style)
        try c.encode(transform, forKey: .transform)
        try c.encode(anim, forKey: .anim)
        if !motion.isEmpty { try c.encode(motion, forKey: .motion) }
        try c.encodeIfPresent(caption, forKey: .caption)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - Fonts (`fonts` action)

nonisolated struct FontFace: Codable, Hashable, Sendable {
    var file: String
    var italic: Bool
    /// `[lowest, highest]` weight the face covers.
    var weights: [Int]
}

nonisolated struct FontInfo: Codable, Hashable, Sendable {
    var name: String
    var kind: String
    var default_weight: Int
    /// `[lowest, highest]`.
    var weights: [Int]
    var static_weights: [Int]
    var italic: Bool
    var variable: Bool
    var faces: [FontFace]
}

/// Reply of the `fonts` action: the bundled families (the only ones the phone offers, D.5) and
/// the system families the desktop also lists.
nonisolated struct FontsResult: Codable, Hashable, Sendable {
    var bundled: [FontInfo]
    var system: [String]
}
