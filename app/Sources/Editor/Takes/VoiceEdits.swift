import Foundation

/// Voice-overs and music on the timeline (desktop ADR-106, ADR-122; `dragSound` and `soundName`
/// in engine/ui/src/lib/editor.ts).
nonisolated enum VoiceEdits {
    static func name(_ tracks: [EditorTrack], _ id: String) -> String {
        let track = tracks.first { $0.id == id }
        if let name = track?.name, !name.isEmpty { return name }
        if track?.kind == .music { return "Music" }
        let all = tracks.filter { $0.kind == .voiceOver && $0.name == nil }
        guard all.count > 1, let i = all.firstIndex(where: { $0.id == id }) else { return "Voice-over" }
        return "Voice-over \(i + 1)"
    }

    static let fadeMaxNs: Int64 = 10_000_000_000
    /// How much quieter music gets while someone speaks (desktop `DUCK_DB`).
    static let duckDB = 12.0

    static func isMusic(_ tracks: [EditorTrack], _ s: Sound) -> Bool {
        tracks.contains { $0.id == s.track_id && $0.kind == .music }
    }

    /// The timeline item of a sound.
    static func ref(_ tracks: [EditorTrack], _ s: Sound) -> TimelineItemRef {
        isMusic(tracks, s) ? .music(s.id) : .voice(s.id)
    }

    /// A sound after its lane item was dragged to `[start, end)`: moved, or trimmed at one end
    /// without moving what is said. Rust keeps the end inside the file.
    static func retimed(_ doc: Doc, _ id: String, _ start: Int64, _ end: Int64) -> Sound? {
        guard var s = doc.sounds.first(where: { $0.id == id }) else { return nil }
        let was = (start: s.start_tl_ns, end: s.endTlNs)
        if start != was.start, end == was.end {
            let by = max(start - was.start, -s.src_in_ns, -was.start)
            s.start_tl_ns += by
            s.src_in_ns += by
        } else if start == was.start {
            s.src_out_ns += end - was.end
        } else {
            s.start_tl_ns = max(0, start)
        }
        return s
    }
}
