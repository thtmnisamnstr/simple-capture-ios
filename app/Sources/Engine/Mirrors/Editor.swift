import Foundation

// The editor's document and the `EditorSession.call` shapes, ported from
// engine/ui/src/lib/editor.ts and checked against sc_core::edit (engine/crates/core/src/edit.rs)
// and the desktop session (engine/app/src/editor.rs, editor_render.rs, editor_media.rs).

// MARK: - Document

/// The editable part of a project (sc_core::edit::Doc). Swift never re-serializes a whole Doc to
/// Rust (trap 13); it sends `EditOp`s.
nonisolated struct Doc: Hashable, Sendable {
    var edl: Edl
    /// The camera's own clips once unlinked from the screen; `nil` while it follows `edl`.
    var camera_edl: Edl? = nil
    var text: [TextItem]
    var redactions: [Redaction] = []
    var zooms: [Zoom] = []
    var annotations: [Annotation] = []
    var sounds: [Sound] = []
    var pictures: [Picture] = []
    var fades = Fades()
    var sound_fix = SoundFix()
    var markers: [Marker] = []
    var camera_layout: CameraLayout
    var audio_mix: [String: AudioMixEntry]
    var output: Output

    /// True while the camera follows the screen's clips.
    var linked: Bool { camera_edl == nil }

    /// The clips the camera and the microphone play.
    var cameraClips: Edl { camera_edl ?? edl }
}

nonisolated extension Doc: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case edl, camera_edl, text, redactions, zooms, annotations, sounds, pictures, fades, sound_fix,
            markers
        case camera_layout, audio_mix, output
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        edl = try c.decode(Edl.self, forKey: .edl)
        camera_edl = try c.decodeIfPresent(Edl.self, forKey: .camera_edl)
        text = try c.decode([TextItem].self, forKey: .text)
        redactions = try c.decodeIfPresent([Redaction].self, forKey: .redactions) ?? []
        zooms = try c.decodeIfPresent([Zoom].self, forKey: .zooms) ?? []
        annotations = try c.decodeIfPresent([Annotation].self, forKey: .annotations) ?? []
        sounds = try c.decodeIfPresent([Sound].self, forKey: .sounds) ?? []
        pictures = try c.decodeIfPresent([Picture].self, forKey: .pictures) ?? []
        fades = try c.decodeIfPresent(Fades.self, forKey: .fades) ?? Fades()
        sound_fix = try c.decodeIfPresent(SoundFix.self, forKey: .sound_fix) ?? SoundFix()
        markers = try c.decodeIfPresent([Marker].self, forKey: .markers) ?? []
        camera_layout = try c.decode(CameraLayout.self, forKey: .camera_layout)
        audio_mix = try c.decode([String: AudioMixEntry].self, forKey: .audio_mix)
        output = try c.decode(Output.self, forKey: .output)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(edl, forKey: .edl)
        try c.encode(camera_edl, forKey: .camera_edl)
        try c.encode(text, forKey: .text)
        try c.encode(redactions, forKey: .redactions)
        try c.encode(zooms, forKey: .zooms)
        try c.encode(annotations, forKey: .annotations)
        try c.encode(sounds, forKey: .sounds)
        try c.encode(pictures, forKey: .pictures)
        try c.encode(fades, forKey: .fades)
        try c.encode(sound_fix, forKey: .sound_fix)
        try c.encode(markers, forKey: .markers)
        try c.encode(camera_layout, forKey: .camera_layout)
        try c.encode(audio_mix, forKey: .audio_mix)
        try c.encode(output, forKey: .output)
    }
}

/// A place in the recording worth finding again (sc_core::project::Marker, desktop ADR-111).
nonisolated struct Marker: Hashable, Sendable, Identifiable {
    var id: String
    var t_rec_ns: Int64
    var label: String? = nil
    var extra: JSONObject = [:]
}

