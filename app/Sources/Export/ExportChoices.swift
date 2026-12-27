import Foundation

/// What the export sheet offers on the phone and how it words it (docs/PLAN.md D.8 "Export", G.2
/// "Export formats offered on the phone"). Lists and labels follow the desktop sheet
/// (engine/ui/src/lib/exporting.ts, components/editor/ExportSheet.svelte), cut down to the
/// formats AVFoundation and ImageIO write: MP4 and MOV with H.264 or HEVC plus AAC, and GIF.
nonisolated enum ExportChoices {
    /// G.2 whitelist, in the order the sheet shows them.
    static let formats: [ExportFormat] = [.mp4, .mov, .gif]
    static let videoCodecs: [VideoCodec] = [.h264, .hevc]

    static let videoFPS = [15, 24, 25, 30, 50, 60]
    static let gifFPS = [5, 8, 10, 12, 15, 20, 25, 30, 50]

    /// The hardware H.264 encoder stops at 4096 pixels on the long side.
    static let h264MaxSide = 4096

    static func formatLabel(_ f: ExportFormat) -> String {
        switch f {
        case .mp4: "MP4"
        case .mov: "MOV"
        case .gif: "GIF"
        case .webm: "WebM"
        case .webp: "WebP"
        }
    }

    static func codecLabel(_ v: VideoCodec) -> String {
        switch v {
        case .h264: "H.264"
        case .hevc: "HEVC (H.265)"
        case .av1: "AV1"
        case .vp9: "VP9"
        case .vp8: "VP8 (legacy)"
        case .prores: "ProRes 422"
        case .gif: "GIF"
        case .webp: "WebP"
        }
    }

    /// True for the settings the phone writes (G.2); everything else is refused by Rust.
    static func isAllowed(_ s: ExportSettings) -> Bool {
        switch s.format {
        case .mp4, .mov: videoCodecs.contains(s.video) && (s.audio == .aac || s.audio == .none)
        case .gif: s.video == .gif && s.audio == .none
        case .webm, .webp: false
        }
    }

    /// `ExportSettings.forFormat` with the phone's codecs: the desktop's MOV default is ProRes
    /// with PCM, which the phone cannot write, so MOV starts as H.264 with AAC. GIF uses the
    /// palette writer (no gifski on the phone).
    static func defaults(for format: ExportFormat) -> ExportSettings {
        phoneSettings(ExportSettings.forFormat(allowedFormat(format)))
    }

    static func allowedFormat(_ f: ExportFormat) -> ExportFormat {
        formats.contains(f) ? f : .mp4
    }

    /// Brings any stored or preset settings into the whitelist without losing what still applies.
    static func phoneSettings(_ input: ExportSettings) -> ExportSettings {
        var s = input
        if !formats.contains(s.format) {
            let kept = s
            s = ExportSettings.forFormat(.mp4)
            s.name = kept.name
            s.quality = kept.quality
            s.size = kept.isAnimation ? .original : kept.size
        }
        // No gifski on the phone; the desktop sheet makes the same switch when gifski is missing.
        s.gif.mode = .palette
        switch s.format {
        case .gif:
            s.separate = false
            s.video = .gif
            s.audio = .none
            s.audio_kbps = nil
            if !gifFPS.contains(s.fps) { s.fps = 15 }
            switch s.quality {
            case .targetSize, .custom: s.quality = .balanced
            default: break
            }
        default:
            if !videoCodecs.contains(s.video) { s.video = .h264 }
            // AAC, or no sound at all (ADR-063, as on the Mac).
            if s.audio != .none { s.audio = .aac }
            if !videoFPS.contains(s.fps) { s.fps = 30 }
            if case .custom(_, let kbps) = s.quality, kbps == nil {
                // AVAssetWriter takes no constant-quality setting: a CRF becomes a bitrate.
                s.quality = .custom(crf: nil, kbps: 8000)
            }
        }
        s.encoder = .best
        s.upscale = s.upscale && isCustomSize(s.size)
        return s
    }

    /// The settings the sheet opens with for `format`: what was used last for that format (the
    /// engine's per-format memory), else the defaults.
    static func settings(for format: ExportFormat, store: ExportStore) -> ExportSettings {
        let f = allowedFormat(format)
        if let saved = store.per_format[f.rawValue] {
            return phoneSettings(saved)
        }
        return defaults(for: f)
    }

    /// The sheet's first settings: the last format used, as it was used.
    static func initialSettings(store: ExportStore) -> ExportSettings {
        settings(for: store.last_format ?? .mp4, store: store)
    }

    /// Frame rates for the format, none above the recording's (the desktop disables those).
    static func fpsChoices(format: ExportFormat, recordingFPS: Int) -> [Int] {
        let all = format == .gif ? gifFPS : videoFPS
        let cap = Double(recordingFPS) + 0.1
        let list = all.filter { Double($0) <= cap }
        return list.isEmpty ? [all[0]] : list
    }

    /// The largest offered rate not above `min(fps, recording)` (sc_export `effective_fps`).
    static func effectiveFPS(_ fps: Int, format: ExportFormat, recordingFPS: Int) -> Int {
        let list = fpsChoices(format: format, recordingFPS: recordingFPS)
        return list.filter { $0 <= fps }.max() ?? list[0]
    }

    // MARK: Size

    struct SizeOption: Hashable, Identifiable, Sendable {
        let key: String
        let label: String
        var id: String { key }
    }

    static func isCustomSize(_ size: SizeChoice) -> Bool {
        switch size {
        case .width, .height: true
        default: false
        }
    }

    static func sizeKey(_ size: SizeChoice) -> String {
        switch size {
        case .original: "original"
        case .sizeClass(let c): "class:\(c)"
        case .long(let l): "long:\(l)"
        case .width, .height: "custom"
        }
    }

    /// `current` adds its own entry when the menu would not list it (the vertical "Made for"
    /// sets a long side of 1920 that only the GIF menu offers), so the menu never shows blank.
    static func sizeOptions(format: ExportFormat, reference: SizePx?, current: SizeChoice? = nil)
        -> [SizeOption]
    {
        var list = [
            SizeOption(
                key: "original",
                label: reference.map { "Original (\($0.w) × \($0.h))" } ?? "Original")
        ]
        let gif = format == .gif
        if gif { list.append(SizeOption(key: "long:960", label: "Long side 960 (default)")) }
        for c in gif ? [1080, 720, 480, 360, 240] : [2160, 1440, 1080, 720, 480] {
            list.append(SizeOption(key: "class:\(c)", label: "\(c)p"))
        }
        if case .long(let l)? = current, !list.contains(where: { $0.key == "long:\(l)" }) {
            list.append(SizeOption(key: "long:\(l)", label: "Long side \(l)"))
        }
        list.append(SizeOption(key: "custom", label: "Custom"))
        return list
    }

    /// The size for a menu key; `custom` starts at `width`.
    static func size(forKey key: String, customWidth: Int) -> SizeChoice {
        if key == "original" { return .original }
        if key.hasPrefix("class:"), let v = Int(key.dropFirst(6)) { return .sizeClass(v) }
        if key.hasPrefix("long:"), let v = Int(key.dropFirst(5)) { return .long(v) }
        return .width(max(16, customWidth))
    }

    // MARK: Quality

    enum QualityTier: String, CaseIterable, Identifiable, Sendable {
        case small, balanced, high, targetSize, custom
        var id: String { rawValue }

        var label: String {
            switch self {
            case .small: "Small"
            case .balanced: "Balanced"
            case .high: "High"
            case .targetSize: "Size Limit"
            case .custom: "Custom"
            }
        }
    }

    static func qualityTiers(format: ExportFormat) -> [QualityTier] {
        format == .gif ? [] : QualityTier.allCases
    }

    static func tier(of q: Quality) -> QualityTier {
        switch q {
        case .small: .small
        case .balanced: .balanced
        case .high: .high
        case .targetSize: .targetSize
        case .custom: .custom
        }
    }

    /// The desktop's starting values when a tier is picked: 25 MB, 8,000 kbps.
    static func quality(for tier: QualityTier) -> Quality {
        switch tier {
        case .small: .small
        case .balanced: .balanced
        case .high: .high
        case .targetSize: .targetSize(mb: 25)
        case .custom: .custom(crf: nil, kbps: 8000)
        }
    }

    // MARK: Made for (the desktop's destinations)

    struct MadeFor: Identifiable, Sendable {
        let id: String
        let label: String
        let hint: String
        /// The frame shape it is made for; the sheet offers to switch to it (desktop `frame`).
        var frame: Aspect? = nil
        let settings: @Sendable () -> ExportSettings
    }

    /// The desktop's DESTINATIONS (engine/ui/src/lib/exporting.ts).
    static let madeFor: [MadeFor] = [
        MadeFor(
            id: "email", label: "Email",
            hint:
                "MP4 under 18 MB, so it attaches in Gmail and Outlook (their 25 MB limit counts encoding overhead)",
            settings: {
                var s = ExportSettings.forFormat(.mp4)
                s.quality = .targetSize(mb: 18)
                s.size = .sizeClass(1080)
                s.fps = 30
                return s
            }),
        MadeFor(
            id: "slack", label: "Slack & Teams", hint: "MP4 at 1080p, compact, plays inline in chat",
            settings: {
                var s = ExportSettings.forFormat(.mp4)
                s.quality = .small
                s.size = .sizeClass(1080)
                s.fps = 30
                return s
            }),
        MadeFor(
            id: "youtube", label: "YouTube",
            hint: "MP4 at full size (up to 4K), high quality, your recording's frame rate",
            settings: {
                var s = ExportSettings.forFormat(.mp4)
                s.quality = .high
                s.size = .original
                s.fps = 60
                s.audio_kbps = 256
                return s
            }),
        MadeFor(
            id: "vertical", label: "TikTok, Reels & Shorts",
            hint: "Vertical 1080 × 1920 MP4, high quality, your recording's frame rate up to 60",
            frame: .r9x16,
            settings: {
                var s = ExportSettings.forFormat(.mp4)
                s.quality = .high
                s.size = .long(1920)
                s.fps = 60
                s.audio_kbps = 192
                return s
            }),
        MadeFor(
            id: "gif", label: "GIF", hint: "For docs and chat: 15 fps, 960 wide, loops forever",
            settings: { ExportSettings.forFormat(.gif) }),
    ]

    /// The frame shape `ratio` (width, height) is, or nil for one of no listed shape.
    static func aspect(ofRatio ratio: [Int]) -> Aspect? {
        guard ratio.count == 2, ratio[0] > 0, ratio[1] > 0 else { return nil }
        return FrameEdits.aspects.first { a in
            let parts = a.rawValue.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 && ratio[0] * parts[1] == ratio[1] * parts[0]
        }
    }

    /// The destination these settings match (format, video, quality and size alike).
    static func madeFor(of s: ExportSettings) -> MadeFor? {
        madeFor.first { d in
            let t = phoneSettings(d.settings())
            return t.format == s.format && t.video == s.video && t.quality == s.quality && t.size == s.size
        }
    }

    // MARK: Audio

    /// AAC bitrate in bits per second: `audio_kbps` when set; for a size limit the share
    /// sc_export's `target_bitrate` gives audio; otherwise the desktop's 128/160/256 kbps by tier.
    /// Clamped to what AVFoundation's AAC encoder takes at 48 kHz stereo.
    static func audioBitrate(_ s: ExportSettings, durationNs: Int64) -> Int {
        let kbps: Int
        if let k = s.audio_kbps {
            kbps = k
        } else {
            switch s.quality {
            case .small: kbps = 128
            case .high: kbps = 256
            case .targetSize(let mb):
                let secs = max(0.1, Double(durationNs) / 1e9)
                let total = max(0.1, mb) * 1e6 * 8 * 0.94 / secs / 1000
                kbps = total < 600 ? 48 : (total < 2000 ? 96 : 128)
            case .balanced, .custom: kbps = 160
            }
        }
        return min(320, max(64, kbps)) * 1000
    }

    static func gifRepeat(_ loop: Loop) -> GifRepeat {
        switch loop {
        case .forever: .forever
        case .once: .once
        case .times(let n): .times(UInt32(max(1, n)))
        }
    }

    // MARK: Wording

    /// The desktop's `formatBytes`: decimal units, one decimal under 10.
    static func formatBytes(_ n: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(max(0, n))
        var i = 0
        while v >= 1000, i < units.count - 1 {
            v /= 1000
            i += 1
        }
        let number = v >= 10 || i == 0 ? String(Int(v.rounded())) : String(format: "%.1f", v)
        return "\(number) \(units[i])"
    }

    /// The desktop's `seconds`: "5 s" under a minute, else "3 min".
    static func formatSeconds(_ s: Double) -> String {
        if s < 60 { return "\(max(1, Int(s.rounded()))) s" }
        return "\(Int((s / 60).rounded())) min"
    }

    /// "1280 × 720 · 30 fps · about 41 KB–149 KB · about 1 s"
    static func estimateLine(_ e: ExportEstimate) -> String {
        "\(e.canvas.w) × \(e.canvas.h) · \(e.fps) fps · about \(formatBytes(e.bytes_low))–\(formatBytes(e.bytes_high))"
            + " · about \(formatSeconds(e.seconds))"
    }

    /// The same, spelled out for VoiceOver.
    static func estimateSpoken(_ e: ExportEstimate) -> String {
        "\(e.canvas.w) by \(e.canvas.h) pixels, \(e.fps) frames per second, about "
            + "\(formatBytes(e.bytes_low)) to \(formatBytes(e.bytes_high)), takes about \(formatSeconds(e.seconds))"
    }

    /// The desktop's progress line: "Exporting 45% · about 3 s left", "Finishing…" at the end.
    static func progressLine(fraction: Double, etaSeconds: Double?, finishing: Bool) -> String {
        if finishing { return "Finishing…" }
        let pct = Int((min(1, max(0, fraction)) * 100).rounded())
        var line = "Exporting \(pct)%"
        if let eta = etaSeconds, eta.isFinite, eta >= 0 { line += " · about \(Int(eta.rounded(.up))) s left" }
        return line
    }

    /// Why the export cannot start with these settings and this estimate, or nil.
    static func blocker(_ s: ExportSettings, estimate e: ExportEstimate) -> String? {
        if s.format != .gif, s.video == .h264, max(e.canvas.w, e.canvas.h) > h264MaxSide {
            return "The H.264 encoder stops at 4096 pixels; choose a smaller size or HEVC."
        }
        if s.format == .gif {
            let info = ExportInfoValue(
                kind: .gif, width: UInt32(max(0, e.canvas.w)), height: UInt32(max(0, e.canvas.h)),
                fps: UInt32(max(0, e.fps)), frames: UInt64(max(0, e.frames)), hasAudio: false,
                sampleRate: 0, channels: 0, videoCodec: "", bitrate: 0, container: "gif")
            if GifExportWriter.memoryEstimate(info) > GifExportWriter.memoryBudget() {
                return
                    "This GIF is too big to make on this device. Choose a smaller size or a lower frame rate."
            }
        }
        return nil
    }

    /// The exported file's name: the plan's file name (from the name template) with the
    /// format's extension.
    static func outputFileName(estimateFile: String?, format: ExportFormat) -> String {
        let ext = format == .gif ? "gif" : format.rawValue
        let base =
            estimateFile.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? ""
        let safe = base.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        return "\(safe.isEmpty ? "Export" : safe).\(ext)"
    }
}
