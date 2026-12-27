import Foundation

/// What the timeline view draws. It is independent of the engine document: the editor maps the
/// engine's `Doc` and `editor-media` state onto it, and the view reports intents back instead of
/// changing it.
nonisolated struct TimelineModel: Equatable, Sendable {
    /// Clips of the main (screen or video) track, in order.
    var clips: [TimelineClip] = []
    /// Clips of the camera track, or nil when the project has no camera overlay. While the
    /// screen and camera are linked these are the same clips as `clips`.
    var cameraClips: [TimelineClip]?
    /// Whether cuts and moves apply to the screen and camera together.
    var linked = true
    var text: [TimelineSpanItem] = []
    /// One item per place a blur or black box shows on the timeline (see `TimelineMath.onTimeline`).
    var blurs: [TimelineSpanItem] = []
    var zooms: [TimelineSpanItem] = []
    var drawings: [TimelineSpanItem] = []
    /// Voice-overs, on a lane of their own (desktop ADR-106).
    var voices: [TimelineSpanItem] = []
    /// Music, on a lane under the voice-overs (desktop ADR-122).
    var music: [TimelineSpanItem] = []
    /// Pictures laid over the video (desktop ADR-121).
    var pictures: [TimelineSpanItem] = []
    /// Each voice-over's and music's waveform in the time of its file, by its track id.
    var voicePeaks: [String: [UInt8]] = [:]

    /// The items of a lane whose items have a span of their own; empty for clips.
    func spans(_ kind: TimelineItemKind) -> [TimelineSpanItem] {
        switch kind {
        case .text: text
        case .blur: blurs
        case .zoom: zooms
        case .draw: drawings
        case .voice: voices
        case .music: music
        case .picture: pictures
        case .clip, .cameraClip: []
        }
    }
    var audio: [TimelineAudioLane] = []
    var thumbs: TimelineThumbs?
    var cameraThumbs: TimelineThumbs?
    /// The camera takes' camera track ids in recording order: "Take 1" is the first (desktop
    /// Timeline.svelte `takeName`).
    var takes: [String] = []
    /// Each camera take's own thumbnails, by its camera track id (desktop ADR-080).
    var takeThumbs: [String: TimelineThumbs] = [:]
    /// Timeline positions of camera keyframes.
    var cameraKeyMarks: [Int64] = []
    /// Recording markers, drawn as flags on the ruler (desktop ADR-085).
    var markers: [TimelineMarkerFlag] = []
    /// Shaded spans, such as the silences the Remove Silences panel found.
    var marks: [TimelineRange] = []
    /// A selected time range, if any.
    var range: TimelineRange?
    var selection: Set<TimelineItemRef> = []
    var playheadNs: Int64 = 0
    /// Zoom in points per second of timeline.
    var pxPerSec: Double = 40
    var snapping = true
    /// The lane the compact layout shows besides video and sound (for example `.text` while the
    /// text tool is open). When nil, the lane of the selection is shown.
    var focusLane: TimelineLaneKind?

    var starts: [Int64] { TimelineMath.starts(clips) }
    var cameraStarts: [Int64] { cameraClips.map(TimelineMath.starts) ?? [] }
    var durationNs: Int64 { starts.last ?? 0 }
    /// Speech can go on after the video.
    var lastEndNs: Int64 { voices.reduce(durationNs) { max($0, $1.endTlNs) } }

    func clips(for kind: TimelineItemKind) -> [TimelineClip] {
        kind == .cameraClip ? (cameraClips ?? []) : clips
    }

    func isSelected(_ ref: TimelineItemRef) -> Bool { selection.contains(ref) }

    /// "Take N" for a clip of a camera take, numbered as on the Mac.
    func takeLabel(_ take: String?) -> String? {
        guard let take else { return nil }
        return takes.firstIndex(of: take).map { "Take \($0 + 1)" } ?? "Take"
    }

    /// The take's place in the Mac's take palette (0 when unknown).
    func takeIndex(_ take: String) -> Int { takes.firstIndex(of: take) ?? 0 }

    /// The thumbnails a clip shows: a take's own, else its lane's.
    func thumbSet(_ kind: TimelineItemKind, take: String?) -> TimelineThumbs? {
        if let take { return takeThumbs[take] }
        return kind == .cameraClip ? cameraThumbs : thumbs
    }
}

nonisolated struct TimelineMarkerFlag: Hashable, Sendable {
    var tlNs: Int64
    var label: String?

    /// What VoiceOver and the Mac's tooltip say.
    var spoken: String { label.map { "Marker: \($0)" } ?? "Marker" }
}

nonisolated struct TimelineRange: Hashable, Sendable {
    var startNs: Int64
    var endNs: Int64
}