nonisolated extension Marker: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case id, t_rec_ns, label }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        t_rec_ns = try c.decode(Int64.self, forKey: .t_rec_ns)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        for (key, value) in try JSONObject(from: decoder) where CodingKeys(rawValue: key) == nil {
            extra[key] = value
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(t_rec_ns, forKey: .t_rec_ns)
        try c.encodeIfPresent(label, forKey: .label)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// A voice-over or music on the timeline (sc_core::sounds::Sound, desktop ADR-106, ADR-122).
/// `src_*` are in the time of its own file.
nonisolated struct Sound: Hashable, Sendable, Identifiable {
    var id: String
    /// The `voice_over` or `music` track it plays.
    var track_id: String
    var start_tl_ns: Int64
    var src_in_ns: Int64
    var src_out_ns: Int64
    var fade_in_ns: Int64 = 0
    var fade_out_ns: Int64 = 0
    /// How much quieter it gets while someone speaks.
    var duck_db = 0.0
    var speed = Speed.one
    var extra: JSONObject = [:]

    /// On the timeline, as sc_core's `Speed::shorten` counts it.
    var lengthNs: Int64 { speed.shorten(src_out_ns - src_in_ns) }
    var endTlNs: Int64 { start_tl_ns + lengthNs }
}

nonisolated extension Sound: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, track_id, start_tl_ns, src_in_ns, src_out_ns, fade_in_ns, fade_out_ns, duck_db
        case speed
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        track_id = try c.decode(String.self, forKey: .track_id)
        start_tl_ns = try c.decode(Int64.self, forKey: .start_tl_ns)
        src_in_ns = try c.decode(Int64.self, forKey: .src_in_ns)
        src_out_ns = try c.decode(Int64.self, forKey: .src_out_ns)
        fade_in_ns = try c.decodeIfPresent(Int64.self, forKey: .fade_in_ns) ?? 0
        fade_out_ns = try c.decodeIfPresent(Int64.self, forKey: .fade_out_ns) ?? 0
        duck_db = try c.decodeIfPresent(Double.self, forKey: .duck_db) ?? 0
        speed = try c.decodeIfPresent(Speed.self, forKey: .speed) ?? .one
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "Sound")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(track_id, forKey: .track_id)
        try c.encode(start_tl_ns, forKey: .start_tl_ns)
        try c.encode(src_in_ns, forKey: .src_in_ns)
        try c.encode(src_out_ns, forKey: .src_out_ns)
        if fade_in_ns != 0 { try c.encode(fade_in_ns, forKey: .fade_in_ns) }
        if fade_out_ns != 0 { try c.encode(fade_out_ns, forKey: .fade_out_ns) }
        if duck_db != 0 { try c.encode(duck_db, forKey: .duck_db) }
        if speed != .one { try c.encode(speed, forKey: .speed) }
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// sc_core::project::SoundFix (desktop ADR-107).
nonisolated struct SoundFix: Hashable, Sendable {
    var even_loudness = false
    var less_noise = false
}

nonisolated extension SoundFix: Codable {
    enum CodingKeys: String, CodingKey { case even_loudness, less_noise }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        even_loudness = try c.decodeIfPresent(Bool.self, forKey: .even_loudness) ?? false
        less_noise = try c.decodeIfPresent(Bool.self, forKey: .less_noise) ?? false
    }
}

// MARK: - Edit operations

/// One of the two picture tracks (sc_core::edit::Track; TypeScript `Track`).
nonisolated enum Track: String, Codable, Hashable, Sendable, CaseIterable {
    case screen
    case camera
}

/// Which end of a clip a trim moves (sc_core::edit::Edge; not `Edge`, which SwiftUI owns).
nonisolated enum TrimEdge: String, Codable, Hashable, Sendable, CaseIterable {
    case start
    case end
}

/// Clips, text and pictures lifted out by copy or cut (sc_core::edit::Clipboard). Their times are
/// relative to the start of the copied piece.
nonisolated struct Clipboard: Hashable, Sendable {
    var clips: [Clip]
    var text: [TextItem]
    var pictures: [Picture] = []
    var track: Track? = nil
}

nonisolated extension Clipboard: Codable {
    enum CodingKeys: String, CodingKey { case clips, text, pictures, track }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clips = try c.decode([Clip].self, forKey: .clips)
        text = try c.decode([TextItem].self, forKey: .text)
        pictures = try c.decodeIfPresent([Picture].self, forKey: .pictures) ?? []
        track = try c.decodeIfPresent(Track.self, forKey: .track)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(clips, forKey: .clips)
        try c.encode(text, forKey: .text)
        if !pictures.isEmpty { try c.encode(pictures, forKey: .pictures) }
        try c.encodeIfPresent(track, forKey: .track)
    }
}

