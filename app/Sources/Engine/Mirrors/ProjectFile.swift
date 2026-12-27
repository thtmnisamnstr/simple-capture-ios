import Foundation

// A read-only mirror of `project.json` (sc_core::project::ProjectV1). Swift never writes
// project.json (docs/PLAN.md G.4, trap 13); this exists so fixtures and the Library can read a
// project, and so the plan's provenance keys (`recording.ios`, top-level `imported_from`) have
// typed fields. Unknown keys are ignored here, not kept: nothing in Swift sends a ProjectV1 back.

nonisolated enum ClockKind: String, Codable, Hashable, Sendable, CaseIterable {
    case machHost = "mach_host"
    case qpc
    case clockMonotonic = "clock_monotonic"
}

nonisolated enum Resolution: String, Codable, Hashable, Sendable, CaseIterable {
    case native
    case oneX = "1x"
}

nonisolated enum SystemAudioMode: String, Codable, Hashable, Sendable, CaseIterable {
    case off, all, app
}

nonisolated enum StartReason: String, Codable, Hashable, Sendable, CaseIterable {
    case recordStart = "record_start"
    case userSwitch = "user_switch"
    case sourceLost = "source_lost"
    case sourceResized = "source_resized"
    case recovered
}

nonisolated enum EndReason: String, Codable, Hashable, Sendable, CaseIterable {
    case userSwitch = "user_switch"
    case sourceLost = "source_lost"
    case sourceResized = "source_resized"
    case recordStop = "record_stop"
    case recovered
}

nonisolated enum Via: String, Codable, Hashable, Sendable, CaseIterable {
    case ownChooser = "own_chooser"
    case systemPicker = "system_picker"
    case portal
}

nonisolated enum RegionMethod: String, Codable, Hashable, Sendable, CaseIterable {
    case sourceRect = "source_rect"
    case crop
}

/// What a segment captured (`{"kind": "display" | "window" | "application" | "region" | "camera"}`).
/// Phone projects use `display` (imported screen recordings) and `camera` only (G.1).
nonisolated enum SourceDescriptor: Hashable, Sendable {
    case display(display_id: String, display_name: String?, scale: Double, frame_pt: RectPt?)
    case window(
        window_id: Int, app_bundle_id: String?, app_name: String?, window_title: String?, scale: Double)
    case application(
        display_id: String, app_bundle_id: String?, app_pid: Int?, app_name: String?, scale: Double,
        crop_pt: RectPt?)
    case region(display_id: String, scale: Double, region_pt: RectPt, method: RegionMethod)
    case camera(device_id: String, device_name: String?)
}

nonisolated extension SourceDescriptor: Codable {
    enum CodingKeys: String, CodingKey {
        case kind, display_id, display_name, scale, frame_pt, window_id, app_bundle_id, app_name
        case window_title, app_pid, crop_pt, region_pt, method, device_id, device_name
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys) throws -> T { try c.decode(T.self, forKey: k) }
        func o<T: Decodable>(_ k: CodingKeys) throws -> T? { try c.decodeIfPresent(T.self, forKey: k) }
        switch try c.decode(String.self, forKey: .kind) {
        case "display":
            self = .display(
                display_id: try v(.display_id), display_name: try o(.display_name), scale: try v(.scale),
                frame_pt: try o(.frame_pt))
        case "window":
            self = .window(
                window_id: try v(.window_id), app_bundle_id: try o(.app_bundle_id),
                app_name: try o(.app_name),
                window_title: try o(.window_title), scale: try v(.scale))
        case "application":
            self = .application(
                display_id: try v(.display_id), app_bundle_id: try o(.app_bundle_id),
                app_pid: try o(.app_pid),
                app_name: try o(.app_name), scale: try v(.scale), crop_pt: try o(.crop_pt))
        case "region":
            self = .region(
                display_id: try v(.display_id), scale: try v(.scale), region_pt: try v(.region_pt),
                method: try v(.method))
        case "camera":
            self = .camera(device_id: try v(.device_id), device_name: try o(.device_name))
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: c, debugDescription: "unknown source \(other)")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .display(let id, let name, let scale, let frame):
            try c.encode("display", forKey: .kind)
            try c.encode(id, forKey: .display_id)
            try c.encodeIfPresent(name, forKey: .display_name)
            try c.encode(scale, forKey: .scale)
            try c.encodeIfPresent(frame, forKey: .frame_pt)
        case .window(let id, let bundle, let app, let title, let scale):
            try c.encode("window", forKey: .kind)
            try c.encode(id, forKey: .window_id)
            try c.encodeIfPresent(bundle, forKey: .app_bundle_id)
            try c.encodeIfPresent(app, forKey: .app_name)
            try c.encodeIfPresent(title, forKey: .window_title)
            try c.encode(scale, forKey: .scale)
        case .application(let id, let bundle, let pid, let app, let scale, let crop):
            try c.encode("application", forKey: .kind)
            try c.encode(id, forKey: .display_id)
            try c.encodeIfPresent(bundle, forKey: .app_bundle_id)
            try c.encodeIfPresent(pid, forKey: .app_pid)
            try c.encodeIfPresent(app, forKey: .app_name)
            try c.encode(scale, forKey: .scale)
            try c.encodeIfPresent(crop, forKey: .crop_pt)
        case .region(let id, let scale, let region, let method):
            try c.encode("region", forKey: .kind)
            try c.encode(id, forKey: .display_id)
            try c.encode(scale, forKey: .scale)
            try c.encode(region, forKey: .region_pt)
            try c.encode(method, forKey: .method)
        case .camera(let id, let name):
            try c.encode("camera", forKey: .kind)
            try c.encode(id, forKey: .device_id)
            try c.encodeIfPresent(name, forKey: .device_name)
        }
    }
}

