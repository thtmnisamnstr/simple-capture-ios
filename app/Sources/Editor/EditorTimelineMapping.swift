import Foundation

/// What the timeline shows besides the document: waveform peaks read from the project's
/// `thumbs/` folder and which thumbnails are decoded in memory.
nonisolated struct EditorMediaState: Equatable, Sendable {
    /// `peaks-v1.bin`: every audio track mixed.
    var peaksAll: [UInt8] = []
    /// `peaks-mic-v1.bin`: the microphone.
    var peaksMic: [UInt8] = []
    /// `peaks-system-v1.bin`: device and system audio.
    var peaksSystem: [UInt8] = []
    var thumbs: TimelineThumbs?
    var cameraThumbs: TimelineThumbs?
    /// `peaks-take-<id>-v1.bin`: each camera take's microphone, by its camera track id.
    var takePeaks: [String: [UInt8]] = [:]
    /// The same files for voice-overs and music, by their track id.
    var voicePeaks: [String: [UInt8]] = [:]
    /// Each camera take's decoded thumbnails, by its camera track id.
    var takeThumbs: [String: TimelineThumbs] = [:]
}

/// Maps the engine document (`Doc`, `EditorState`) and `editor-media` state onto the timeline's
/// own `TimelineModel`, the way the desktop editor feeds its Timeline component
/// (engine/ui/src/routes/Editor.svelte, the `<Timeline …>` props).
nonisolated enum EditorTimelineMapping {
    static func clip(_ c: Clip) -> TimelineClip {
        TimelineClip(
            id: c.id, srcInRecNs: c.src_in_rec_ns, srcOutRecNs: c.src_out_rec_ns,
            speed: TimelineSpeed(num: Int64(c.speed.num), den: Int64(c.speed.den)), muted: c.muted,
            hidden: c.hidden, take: c.source, reversed: c.reversed, ramp: c.ramp)
    }

    static func clips(_ edl: Edl) -> [TimelineClip] { edl.clips.map(clip) }

    /// The document's own parts of the timeline. The editor adds selection, playhead, range,
    /// zoom and snapping (`EditorModel.timeline`).
    static func timeline(doc: Doc, tracks: [EditorTrack], media: EditorMediaState) -> TimelineModel {
        var m = TimelineModel()
        let main = clips(doc.edl)
        m.clips = main
        for c in TransitionEdits.cuts(doc.edl.clips) {
            guard let t = c.transition, let i = main.firstIndex(where: { $0.id == c.id }) else { continue }
            m.clips[i].transition = TransitionEdits.title(t)
        }
        let overlay = doc.camera_layout.overlays.first
        let camera = overlay.map { _ in clips(doc.cameraClips) }
        m.cameraClips = camera
        m.linked = doc.linked
        m.text = doc.text.map {
            TimelineSpanItem(
                id: $0.id, ownerID: $0.id, startTlNs: $0.start_tl_ns, endTlNs: $0.end_tl_ns,
                label: $0.content,
                style: .text)
        }
        m.blurs = doc.redactions.flatMap {
            TimelineSpanItem.blurItems(
                id: $0.id, startRecNs: $0.start_rec_ns, endRecNs: $0.end_rec_ns, black: $0.style == .black,
                clips: main)
        }
        m.zooms = doc.zooms.flatMap {
            TimelineSpanItem.recordingItems(
                id: $0.id, startRecNs: $0.start_rec_ns, endRecNs: $0.end_rec_ns, label: ZoomEdits.label($0),
                style: .zoom, clips: main)
        }
        m.drawings = doc.annotations.flatMap {
            TimelineSpanItem.recordingItems(
                id: $0.id, startRecNs: $0.start_rec_ns, endRecNs: $0.end_rec_ns,
                label: DrawEdits.label($0.kind), style: .draw, clips: main)
        }
        for s in doc.sounds {
            let music = VoiceEdits.isMusic(tracks, s)
            let item = TimelineSpanItem(
                id: s.id, ownerID: s.id, startTlNs: s.start_tl_ns, endTlNs: s.endTlNs,
                label: VoiceEdits.name(tracks, s.track_id), style: music ? .music : .voice,
                track: s.track_id, srcInNs: s.src_in_ns, rate: s.speed.rate)
            if music { m.music.append(item) } else { m.voices.append(item) }
        }
        m.pictures = doc.pictures.map {
            TimelineSpanItem(
                id: $0.id, ownerID: $0.id, startTlNs: $0.start_tl_ns, endTlNs: $0.end_tl_ns,
                label: PictureEdits.name($0), style: .picture)
        }
        m.voicePeaks = media.voicePeaks
        if overlay != nil {
            let cam = camera ?? main
            let st = TimelineMath.starts(cam)
            let takes = Set(tracks.filter { $0.take == $0.id }.map(\.id))
            m.cameraKeyMarks = doc.camera_layout.overlays
                .filter { doc.camera_layout.overlays.count == 1 || !takes.contains($0.track_id) }
                .flatMap(\.keyframes)
                .flatMap { TimelineMath.recToTl(cam, st, $0.t_rec_ns) }
        }
        m.audio = audioLanes(doc: doc, tracks: tracks, media: media, hasCamera: overlay != nil)
        m.thumbs = media.thumbs
        m.cameraThumbs = overlay == nil ? nil : media.cameraThumbs
        m.takeThumbs = media.takeThumbs
        return m
    }

    /// Sound lanes. With a camera the desktop draws device/system sound under the screen and the
    /// microphone under the camera; without one, every track's sound under the video.
    static func audioLanes(doc: Doc, tracks: [EditorTrack], media: EditorMediaState, hasCamera: Bool)
        -> [TimelineAudioLane]
    {
        // A camera take's microphone plays with its own clips (`takePeaks`), not the recording's.
        let audio = tracks.filter { $0.kind.isAudio && $0.take == nil }
        let takeMics = tracks.contains { $0.kind == .mic && $0.take != nil }
        func muted(_ ids: [String]) -> Bool {
            !ids.isEmpty && ids.allSatisfy { doc.audio_mix[$0]?.muted ?? false }
        }
        guard hasCamera else {
            guard !audio.isEmpty else { return [] }
            return [
                TimelineAudioLane(
                    id: "all", title: "Sound", peaks: media.peaksAll, follows: .main,
                    muted: muted(audio.map(\.id)))
            ]
        }
        var out: [TimelineAudioLane] = []
        let device = audio.filter { $0.kind != .mic }.map(\.id)
        if !device.isEmpty {
            out.append(
                TimelineAudioLane(
                    id: "system", title: "Device sound", peaks: media.peaksSystem, follows: .main,
                    muted: muted(device)))
        }
        let mic = audio.filter { $0.kind == .mic }.map(\.id)
        if !mic.isEmpty || takeMics {
            out.append(
                TimelineAudioLane(
                    id: "mic", title: "Microphone", peaks: media.peaksMic, follows: .camera,
                    muted: muted(mic),
                    takePeaks: media.takePeaks))
        }
        return out
    }

    /// Timeline length of the main track.
    static func duration(_ doc: Doc) -> Int64 { TimelineMath.starts(clips(doc.edl)).last ?? 0 }
}
