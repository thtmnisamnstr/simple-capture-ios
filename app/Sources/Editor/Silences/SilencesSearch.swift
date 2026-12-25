import Foundation
import Observation

/// The Remove Silences panel's state and behaviour, ported from
/// engine/ui/src/components/editor/SilencePanel.svelte: it asks the session's `silences` action
/// again whenever the level, the shortest length or the document changes (120 ms after a change,
/// at once the first time), starts at the suggested level, marks what it found on the timeline
/// and removes it all as one `delete_ranges` edit.
@Observable
final class SilencesSearch {
    /// The desktop's "For at least" choices.
    static let lengths: [(ms: Int64, label: String)] = [(500, "0.5 s"), (1000, "1 s"), (2000, "2 s")]
    static let levelRange: ClosedRange<Double> = -60 ... -20

    /// The level in dB, nil until the first answer brings the suggested one.
    var threshold: Double?
    var minMs: Int64 = 1000
    private(set) var found: Silences?
    private(set) var error: String?
    private(set) var busy = true
    private var foundKey: Key?

    /// What the search depends on; `run` is keyed on it.
    struct Key: Hashable {
        var threshold: Double?
        var minMs: Int64
        var revision: Int64
    }

    func key(revision: Int64) -> Key { Key(threshold: threshold, minMs: minMs, revision: revision) }

    /// Asks for the silences (called from `.task(id:)`, so a newer key cancels this one).
    func run(_ model: EditorModel) async {
        if found != nil {
            try? await Task.sleep(for: .milliseconds(120))
            if Task.isCancelled { return }
        }
        let key = key(revision: model.revision)
        do {
            let args = try EngineArgs.silences(threshold_db: threshold, min_ms: minMs)
            let s = try await model.request("silences", argsJSON: args, as: Silences.self)
            if Task.isCancelled { return }
            show(s, for: key)
            model.marks = Self.marks(s)
        } catch {
            if Task.isCancelled { return }
            self.error = EngineErrorText.of(error)
            model.marks = []
        }
        busy = false
    }

    func show(_ s: Silences, for key: Key) {
        found = s
        foundKey = key
        error = nil
        if threshold == nil { threshold = s.threshold_db.rounded() }
        busy = false
    }

    /// Removes every silence found, as one edit (desktop `remove`). True when it worked.
    @discardableResult
    func remove(_ model: EditorModel) async -> Bool {
        guard canRemove(revision: model.revision), let op = Self.removeOp(found) else { return false }
        busy = true
        defer { busy = false }
        let n = found?.ranges.count ?? 0
        if await model.send(op) {
            model.range = nil
            model.marks = []
            model.show(notice: n == 1 ? "Removed 1 silence" : "Removed \(n) silences")
            return true
        }
        error = model.errorMessage
        return false
    }

    /// False until the search has caught up with the level and the document: what was found before
    /// a change is no longer where the silences are.
    func canRemove(revision: Int64) -> Bool {
        !busy && foundKey == key(revision: revision) && Self.removeOp(found) != nil
    }

    /// The Auto button shows when the level is not the suggested one.
    var suggestion: Double? {
        guard let f = found, let t = threshold, f.suggested_db.rounded() != t else { return nil }
        return f.suggested_db.rounded()
    }

    var summary: String { Self.summary(found: found, error: error) }

    // MARK: Pure parts

    static func marks(_ s: Silences) -> [TimelineRange] {
        s.ranges.map { TimelineRange(startNs: $0.start_ns, endNs: $0.end_ns) }
    }

    /// The edit that removes `found`, or nil when there is nothing to remove or it would remove
    /// everything.
    static func removeOp(_ found: Silences?) -> EditOp? {
        guard let f = found, !f.ranges.isEmpty, f.removed_ns < f.duration_ns else { return nil }
        return .deleteRanges(ranges: f.ranges)
    }

    /// The status line under the controls (desktop wording).
    static func summary(found: Silences?, error: String?) -> String {
        if let error { return error }
        guard let f = found else { return "Listening…" }
        if f.ranges.isEmpty { return "No silences that long at this level." }
        if f.removed_ns >= f.duration_ns {
            return "Everything is quieter than this. Move the level to the left."
        }
        let n = f.ranges.count
        return
            "\(n) \(n == 1 ? "silence" : "silences"), \(TimelineMath.formatTime(f.removed_ns)) of \(TimelineMath.formatTime(f.duration_ns)). Marked on the timeline."
    }
}
