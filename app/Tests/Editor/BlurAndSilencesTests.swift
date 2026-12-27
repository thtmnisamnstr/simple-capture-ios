import Foundation
import Testing

@testable import SimpleCapture

private let NS: Int64 = 1_000_000_000

/// Blur boxes (desktop editor.ts `newSpan`, `dragRect`; Editor.svelte `addBlur`).
@MainActor @Suite struct BlurEditsTests {
    /// A new box in a clip that ends at 6 s.
    private func box(_ id: String, rec: Int64) -> Redaction {
        let clip = EditorTimelineMapping.clip(EditorEditsTests.clip("a", 0, 6 * NS))
        let span = BlurEdits.newSpan(rec: rec, clip: clip)
        return Redaction(
            id: id, start_rec_ns: span.start, end_rec_ns: span.end, rect_norm: BlurEdits.defaultRect,
            style: .pixelate)
    }

    @Test func newBoxIsTheDesktops() throws {
        let b = box("r", rec: NS)
        try TextStylingTests.expectJSON(
            b,
            #"{"id":"r","start_rec_ns":1000000000,"end_rec_ns":4000000000,"rect_norm":{"x":0.35,"y":0.4,"w":0.3,"h":0.2},"style":"pixelate"}"#
        )
        // Near the clip's end it starts 0.1 s before the end and stops there.
        let late = box("r", rec: 6 * NS)
        #expect(late.start_rec_ns == 6 * NS - 100_000_000 && late.end_rec_ns == 6 * NS)
    }

    @Test func addUsesTheRecordingTimeUnderThePlayhead() throws {
        let doc = try EditorEditsTests.doc()  // clips a 0–2 s, b 2–4 s, c 4–6 s
        var d = doc
        d.edl.clips[1].src_in_rec_ns = 10 * NS
        d.edl.clips[1].src_out_rec_ns = 12 * NS
        let b = try #require(BlurEdits.add(id: "x", doc: d, playheadNs: 3 * NS))
        #expect(b.start_rec_ns == 11 * NS && b.end_rec_ns == 12 * NS)
        // Past the end: the last frame.
        let last = try #require(BlurEdits.add(id: "y", doc: d, playheadNs: 99 * NS))
        #expect(last.end_rec_ns == 6 * NS)
    }

    @Test func styleAndDeleteOps() throws {
        let b = box("r", rec: 0)
        #expect(BlurEdits.setStyle(b, .pixelate) == nil)
        let op = try #require(BlurEdits.setStyle(b, .black))
        let tree = try MirrorCheck.tree(try EngineArgs.edit(op))
        #expect(tree["op"]?["op"]?.stringValue == "upsert_redaction")
        #expect(tree["op"]?["item"]?["style"]?.stringValue == "black")
        try EditorEditsTests.expectEdit(BlurEdits.delete("r"), #"{"op":"delete_redactions","ids":["r"]}"#)
    }

    @Test func dragMovesInsideThePicture() {
        let r = RectNorm(x: 0.35, y: 0.4, w: 0.3, h: 0.2)
        #expect(
            close(
                BlurEdits.dragRect(r, dx: 0.1, dy: -0.1, corner: nil),
                RectNorm(x: 0.45, y: 0.3, w: 0.3, h: 0.2)))
        #expect(BlurEdits.dragRect(r, dx: 1, dy: 1, corner: nil) == RectNorm(x: 0.7, y: 0.8, w: 0.3, h: 0.2))
        #expect(BlurEdits.dragRect(r, dx: -1, dy: -1, corner: nil) == RectNorm(x: 0, y: 0, w: 0.3, h: 0.2))
    }

    @Test func cornersResizeAndKeepAMinimum() {
        let r = RectNorm(x: 0.2, y: 0.2, w: 0.4, h: 0.4)
        let grown = BlurEdits.dragRect(r, dx: 0.1, dy: 0.1, corner: (1, 1))
        #expect(abs(grown.w - 0.5) < 1e-9 && abs(grown.h - 0.5) < 1e-9 && grown.x == 0.2)
        let topLeft = BlurEdits.dragRect(r, dx: -0.5, dy: 0.5, corner: (-1, -1))
        #expect(topLeft.x == 0 && abs(topLeft.y - 0.58) < 1e-9 && abs(topLeft.h - 0.02) < 1e-9)
    }

