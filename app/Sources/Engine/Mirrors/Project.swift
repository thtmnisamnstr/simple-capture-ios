import Foundation

// Mirrors of the editable parts of sc_core::project (engine/crates/core/src/project.rs), ported
// from engine/ui/src/lib/{types,editor}.ts. Structs that Rust declares with a flattened `extra`
// keep unknown keys in `extra`, so a value Swift sends back inside an EditOp loses nothing.

// MARK: - Background and canvas

nonisolated struct GradientStop: Hashable, Sendable {
    var at: Double
    var color: Rgba
    var extra: JSONObject = [:]
}

nonisolated extension GradientStop: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case at, color }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.decode(Double.self, forKey: .at)
        color = try c.decode(Rgba.self, forKey: .color)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "GradientStop")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(at, forKey: .at)
        try c.encode(color, forKey: .color)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// `{"kind": "solid" | "linear" | "radial" | "image", …}` (internally tagged).
nonisolated enum Background: Hashable, Sendable {
    case solid(color: Rgba)
    case linear(stops: [GradientStop], angle_deg: Double)
    case radial(stops: [GradientStop], center_norm: PointF, radius_norm: Double)
    case image(asset: String, sha256: String, fit: Fit, focus_norm: PointF)

    var kind: String {
        switch self {
        case .solid: "solid"
        case .linear: "linear"
        case .radial: "radial"
        case .image: "image"
        }
    }
}

nonisolated extension Background: Codable {
    enum CodingKeys: String, CodingKey {
        case kind, color, stops, angle_deg, center_norm, radius_norm, asset, sha256, fit, focus_norm
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "solid":
            self = .solid(color: try c.decode(Rgba.self, forKey: .color))
        case "linear":
            self = .linear(
                stops: try c.decode([GradientStop].self, forKey: .stops),
                angle_deg: try c.decode(Double.self, forKey: .angle_deg))
        case "radial":
            self = .radial(
                stops: try c.decode([GradientStop].self, forKey: .stops),
                center_norm: try c.decode(PointF.self, forKey: .center_norm),
                radius_norm: try c.decode(Double.self, forKey: .radius_norm))
        case "image":
            self = .image(
                asset: try c.decode(String.self, forKey: .asset),
                sha256: try c.decode(String.self, forKey: .sha256),
                fit: try c.decode(Fit.self, forKey: .fit),
                focus_norm: try c.decode(PointF.self, forKey: .focus_norm))
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: c, debugDescription: "unknown background kind \(other)")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        switch self {
        case .solid(let color):
            try c.encode(color, forKey: .color)
        case .linear(let stops, let angle):
            try c.encode(stops, forKey: .stops)
            try c.encode(angle, forKey: .angle_deg)
        case .radial(let stops, let center, let radius):
            try c.encode(stops, forKey: .stops)
            try c.encode(center, forKey: .center_norm)
            try c.encode(radius, forKey: .radius_norm)
        case .image(let asset, let sha, let fit, let focus):
            try c.encode(asset, forKey: .asset)
            try c.encode(sha, forKey: .sha256)
            try c.encode(fit, forKey: .fit)
            try c.encode(focus, forKey: .focus_norm)
        }
    }
}

/// sc_core `Canvas` (TypeScript `ProjectCanvas`; not named `Canvas` so it does not shadow
/// SwiftUI's `Canvas`).
nonisolated struct ProjectCanvas: Hashable, Sendable {
    var aspect: Aspect
    var ratio: Ratio
    var fit: Fit
    var background: Background
    var frame: FrameStyle? = nil
    /// In a tall frame, the share of the height the screen takes above the camera (desktop
    /// ADR-110).
    var screen_above: Double? = nil
    var extra: JSONObject = [:]
}

/// How the picture sits in the background (desktop ADR-099): lengths in 1080ths of the output's
/// short side, the shadow from 0 to 1.
nonisolated struct FrameStyle: Hashable, Sendable {
    var padding_1080: Double = 0
    var radius_1080: Double = 0
    var shadow: Double = 0
    var extra: JSONObject = [:]
}

