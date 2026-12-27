import Foundation

// Mirrors of sc_core::{effects, look, cutout, ramp, motion, films, voice_effect} (desktop ADR-126
// to ADR-134).

// MARK: - Crop

/// Which part of the recorded picture shows, and which way up: turned by quarters, mirrored,
/// straightened, then cut to `rect_norm`.
nonisolated struct Crop: Hashable, Sendable {
    var rect_norm = Crop.whole
    /// Clockwise.
    var quarter_turns = 0
    var flip = false
    /// Clockwise.
    var angle_deg = 0.0
    var extra: JSONObject = [:]

    static let whole = RectNorm(x: 0, y: 0, w: 1, h: 1)
}

nonisolated extension Crop: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case rect_norm, quarter_turns, flip, angle_deg }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rect_norm = try c.decodeIfPresent(RectNorm.self, forKey: .rect_norm) ?? Crop.whole
        quarter_turns = try c.decodeIfPresent(Int.self, forKey: .quarter_turns) ?? 0
        flip = try c.decodeIfPresent(Bool.self, forKey: .flip) ?? false
        angle_deg = try c.decodeIfPresent(Double.self, forKey: .angle_deg) ?? 0
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Crop")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(rect_norm, forKey: .rect_norm)
        try c.encode(quarter_turns, forKey: .quarter_turns)
        try c.encode(flip, forKey: .flip)
        try c.encode(angle_deg, forKey: .angle_deg)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - Look

/// A filter and what was adjusted by hand. The adjustments go from -1 to 1, `fade` and
/// `vignette` from 0 to 1.
nonisolated struct Look: Hashable, Sendable {
    var filter: String? = nil
    var strength = 1.0
    var brightness = 0.0
    var contrast = 0.0
    var saturation = 0.0
    var warmth = 0.0
    var tint = 0.0
    var highlights = 0.0
    var shadows = 0.0
    var fade = 0.0
    var vignette = 0.0
    var extra: JSONObject = [:]
}

nonisolated extension Look: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case filter, strength, brightness, contrast, saturation, warmth, tint, highlights, shadows
        case fade, vignette
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func amount(_ key: CodingKeys) throws -> Double {
            try c.decodeIfPresent(Double.self, forKey: key) ?? 0
        }
        filter = try c.decodeIfPresent(String.self, forKey: .filter)
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? 1
        brightness = try amount(.brightness)
        contrast = try amount(.contrast)
        saturation = try amount(.saturation)
        warmth = try amount(.warmth)
        tint = try amount(.tint)
        highlights = try amount(.highlights)
        shadows = try amount(.shadows)
        fade = try amount(.fade)
        vignette = try amount(.vignette)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Look")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(filter, forKey: .filter)
        try c.encode(strength, forKey: .strength)
        try c.encode(brightness, forKey: .brightness)
        try c.encode(contrast, forKey: .contrast)
        try c.encode(saturation, forKey: .saturation)
        try c.encode(warmth, forKey: .warmth)
        try c.encode(tint, forKey: .tint)
        try c.encode(highlights, forKey: .highlights)
        try c.encode(shadows, forKey: .shadows)
        try c.encode(fade, forKey: .fade)
        try c.encode(vignette, forKey: .vignette)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - Green screen

/// What shows where the background was; `.other` is a later version's, kept and drawn like
/// `.nothing`.
nonisolated enum Behind: Hashable, Sendable {
    case nothing
    case blur(amount: Double)
    case color(Rgba)
    /// In the project's `assets/`.
    case picture(file: String)
    case other(JSONValue)
}

nonisolated extension Behind: Codable {
    enum CodingKeys: String, CodingKey { case kind, amount, color, file }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decodeIfPresent(String.self, forKey: .kind) {
        case "nothing": self = .nothing
        case "blur": self = .blur(amount: try c.decode(Double.self, forKey: .amount))
        case "color": self = .color(try c.decode(Rgba.self, forKey: .color))
        case "picture": self = .picture(file: try c.decode(String.self, forKey: .file))
        default: self = .other(try JSONValue(from: decoder))
        }
    }

    func encode(to encoder: any Encoder) throws {
        if case .other(let value) = self { return try value.encode(to: encoder) }
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .nothing, .other:
            try c.encode("nothing", forKey: .kind)
        case .blur(let amount):
            try c.encode("blur", forKey: .kind)
            try c.encode(amount, forKey: .amount)
        case .color(let color):
            try c.encode("color", forKey: .kind)
            try c.encode(color, forKey: .color)
        case .picture(let file):
            try c.encode("picture", forKey: .kind)
            try c.encode(file, forKey: .file)
        }
    }
}

nonisolated struct Cutout: Hashable, Sendable {
    static let person = "person"
    static let wall = "color"
    static let green = Rgba(0, 0.69, 0.25, 1)

    /// `person` keeps the people, `wall` takes `color` out; a later version's is kept, not done.
    var by: String
    var color = Cutout.green
    /// How far from `color` still goes, 0 to 1.
    var reach = 0.25
    /// How softly what stays ends, 0 to 1.
    var soft = 0.15
    var behind = Behind.nothing
    var extra: JSONObject = [:]
}