nonisolated struct PauseRecord: Codable, Hashable, Sendable {
    var start_host_ns: Int64
    var end_host_ns: Int64
}

nonisolated struct ScreenSegment: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var track_id: String
    var start_rec_ns: Int64
    var end_rec_ns: Int64?
    var start_reason: StartReason
    var end_reason: EndReason?
    var via: Via
    var source: SourceDescriptor
    var frame_px: SizePx
    var content_px: RectPx
}

nonisolated struct ScreenSettings: Codable, Hashable, Sendable {
    var fps_requested: Int
    var resolution: Resolution
    var cursor: Bool
    var click_highlight: Bool
    var segments: [ScreenSegment]
}

nonisolated struct ColorInfo: Codable, Hashable, Sendable {
    var primaries: String
    var transfer: String
    var matrix: String
    var range: String
}

nonisolated struct VideoInfo: Codable, Hashable, Sendable {
    var size_px: SizePx
    var nominal_fps: Int
    var vfr: Bool
    var keyframe_interval_s: Double
    var color: ColorInfo
}

nonisolated struct AudioInfo: Codable, Hashable, Sendable {
    var sample_rate: Int
    var channels: Int
}

nonisolated struct DeviceInfo: Codable, Hashable, Sendable {
    var name: String
    var unique_id: String
    var model_id: String? = nil
    var format: String? = nil
}

nonisolated struct GapRecord: Codable, Hashable, Sendable {
    var at_rec_ns: Int64
    var dur_ns: Int64
}

nonisolated struct TrackHealth: Codable, Hashable, Sendable {
    var frames: Int64
    var dropped: Int64
    var writer_not_ready: Int64
    var gaps: [GapRecord]
}

/// One track of the recording (sc_core::project::Track; not `Track`, which is the edit model's
/// screen/camera choice).
nonisolated struct RecordingTrack: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: TrackKind
    var segment_id: String? = nil
    /// A camera take's camera track and the microphone recorded with it (desktop ADR-080).
    var take: String? = nil
    var file: String
    /// `"mov_fragmented"` (phone and Mac) or `"sctrk"` (synthetic).
    var container: String
    var codec: String
    var first_sample_offset_ns: Int64
    var duration_ns: Int64?
    var video: VideoInfo? = nil
    var audio: AudioInfo? = nil
    var device: DeviceInfo? = nil
    var health: TrackHealth
    var fragment_interval_s: Double
}

/// `recording.extra["ios"]` on an imported phone project (G.1):
/// `{"origin":"import","kind":"screen_recording" | "video"}`.
nonisolated struct IosProvenance: Codable, Hashable, Sendable {
    var origin: String
    /// `screen_recording` or `video` for imports (G.1); absent for the debug demo project.
    var kind: String? = nil
}

nonisolated struct Recording: Codable, Hashable, Sendable {
    var clock: ClockKind
    var start_host_ns: Int64
    var stop_host_ns: Int64?
    var pauses: [PauseRecord]
    var screen: ScreenSettings
    var tracks: [RecordingTrack]
    var system_audio: SystemAudioMode
    var permission_host: String? = nil
    var ios: IosProvenance? = nil
}

/// Top-level `imported_from` written when a Mac lands a phone project (G.5).
nonisolated struct ImportedFrom: Codable, Hashable, Sendable {
    var device_id: String
    var project_id: String
    var rev: String
}

nonisolated enum FontSource: String, Codable, Hashable, Sendable, CaseIterable {
    case bundled, system
}

nonisolated struct FontRef: Codable, Hashable, Sendable {
    var family: String
    var source: FontSource
    var path: String? = nil
    var face_index: Int? = nil
    var sha256: String
}

nonisolated struct NamedPreset: Codable, Hashable, Sendable {
    var name: String
    var settings: JSONValue
}

nonisolated struct ExportPresets: Codable, Hashable, Sendable {
    var last_format: String
    var per_format: JSONObject
    var named: [NamedPreset]
}

/// `project.json` version 1, read-only.
nonisolated struct ProjectV1: Codable, Hashable, Sendable {
    var schema_version: Int
    var id: String
    var created_at: String
    var app_version: String
    var state: ProjectState
    var title: String
    var recording: Recording
    var camera_layout: CameraLayout
    var edl: Edl
    var camera_edl: Edl? = nil
    var audio_mix: [String: AudioMixEntry]
    var text: [TextItem]
    var redactions: [Redaction]? = nil
    var zooms: [Zoom]? = nil
    var annotations: [Annotation]? = nil
    var pictures: [Picture]? = nil
    var sounds: [Sound]? = nil
    var fades: Fades? = nil
    var output: Output
    var export_presets: ExportPresets
    var fonts: [FontRef]
    var imported_from: ImportedFrom? = nil
}