nonisolated extension FrameStyle: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case padding_1080, radius_1080, shadow }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        padding_1080 = try c.decode(Double.self, forKey: .padding_1080)
        radius_1080 = try c.decode(Double.self, forKey: .radius_1080)
        shadow = try c.decode(Double.self, forKey: .shadow)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "FrameStyle")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(padding_1080, forKey: .padding_1080)
        try c.encode(radius_1080, forKey: .radius_1080)
        try c.encode(shadow, forKey: .shadow)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated extension ProjectCanvas: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case aspect, ratio, fit, background, frame, screen_above
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        aspect = try c.decode(Aspect.self, forKey: .aspect)
        ratio = try c.decode(Ratio.self, forKey: .ratio)
        fit = try c.decode(Fit.self, forKey: .fit)
        background = try c.decode(Background.self, forKey: .background)
        frame = try c.decodeIfPresent(FrameStyle.self, forKey: .frame)
        screen_above = try c.decodeIfPresent(Double.self, forKey: .screen_above)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "ProjectCanvas")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(aspect, forKey: .aspect)
        try c.encode(ratio, forKey: .ratio)
        try c.encode(fit, forKey: .fit)
        try c.encode(background, forKey: .background)
        try c.encodeIfPresent(frame, forKey: .frame)
        try c.encodeIfPresent(screen_above, forKey: .screen_above)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// How one recorded section's picture sits in the frame instead of the canvas default.
nonisolated struct SegmentFraming: Hashable, Sendable {
    var fit: Fit
    var focus_norm: PointF
    var extra: JSONObject = [:]
}

nonisolated extension SegmentFraming: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case fit, focus_norm }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fit = try c.decode(Fit.self, forKey: .fit)
        focus_norm = try c.decode(PointF.self, forKey: .focus_norm)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "SegmentFraming")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(fit, forKey: .fit)
        try c.encode(focus_norm, forKey: .focus_norm)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// `output.captions` (docs/PLAN.md G.7): which track and language the captions came from, and the
/// clip-layout fingerprint they were made for. Stored in `Output.extra` by Rust.
nonisolated struct CaptionsInfo: Hashable, Sendable {
    var v: Int
    var track: String
    var locale: String
    var fingerprint: String
    /// New captions take it; nil is the plain one (desktop ADR-132).
    var look: ChosenCaptionLook? = nil
    var extra: JSONObject = [:]
}

nonisolated struct ChosenCaptionLook: Hashable, Sendable {
    /// Nil for one taken from a caption that was styled by hand.
    var id: String? = nil
    var style: TextStyle
    var reveals = false
    var extra: JSONObject = [:]
}

nonisolated extension ChosenCaptionLook: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case id, style, reveals }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        style = try c.decode(TextStyle.self, forKey: .style)
        reveals = try c.decodeIfPresent(Bool.self, forKey: .reveals) ?? false
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "ChosenCaptionLook")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encode(style, forKey: .style)
        try c.encode(reveals, forKey: .reveals)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated extension CaptionsInfo: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case v, track, locale, fingerprint, look }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decode(Int.self, forKey: .v)
        track = try c.decode(String.self, forKey: .track)
        locale = try c.decode(String.self, forKey: .locale)
        fingerprint = try c.decode(String.self, forKey: .fingerprint)
        look = try c.decodeIfPresent(ChosenCaptionLook.self, forKey: .look)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CaptionsInfo")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v, forKey: .v)
        try c.encode(track, forKey: .track)
        try c.encode(locale, forKey: .locale)
        try c.encode(fingerprint, forKey: .fingerprint)
        try c.encodeIfPresent(look, forKey: .look)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct Output: Hashable, Sendable {
    var canvas: ProjectCanvas
    var segment_framing: [String: SegmentFraming]? = nil
    var captions: CaptionsInfo? = nil
    var cover: Cover? = nil
    var extra: JSONObject = [:]
}

nonisolated extension Output: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case canvas, segment_framing, captions, cover }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        canvas = try c.decode(ProjectCanvas.self, forKey: .canvas)
        segment_framing = try c.decodeIfPresent([String: SegmentFraming].self, forKey: .segment_framing)
        captions = try c.decodeIfPresent(CaptionsInfo.self, forKey: .captions)
        cover = try c.decodeIfPresent(Cover.self, forKey: .cover)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Output")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(canvas, forKey: .canvas)
        try c.encodeIfPresent(segment_framing, forKey: .segment_framing)
        try c.encodeIfPresent(captions, forKey: .captions)
        try c.encodeIfPresent(cover, forKey: .cover)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - Camera

nonisolated enum CameraShape: String, Codable, Hashable, Sendable, CaseIterable {
    case circle
    case square
    case rect4x3 = "rect_4_3"
    case rect16x9 = "rect_16_9"
    case rect3x4 = "rect_3_4"
    case rect9x16 = "rect_9_16"
    case rounded
}

