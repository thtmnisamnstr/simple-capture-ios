import Foundation

// Export settings and replies, ported from engine/ui/src/lib/exporting.ts and checked against
// sc_export::settings (engine/crates/export/src/settings.rs), the desktop exports.rs and dto.rs.
// The phone offers only MP4/MOV with H.264 or HEVC plus AAC, and GIF (docs/PLAN.md G.2), but the
// mirrors keep every value Rust can send.

nonisolated enum ExportFormat: String, Codable, Hashable, Sendable, CaseIterable {
    case mp4, webm, gif, mov, webp
}

nonisolated enum VideoCodec: String, Codable, Hashable, Sendable, CaseIterable {
    case h264, hevc, av1, vp9, vp8, prores, gif, webp
}

nonisolated enum AudioCodec: String, Codable, Hashable, Sendable, CaseIterable {
    case aac, opus, flac, alac, vorbis, pcm, none
}

/// sc_export `Encoder` (not named `Encoder`, which is Swift's coding protocol).
nonisolated enum ExportEncoder: String, Codable, Hashable, Sendable, CaseIterable {
    case best, fast
}

/// `{"tier": "small" | "balanced" | "high"}`, `{"tier":"custom","crf","kbps"}` or
/// `{"tier":"target_size","mb"}`.
nonisolated enum Quality: Hashable, Sendable {
    case small
    case balanced
    case high
    /// `crf` for constant quality (lower is better), or `kbps` for a target bitrate.
    case custom(crf: Int?, kbps: Int?)
    /// The whole file under `mb` megabytes (10^6 bytes).
    case targetSize(mb: Double)
}

nonisolated extension Quality: Codable {
    enum CodingKeys: String, CodingKey { case tier, crf, kbps, mb }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .tier) {
        case "small": self = .small
        case "balanced": self = .balanced
        case "high": self = .high
        case "custom":
            self = .custom(
                crf: try c.decodeIfPresent(Int.self, forKey: .crf),
                kbps: try c.decodeIfPresent(Int.self, forKey: .kbps))
        case "target_size": self = .targetSize(mb: try c.decode(Double.self, forKey: .mb))
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .tier, in: c, debugDescription: "unknown tier \(other)")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .small: try c.encode("small", forKey: .tier)
        case .balanced: try c.encode("balanced", forKey: .tier)
        case .high: try c.encode("high", forKey: .tier)
        case .custom(let crf, let kbps):
            try c.encode("custom", forKey: .tier)
            try c.encode(crf, forKey: .crf)
            try c.encode(kbps, forKey: .kbps)
        case .targetSize(let mb):
            try c.encode("target_size", forKey: .tier)
            try c.encode(mb, forKey: .mb)
        }
    }
}

/// `{"kind":"original"}` or `{"kind":"class"|"width"|"height"|"long","value":n}` (adjacently
/// tagged).
nonisolated enum SizeChoice: Hashable, Sendable {
    case original
    /// A short-side class (2160, 1440, 1080, 720, 480, 360, 240).
    case sizeClass(Int)
    case width(Int)
    case height(Int)
    /// The longer side, whichever way the frame faces.
    case long(Int)
}

nonisolated extension SizeChoice: Codable {
    enum CodingKeys: String, CodingKey { case kind, value }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value() throws -> Int { try c.decode(Int.self, forKey: .value) }
        switch try c.decode(String.self, forKey: .kind) {
        case "original": self = .original
        case "class": self = .sizeClass(try value())
        case "width": self = .width(try value())
        case "height": self = .height(try value())
        case "long": self = .long(try value())
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: c, debugDescription: "unknown size \(other)")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .original:
            try c.encode("original", forKey: .kind)
        case .sizeClass(let v):
            try c.encode("class", forKey: .kind)
            try c.encode(v, forKey: .value)
        case .width(let v):
            try c.encode("width", forKey: .kind)
            try c.encode(v, forKey: .value)
        case .height(let v):
            try c.encode("height", forKey: .kind)
            try c.encode(v, forKey: .value)
        case .long(let v):
            try c.encode("long", forKey: .kind)
            try c.encode(v, forKey: .value)
        }
    }
}