    @Test func drawnBoxesAreNormalizedAndBigEnough() {
        let r = BlurEdits.drawnRect(from: PointF(x: 0.6, y: 0.9), to: PointF(x: 0.2, y: 1.4))
        #expect(r.map { close($0, RectNorm(x: 0.2, y: 0.9, w: 0.4, h: 0.1)) } == true)
        #expect(BlurEdits.drawnRect(from: PointF(x: 0.5, y: 0.5), to: PointF(x: 0.51, y: 0.9)) == nil)
    }

    @Test func shownAndSelected() throws {
        var doc = try EditorEditsTests.doc()
        let a = box("a", rec: 0)
        let b = box("b", rec: 4 * NS)
        doc.redactions = [a, b]
        #expect(BlurEdits.shown(doc.redactions, at: NS).map(\.id) == ["a"])
        #expect(BlurEdits.shown(doc.redactions, at: 3 * NS).isEmpty)
        #expect(BlurEdits.selected([.blur("b")], in: doc)?.id == "b")
        #expect(BlurEdits.selected([.blur("b"), .text("t")], in: doc)?.id == "b")
        #expect(BlurEdits.firstSpan(b, doc: doc).map { [$0.0, $0.1] } == [4 * NS, 6 * NS])
    }
}

private func close(_ a: RectNorm, _ b: RectNorm) -> Bool {
    abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9 && abs(a.w - b.w) < 1e-9 && abs(a.h - b.h) < 1e-9
}

/// Remove Silences (desktop SilencePanel.svelte).
@MainActor @Suite struct SilencesSearchTests {
    static func found() throws -> Silences {
        try EditorFixtures.decode(Silences.self, "editor-silences.json")
    }

    @Test func summariesUseTheDesktopWording() throws {
        #expect(SilencesSearch.summary(found: nil, error: nil) == "Listening…")
        #expect(SilencesSearch.summary(found: nil, error: "boom") == "boom")
        var s = try Self.found()
        #expect(
            SilencesSearch.summary(found: s, error: nil)
                == "4 silences, 0:01.7 of 0:02.9. Marked on the timeline.")
        s.ranges = [s.ranges[0]]
        #expect(SilencesSearch.summary(found: s, error: nil).hasPrefix("1 silence, "))
        s.ranges = []
        #expect(SilencesSearch.summary(found: s, error: nil) == "No silences that long at this level.")
        s = try Self.found()
        s.removed_ns = s.duration_ns
        #expect(
            SilencesSearch.summary(found: s, error: nil)
                == "Everything is quieter than this. Move the level to the left.")
    }

    @Test func removeIsOneDeleteRangesEdit() throws {
        let s = try Self.found()
        try EditorEditsTests.expectEdit(
            SilencesSearch.removeOp(s),
            #"{"op":"delete_ranges","ranges":[[0,450000000],[1250000000,1950000000],[2000000000,2150471160],[2425531914,2875531914]]}"#
        )
        var all = s
        all.removed_ns = all.duration_ns
        #expect(SilencesSearch.removeOp(all) == nil)
        all.ranges = []
        #expect(SilencesSearch.removeOp(all) == nil)
        #expect(SilencesSearch.removeOp(nil) == nil)
    }

    @Test func foundRangesBecomeTimelineMarks() throws {
        let marks = SilencesSearch.marks(try Self.found())
        #expect(marks.count == 4)
        #expect(marks[1] == TimelineRange(startNs: 1_250_000_000, endNs: 1_950_000_000))
    }

    @Test func theSuggestedLevelShowsOnlyWhenDifferent() throws {
        let search = SilencesSearch()
        #expect(search.suggestion == nil)
        #expect(search.key(revision: 3) == .init(threshold: nil, minMs: 1000, revision: 3))
        search.threshold = -40
        #expect(search.key(revision: 3) != search.key(revision: 4))
    }

    @Test func whatWasFoundBeforeAnEditIsNotRemoved() throws {
        let search = SilencesSearch()
        search.threshold = -40
        #expect(!search.canRemove(revision: 3), "nothing found yet")
        search.show(try Self.found(), for: search.key(revision: 3))
        #expect(search.canRemove(revision: 3))
        #expect(!search.canRemove(revision: 4), "the document changed")
        search.threshold = -45
        #expect(!search.canRemove(revision: 3), "another level")
    }

    @Test func searchArgumentsAreTheDesktops() throws {
        let args = try EngineArgs.silences(threshold_db: -45, min_ms: 1000)
        let tree = try MirrorCheck.tree(args)
        #expect(tree["threshold_db"]?.doubleValue == -45)
        #expect(tree["min_ms"] == 1000)
    }
}