nonisolated enum Easing: String, Codable, Hashable, Sendable, CaseIterable {
    case step
    case linear
    case easeInOut = "ease_in_out"
}

nonisolated struct CameraBorder: Hashable, Sendable {
    var width_px_1080: Double
    var color: Rgba
    var extra: JSONObject = [:]
}

nonisolated extension CameraBorder: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case width_px_1080, color }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        width_px_1080 = try c.decode(Double.self, forKey: .width_px_1080)
        color = try c.decode(Rgba.self, forKey: .color)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CameraBorder")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(width_px_1080, forKey: .width_px_1080)
        try c.encode(color, forKey: .color)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct CameraShadow: Hashable, Sendable {
    var strength: Double
    var extra: JSONObject = [:]
}

nonisolated extension CameraShadow: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case strength }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        strength = try c.decode(Double.self, forKey: .strength)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CameraShadow")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(strength, forKey: .strength)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// One camera placement keyframe, at a recording time.
nonisolated struct CameraKey: Hashable, Sendable {
    var t_rec_ns: Int64
    var visible: Bool
    var shape: CameraShape
    var corner_radius: Double
    var center_norm: PointF
    var size_norm: Double
    var zoom: Double
    var pan_norm: PointF
    var mirror: Bool
    var border: CameraBorder? = nil
    var shadow: CameraShadow? = nil
    var easing: Easing
    var extra: JSONObject = [:]
}

nonisolated extension CameraKey: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case t_rec_ns, visible, shape, corner_radius, center_norm, size_norm, zoom, pan_norm, mirror
        case border, shadow, easing
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        t_rec_ns = try c.decode(Int64.self, forKey: .t_rec_ns)
        visible = try c.decode(Bool.self, forKey: .visible)
        shape = try c.decode(CameraShape.self, forKey: .shape)
        corner_radius = try c.decode(Double.self, forKey: .corner_radius)
        center_norm = try c.decode(PointF.self, forKey: .center_norm)
        size_norm = try c.decode(Double.self, forKey: .size_norm)
        zoom = try c.decode(Double.self, forKey: .zoom)
        pan_norm = try c.decode(PointF.self, forKey: .pan_norm)
        mirror = try c.decode(Bool.self, forKey: .mirror)
        border = try c.decodeIfPresent(CameraBorder.self, forKey: .border)
        shadow = try c.decodeIfPresent(CameraShadow.self, forKey: .shadow)
        easing = try c.decode(Easing.self, forKey: .easing)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CameraKey")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(t_rec_ns, forKey: .t_rec_ns)
        try c.encode(visible, forKey: .visible)
        try c.encode(shape, forKey: .shape)
        try c.encode(corner_radius, forKey: .corner_radius)
        try c.encode(center_norm, forKey: .center_norm)
        try c.encode(size_norm, forKey: .size_norm)
        try c.encode(zoom, forKey: .zoom)
        try c.encode(pan_norm, forKey: .pan_norm)
        try c.encode(mirror, forKey: .mirror)
        try c.encodeIfPresent(border, forKey: .border)
        try c.encodeIfPresent(shadow, forKey: .shadow)
        try c.encode(easing, forKey: .easing)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct CameraOverlay: Hashable, Sendable {
    var id: String
    var track_id: String
    var keyframes: [CameraKey]
    /// Clockwise, for a camera that was recorded lying on its side.
    var quarter_turns = 0
    var look: Look? = nil
    var cutout: Cutout? = nil
    var extra: JSONObject = [:]
}

nonisolated extension CameraOverlay: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, track_id, keyframes, quarter_turns, look, cutout
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        track_id = try c.decode(String.self, forKey: .track_id)
        keyframes = try c.decode([CameraKey].self, forKey: .keyframes)
        quarter_turns = try c.decodeIfPresent(Int.self, forKey: .quarter_turns) ?? 0
        look = try c.decodeIfPresent(Look.self, forKey: .look)
        cutout = try c.decodeIfPresent(Cutout.self, forKey: .cutout)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CameraOverlay")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(track_id, forKey: .track_id)
        try c.encode(keyframes, forKey: .keyframes)
        if quarter_turns != 0 { try c.encode(quarter_turns, forKey: .quarter_turns) }
        try c.encodeIfPresent(look, forKey: .look)
        try c.encodeIfPresent(cutout, forKey: .cutout)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct CameraLayout: Hashable, Sendable {
    var overlays: [CameraOverlay]
    var extra: JSONObject = [:]
}