/// One user edit, in the serde shape of sc_core::edit::EditOp: internally tagged by `"op"`
/// (`{"op":"split","at_tl_ns":…,"track":null}`). Associated-value labels are the JSON keys.
nonisolated indirect enum EditOp: Hashable, Sendable {
    /// Splits every track at the time, or only `track` once the camera is unlinked.
    case split(at_tl_ns: Int64, track: Track? = nil)
    case trim(clip_id: String, edge: TrimEdge, rec_ns: Int64)
    case deleteRange(a_tl_ns: Int64, b_tl_ns: Int64)
    /// Ripple-deletes every `(start, end)` timeline range at once, as one edit.
    case deleteRanges(ranges: [TimeSpanNs])
    case deleteClips(ids: [String])
    /// Sent by Rust's own `paste` action; Swift uses the `paste` action instead.
    case paste(at_tl_ns: Int64, clipboard: Clipboard)
    case duplicate(ids: [String])
    case moveClip(id: String, to_index: Int)
    case setSpeed(ids: [String], speed: Speed)
    case setMuted(ids: [String], muted: Bool)
    case setReversed(ids: [String], reversed: Bool)
    /// `speed` becomes the ramp's mean; nil keeps that.
    case setRamp(ids: [String], ramp: Ramp?)
    case setCrop(ids: [String], crop: Crop?)
    case setLook(ids: [String], look: Look?)
    case setCutout(ids: [String], cutout: Cutout?)
    case setCameraLook(overlay_id: String, look: Look?)
    case setCameraCutout(overlay_id: String, cutout: Cutout?)
    case setCameraTurn(overlay_id: String, quarter_turns: Int)
    /// Every caption gets the look `id`, or the style of the caption `like`; neither is the plain
    /// one.
    case setCaptionLook(id: String? = nil, like: String? = nil)
    case setVoiceEffect(track_id: String, effect: String?)
    case setCover(cover: Cover?)
    /// All of them as one undo step.
    case several(ops: [EditOp])
    /// Keeps the picture still at the time and moves what follows along (desktop ADR-105).
    case hold(at_tl_ns: Int64, len_ns: Int64)
    case setHoldLength(id: String, len_ns: Int64)
    case setCameraKey(overlay_id: String, key: CameraKey)
    case deleteCameraKey(overlay_id: String, t_rec_ns: Int64)
    /// One fixed placement, `key` at time 0, for the whole recording.
    case setCameraStatic(overlay_id: String, key: CameraKey)
    case setTrackMix(track_id: String, gain_db: Double, muted: Bool)
    case setSoundFix(even_loudness: Bool, less_noise: Bool)
    case setCanvas(canvas: ProjectCanvas)
    case upsertText(item: TextItem)
    case deleteText(ids: [String])
    case upsertSound(item: Sound)
    case deleteSounds(ids: [String])
    case splitSound(id: String, at_tl_ns: Int64)
    /// Plays it again and again until the video ends.
    case repeatSound(id: String)
    /// Moves it so that `src_ns` of its file is heard at the time (desktop ADR-135).
    case syncSound(id: String, src_ns: Int64, at_tl_ns: Int64)
    /// Plays it faster or slower, so that it ends at the time.
    case fitSound(id: String, end_tl_ns: Int64)
    case upsertPicture(item: Picture)
    case splitPicture(id: String, at_tl_ns: Int64)
    case deletePictures(ids: [String])
    /// How these clips take over from the one before each; nil makes them cuts.
    case setTransition(ids: [String], transition: Transition?)
    case setFades(in_ns: Int64, out_ns: Int64)
    case upsertRedaction(item: Redaction)
    case deleteRedactions(ids: [String])
    /// Several boxes as one undo step (desktop ADR-113).
    case addRedactions(items: [Redaction])
    case upsertMarker(marker: Marker)
    case deleteMarkers(ids: [String])
    case upsertZoom(item: Zoom)
    case deleteZooms(ids: [String])
    case upsertAnnotation(item: Annotation)
    case deleteAnnotations(ids: [String])
    /// Linking drops the camera's own clips; unlinking gives the camera a copy to edit alone.
    case setLinked(linked: Bool)
    /// Moves an unlinked clip along its track, as far as its neighbours allow.
    case slideClip(id: String, by_tl_ns: Int64)
    /// A recorded camera take onto the camera lane at `at_tl_ns` (desktop ADR-080).
    case addCameraTake(
        track_id: String, at_tl_ns: Int64, src_in_rec_ns: Int64, src_out_rec_ns: Int64, key: CameraKey?)
    /// One recorded section's own framing; `nil` goes back to the canvas default.
    case setSegmentFraming(segment_id: String, framing: SegmentFraming?)

    /// The `"op"` tag.
    var op: String {
        switch self {
        case .split: "split"
        case .trim: "trim"
        case .deleteRange: "delete_range"
        case .deleteRanges: "delete_ranges"
        case .deleteClips: "delete_clips"
        case .paste: "paste"
        case .duplicate: "duplicate"
        case .moveClip: "move_clip"
        case .setSpeed: "set_speed"
        case .setMuted: "set_muted"
        case .setReversed: "set_reversed"
        case .setRamp: "set_ramp"
        case .setCrop: "set_crop"
        case .setLook: "set_look"
        case .setCutout: "set_cutout"
        case .setCameraLook: "set_camera_look"
        case .setCameraCutout: "set_camera_cutout"
        case .setCameraTurn: "set_camera_turn"
        case .setCaptionLook: "set_caption_look"
        case .setVoiceEffect: "set_voice_effect"
        case .setCover: "set_cover"
        case .several: "several"
        case .hold: "hold"
        case .setHoldLength: "set_hold_length"
        case .setCameraKey: "set_camera_key"
        case .deleteCameraKey: "delete_camera_key"
        case .setCameraStatic: "set_camera_static"
        case .setTrackMix: "set_track_mix"
        case .setSoundFix: "set_sound_fix"
        case .setCanvas: "set_canvas"
        case .upsertText: "upsert_text"
        case .deleteText: "delete_text"
        case .upsertSound: "upsert_sound"
        case .deleteSounds: "delete_sounds"
        case .splitSound: "split_sound"
        case .repeatSound: "repeat_sound"
        case .syncSound: "sync_sound"
        case .fitSound: "fit_sound"
        case .upsertPicture: "upsert_picture"
        case .splitPicture: "split_picture"
        case .deletePictures: "delete_pictures"
        case .setTransition: "set_transition"
        case .setFades: "set_fades"
        case .upsertRedaction: "upsert_redaction"
        case .deleteRedactions: "delete_redactions"
        case .addRedactions: "add_redactions"
        case .upsertMarker: "upsert_marker"
        case .deleteMarkers: "delete_markers"
        case .upsertZoom: "upsert_zoom"
        case .deleteZooms: "delete_zooms"
        case .upsertAnnotation: "upsert_annotation"
        case .deleteAnnotations: "delete_annotations"
        case .setLinked: "set_linked"
        case .slideClip: "slide_clip"
        case .addCameraTake: "add_camera_take"
        case .setSegmentFraming: "set_segment_framing"
        }
    }
}

