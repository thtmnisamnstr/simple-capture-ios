import Foundation

/// The clip edits of the editor (docs/PLAN.md M3.3) as pure functions: each takes what the screen
/// knows (document, selection, range, playhead) and returns the `EditOp` or session request the
/// desktop editor sends for the same gesture (engine/ui/src/routes/Editor.svelte,
/// components/editor/Inspector.svelte and Timeline.svelte). `EditorModel` sends what these return;
/// unit tests compare them with the desktop's JSON.
nonisolated enum EditorEdits {
    /// The clip ids in a selection (screen and camera clips), in a stable order.
    static func clipIDs(_ selection: Set<TimelineItemRef>) -> [String] {
        selection.filter { $0.kind == .clip || $0.kind == .cameraClip }.map(\.id).sorted()
    }

    /// The track a clip belongs to: camera only once the camera is unlinked and holds the clip
    /// (desktop `trackOf`).
    static func track(of id: String, in doc: Doc) -> Track {
        if let cam = doc.camera_edl, cam.clips.contains(where: { $0.id == id }) { return .camera }
        return .screen
    }

    /// Split at the playhead (desktop `split`): every track while linked; once unlinked, only the
    /// track of the selected clips when they are all on one track. A selected sound is split alone.
    static func split(doc: Doc, selection: Set<TimelineItemRef>, playheadNs: Int64) -> EditOp {
        if selection.count == 1, let v = selection.first, v.kind.isSound {
            return .splitSound(id: v.id, at_tl_ns: playheadNs)
        }
        if let p = PictureEdits.selected(selection, in: doc), p.film != nil {
            return .splitPicture(id: p.id, at_tl_ns: playheadNs)
        }
        let tracks = Set(clipIDs(selection).map { Self.track(of: $0, in: doc) })
        let track: Track? = !doc.linked && tracks.count == 1 ? tracks.first : nil
        return .split(at_tl_ns: playheadNs, track: track)
    }

    /// What copy, cut and delete act on (desktop `selection()`): a non-empty range first, else
    /// the selected clips, else nothing.
    static func target(selection: Set<TimelineItemRef>, range: TimelineRange?) -> Selection? {
        if let r = range, r.endNs != r.startNs {
            return Selection(a_tl_ns: min(r.startNs, r.endNs), b_tl_ns: max(r.startNs, r.endNs))
        }
        let ids = clipIDs(selection)
        return ids.isEmpty ? nil : Selection(ids: ids)
    }

    /// Ripple delete of the selected clips, or of the range (desktop `deleteSelection`).
    static func delete(selection: Set<TimelineItemRef>, range: TimelineRange?) -> EditOp? {
        guard let s = target(selection: selection, range: range) else { return nil }
        if let ids = s.ids { return .deleteClips(ids: ids) }
        return .deleteRange(a_tl_ns: s.a_tl_ns ?? 0, b_tl_ns: s.b_tl_ns ?? 0)
    }

    static func duplicate(selection: Set<TimelineItemRef>) -> EditOp? {
        let ids = clipIDs(selection)
        return ids.isEmpty ? nil : .duplicate(ids: ids)
    }

    /// The engine's speeds (sc_core SPEEDS; desktop `SPEEDS`).
    static let speeds: [(speed: Speed, label: String)] = TimelineMath.speeds.map {
        (Speed(num: Int($0.speed.num), den: Int($0.speed.den)), $0.label)
    }

    static func setSpeed(selection: Set<TimelineItemRef>, speed: Speed) -> EditOp? {
        let ids = clipIDs(selection)
        return ids.isEmpty ? nil : .setSpeed(ids: ids, speed: speed)
    }

    static func setMuted(selection: Set<TimelineItemRef>, muted: Bool) -> EditOp? {
        let ids = clipIDs(selection)
        return ids.isEmpty ? nil : .setMuted(ids: ids, muted: muted)
    }

    static func trim(clip: TimelineItemRef, edge: TimelineEdge, recNs: Int64) -> EditOp {
        .trim(clip_id: clip.id, edge: edge == .start ? .start : .end, rec_ns: recNs)
    }

    static func move(clip: TimelineItemRef, toIndex: Int) -> EditOp {
        .moveClip(id: clip.id, to_index: toIndex)
    }

    static func slide(clip: TimelineItemRef, byNs: Int64) -> EditOp {
        .slideClip(id: clip.id, by_tl_ns: byNs)
    }

    /// A text item moved or trimmed on its lane (desktop `ontextmove`).
    static func retimeText(doc: Doc, id: String, startNs: Int64, endNs: Int64) -> EditOp? {
        guard var item = doc.text.first(where: { $0.id == id }) else { return nil }
        if startNs != item.start_tl_ns, endNs == item.end_tl_ns {
            item.motion = Movement.keys(item.motion, from: startNs - item.start_tl_ns)
        }
        item.start_tl_ns = startNs
        item.end_tl_ns = endNs
        return .upsertText(item: item)
    }

    /// A blur box's appearance moved or trimmed (desktop `onblurmove`): the new span is measured
    /// in recording time in the clip under its start.
    static func retimeBlur(doc: Doc, id: String, startNs: Int64, endNs: Int64) -> EditOp? {
        retimed(doc.redactions, doc: doc, id: id, startNs, endNs).map { .upsertRedaction(item: $0) }
    }

    /// An item of any lane but the clips' moved or trimmed.
    static func retime(doc: Doc, ref: TimelineItemRef, startNs: Int64, endNs: Int64) -> EditOp? {
        switch ref.kind {
        case .text: retimeText(doc: doc, id: ref.id, startNs: startNs, endNs: endNs)
        case .blur: retimeBlur(doc: doc, id: ref.id, startNs: startNs, endNs: endNs)
        case .zoom:
            retimed(doc.zooms, doc: doc, id: ref.id, startNs, endNs).map(ZoomEdits.upsert)
        case .draw:
            retimed(doc.annotations, doc: doc, id: ref.id, startNs, endNs).map { .upsertAnnotation(item: $0) }
        case .voice, .music: VoiceEdits.retimed(doc, ref.id, startNs, endNs).map { .upsertSound(item: $0) }
        case .picture:
            doc.pictures.first { $0.id == ref.id }.map {
                .upsertPicture(item: PictureEdits.shown($0, from: startNs, to: endNs))
            }
        case .clip, .cameraClip: nil
        }
    }

    private static func retimed<T: RecordingSpan>(
        _ items: [T], doc: Doc, id: String, _ startNs: Int64, _ endNs: Int64
    ) -> T? {
        guard var item = items.first(where: { $0.id == id }),
            let span = TimelineMath.recSpan(EditorTimelineMapping.clips(doc.edl), startNs, endNs)
        else { return nil }
        item.start_rec_ns = span.0
        item.end_rec_ns = span.1
        return item
    }

    /// Deletes one item of any lane but the clips'.
    static func delete(_ ref: TimelineItemRef) -> EditOp? {
        switch ref.kind {
        case .text: .deleteText(ids: [ref.id])
        case .blur: .deleteRedactions(ids: [ref.id])
        case .zoom: .deleteZooms(ids: [ref.id])
        case .draw: .deleteAnnotations(ids: [ref.id])
        case .voice, .music: .deleteSounds(ids: [ref.id])
        case .picture: .deletePictures(ids: [ref.id])
        case .clip, .cameraClip: nil
        }
    }

    /// Mark In (desktop key I): the range starts at the playhead and keeps its end, or runs to
    /// the end of the timeline.
    static func markIn(range: TimelineRange?, playheadNs: Int64, durationNs: Int64) -> TimelineRange {
        TimelineRange(startNs: playheadNs, endNs: range.map { max($0.endNs, playheadNs) } ?? durationNs)
    }

    /// Mark Out (desktop key O): the range ends at the playhead and keeps its start, or starts at 0.
    static func markOut(range: TimelineRange?, playheadNs: Int64) -> TimelineRange {
        TimelineRange(startNs: range.map { min($0.startNs, playheadNs) } ?? 0, endNs: playheadNs)
    }

    /// A marked range as the engine takes it; nil when it has no length.
    static func span(_ r: TimelineRange) -> TimeSpanNs? {
        r.startNs == r.endNs ? nil : TimeSpanNs(min(r.startNs, r.endNs), max(r.startNs, r.endNs))
    }

    /// Selection after a tap on the timeline (desktop `onselect`; Command or Shift adds).
    static func select(_ ref: TimelineItemRef?, additive: Bool, in selection: Set<TimelineItemRef>)
        -> Set<TimelineItemRef>
    {
        guard let ref else { return [] }
        guard additive else { return [ref] }
        var out = selection.filter { $0.kind == ref.kind || isClip($0.kind) && isClip(ref.kind) }
        if out.contains(ref) { out.remove(ref) } else { out.insert(ref) }
        return out
    }

    /// Drops selected items the document no longer has (desktop `absorb`).
    static func prune(_ selection: Set<TimelineItemRef>, doc: Doc) -> Set<TimelineItemRef> {
        let clips = Set(doc.edl.clips.map(\.id) + (doc.camera_edl?.clips.map(\.id) ?? []))
        let text = Set(doc.text.map(\.id))
        let boxes = Set(doc.redactions.map(\.id))
        let zooms = Set(doc.zooms.map(\.id))
        let drawings = Set(doc.annotations.map(\.id))
        let sounds = Set(doc.sounds.map(\.id))
        let pictures = Set(doc.pictures.map(\.id))
        return selection.filter {
            switch $0.kind {
            case .clip, .cameraClip: clips.contains($0.id)
            case .text: text.contains($0.id)
            case .blur: boxes.contains($0.id)
            case .zoom: zooms.contains($0.id)
            case .draw: drawings.contains($0.id)
            case .voice, .music: sounds.contains($0.id)
            case .picture: pictures.contains($0.id)
            }
        }
    }

    static func isClip(_ k: TimelineItemKind) -> Bool { k == .clip || k == .cameraClip }

    /// The selected clips themselves, screen then camera.
    static func selectedClips(doc: Doc, selection: Set<TimelineItemRef>) -> [Clip] {
        let ids = Set(clipIDs(selection))
        return (doc.edl.clips + (doc.camera_edl?.clips ?? [])).filter { ids.contains($0.id) }
    }
}