nonisolated extension CameraLayout: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case overlays }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        overlays = try c.decode([CameraOverlay].self, forKey: .overlays)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CameraLayout")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(overlays, forKey: .overlays)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - Clips and mix

/// A clip's playback speed as an exact ratio (sc_core `Speed`, no `extra`).
nonisolated struct Speed: Codable, Hashable, Sendable {
    var num: Int
    var den: Int

    static let one = Speed(num: 1, den: 1)

    var rate: Double { Double(num) / Double(max(den, 1)) }

    /// How long `ns` of the source takes (sc_core `Speed::shorten`).
    func shorten(_ ns: Int64) -> Int64 { TimelineMath.scaled(ns, Int64(den), Int64(num)) }
}

nonisolated struct Clip: Hashable, Sendable {
    var id: String
    var src_in_rec_ns: Int64
    var src_out_rec_ns: Int64
    var speed: Speed
    var muted: Bool
    /// A gap on its track: keeps its length, shows and plays nothing. Omitted from JSON when false.
    var hidden: Bool = false
    /// On the camera lane: the camera take this clip plays (its camera track id); nil plays the
    /// recording's own camera (desktop ADR-080).
    var source: String? = nil
    /// How this clip takes over from the one before it; nil is a cut (desktop ADR-123).
    var transition: Transition? = nil
    var reversed = false
    /// Its speed as it plays; `speed` is then the mean (desktop ADR-127).
    var ramp: Ramp? = nil
    var crop: Crop? = nil
    var look: Look? = nil
    var cutout: Cutout? = nil
    var extra: JSONObject = [:]
}

nonisolated extension Clip: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, src_in_rec_ns, src_out_rec_ns, speed, muted, hidden, source, transition
        case reversed, ramp, crop, look, cutout
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        src_in_rec_ns = try c.decode(Int64.self, forKey: .src_in_rec_ns)
        src_out_rec_ns = try c.decode(Int64.self, forKey: .src_out_rec_ns)
        speed = try c.decode(Speed.self, forKey: .speed)
        muted = try c.decode(Bool.self, forKey: .muted)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        source = try c.decodeIfPresent(String.self, forKey: .source)
        transition = try c.decodeIfPresent(Transition.self, forKey: .transition)
        reversed = try c.decodeIfPresent(Bool.self, forKey: .reversed) ?? false
        ramp = try c.decodeIfPresent(Ramp.self, forKey: .ramp)
        crop = try c.decodeIfPresent(Crop.self, forKey: .crop)
        look = try c.decodeIfPresent(Look.self, forKey: .look)
        cutout = try c.decodeIfPresent(Cutout.self, forKey: .cutout)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Clip")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(src_in_rec_ns, forKey: .src_in_rec_ns)
        try c.encode(src_out_rec_ns, forKey: .src_out_rec_ns)
        try c.encode(speed, forKey: .speed)
        try c.encode(muted, forKey: .muted)
        if hidden {
            try c.encode(hidden, forKey: .hidden)
        }
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(transition, forKey: .transition)
        if reversed { try c.encode(reversed, forKey: .reversed) }
        try c.encodeIfPresent(ramp, forKey: .ramp)
        try c.encodeIfPresent(crop, forKey: .crop)
        try c.encodeIfPresent(look, forKey: .look)
        try c.encodeIfPresent(cutout, forKey: .cutout)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// sc_core::project::Transition; a kind from a later version is kept and shows as a cut.
nonisolated struct Transition: Hashable, Sendable {
    var kind: String
    var len_ns: Int64
    var extra: JSONObject = [:]
}

nonisolated extension Transition: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case kind, len_ns }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        len_ns = try c.decode(Int64.self, forKey: .len_ns)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Transition")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(len_ns, forKey: .len_ns)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// The whole video fading in from black and out to it (sc_core::project::Fades, desktop ADR-123).
nonisolated struct Fades: Hashable, Sendable {
    var in_ns: Int64 = 0
    var out_ns: Int64 = 0
}

nonisolated extension Fades: Codable {
    enum CodingKeys: String, CodingKey { case in_ns, out_ns }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        in_ns = try c.decodeIfPresent(Int64.self, forKey: .in_ns) ?? 0
        out_ns = try c.decodeIfPresent(Int64.self, forKey: .out_ns) ?? 0
    }
}

nonisolated struct Edl: Hashable, Sendable {
    var clips: [Clip]
    var extra: JSONObject = [:]
}

