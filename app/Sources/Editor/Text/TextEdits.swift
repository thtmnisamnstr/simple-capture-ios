import Foundation

/// The text edits of the desktop editor (engine/ui/src/routes/Editor.svelte `addText`,
/// `deleteText`, `duplicateText`, `orderText`, `textChange`) as pure functions returning the
/// `EditOp` it sends. Every text change is a whole-item `upsert_text`.
nonisolated enum TextEdits {
    /// A fresh id in the desktop's form (`crypto.randomUUID()`: lowercase).
    static func newID() -> String { UUID().uuidString.lowercased() }

    static func upsert(_ item: TextItem) -> EditOp { .upsertText(item: item) }

    static func add(id: String, playheadNs: Int64, durationNs: Int64, style: TextStyle?) -> (EditOp, TextItem)
    {
        let item = TextStyling.itemForAdding(
            id: id, playheadNs: playheadNs, durationNs: durationNs, style: style)
        return (.upsertText(item: item), item)
    }

    static func delete(_ id: String) -> EditOp { .deleteText(ids: [id]) }

    static func duplicate(_ item: TextItem, id: String) -> (EditOp, TextItem) {
        let copy = TextStyling.duplicate(item, id: id)
        return (.upsertText(item: copy), copy)
    }

    /// Bring to Front (`dir` 1) or Send to Back (-1); nil when nothing would change.
    static func order(_ item: TextItem, dir: Int, in doc: Doc) -> EditOp? {
        guard let layer = TextStyling.layer(toward: dir, of: item, among: doc.text) else { return nil }
        var next = item
        next.layer = layer
        return .upsertText(item: next)
    }

    /// The selected text item, if the selection is one text item.
    static func selected(_ selection: Set<TimelineItemRef>, in doc: Doc?) -> TextItem? {
        let ids = selection.filter { $0.kind == .text }.map(\.id)
        guard ids.count == 1, let id = ids.first else { return nil }
        return doc?.text.first { $0.id == id }
    }

    /// Where the playhead goes when an item is picked and the playhead is outside it (desktop
    /// `selectText`): half a second in, or its middle when shorter; nil when it is inside.
    static func seekInto(start: Int64, end: Int64, playheadNs: Int64) -> Int64? {
        guard playheadNs < start || playheadNs >= end else { return nil }
        return start + min(500_000_000, (end - start) / 2)
    }

    /// Where new text is first fully drawn: its start plus its in animation (at its own start
    /// an in animation has not drawn anything yet, so the preview would have nothing to touch).
    static func visibleAt(_ item: TextItem) -> Int64 {
        let lenS = TextStyling.lengthS(item)
        let inNs = Int64((TextStyling.animDurations(item.anim, lenS: lenS).in * 1e9).rounded())
        return min(item.start_tl_ns + inNs, max(item.start_tl_ns, item.end_tl_ns - 1))
    }

    /// Text items in timeline order, for the panel's list.
    static func sorted(_ text: [TextItem]) -> [TextItem] {
        text.sorted { ($0.start_tl_ns, $0.id) < ($1.start_tl_ns, $1.id) }
    }

    /// The first line of an item, for lists and labels.
    static func title(_ item: TextItem) -> String {
        let first =
            item.content.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return first.trimmingCharacters(in: .whitespaces).isEmpty ? "Text" : first
    }
}
