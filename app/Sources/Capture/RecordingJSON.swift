import Foundation

// Swift mirrors of the recording JSON in docs/FFI_RECORDING.md. Every `*_ns` field is Int64.

nonisolated enum RecordingCase: String, Codable, Sendable {
    case twoCameras = "two_cameras"
    case oneCamera = "one_camera"
    case importScreenRecording = "import_screen_recording"
    case importVideo = "import_video"
    /// The device's own screen, from the broadcast extension (ADR-058).
    case screen
}

nonisolated enum RecordingTrackKind: String, Codable, Sendable {
    case screen
    case camera
    case mic
    case deviceAudio = "device_audio"
}

/// The fixed track ids of docs/FFI_RECORDING.md.
nonisolated enum RecordingTrackID {
    static let main = "screen-000"
    static let camera = "camera"
    static let mic = "mic"
    static let deviceAudio = "device_audio"
}

nonisolated struct RecordingVideoSpec: Codable, Equatable, Sendable {
    var width: Int
    var height: Int
    var fps: Int
}

nonisolated struct RecordingAudioSpec: Codable, Equatable, Sendable {
    var sampleRate: Int
    var channels: Int

    enum CodingKeys: String, CodingKey {
        case sampleRate = "sample_rate"
        case channels
    }
}

nonisolated struct RecordingTrackSpec: Codable, Equatable, Sendable {
    var id: String
    var kind: RecordingTrackKind
    var video: RecordingVideoSpec?
    var audio: RecordingAudioSpec?
    /// The device this track records from when it is not the spec's main device (the front
    /// camera, the microphone); Rust stores it as the track's `device`.
    var device: RecordingDevice? = nil
    /// Camera tracks only: whether the bubble is mirrored (nil means yes, the front camera).
    var mirror: Bool? = nil
}

nonisolated struct RecordingDevice: Codable, Equatable, Sendable {
    var id: String
    var name: String
}

/// The screen a `screen` take recorded: the whole screen, or the selection in `regionPt`.
nonisolated struct RecordingScreenSpec: Codable, Equatable, Sendable {
    var displayName: String
    var scale: Double
    var framePt: RectPt
    var regionPt: RectPt?
    /// The extension's raw orientation facts, kept in `recording.ios` (ADR-076).
    var capture: RecordingScreenCapture? = nil

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
        case scale
        case framePt = "frame_pt"
        case regionPt = "region_pt"
        case capture
    }
}

/// What the broadcast extension saw of the picture (`screen.capture`, ADR-076).
nonisolated struct RecordingScreenCapture: Codable, Equatable, Sendable {
    struct Change: Codable, Equatable, Sendable {
        var recNs: Int64
        var orientation: UInt32

        enum CodingKeys: String, CodingKey {
            case recNs = "rec_ns"
            case orientation
        }
    }

    /// The first frame's `RPVideoSampleOrientationKey`.
    var orientation: UInt32
    /// ReplayKit's buffer size before turning.
    var naturalPx: SizePx
    var orientationChanges: [Change]

    enum CodingKeys: String, CodingKey {
        case orientation
        case naturalPx = "natural_px"
        case orientationChanges = "orientation_changes"
    }
}

/// `recording_begin(spec_json)`.
nonisolated struct RecordingSpec: Codable, Equatable, Sendable {
    var title: String?
    var recordingCase: RecordingCase
    var tracks: [RecordingTrackSpec]
    var device: RecordingDevice?
    var screen: RecordingScreenSpec?

    enum CodingKeys: String, CodingKey {
        case title
        case recordingCase = "case"
        case tracks
        case device
        case screen
    }

    init(
        title: String?, recordingCase: RecordingCase, tracks: [RecordingTrackSpec],
        device: RecordingDevice?, screen: RecordingScreenSpec? = nil
    ) {
        self.title = title
        self.recordingCase = recordingCase
        self.tracks = tracks
        self.device = device
        self.screen = screen
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        recordingCase = try c.decode(RecordingCase.self, forKey: .recordingCase)
        tracks = try c.decode([RecordingTrackSpec].self, forKey: .tracks)
        device = try c.decodeIfPresent(RecordingDevice.self, forKey: .device)
        screen = try c.decodeIfPresent(RecordingScreenSpec.self, forKey: .screen)
    }

    /// `title` is always written (null when absent), as in the contract.
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encode(recordingCase, forKey: .recordingCase)
        try c.encode(tracks, forKey: .tracks)
        try c.encodeIfPresent(device, forKey: .device)
        try c.encodeIfPresent(screen, forKey: .screen)
    }
}