nonisolated extension EditOp: Codable {
    enum CodingKeys: String, CodingKey {
        case op, at_tl_ns, track, clip_id, edge, rec_ns, a_tl_ns, b_tl_ns, ranges, ids, clipboard
        case id, to_index, speed, muted, overlay_id, key, t_rec_ns, track_id, gain_db, canvas, item
        case linked, by_tl_ns, segment_id, framing, src_in_rec_ns, src_out_rec_ns, len_ns
        case even_loudness, less_noise, items, marker, transition, in_ns, out_ns
        case reversed, ramp, crop, look, cutout, quarter_turns, like, effect, cover, ops
        case src_ns, end_tl_ns
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys) throws -> T { try c.decode(T.self, forKey: k) }
        func some<T: Decodable>(_ k: CodingKeys) throws -> T? { try c.decodeIfPresent(T.self, forKey: k) }
        switch try c.decode(String.self, forKey: .op) {
        case "split":
            self = .split(
                at_tl_ns: try v(.at_tl_ns), track: try c.decodeIfPresent(Track.self, forKey: .track))
        case "trim": self = .trim(clip_id: try v(.clip_id), edge: try v(.edge), rec_ns: try v(.rec_ns))
        case "delete_range": self = .deleteRange(a_tl_ns: try v(.a_tl_ns), b_tl_ns: try v(.b_tl_ns))
        case "delete_ranges": self = .deleteRanges(ranges: try v(.ranges))
        case "delete_clips": self = .deleteClips(ids: try v(.ids))
        case "paste": self = .paste(at_tl_ns: try v(.at_tl_ns), clipboard: try v(.clipboard))
        case "duplicate": self = .duplicate(ids: try v(.ids))
        case "move_clip": self = .moveClip(id: try v(.id), to_index: try v(.to_index))
        case "set_speed": self = .setSpeed(ids: try v(.ids), speed: try v(.speed))
        case "set_muted": self = .setMuted(ids: try v(.ids), muted: try v(.muted))
        case "set_reversed": self = .setReversed(ids: try v(.ids), reversed: try v(.reversed))
        case "set_ramp": self = .setRamp(ids: try v(.ids), ramp: try some(.ramp))
        case "set_crop": self = .setCrop(ids: try v(.ids), crop: try some(.crop))
        case "set_look": self = .setLook(ids: try v(.ids), look: try some(.look))
        case "set_cutout": self = .setCutout(ids: try v(.ids), cutout: try some(.cutout))
        case "set_camera_look":
            self = .setCameraLook(overlay_id: try v(.overlay_id), look: try some(.look))
        case "set_camera_cutout":
            self = .setCameraCutout(overlay_id: try v(.overlay_id), cutout: try some(.cutout))
        case "set_camera_turn":
            self = .setCameraTurn(overlay_id: try v(.overlay_id), quarter_turns: try v(.quarter_turns))
        case "set_caption_look": self = .setCaptionLook(id: try some(.id), like: try some(.like))
        case "set_voice_effect":
            self = .setVoiceEffect(track_id: try v(.track_id), effect: try some(.effect))
        case "set_cover": self = .setCover(cover: try some(.cover))
        case "several": self = .several(ops: try v(.ops))
        case "split_picture": self = .splitPicture(id: try v(.id), at_tl_ns: try v(.at_tl_ns))
        case "set_camera_key": self = .setCameraKey(overlay_id: try v(.overlay_id), key: try v(.key))
        case "delete_camera_key":
            self = .deleteCameraKey(overlay_id: try v(.overlay_id), t_rec_ns: try v(.t_rec_ns))
        case "set_camera_static": self = .setCameraStatic(overlay_id: try v(.overlay_id), key: try v(.key))
        case "set_track_mix":
            self = .setTrackMix(track_id: try v(.track_id), gain_db: try v(.gain_db), muted: try v(.muted))
        case "hold": self = .hold(at_tl_ns: try v(.at_tl_ns), len_ns: try v(.len_ns))
        case "set_hold_length": self = .setHoldLength(id: try v(.id), len_ns: try v(.len_ns))
        case "set_sound_fix":
            self = .setSoundFix(even_loudness: try v(.even_loudness), less_noise: try v(.less_noise))
        case "upsert_sound": self = .upsertSound(item: try v(.item))
        case "delete_sounds": self = .deleteSounds(ids: try v(.ids))
        case "split_sound": self = .splitSound(id: try v(.id), at_tl_ns: try v(.at_tl_ns))
        case "repeat_sound": self = .repeatSound(id: try v(.id))
        case "sync_sound":
            self = .syncSound(id: try v(.id), src_ns: try v(.src_ns), at_tl_ns: try v(.at_tl_ns))
        case "fit_sound": self = .fitSound(id: try v(.id), end_tl_ns: try v(.end_tl_ns))
        case "upsert_picture": self = .upsertPicture(item: try v(.item))
        case "delete_pictures": self = .deletePictures(ids: try v(.ids))
        case "set_transition":
            self = .setTransition(
                ids: try v(.ids),
                transition: try c.decodeIfPresent(Transition.self, forKey: .transition))
        case "set_fades": self = .setFades(in_ns: try v(.in_ns), out_ns: try v(.out_ns))
        case "set_canvas": self = .setCanvas(canvas: try v(.canvas))
        case "upsert_text": self = .upsertText(item: try v(.item))
        case "delete_text": self = .deleteText(ids: try v(.ids))
        case "upsert_redaction": self = .upsertRedaction(item: try v(.item))
        case "delete_redactions": self = .deleteRedactions(ids: try v(.ids))
        case "add_redactions": self = .addRedactions(items: try v(.items))
        case "upsert_marker": self = .upsertMarker(marker: try v(.marker))
        case "delete_markers": self = .deleteMarkers(ids: try v(.ids))
        case "upsert_zoom": self = .upsertZoom(item: try v(.item))
        case "delete_zooms": self = .deleteZooms(ids: try v(.ids))
        case "upsert_annotation": self = .upsertAnnotation(item: try v(.item))
        case "delete_annotations": self = .deleteAnnotations(ids: try v(.ids))
        case "set_linked": self = .setLinked(linked: try v(.linked))
        case "slide_clip": self = .slideClip(id: try v(.id), by_tl_ns: try v(.by_tl_ns))
        case "add_camera_take":
            self = .addCameraTake(
                track_id: try v(.track_id), at_tl_ns: try v(.at_tl_ns), src_in_rec_ns: try v(.src_in_rec_ns),
                src_out_rec_ns: try v(.src_out_rec_ns),
                key: try c.decodeIfPresent(CameraKey.self, forKey: .key))
        case "set_segment_framing":
            self = .setSegmentFraming(
                segment_id: try v(.segment_id),
                framing: try c.decodeIfPresent(SegmentFraming.self, forKey: .framing))
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .op, in: c, debugDescription: "unknown edit op \(other)")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(op, forKey: .op)
        switch self {
        case .split(let at, let track):
            try c.encode(at, forKey: .at_tl_ns)
            try c.encode(track, forKey: .track)
        case .trim(let clip, let edge, let rec):
            try c.encode(clip, forKey: .clip_id)
            try c.encode(edge, forKey: .edge)
            try c.encode(rec, forKey: .rec_ns)
        case .deleteRange(let a, let b):
            try c.encode(a, forKey: .a_tl_ns)
            try c.encode(b, forKey: .b_tl_ns)
        case .deleteRanges(let ranges):
            try c.encode(ranges, forKey: .ranges)
        case .deleteClips(let ids), .duplicate(let ids), .deleteText(let ids), .deleteRedactions(let ids),
            .deleteZooms(let ids), .deleteAnnotations(let ids), .deleteSounds(let ids),
            .deleteMarkers(let ids), .deletePictures(let ids):
            try c.encode(ids, forKey: .ids)
        case .paste(let at, let clipboard):
            try c.encode(at, forKey: .at_tl_ns)
            try c.encode(clipboard, forKey: .clipboard)
        case .moveClip(let id, let to):
            try c.encode(id, forKey: .id)
            try c.encode(to, forKey: .to_index)
        case .setSpeed(let ids, let speed):
            try c.encode(ids, forKey: .ids)
            try c.encode(speed, forKey: .speed)
        case .setMuted(let ids, let muted):
            try c.encode(ids, forKey: .ids)
            try c.encode(muted, forKey: .muted)
        case .setReversed(let ids, let reversed):
            try c.encode(ids, forKey: .ids)
            try c.encode(reversed, forKey: .reversed)
        case .setRamp(let ids, let ramp):
            try c.encode(ids, forKey: .ids)
            try c.encode(ramp, forKey: .ramp)
        case .setCrop(let ids, let crop):
            try c.encode(ids, forKey: .ids)
            try c.encode(crop, forKey: .crop)
        case .setLook(let ids, let look):
            try c.encode(ids, forKey: .ids)
            try c.encode(look, forKey: .look)
        case .setCutout(let ids, let cutout):
            try c.encode(ids, forKey: .ids)
            try c.encode(cutout, forKey: .cutout)
        case .setCameraLook(let overlay, let look):
            try c.encode(overlay, forKey: .overlay_id)
            try c.encode(look, forKey: .look)
        case .setCameraCutout(let overlay, let cutout):
            try c.encode(overlay, forKey: .overlay_id)
            try c.encode(cutout, forKey: .cutout)
        case .setCameraTurn(let overlay, let turns):
            try c.encode(overlay, forKey: .overlay_id)
            try c.encode(turns, forKey: .quarter_turns)
        case .setCaptionLook(let id, let like):
            try c.encode(id, forKey: .id)
            try c.encode(like, forKey: .like)
        case .setVoiceEffect(let track, let effect):
            try c.encode(track, forKey: .track_id)
            try c.encode(effect, forKey: .effect)
        case .setCover(let cover):
            try c.encode(cover, forKey: .cover)
        case .several(let ops):
            try c.encode(ops, forKey: .ops)
        case .setCameraKey(let overlay, let key), .setCameraStatic(let overlay, let key):
            try c.encode(overlay, forKey: .overlay_id)
            try c.encode(key, forKey: .key)
        case .deleteCameraKey(let overlay, let t):
            try c.encode(overlay, forKey: .overlay_id)
            try c.encode(t, forKey: .t_rec_ns)
        case .setTrackMix(let track, let gain, let muted):
            try c.encode(track, forKey: .track_id)
            try c.encode(gain, forKey: .gain_db)
            try c.encode(muted, forKey: .muted)
        case .hold(let at, let len):
            try c.encode(at, forKey: .at_tl_ns)
            try c.encode(len, forKey: .len_ns)
        case .setHoldLength(let id, let len):
            try c.encode(id, forKey: .id)
            try c.encode(len, forKey: .len_ns)
        case .setSoundFix(let even, let less):
            try c.encode(even, forKey: .even_loudness)
            try c.encode(less, forKey: .less_noise)
        case .upsertSound(let item):
            try c.encode(item, forKey: .item)
        case .repeatSound(let id):
            try c.encode(id, forKey: .id)
        case .syncSound(let id, let src, let at):
            try c.encode(id, forKey: .id)
            try c.encode(src, forKey: .src_ns)
            try c.encode(at, forKey: .at_tl_ns)
        case .fitSound(let id, let end):
            try c.encode(id, forKey: .id)
            try c.encode(end, forKey: .end_tl_ns)
        case .upsertPicture(let item):
            try c.encode(item, forKey: .item)
        case .setTransition(let ids, let transition):
            try c.encode(ids, forKey: .ids)
            try c.encode(transition, forKey: .transition)
        case .setFades(let fadeIn, let fadeOut):
            try c.encode(fadeIn, forKey: .in_ns)
            try c.encode(fadeOut, forKey: .out_ns)
        case .splitSound(let id, let at), .splitPicture(let id, let at):
            try c.encode(id, forKey: .id)
            try c.encode(at, forKey: .at_tl_ns)
        case .setCanvas(let canvas):
            try c.encode(canvas, forKey: .canvas)
        case .upsertText(let item):
            try c.encode(item, forKey: .item)
        case .upsertRedaction(let item):
            try c.encode(item, forKey: .item)
        case .addRedactions(let items):
            try c.encode(items, forKey: .items)
        case .upsertMarker(let marker):
            try c.encode(marker, forKey: .marker)
        case .upsertZoom(let item):
            try c.encode(item, forKey: .item)
        case .upsertAnnotation(let item):
            try c.encode(item, forKey: .item)
        case .setLinked(let linked):
            try c.encode(linked, forKey: .linked)
        case .slideClip(let id, let by):
            try c.encode(id, forKey: .id)
            try c.encode(by, forKey: .by_tl_ns)
        case .addCameraTake(let track, let at, let a, let b, let key):
            try c.encode(track, forKey: .track_id)
            try c.encode(at, forKey: .at_tl_ns)
            try c.encode(a, forKey: .src_in_rec_ns)
            try c.encode(b, forKey: .src_out_rec_ns)
            try c.encodeIfPresent(key, forKey: .key)
        case .setSegmentFraming(let segment, let framing):
            try c.encode(segment, forKey: .segment_id)
            try c.encode(framing, forKey: .framing)
        }
    }
}

