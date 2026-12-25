import Foundation
import Observation

/// The state of Find Text to Hide (desktop SensitivePanel.svelte, ADR-113).
@Observable
final class SensitiveSearch {
    struct Suggestion: Identifiable, Equatable {
        var id: Int
        var found: SensitiveText
        /// Where it first shows on the timeline, and the place that does.
        var span: (start: Int64, end: Int64)
        var place: SensitiveText.Place
        var chosen = true

        static func == (a: Suggestion, b: Suggestion) -> Bool {
            a.id == b.id && a.found == b.found && a.chosen == b.chosen
        }
    }

    private(set) var found: [SensitiveText]?
    private var skipped: Set<Int> = []
    var style = RedactStyle.pixelate
    private(set) var looking = false
    private(set) var adding = false
    private(set) var error: String?

    init(found: [SensitiveText]? = nil) {
        self.found = found
    }

    /// What was found and shows on the timeline as it is now; nil before the search is done.
    func suggestions(in doc: Doc?) -> [Suggestion]? {
        found.map { found in
            doc.map { Self.suggestions(found, doc: $0) }?.map {
                var s = $0
                s.chosen = !skipped.contains(s.id)
                return s
            } ?? []
        }
    }

    func toggle(_ s: Suggestion) {
        if skipped.remove(s.id) == nil { skipped.insert(s.id) }
    }

    /// Returns false when the search was stopped.
    func look(_ model: EditorModel) async -> Bool {
        guard !looking else { return true }
        looking = true
        defer { looking = false }
        do {
            guard let found = try await model.findSensitive() else { return false }
            self.found = found
        } catch {
            self.error = EngineErrorText.of(error)
        }
        return true
    }

    /// Hides the chosen ones as one undo step.
    func hide(_ model: EditorModel) async -> Bool {
        let boxes = Self.boxes(suggestions(in: model.doc) ?? [], style: style, id: TextEdits.newID)
        guard !boxes.isEmpty, !adding else { return false }
        adding = true
        defer { adding = false }
        guard await model.send(.addRedactions(items: boxes)) else {
            error = model.errorMessage
            return false
        }
        return true
    }

    /// What was found and still shows on the timeline.
    nonisolated static func suggestions(_ found: [SensitiveText], doc: Doc) -> [Suggestion] {
        let clips = EditorTimelineMapping.clips(doc.edl)
        return found.enumerated().compactMap { i, text in
            for place in text.places {
                if let span = TimelineMath.onTimeline(
                    clips, startRecNs: place.start_rec_ns, endRecNs: place.end_rec_ns
                ).first {
                    return Suggestion(id: i, found: text, span: (span.0, span.1), place: place)
                }
            }
            return nil
        }
    }

    nonisolated static func boxes(_ suggestions: [Suggestion], style: RedactStyle, id: () -> String)
        -> [Redaction]
    {
        suggestions.filter(\.chosen).flatMap(\.found.places).map {
            Redaction(
                id: id(), start_rec_ns: $0.start_rec_ns, end_rec_ns: $0.end_rec_ns, rect_norm: $0.rect_norm,
                style: style)
        }
    }

    nonisolated static func label(_ kind: String) -> String {
        switch kind {
        case "email": "Email address"
        case "card": "Card number"
        case "key": "Access key"
        case "password": "Password"
        default: "Private text"
        }
    }
}
