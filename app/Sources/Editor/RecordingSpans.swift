import Foundation

/// Something placed on a stretch of the recording: it stays on what it covers through cuts, moves
/// and speed changes.
nonisolated protocol RecordingSpan: Identifiable where ID == String {
    var id: String { get }
    var start_rec_ns: Int64 { get set }
    var end_rec_ns: Int64 { get set }
}

nonisolated extension Redaction: RecordingSpan {}
nonisolated extension Zoom: RecordingSpan {}
nonisolated extension Annotation: RecordingSpan {}

nonisolated enum RecordingSpans {
    /// The items showing at recording time `rec`.
    static func shown<T: RecordingSpan>(_ items: [T], at rec: Int64) -> [T] {
        items.filter { $0.start_rec_ns <= rec && rec < $0.end_rec_ns }
    }

    /// The selected item, if the selection is one item of `kind`.
    static func selected<T: RecordingSpan>(
        _ selection: Set<TimelineItemRef>, _ kind: TimelineItemKind, in items: [T]
    ) -> T? {
        let ids = selection.filter { $0.kind == kind }.map(\.id)
        guard ids.count == 1, let id = ids.first else { return nil }
        return items.first { $0.id == id }
    }

    /// Where an item first shows on the timeline.
    static func first(_ item: some RecordingSpan, doc: Doc) -> (Int64, Int64)? {
        TimelineMath.onTimeline(
            EditorTimelineMapping.clips(doc.edl), startRecNs: item.start_rec_ns, endRecNs: item.end_rec_ns
        ).first
    }

    /// The recording time under the playhead and the clip that plays it; nil on an empty timeline.
    static func at(_ playheadNs: Int64, doc: Doc) -> (rec: Int64, clip: TimelineClip)? {
        let clips = EditorTimelineMapping.clips(doc.edl)
        let st = TimelineMath.starts(clips)
        return TimelineMath.locate(clips, st, min(max(0, playheadNs), (st.last ?? 0) - 1)).map {
            ($0.recNs, clips[$0.index])
        }
    }
}