// MARK: - Session state

nonisolated enum TrackKind: String, Codable, Hashable, Sendable, CaseIterable {
    case screen
    case camera
    case mic
    case systemAudio = "system_audio"
    /// The sound of a recorded device (an imported clip's audio on the phone).
    case deviceAudio = "device_audio"
    /// A sound laid over the timeline, listed after the recording's own tracks (desktop ADR-106).
    case voiceOver = "voice_over"
    /// A sound file someone chose (desktop ADR-122).
    case music

    /// A sound that was recorded with the picture.
    var isAudio: Bool { self == .mic || self == .systemAudio || self == .deviceAudio }
}

nonisolated struct EditorTrack: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: TrackKind
    /// A camera take's camera or microphone track (desktop ADR-080).
    var take: String? = nil
    /// The length of a voice-over's or music's file.
    var duration_ns: Int64? = nil
    /// What music is called, or the recording a sound came from.
    var name: String? = nil
    /// The sound effect it plays.
    var effect: String? = nil
    var speech: Speech? = nil
}

/// Where a recording joined to this one starts (desktop ADR-124).
nonisolated struct JoinedRecording: Codable, Hashable, Sendable {
    var start_rec_ns: Int64
    var title: String
}

/// What one of the `add_…` actions put into the project.
nonisolated struct AddedItem: Codable, Hashable, Sendable {
    var picture: String? = nil
    var sound: String? = nil
    /// The title of the recording that was joined.
    var recording: String? = nil
}