nonisolated extension Edl: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case clips }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clips = try c.decode([Clip].self, forKey: .clips)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Edl")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(clips, forKey: .clips)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct AudioMixEntry: Hashable, Sendable {
    var gain_db: Double
    var muted: Bool
    /// How the voice is changed (desktop ADR-131), such as `robot`.
    var effect: String? = nil
    var extra: JSONObject = [:]
}

nonisolated extension AudioMixEntry: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case gain_db, muted, effect }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gain_db = try c.decode(Double.self, forKey: .gain_db)
        muted = try c.decode(Bool.self, forKey: .muted)
        effect = try c.decodeIfPresent(String.self, forKey: .effect)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "AudioMixEntry")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(gain_db, forKey: .gain_db)
        try c.encode(muted, forKey: .muted)
        try c.encodeIfPresent(effect, forKey: .effect)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - Redactions

nonisolated enum RedactStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case pixelate
    case black
}

/// A blur box over the screen picture; its span is in recording time.
nonisolated struct Redaction: Hashable, Sendable {
    var id: String
    var start_rec_ns: Int64
    var end_rec_ns: Int64
    var rect_norm: RectNorm
    var style: RedactStyle
    var extra: JSONObject = [:]
}

nonisolated extension Redaction: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case id, start_rec_ns, end_rec_ns, rect_norm, style }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        start_rec_ns = try c.decode(Int64.self, forKey: .start_rec_ns)
        end_rec_ns = try c.decode(Int64.self, forKey: .end_rec_ns)
        rect_norm = try c.decode(RectNorm.self, forKey: .rect_norm)
        style = try c.decode(RedactStyle.self, forKey: .style)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Redaction")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(start_rec_ns, forKey: .start_rec_ns)
        try c.encode(end_rec_ns, forKey: .end_rec_ns)
        try c.encode(rect_norm, forKey: .rect_norm)
        try c.encode(style, forKey: .style)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - Pictures

/// A picture laid over the video (sc_core::pictures::Picture, desktop ADR-121).
nonisolated struct Picture: Hashable, Sendable, Identifiable {
    var id: String
    /// A PNG or JPEG in the project's `assets/`.
    var file: String
    var px: SizePx
    var start_tl_ns: Int64
    var end_tl_ns: Int64
    var layer = 0
    var center_norm: PointF
    /// Its longer side, as a share of the video's shorter one.
    var size_norm: Double
    var rotation_deg = 0.0
    var opacity = 1.0
    var corner_radius = 0.0
    var fade_ns: Int64 = 0
    /// Set on a video: `file` is then its first frame.
    var film: Film? = nil
    var crop: Crop? = nil
    var look: Look? = nil
    var cutout: Cutout? = nil
    var motion: [MotionKey] = []
    /// The sticker it was made from.
    var sticker: String? = nil
    var extra: JSONObject = [:]
}

nonisolated extension Picture: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, file, px, start_tl_ns, end_tl_ns, layer, center_norm, size_norm, rotation_deg, opacity
        case corner_radius, fade_ns, film, crop, look, cutout, motion, sticker
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        file = try c.decode(String.self, forKey: .file)
        px = try c.decode(SizePx.self, forKey: .px)
        start_tl_ns = try c.decode(Int64.self, forKey: .start_tl_ns)
        end_tl_ns = try c.decode(Int64.self, forKey: .end_tl_ns)
        layer = try c.decodeIfPresent(Int.self, forKey: .layer) ?? 0
        center_norm = try c.decode(PointF.self, forKey: .center_norm)
        size_norm = try c.decode(Double.self, forKey: .size_norm)
        rotation_deg = try c.decodeIfPresent(Double.self, forKey: .rotation_deg) ?? 0
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        corner_radius = try c.decodeIfPresent(Double.self, forKey: .corner_radius) ?? 0
        fade_ns = try c.decodeIfPresent(Int64.self, forKey: .fade_ns) ?? 0
        film = try c.decodeIfPresent(Film.self, forKey: .film)
        crop = try c.decodeIfPresent(Crop.self, forKey: .crop)
        look = try c.decodeIfPresent(Look.self, forKey: .look)
        cutout = try c.decodeIfPresent(Cutout.self, forKey: .cutout)
        motion = try c.decodeIfPresent([MotionKey].self, forKey: .motion) ?? []
        sticker = try c.decodeIfPresent(String.self, forKey: .sticker)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Picture")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(file, forKey: .file)
        try c.encode(px, forKey: .px)
        try c.encode(start_tl_ns, forKey: .start_tl_ns)
        try c.encode(end_tl_ns, forKey: .end_tl_ns)
        try c.encode(layer, forKey: .layer)
        try c.encode(center_norm, forKey: .center_norm)
        try c.encode(size_norm, forKey: .size_norm)
        try c.encode(rotation_deg, forKey: .rotation_deg)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(corner_radius, forKey: .corner_radius)
        try c.encode(fade_ns, forKey: .fade_ns)
        try c.encodeIfPresent(film, forKey: .film)
        try c.encodeIfPresent(crop, forKey: .crop)
        try c.encodeIfPresent(look, forKey: .look)
        try c.encodeIfPresent(cutout, forKey: .cutout)
        if !motion.isEmpty { try c.encode(motion, forKey: .motion) }
        try c.encodeIfPresent(sticker, forKey: .sticker)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

