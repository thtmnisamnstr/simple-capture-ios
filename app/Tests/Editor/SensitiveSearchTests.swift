import Foundation
import Testing

@testable import SimpleCapture

private let NS: Int64 = 1_000_000_000

/// Find Text to Hide (desktop ADR-113): what is suggested and the boxes that hide it.
@MainActor @Suite struct SensitiveSearchTests {
    private static let box = RectNorm(x: 0.1, y: 0.2, w: 0.3, h: 0.05)

    private static func text(_ kind: String, _ spans: (Int64, Int64)...) -> SensitiveText {
        SensitiveText(
            kind: kind, text: "x",
            places: spans.map {
                SensitiveText.Place(start_rec_ns: $0.0 * NS, end_rec_ns: $0.1 * NS, rect_norm: box)
            })
    }

    @Test func onlyWhatStillShowsIsSuggested() throws {
        var doc = try EditorEditsTests.doc()  // clips a 0–2 s, b 2–4 s, c 4–6 s
        doc.edl.clips.remove(at: 1)
        let found = [Self.text("email", (2, 3)), Self.text("card", (2, 3), (4, 5))]
        let out = SensitiveSearch.suggestions(found, doc: doc)
        #expect(out.map(\.id) == [1], "the cut one is left out")
        #expect(out.first?.span.start == 2 * NS && out.first?.span.end == 3 * NS)
        #expect(out.first?.place.start_rec_ns == 4 * NS)
    }

    /// The list stays open while the timeline changes under it.
    @Test func theListFollowsTheTimelineAndKeepsWhatWasLeftOut() throws {
        let search = SensitiveSearch(found: [Self.text("email", (0, 1)), Self.text("card", (2, 3))])
        let doc = try EditorEditsTests.doc()
        var list = try #require(search.suggestions(in: doc))
        #expect(list.map(\.id) == [0, 1] && list.allSatisfy(\.chosen))
        search.toggle(list[1])

        var cut = doc
        cut.edl.clips.remove(at: 0)
        list = try #require(search.suggestions(in: cut))
        #expect(list.map(\.id) == [1] && list[0].span.start == 0, "moved up, and the cut one is gone")
        #expect(!list[0].chosen)

        list = try #require(search.suggestions(in: doc))
        #expect(list.map(\.chosen) == [true, false], "back after Undo, as it was")
        search.toggle(list[1])
        #expect(search.suggestions(in: doc)?.allSatisfy(\.chosen) == true)
    }

    @Test func everyPlaceOfAChosenOneGetsABox() throws {
        let doc = try EditorEditsTests.doc()
        var out = SensitiveSearch.suggestions(
            [Self.text("email", (0, 1), (4, 5)), Self.text("card", (1, 2))], doc: doc)
        out[1].chosen = false
        var n = 0
        let boxes = SensitiveSearch.boxes(out, style: .black) {
            n += 1
            return "b\(n)"
        }
        #expect(boxes.map(\.id) == ["b1", "b2"])
        #expect(boxes.map(\.start_rec_ns) == [0, 4 * NS])
        #expect(boxes.allSatisfy { $0.style == .black && $0.rect_norm == Self.box })
    }

    @Test func aKindFromALaterVersionStillHasAName() {
        #expect(SensitiveSearch.label("email") == "Email address")
        #expect(SensitiveSearch.label("passport") == "Private text")
    }
}
