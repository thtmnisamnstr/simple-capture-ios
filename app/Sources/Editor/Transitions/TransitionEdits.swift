import Foundation

/// How one clip takes over from the one before it (engine/ui/src/lib/transitions.ts, desktop
/// ADR-123).
nonisolated enum TransitionEdits {
    static let kinds: [(kind: String, label: String)] = [
        ("dissolve", "Dissolve"),
        ("black", "Fade Through Black"),
        ("white", "Fade Through White"),
        ("slide", "Slide"),
        ("slide_up", "Slide Up"),
        ("wipe", "Wipe"),
    ]
    static let startNs: Int64 = 500_000_000
    /// Seconds, as the length slider has them.
    static let lengths = 0.1...2.0
    static let fades = 0.0...5.0

    static func name(_ kind: String) -> String { kinds.first { $0.kind == kind }?.label ?? "Other" }

    static func title(_ t: Transition) -> String { "\(name(t.kind)), \(seconds(t.len_ns))" }

    static func seconds(_ ns: Int64) -> String { String(format: "%.1f s", Double(ns) / 1e9) }

    /// A fade's length, or "Off".
    static func fade(_ s: Double) -> String { s < 0.05 ? "Off" : String(format: "%.1f s", s) }

    static func ns(_ seconds: Double) -> Int64 { Int64((seconds * 10).rounded()) * 100_000_000 }

    /// The clips that follow another one with nothing between them.
    static func cuts(_ clips: [Clip]) -> [Clip] {
        zip(clips, clips.dropFirst()).compactMap { $0.hidden || $1.hidden ? nil : $1 }
    }

    /// The cuts the Transitions tool changes: those into the selected clips, else the one nearest
    /// to the playhead.
    static func here(_ clips: [Clip], selected: Set<String>, playheadNs: Int64) -> [Clip] {
        let all = cuts(clips)
        let picked = all.filter { selected.contains($0.id) }
        guard picked.isEmpty else { return picked }
        let starts = TimelineMath.starts(clips.map(EditorTimelineMapping.clip))
        let at = Dictionary(uniqueKeysWithValues: zip(clips.map(\.id), starts))
        return all.min { abs((at[$0.id] ?? 0) - playheadNs) < abs((at[$1.id] ?? 0) - playheadNs) }
            .map { [$0] } ?? []
    }

    /// What the picker shows for some cuts.
    enum Shown: Hashable, Sendable {
        case none
        case one(String)
        /// They don't have the same one.
        case mixed

        var known: Bool {
            guard case .one(let kind) = self else { return true }
            return kinds.contains { $0.kind == kind }
        }
    }

    static func shown(_ cuts: [Clip]) -> Shown {
        let all = Set(cuts.map { $0.transition?.kind })
        guard all.count == 1, let kind = all.first else { return cuts.isEmpty ? .none : .mixed }
        return kind.map { .one($0) } ?? .none
    }

    static func set(_ cuts: [Clip], _ transition: Transition?) -> EditOp {
        .setTransition(ids: cuts.map(\.id), transition: transition)
    }
}