nonisolated struct EditorSegment: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var start_rec_ns: Int64
    var end_rec_ns: Int64?
}

/// Reply of `open` and `state`.
nonisolated struct EditorState: Codable, Hashable, Sendable {
    var project_dir: String
    var title: String
    var rec_len_ns: Int64
    var fps: Int
    var tracks: [EditorTrack]
    var segments: [EditorSegment]
    var doc: Doc
    /// The recording's markers on the edited timeline (desktop ADR-085).
    var markers: [TimelineMarkerItem]? = nil
    /// The recording kept its clicks, so zooms can follow them (desktop ADR-099).
    var has_clicks: Bool? = nil
    /// The recording tells clicks from rests; without them zooms go where the pointer rests
    /// (desktop ADR-116).
    var knows_clicks: Bool? = nil
    /// The markers as video chapters (desktop ADR-111).
    var chapters: Chapters? = nil
    /// Text to hide can be looked for in this project (desktop ADR-113).
    var finds_text: Bool? = nil
    /// What this version can't show in the project (desktop ADR-103).
    var newer: String? = nil
    /// This device can tell people from their background (desktop ADR-128).
    var finds_people: Bool? = nil
    var joined: [JoinedRecording]? = nil
    /// Only in the reply of an addition.
    var added: AddedItem? = nil
    var revision: Int64
    var can_undo: Bool
    var can_redo: Bool
    var playhead_tl_ns: Int64
    var playing: Bool
    var clipboard_ns: Int64
    var frames_presented: Int64? = nil
    var first_frame_ms: Int64? = nil
}