/// Reply of `recording_begin`.
nonisolated struct RecordingBeginReply: Codable, Equatable, Sendable {
    var id: String
    var dir: String
    var files: [String: String]
}

nonisolated struct RecordingTrackResult: Codable, Equatable, Sendable {
    var firstSampleRecNs: Int64
    var frames: Int64
    var dropped: Int64

    enum CodingKeys: String, CodingKey {
        case firstSampleRecNs = "first_sample_rec_ns"
        case frames
        case dropped
    }
}

/// `recording_finish(dir, result_json)`.
nonisolated struct RecordingResult: Codable, Equatable, Sendable {
    var t0HostNs: Int64
    var tracks: [String: RecordingTrackResult]

    enum CodingKeys: String, CodingKey {
        case t0HostNs = "t0_host_ns"
        case tracks
    }
}

/// Reply of `recording_finish` and `add_tracks`.
nonisolated struct RecordingSummary: Codable, Equatable, Sendable {
    var id: String
    var dir: String
    var durationNs: Int64
    var warnings: [String]

    enum CodingKeys: String, CodingKey {
        case id
        case dir
        case durationNs = "duration_ns"
        case warnings
    }

    init(id: String, dir: String, durationNs: Int64, warnings: [String]) {
        self.id = id
        self.dir = dir
        self.durationNs = durationNs
        self.warnings = warnings
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        dir = try c.decode(String.self, forKey: .dir)
        durationNs = try c.decode(Int64.self, forKey: .durationNs)
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
    }
}

nonisolated struct AddTracksTrack: Codable, Equatable, Sendable {
    var kind: RecordingTrackKind
    var file: String
    var firstSampleRecNs: Int64
    var frames: Int64
    var dropped: Int64
    /// Optional; Rust reads the size and rate from the file when they are absent.
    var video: RecordingVideoSpec? = nil
    var audio: RecordingAudioSpec? = nil

    enum CodingKeys: String, CodingKey {
        case kind
        case file
        case firstSampleRecNs = "first_sample_rec_ns"
        case frames
        case dropped
        case video
        case audio
    }
}

/// `add_tracks(dir, spec_json)` ("add yourself afterward").
nonisolated struct AddTracksSpec: Codable, Equatable, Sendable {
    var t0HostNs: Int64
    var device: RecordingDevice
    /// Whether the new bubble is mirrored (nil means yes, the front camera).
    var mirror: Bool? = nil
    /// Where the bubble starts (ADR-084); nil: the engine's default placement.
    var placement: AddTracksPlacement? = nil
    var tracks: [AddTracksTrack]

    enum CodingKeys: String, CodingKey {
        case t0HostNs = "t0_host_ns"
        case device
        case mirror
        case placement
        case tracks
    }
}

/// `add_tracks`' optional `placement` (ADR-084): the camera overlay's first keyframe.
nonisolated struct AddTracksPlacement: Codable, Equatable, Sendable {
    var centerNorm: PointF
    var sizeNorm: Double

    enum CodingKeys: String, CodingKey {
        case centerNorm = "center_norm"
        case sizeNorm = "size_norm"
    }
}

nonisolated enum RecordingJSON {
    static func encode<T: Encodable>(_ value: T) throws -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try enc.encode(value)
        return String(decoding: data, as: UTF8.self)
    }

    static func decode<T: Decodable>(_ type: T.Type, from json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }
}

/// `add_voice` (desktop ADR-106): a voice-over recorded in the editor; file time 0 is when the
/// timeline started playing at `at_tl_ns`.
nonisolated struct VoiceSpec: Codable, Equatable, Sendable {
    var mic: AddTracksTrack
    var device: RecordingDevice?
    var atTlNs: Int64

    enum CodingKeys: String, CodingKey {
        case mic, device
        case atTlNs = "at_tl_ns"
    }
}

/// `add_take` (desktop ADR-080, iOS ADR-065): a camera take recorded in the editor while the
/// timeline played from `at_tl_ns`; file time 0 is when it started playing.
nonisolated struct TakeSpec: Codable, Equatable, Sendable {
    var camera: AddTracksTrack
    var mic: AddTracksTrack?
    var device: RecordingDevice?
    var t0RecNs: Int64
    var endRecNs: Int64
    var atTlNs: Int64

    enum CodingKeys: String, CodingKey {
        case camera, mic, device
        case t0RecNs = "t0_rec_ns"
        case endRecNs = "end_rec_ns"
        case atTlNs = "at_tl_ns"
    }
}