nonisolated extension Cutout: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case by, color, reach, soft, behind }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        by = try c.decode(String.self, forKey: .by)
        color = try c.decodeIfPresent(Rgba.self, forKey: .color) ?? Cutout.green
        reach = try c.decodeIfPresent(Double.self, forKey: .reach) ?? 0.25
        soft = try c.decodeIfPresent(Double.self, forKey: .soft) ?? 0.15
        behind = try c.decodeIfPresent(Behind.self, forKey: .behind) ?? .nothing
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Cutout")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(by, forKey: .by)
        try c.encode(color, forKey: .color)
        try c.encode(reach, forKey: .reach)
        try c.encode(soft, forKey: .soft)
        try c.encode(behind, forKey: .behind)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - Speed that changes

nonisolated struct RampPoint: Codable, Hashable, Sendable {
    /// 0 to 1 of the clip's length on the timeline.
    var at: Double
    /// Times the recorded speed.
    var speed: Double
}

nonisolated struct Ramp: Hashable, Sendable {
    /// In order, the first at 0 and the last at 1.
    var points: [RampPoint]
    var extra: JSONObject = [:]
}

nonisolated extension Ramp: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case points }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        points = try c.decode([RampPoint].self, forKey: .points)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Ramp")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(points, forKey: .points)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - Movement

/// One place an item passes while it shows.
nonisolated struct MotionKey: Hashable, Sendable {
    /// From the item's start.
    var at_ns: Int64
    var center_norm: PointF
    /// Times the item's own size.
    var scale = 1.0
    /// Added to the item's own turn.
    var rotation_deg = 0.0
    /// Times the item's own opacity.
    var opacity = 1.0
    /// How it goes on from here to the next key.
    var easing = Easing.easeInOut
    var extra: JSONObject = [:]
}

nonisolated extension MotionKey: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case at_ns, center_norm, scale, rotation_deg, opacity, easing
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at_ns = try c.decode(Int64.self, forKey: .at_ns)
        center_norm = try c.decode(PointF.self, forKey: .center_norm)
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        rotation_deg = try c.decodeIfPresent(Double.self, forKey: .rotation_deg) ?? 0
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        easing = try c.decodeIfPresent(Easing.self, forKey: .easing) ?? .easeInOut
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "MotionKey")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(at_ns, forKey: .at_ns)
        try c.encode(center_norm, forKey: .center_norm)
        try c.encode(scale, forKey: .scale)
        try c.encode(rotation_deg, forKey: .rotation_deg)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(easing, forKey: .easing)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - A video over the video

/// The video a `Picture` plays (sc_core::films::Film).
nonisolated struct Film: Hashable, Sendable {
    var track_id: String
    /// The id of the track its sound is in.
    var sound_id: String? = nil
    var src_in_ns: Int64 = 0
    var speed = Speed.one
    var extra: JSONObject = [:]
}

nonisolated extension Film: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case track_id, sound_id, src_in_ns, speed }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        track_id = try c.decode(String.self, forKey: .track_id)
        sound_id = try c.decodeIfPresent(String.self, forKey: .sound_id)
        src_in_ns = try c.decodeIfPresent(Int64.self, forKey: .src_in_ns) ?? 0
        speed = try c.decodeIfPresent(Speed.self, forKey: .speed) ?? .one
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Film")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(track_id, forKey: .track_id)
        try c.encodeIfPresent(sound_id, forKey: .sound_id)
        try c.encode(src_in_ns, forKey: .src_in_ns)
        try c.encode(speed, forKey: .speed)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - Cover

/// The picture that stands for the video: `file`, or else the video at `at_tl_ns`.
nonisolated struct Cover: Hashable, Sendable {
    var at_tl_ns: Int64? = nil
    /// In the project's `assets/`.
    var file: String? = nil
    var extra: JSONObject = [:]
}

nonisolated extension Cover: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case at_tl_ns, file }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at_tl_ns = try c.decodeIfPresent(Int64.self, forKey: .at_tl_ns)
        file = try c.decodeIfPresent(String.self, forKey: .file)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Cover")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(at_tl_ns, forKey: .at_tl_ns)
        try c.encodeIfPresent(file, forKey: .file)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - What there is to choose from

nonisolated struct NamedEffect: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
}

nonisolated struct RampPreset: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var points: [RampPoint]

    var ramp: Ramp { Ramp(points: points) }
}

nonisolated struct CaptionLook: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    /// The words appear one by one.
    var reveals: Bool
    var style: TextStyle
}

/// Reply of `effects`.
nonisolated struct EffectLists: Codable, Hashable, Sendable {
    var filters: [NamedEffect] = []
    var ramps: [RampPreset] = []
    var voices: [NamedEffect] = []
    var sounds: [NamedEffect] = []
    var caption_looks: [CaptionLook] = []

    static func name(_ id: String?, in list: [NamedEffect]) -> String? {
        list.first { $0.id == id }?.name
    }
}

nonisolated struct Sticker: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    /// What else to find it by.
    var words: String
}

/// One group of the `stickers` reply.
nonisolated struct StickerGroup: Codable, Hashable, Sendable, Identifiable {
    var group: String
    var items: [Sticker]

    var id: String { group }
}

/// Reply of the actions that make a file to show or play.
nonisolated struct MadeFile: Codable, Hashable, Sendable {
    var path: String
}

/// Reply of `add_asset`: a picture in the project's `assets/`.
nonisolated struct AddedAsset: Codable, Hashable, Sendable {
    var file: String
}