/// The `editor-doc` event and the reply of `edit`, `undo`, `redo`, `seal`, `copy`, `cut` and
/// `paste`. Every field is optional: an edit that changed nothing answers `{revision}`, and `copy`
/// answers `{clipboard_ns}` alone.
nonisolated struct DocUpdate: Codable, Hashable, Sendable {
    var doc: Doc? = nil
    var markers: [TimelineMarkerItem]? = nil
    var chapters: Chapters? = nil
    var revision: Int64? = nil
    var can_undo: Bool? = nil
    var can_redo: Bool? = nil
    var playhead_tl_ns: Int64? = nil
    var clipboard_ns: Int64? = nil
}

/// Chapter lines to paste into a video's description, and whether YouTube would show them.
nonisolated struct Chapters: Codable, Hashable, Sendable {
    var text = ""
    var youtube = false
}

/// One entry of the `versions` reply (desktop ADR-115): an earlier save of the project's edits.
nonisolated struct ProjectVersion: Codable, Hashable, Sendable, Identifiable {
    var name: String
    /// Milliseconds since 1970.
    var at: Int64
    var duration_ns: Int64

    var id: String { name }
    var date: Date { Date(timeIntervalSince1970: Double(at) / 1000) }
}

/// Text that `sensitive_find` suggests hiding (desktop ADR-113), with every place it shows.
nonisolated struct SensitiveText: Codable, Hashable, Sendable {
    struct Place: Codable, Hashable, Sendable {
        var start_rec_ns: Int64
        var end_rec_ns: Int64
        var rect_norm: RectNorm
    }

    /// `email`, `card`, `key` or `password`; a later version may add more.
    var kind: String
    var text: String
    var places: [Place]
}