nonisolated enum GifMode: String, Codable, Hashable, Sendable, CaseIterable {
    case gifski, palette
}

/// `{"kind":"forever"|"once"}` or `{"kind":"times","times":n}`.
nonisolated enum Loop: Hashable, Sendable {
    case forever
    case once
    case times(Int)
}

nonisolated extension Loop: Codable {
    enum CodingKeys: String, CodingKey { case kind, times }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "forever": self = .forever
        case "once": self = .once
        case "times": self = .times(try c.decode(Int.self, forKey: .times))
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: c, debugDescription: "unknown loop \(other)")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .forever: try c.encode("forever", forKey: .kind)
        case .once: try c.encode("once", forKey: .kind)
        case .times(let n):
            try c.encode("times", forKey: .kind)
            try c.encode(n, forKey: .times)
        }
    }
}

/// GIF options. Rust reads missing keys as these defaults (`#[serde(default)]`).
nonisolated struct GifSettings: Hashable, Sendable {
    var mode: GifMode = .gifski
    var quality: Int = 80
    var motion_quality: Int = 80
    var lossy: Int = 100
    var colors: Int = 256
    var dither: Bool = true
    var repeat_: Loop = .forever
}

nonisolated extension GifSettings: Codable {
    enum CodingKeys: String, CodingKey {
        case mode, quality, motion_quality, lossy, colors, dither
        case repeat_ = "repeat"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GifSettings()
        mode = try c.decodeIfPresent(GifMode.self, forKey: .mode) ?? d.mode
        quality = try c.decodeIfPresent(Int.self, forKey: .quality) ?? d.quality
        motion_quality = try c.decodeIfPresent(Int.self, forKey: .motion_quality) ?? d.motion_quality
        lossy = try c.decodeIfPresent(Int.self, forKey: .lossy) ?? d.lossy
        colors = try c.decodeIfPresent(Int.self, forKey: .colors) ?? d.colors
        dither = try c.decodeIfPresent(Bool.self, forKey: .dither) ?? d.dither
        repeat_ = try c.decodeIfPresent(Loop.self, forKey: .repeat_) ?? d.repeat_
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encode(quality, forKey: .quality)
        try c.encode(motion_quality, forKey: .motion_quality)
        try c.encode(lossy, forKey: .lossy)
        try c.encode(colors, forKey: .colors)
        try c.encode(dither, forKey: .dither)
        try c.encode(repeat_, forKey: .repeat_)
    }
}

/// What an export makes. Rust reads missing keys from `ExportSettings::default()` (MP4 defaults).
nonisolated struct ExportSettings: Hashable, Sendable {
    var format: ExportFormat
    var video: VideoCodec
    var audio: AudioCodec
    var encoder: ExportEncoder = .best
    var quality: Quality = .balanced
    var fps: Int
    var size: SizeChoice
    var upscale: Bool = false
    var gif: GifSettings = GifSettings()
    /// `nil`: next to the project folder.
    var out_dir: String? = nil
    /// `{title}`, `{date}`, `{time}`, `{size}`, `{fps}`, `{format}`.
    var name: String = "{title}"
    /// Overrides the quality tier's audio bitrate (lossy codecs).
    var audio_kbps: Int? = nil
    /// The screen, the camera and each sound as files of their own (desktop ADR-125).
    var separate = false
    /// The project's cover as a picture beside the video.
    var cover_file = false
    /// The most the video may use.
    var max_kbps: Int? = nil
    /// A frame shape for this export only.
    var frame: Aspect? = nil
    /// The id of the `ExportPlace` it is for.
    var made_for: String? = nil
    var extra: JSONObject = [:]

    /// `ExportSettings::for_format` / TypeScript `forFormat`.
    static func forFormat(_ format: ExportFormat) -> ExportSettings {
        switch format {
        case .mp4: ExportSettings(format: .mp4, video: .h264, audio: .aac, fps: 30, size: .original)
        case .webm: ExportSettings(format: .webm, video: .vp9, audio: .opus, fps: 30, size: .original)
        case .gif: ExportSettings(format: .gif, video: .gif, audio: .none, fps: 15, size: .long(960))
        case .mov: ExportSettings(format: .mov, video: .prores, audio: .pcm, fps: 30, size: .original)
        case .webp: ExportSettings(format: .webp, video: .webp, audio: .none, fps: 15, size: .long(960))
        }
    }

    /// GIF and animated WebP: no sound, image frame rates, a loop setting.
    var isAnimation: Bool { format == .gif || format == .webp }
}

