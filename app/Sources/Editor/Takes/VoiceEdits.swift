import Foundation

/// Voice-overs on the timeline (desktop ADR-106; `dragSound` and `voiceName` in
/// engine/ui/src/lib/editor.ts).
nonisolated enum VoiceEdits {
    static func name(_ tracks: [EditorTrack], _ id: String) -> String {
        let all = tracks.filter { $0.kind == .voiceOver }
        guard all.count > 1, let i = all.firstIndex(where: { $0.id == id }) else { return "Voice-over" }
        return "Voice-over \(i + 1)"
    }

    /// A voice-over after its lane item was dragged to `[start, end)`: moved, or trimmed at one end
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