// MARK: - Zooms and annotations

/// A stretch of recording time that shows part of the screen larger (desktop ADR-099).
nonisolated struct Zoom: Hashable, Sendable {
    var id: String
    var start_rec_ns: Int64
    var end_rec_ns: Int64
    var scale: Double
    var focus_norm: PointF
    /// Made from the recording's clicks; Rust leaves it out when false.
    var auto = false
    var extra: JSONObject = [:]
}

nonisolated extension Zoom: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, start_rec_ns, end_rec_ns, scale, focus_norm, auto
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        start_rec_ns = try c.decode(Int64.self, forKey: .start_rec_ns)
        end_rec_ns = try c.decode(Int64.self, forKey: .end_rec_ns)
        scale = try c.decode(Double.self, forKey: .scale)
        focus_norm = try c.decode(PointF.self, forKey: .focus_norm)
        auto = try c.decodeIfPresent(Bool.self, forKey: .auto) ?? false
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Zoom")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(start_rec_ns, forKey: .start_rec_ns)
        try c.encode(end_rec_ns, forKey: .end_rec_ns)
        try c.encode(scale, forKey: .scale)
        try c.encode(focus_norm, forKey: .focus_norm)
        if auto { try c.encode(auto, forKey: .auto) }
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// `.other` is a kind from a later version: kept, not drawn.
nonisolated enum AnnotationKind: Hashable, Sendable {
    case arrow, box, highlight
    case other(String)

    static let known: [AnnotationKind] = [.arrow, .box, .highlight]

    var name: String {
        switch self {
        case .arrow: "arrow"
        case .box: "box"
        case .highlight: "highlight"
        case .other(let name): name
        }
    }
}

nonisolated extension AnnotationKind: Codable {
    init(from decoder: any Decoder) throws {
        let name = try decoder.singleValueContainer().decode(String.self)
        self = Self.known.first { $0.name == name } ?? .other(name)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(name)
    }
}

/// An arrow, box or highlight on the screen picture (desktop ADR-100).
nonisolated struct Annotation: Hashable, Sendable {
    var id: String
    var start_rec_ns: Int64
    var end_rec_ns: Int64
    var kind: AnnotationKind
    /// An arrow's tail, or a corner.
    var from_norm: PointF
    /// An arrow's tip, or the opposite corner.
    var to_norm: PointF
    var color: Rgba
    var width_1080: Double
    var extra: JSONObject = [:]
}

nonisolated extension Annotation: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, start_rec_ns, end_rec_ns, kind, from_norm, to_norm, color, width_1080
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        start_rec_ns = try c.decode(Int64.self, forKey: .start_rec_ns)
        end_rec_ns = try c.decode(Int64.self, forKey: .end_rec_ns)
        kind = try c.decode(AnnotationKind.self, forKey: .kind)
        from_norm = try c.decode(PointF.self, forKey: .from_norm)
        to_norm = try c.decode(PointF.self, forKey: .to_norm)
        color = try c.decode(Rgba.self, forKey: .color)
        width_1080 = try c.decode(Double.self, forKey: .width_1080)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Annotation")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(start_rec_ns, forKey: .start_rec_ns)
        try c.encode(end_rec_ns, forKey: .end_rec_ns)
        try c.encode(kind, forKey: .kind)
        try c.encode(from_norm, forKey: .from_norm)
        try c.encode(to_norm, forKey: .to_norm)
        try c.encode(color, forKey: .color)
        try c.encode(width_1080, forKey: .width_1080)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}