nonisolated extension ExportSettings: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case format, video, audio, encoder, quality, fps, size, upscale, gif, out_dir, name, audio_kbps
        case separate, cover_file, max_kbps, frame, made_for
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ExportSettings.forFormat(.mp4)
        format = try c.decodeIfPresent(ExportFormat.self, forKey: .format) ?? d.format
        video = try c.decodeIfPresent(VideoCodec.self, forKey: .video) ?? d.video
        audio = try c.decodeIfPresent(AudioCodec.self, forKey: .audio) ?? d.audio
        encoder = try c.decodeIfPresent(ExportEncoder.self, forKey: .encoder) ?? d.encoder
        quality = try c.decodeIfPresent(Quality.self, forKey: .quality) ?? d.quality
        fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? d.fps
        size = try c.decodeIfPresent(SizeChoice.self, forKey: .size) ?? d.size
        upscale = try c.decodeIfPresent(Bool.self, forKey: .upscale) ?? d.upscale
        gif = try c.decodeIfPresent(GifSettings.self, forKey: .gif) ?? d.gif
        out_dir = try c.decodeIfPresent(String.self, forKey: .out_dir)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        audio_kbps = try c.decodeIfPresent(Int.self, forKey: .audio_kbps)
        separate = try c.decodeIfPresent(Bool.self, forKey: .separate) ?? false
        cover_file = try c.decodeIfPresent(Bool.self, forKey: .cover_file) ?? false
        max_kbps = try c.decodeIfPresent(Int.self, forKey: .max_kbps)
        frame = try c.decodeIfPresent(Aspect.self, forKey: .frame)
        made_for = try c.decodeIfPresent(String.self, forKey: .made_for)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "ExportSettings")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(format, forKey: .format)
        try c.encode(video, forKey: .video)
        try c.encode(audio, forKey: .audio)
        try c.encode(self.encoder, forKey: .encoder)
        try c.encode(quality, forKey: .quality)
        try c.encode(fps, forKey: .fps)
        try c.encode(size, forKey: .size)
        try c.encode(upscale, forKey: .upscale)
        try c.encode(gif, forKey: .gif)
        try c.encode(out_dir, forKey: .out_dir)
        try c.encode(name, forKey: .name)
        try c.encode(audio_kbps, forKey: .audio_kbps)
        try c.encode(separate, forKey: .separate)
        if cover_file { try c.encode(cover_file, forKey: .cover_file) }
        try c.encodeIfPresent(max_kbps, forKey: .max_kbps)
        try c.encodeIfPresent(frame, forKey: .frame)
        try c.encodeIfPresent(made_for, forKey: .made_for)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct NamedSettings: Codable, Hashable, Sendable {
    var name: String
    var settings: ExportSettings
}

/// The app's remembered export settings (`export.json`); reply of `export_preset_save` and
/// `export_preset_delete`.
nonisolated struct ExportStore: Hashable, Sendable {
    var last_format: ExportFormat? = nil
    var per_format: [String: ExportSettings] = [:]
    var presets: [NamedSettings] = []
}