/// A recording marker where it shows on the timeline (`sc_core::edit::TimelineMarker`).
nonisolated struct TimelineMarkerItem: Codable, Hashable, Sendable {
    var id: String
    var tl_ns: Int64
    var label: String? = nil
}

/// Reply of `play` and `pause`.
nonisolated struct PlayState: Codable, Hashable, Sendable {
    var playhead_tl_ns: Int64
    var playing: Bool
}

/// The `editor-playhead` event.
nonisolated struct EditorPlayhead: Codable, Hashable, Sendable {
    var tl_ns: Int64
    var playing: Bool
}

/// A text item or a picture as it was drawn.
nonisolated struct FrameText: Codable, Hashable, Sendable, Identifiable {
    var id: String
    /// Four corners `[x, y]` in points of the preview.
    var quad: [[Double]]
    /// Characters of a text that no bundled font could draw.
    var unresolved: Int? = nil
}

/// The `editor-frame` event: where things were drawn in the last preview frame, in points.
nonisolated struct EditorFrame: Codable, Hashable, Sendable {
    var text: [FrameText]? = nil
    var pictures: [FrameText]? = nil
    var native: Bool
    var canvas_px: SizePx
    var rect: RectF
    var camera: RectF?
    var screen: RectF? = nil
    /// Where the recorded picture lies, turned and cropped: x' = a·x + c·y + e and
    /// y' = b·x + d·y + f, for x and y as fractions of it.
    var screen_map: [Double]? = nil
    var rec_ns: Int64
    var camera_rec_ns: Int64? = nil
    var segment: String? = nil
    /// The overlay placing the camera shown now: the recording camera's, or a take's.
    var camera_overlay: String? = nil
}

/// Thumbnails of one lane that are ready on disk.
nonisolated struct ThumbsReady: Codable, Hashable, Sendable {
    var step_ms: Int64
    var count: Int
    var w: Int
    var h: Int
    var ready: [Int64]
    /// Set on `take_thumbs`: the camera take's camera track id.
    var take: String? = nil
}

/// The `editor-media` event: peaks or thumbnails became ready for editor session `session`.
nonisolated struct EditorMedia: Codable, Hashable, Sendable {
    var session: Int64
    var peaks: Bool? = nil
    var peaks_per_s: Int? = nil
    var thumbs: ThumbsReady? = nil
    var camera_thumbs: ThumbsReady? = nil
    /// One camera take's thumbnails, in the take's own time (desktop ADR-080).
    var take_thumbs: ThumbsReady? = nil
}

/// Reply of `silences`: timeline ranges the pause finder would remove.
nonisolated struct Silences: Codable, Hashable, Sendable {
    var ranges: [TimeSpanNs]
    var removed_ns: Int64
    var duration_ns: Int64
    var threshold_db: Double
    var suggested_db: Double
}

/// The `range` argument of `copy` and `cut`: clip ids, or a timeline range.
nonisolated struct Selection: Codable, Hashable, Sendable {
    var ids: [String]? = nil
    var a_tl_ns: Int64? = nil
    var b_tl_ns: Int64? = nil
}

/// The `editor-open` event: `Engine.open_editor` opened this project.
nonisolated struct EditorOpen: Codable, Hashable, Sendable {
    var project_dir: String
}

/// Reply of `captions_status` (docs/PLAN.md G.7): the track captions come from (`mic`, else
/// `device_audio`, else `system_audio`; nil when the recording has no sound), the languages with
/// a saved transcript, how many caption items there are, the stored `output.captions` and the
/// current clip-layout fingerprint. `regenerate` is true when captions exist and the clips
/// changed since they were made.
nonisolated struct CaptionsStatus: Codable, Hashable, Sendable {
    var available: Bool
    var track: String?
    var cached: [String]
    var count: Int
    var captions: CaptionsInfo?
    var fingerprint: String
    var regenerate: Bool
    /// The captions among `count` that come from typed speech.
    var speech: SpeechStatus? = nil
}

/// Reply of `captions_audio`: the 16 kHz mono 16-bit WAV of one track, in recording time.
nonisolated struct CaptionsAudio: Codable, Hashable, Sendable {
    var path: String
    var track: String
    var sample_rate: Int
    var duration_ns: Int64
}

/// The caption part of the `captions_apply` and `speech_caption` replies; the rest is a
/// `DocUpdate`.
nonisolated struct CaptionsMade: Codable, Hashable, Sendable {
    var count: Int
}

/// The caption part of the `captions_remove` reply; the rest is a `DocUpdate`.
nonisolated struct CaptionsRemoved: Codable, Hashable, Sendable {
    var removed: Int
}