nonisolated enum TimelineItemKind: String, Hashable, Sendable {
    case clip
    case cameraClip
    case text
    case blur
    case zoom
    case draw
    case voice
    case music
    case picture

    /// The kinds with a span of their own.
    static let spans: [TimelineItemKind] = [.text, .picture, .draw, .zoom, .blur, .voice, .music]

    var isSound: Bool { self == .voice || self == .music }
    var isSpan: Bool { self != .clip && self != .cameraClip }
}

/// Names one thing on the timeline. Blur items name the blur box, not its appearance.
nonisolated struct TimelineItemRef: Hashable, Sendable {
    var kind: TimelineItemKind
    var id: String

    static func clip(_ id: String) -> TimelineItemRef { TimelineItemRef(kind: .clip, id: id) }
    static func cameraClip(_ id: String) -> TimelineItemRef { TimelineItemRef(kind: .cameraClip, id: id) }
    static func text(_ id: String) -> TimelineItemRef { TimelineItemRef(kind: .text, id: id) }
    static func blur(_ id: String) -> TimelineItemRef { TimelineItemRef(kind: .blur, id: id) }
    static func zoom(_ id: String) -> TimelineItemRef { TimelineItemRef(kind: .zoom, id: id) }
    static func draw(_ id: String) -> TimelineItemRef { TimelineItemRef(kind: .draw, id: id) }
    static func voice(_ id: String) -> TimelineItemRef { TimelineItemRef(kind: .voice, id: id) }
    static func music(_ id: String) -> TimelineItemRef { TimelineItemRef(kind: .music, id: id) }
    static func picture(_ id: String) -> TimelineItemRef { TimelineItemRef(kind: .picture, id: id) }
}

/// A text item or one appearance of a blur box, in timeline time.
nonisolated struct TimelineSpanItem: Hashable, Sendable, Identifiable {
    nonisolated enum Style: String, Hashable, Sendable {
        case text
        case blur
        case black
        case zoom
        case draw
        case voice
        case music
        case picture
    }

    /// Unique among the lane's items (a blur box shown twice has ids `box#0` and `box#1`).
    var id: String
    /// The text item or blur box this is part of; selection and edits name this.
    var ownerID: String
    var startTlNs: Int64
    var endTlNs: Int64
    /// Text content (first line is shown); empty for blur boxes.
    var label: String = ""
    var style: Style = .text
    /// A sound's track and where in its file it starts.
    var track: String?
    var srcInNs: Int64 = 0
    /// How fast a sound plays.
    var rate = 1.0

    /// Items for each place blur box `id` shows on the timeline, as the desktop lane does.
    static func blurItems(
        id: String, startRecNs: Int64, endRecNs: Int64, black: Bool, clips: [TimelineClip]
    ) -> [TimelineSpanItem] {
        recordingItems(
            id: id, startRecNs: startRecNs, endRecNs: endRecNs, style: black ? .black : .blur, clips: clips)
    }

    /// Items for each place a stretch of the recording shows on the timeline.
    static func recordingItems(
        id: String, startRecNs: Int64, endRecNs: Int64, label: String = "", style: Style,
        clips: [TimelineClip]
    ) -> [TimelineSpanItem] {
        TimelineMath.onTimeline(clips, startRecNs: startRecNs, endRecNs: endRecNs).enumerated().map {
            k, span in
            TimelineSpanItem(
                id: "\(id)#\(k)", ownerID: id, startTlNs: span.0, endTlNs: span.1, label: label,
                style: style)
        }
    }
}

/// Which thumbnails exist (the desktop `Thumbs`): one every `stepMs` of recording time,
/// `count` in all, each `w` by `h` pixels; `ready` lists the ones written so far.
nonisolated struct TimelineThumbs: Hashable, Sendable {
    var stepMs: Int
    var count: Int
    var w: Int
    var h: Int
    var ready: Set<Int>
}

/// A sound lane: waveform peaks (0...255, one per 10 ms of recording time) drawn under the
/// clips of the track it plays with.
nonisolated struct TimelineAudioLane: Hashable, Sendable, Identifiable {
    nonisolated enum Follows: Hashable, Sendable {
        case main
        case camera
    }

    var id: String
    var title: String
    var peaks: [UInt8]
    var follows: Follows = .main
    var muted = false
    /// Each camera take's microphone, in the take's own time, by its camera track id.
    var takePeaks: [String: [UInt8]] = [:]

    /// The peaks under a clip: a take's own microphone, else the lane's.
    func peaks(take: String?) -> [UInt8] {
        guard let take else { return peaks }
        return takePeaks[take] ?? []
    }
}

nonisolated enum TimelineLaneKind: Hashable, Sendable {
    case text
    case picture
    case voice
    case music
    case draw
    case zoom
    case blur
    case video
    case camera
    case audio(String)
}

/// Compact for iPhone-width windows (video, sound, and the lane in focus); tall for regular
/// width (every lane at once).
nonisolated enum TimelineLayoutStyle: Hashable, Sendable {
    case compact
    case tall
}