nonisolated extension ExportStore: Codable {
    enum CodingKeys: String, CodingKey { case last_format, per_format, presets }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        last_format = try c.decodeIfPresent(ExportFormat.self, forKey: .last_format)
        per_format = try c.decodeIfPresent([String: ExportSettings].self, forKey: .per_format) ?? [:]
        presets = try c.decodeIfPresent([NamedSettings].self, forKey: .presets) ?? []
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(last_format, forKey: .last_format)
        try c.encode(per_format, forKey: .per_format)
        try c.encode(presets, forKey: .presets)
    }
}

nonisolated struct EncoderAvailability: Codable, Hashable, Sendable {
    var best: Bool
    var fast: Bool
}

nonisolated struct ExportAvailability: Codable, Hashable, Sendable {
    /// By video codec name (`"h264"`, `"hevc"`, …).
    var video: [String: EncoderAvailability]
    var gifski: Bool
}

/// Reply of `export_options`.
nonisolated struct ExportOptions: Codable, Hashable, Sendable {
    var store: ExportStore
    var available: ExportAvailability
    var recording_fps: Int
    var reference: SizePx
    /// `[num, den]` of the exact frame shape.
    var ratio: [Int]
    var default_dir: String?
    /// What this version can't export from the project (desktop ADR-103).
    var newer: String? = nil
    var places: [ExportPlace]? = nil
}

/// A place videos go to, with the settings it wants (desktop ADR-126).
nonisolated struct ExportPlace: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var hint: String
    var settings: ExportSettings
}

/// Reply of `export_estimate`.
nonisolated struct ExportEstimate: Codable, Hashable, Sendable {
    var canvas: SizePx
    var fps: Int
    var frames: Int64
    var duration_ns: Int64
    var file: String
    var bytes_low: Int64
    var bytes_high: Int64
    var seconds: Double
    var audio: Bool
    var less_compatible: String?
    var too_large_for_fast: Bool
    var size_preview: SizePx? = nil
    /// The names of the files a separate export makes.
    var files: [String]? = nil
    /// What to know before sending it to the place it is for, such as that it is too long.
    var notes: [String]? = nil
}

/// The `export-state` event (desktop dto.rs `export_state`).
nonisolated struct ExportStateDto: Hashable, Sendable {
    nonisolated enum State: Hashable, Sendable {
        case preparing
        case rendering
        case finalizing
        case canceled
        case done(path: String)
        case failed(error: String)

        var isFinished: Bool {
            switch self {
            case .canceled, .done, .failed: true
            case .preparing, .rendering, .finalizing: false
            }
        }
    }

    var id: String
    var state: State
}

nonisolated extension ExportStateDto: Codable {
    enum CodingKeys: String, CodingKey { case id, state, path, error }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        switch try c.decode(String.self, forKey: .state) {
        case "preparing": state = .preparing
        case "rendering": state = .rendering
        case "finalizing": state = .finalizing
        case "canceled": state = .canceled
        case "done": state = .done(path: try c.decode(String.self, forKey: .path))
        case "failed": state = .failed(error: try c.decode(String.self, forKey: .error))
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .state, in: c, debugDescription: "unknown export state \(other)")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        switch state {
        case .preparing: try c.encode("preparing", forKey: .state)
        case .rendering: try c.encode("rendering", forKey: .state)
        case .finalizing: try c.encode("finalizing", forKey: .state)
        case .canceled: try c.encode("canceled", forKey: .state)
        case .done(let path):
            try c.encode("done", forKey: .state)
            try c.encode(path, forKey: .path)
        case .failed(let error):
            try c.encode("failed", forKey: .state)
            try c.encode(error, forKey: .error)
        }
    }
}

/// The `export-progress` event.
nonisolated struct ExportProgressDto: Codable, Hashable, Sendable {
    var id: String
    var frames_done: Int64
    var frames_total: Int64
    var fps: Double
    var eta_s: Double?
}
