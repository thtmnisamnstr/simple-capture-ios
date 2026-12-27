import Foundation
import Testing

@testable import SimpleCapture

@MainActor @Suite struct LateMessageTests {
    /// An edit is answered twice, and the second answer can come after the playhead has moved.
    @Test func aLateAnswerToAnEditLeavesThePlayhead() throws {
        let model = EditorModel(app: AppModel(), projectDir: "/nowhere")
        var u = try EditorFixtures.decode(DocUpdate.self, "event-editor-doc.json")
        model.absorb(u)
        model.seek(300_000_000, done: true)
        model.handle(.editorDoc(u))
        #expect(model.playheadNs == 300_000_000)
        u.revision = (u.revision ?? 0) + 1
        model.handle(.editorDoc(u))
        #expect(model.playheadNs == u.playhead_tl_ns, "a new one moves it")
    }
}

private let NS: Int64 = 1_000_000_000

/// Each clip edit produces the `EditOp` (and session request) the desktop editor sends for the
/// same gesture (engine/ui/src/routes/Editor.svelte, components/editor/Inspector.svelte). The
/// expected JSON is written the way the desktop's `editor.edit(op)` serializes it.
@Suite struct EditorEditsTests {
    static func clip(_ id: String, _ a: Int64, _ b: Int64, speed: Speed = .one, muted: Bool = false) -> Clip {
        Clip(id: id, src_in_rec_ns: a, src_out_rec_ns: b, speed: speed, muted: muted)
    }

    static func doc(camera: [Clip]? = nil, overlay: Bool = false) throws -> Doc {
        let fixture = try EditorFixtures.decode(EditorState.self, "editor-state.json")
        var d = fixture.doc
        d.edl = Edl(clips: [clip("a", 0, 2 * NS), clip("b", 2 * NS, 4 * NS), clip("c", 4 * NS, 6 * NS)])
        d.camera_edl = camera.map { Edl(clips: $0) }
        if !overlay { d.camera_layout.overlays = [] }
        d.text = []
        d.redactions = []
        d.zooms = []
        d.annotations = []
        d.sounds = []
        return d
    }

    /// `args` (the JSON `EditorSession.call("edit", …)` receives) equals `expected`.
    static func expectEdit(
        _ op: EditOp?, _ expected: String, sourceLocation: SourceLocation = #_sourceLocation
    )
        throws
    {
        let op = try #require(op, sourceLocation: sourceLocation)
        let args = try EngineArgs.edit(op)
        let want = #"{"op":\#(expected),"coalesce":null}"#
        let diff = MirrorCheck.difference(try MirrorCheck.tree(want), try MirrorCheck.tree(args))
        #expect(diff == nil, "\(args)", sourceLocation: sourceLocation)
    }

    @Test func splitWhileLinkedSplitsEveryTrack() throws {
        let d = try Self.doc()
        try Self.expectEdit(
            EditorEdits.split(doc: d, selection: [.clip("b")], playheadNs: 3 * NS),
            #"{"op":"split","at_tl_ns":3000000000,"track":null}"#)
    }

    /// Desktop ADR-106: `dragSound`, delete and split of a voice-over.
    @Test func voiceOversMoveTrimSplitAndDelete() throws {
        var d = try Self.doc()
        d.sounds = [
            Sound(id: "v", track_id: "voice-1", start_tl_ns: NS, src_in_ns: NS / 2, src_out_ns: 2 * NS)
        ]
        let end = NS + 3 * NS / 2
        func item(_ start: Int64, _ srcIn: Int64, _ srcOut: Int64) -> String {
            #"{"op":"upsert_sound","item":{"id":"v","track_id":"voice-1","start_tl_ns":\#(start),"src_in_ns":\#(srcIn),"src_out_ns":\#(srcOut)}}"#
        }
        func drag(_ a: Int64, _ b: Int64) -> EditOp? {
            EditorEdits.retime(doc: d, ref: .voice("v"), startNs: a, endNs: b)
        }
        try Self.expectEdit(drag(2 * NS, end + NS), item(2 * NS, NS / 2, 2 * NS))
        // The start edge stops where the file starts, and what is said stays in place.
        try Self.expectEdit(drag(NS + NS / 4, end), item(NS + NS / 4, 3 * NS / 4, 2 * NS))
        try Self.expectEdit(drag(0, end), item(NS / 2, 0, 2 * NS))
        try Self.expectEdit(drag(NS, end - NS / 4), item(NS, NS / 2, 2 * NS - NS / 4))
        try Self.expectEdit(EditorEdits.delete(.voice("v")), #"{"op":"delete_sounds","ids":["v"]}"#)
        try Self.expectEdit(
            EditorEdits.split(doc: d, selection: [.voice("v")], playheadNs: 2 * NS),
            #"{"op":"split_sound","id":"v","at_tl_ns":2000000000}"#)
    }

    @Test func splitWhenUnlinkedSplitsOnlyTheSelectedTrack() throws {
        let cam = [Self.clip("k1", 0, 6 * NS)]
        let d = try Self.doc(camera: cam, overlay: true)
        try Self.expectEdit(
            EditorEdits.split(doc: d, selection: [.cameraClip("k1")], playheadNs: NS),
            #"{"op":"split","at_tl_ns":1000000000,"track":"camera"}"#)
        try Self.expectEdit(
            EditorEdits.split(doc: d, selection: [.clip("a")], playheadNs: NS),
            #"{"op":"split","at_tl_ns":1000000000,"track":"screen"}"#)
        // Clips on both tracks selected: every track, as on the desktop.
        try Self.expectEdit(
            EditorEdits.split(doc: d, selection: [.clip("a"), .cameraClip("k1")], playheadNs: NS),
            #"{"op":"split","at_tl_ns":1000000000,"track":null}"#)
    }

    @Test func deleteRipplesTheSelectedClips() throws {
        try Self.expectEdit(
            EditorEdits.delete(selection: [.clip("c"), .clip("a")], range: nil),
            #"{"op":"delete_clips","ids":["a","c"]}"#)
    }

    @Test func deleteTakesTheRangeFirst() throws {
        let r = TimelineRange(startNs: 5 * NS, endNs: NS)
        try Self.expectEdit(
            EditorEdits.delete(selection: [.clip("a")], range: r),
            #"{"op":"delete_range","a_tl_ns":1000000000,"b_tl_ns":5000000000}"#)
    }

    @Test func anEmptyRangeFallsBackToTheSelection() throws {
        let r = TimelineRange(startNs: NS, endNs: NS)
        try Self.expectEdit(
            EditorEdits.delete(selection: [.clip("b")], range: r), #"{"op":"delete_clips","ids":["b"]}"#)
        #expect(EditorEdits.delete(selection: [], range: r) == nil)
        #expect(EditorEdits.delete(selection: [.text("t1")], range: nil) == nil)
    }

    @Test func duplicate() throws {
        try Self.expectEdit(
            EditorEdits.duplicate(selection: [.clip("b")]), #"{"op":"duplicate","ids":["b"]}"#)
        #expect(EditorEdits.duplicate(selection: []) == nil)
    }

    @Test func speedUsesTheEngineSpeeds() throws {
        #expect(EditorEdits.speeds.map(\.label) == ["0.5×", "1×", "1.5×", "2×", "4×"])
        #expect(EditorEdits.speeds.map(\.speed.num) == [1, 1, 3, 2, 4])
        #expect(EditorEdits.speeds.map(\.speed.den) == [2, 1, 2, 1, 1])
        try Self.expectEdit(
            EditorEdits.setSpeed(selection: [.clip("a"), .clip("b")], speed: Speed(num: 3, den: 2)),
            #"{"op":"set_speed","ids":["a","b"],"speed":{"num":3,"den":2}}"#)
    }

    @Test func mute() throws {
        try Self.expectEdit(
            EditorEdits.setMuted(selection: [.clip("c")], muted: true),
            #"{"op":"set_muted","ids":["c"],"muted":true}"#)
        try Self.expectEdit(
            EditorEdits.setMuted(selection: [.clip("c")], muted: false),
            #"{"op":"set_muted","ids":["c"],"muted":false}"#)
    }

    @Test func trimMoveAndSlideFromTimelineIntents() throws {
        try Self.expectEdit(
            EditorEdits.trim(clip: .clip("b"), edge: .end, recNs: 3_500_000_000),
            #"{"op":"trim","clip_id":"b","edge":"end","rec_ns":3500000000}"#)
        try Self.expectEdit(
            EditorEdits.trim(clip: .cameraClip("k1"), edge: .start, recNs: 1),
            #"{"op":"trim","clip_id":"k1","edge":"start","rec_ns":1}"#)
        try Self.expectEdit(
            EditorEdits.move(clip: .clip("a"), toIndex: 2), #"{"op":"move_clip","id":"a","to_index":2}"#)
        try Self.expectEdit(
            EditorEdits.slide(clip: .cameraClip("k1"), byNs: -250_000_000),
            #"{"op":"slide_clip","id":"k1","by_tl_ns":-250000000}"#)
    }

    @Test func copyCutAndPasteRequests() throws {
        let ids = try #require(EditorEdits.target(selection: [.clip("b")], range: nil))
        let a = try EngineArgs.copy(ids)
        #expect(
            MirrorCheck.difference(try MirrorCheck.tree(#"{"range":{"ids":["b"]}}"#), try MirrorCheck.tree(a))
                == nil)
        let span = try #require(
            EditorEdits.target(selection: [], range: TimelineRange(startNs: 2 * NS, endNs: NS)))
        let b = try EngineArgs.cut(span)
        #expect(
            MirrorCheck.difference(
                try MirrorCheck.tree(#"{"range":{"a_tl_ns":1000000000,"b_tl_ns":2000000000}}"#),
                try MirrorCheck.tree(b)) == nil, "\(b)")
        let p = try EngineArgs.paste(at: 4 * NS)
        #expect(
            MirrorCheck.difference(try MirrorCheck.tree(#"{"at_tl_ns":4000000000}"#), try MirrorCheck.tree(p))
                == nil)
    }

    @Test func markInAndOutFollowTheDesktopKeys() {
        // I with no range: from the playhead to the end. O then ends it at the playhead.
        let a = EditorEdits.markIn(range: nil, playheadNs: 2 * NS, durationNs: 6 * NS)
        #expect(a == TimelineRange(startNs: 2 * NS, endNs: 6 * NS))
        let b = EditorEdits.markOut(range: a, playheadNs: 4 * NS)
        #expect(b == TimelineRange(startNs: 2 * NS, endNs: 4 * NS))
        // O with no range: from the start. I after the end keeps the playhead as both ends.
        #expect(
            EditorEdits.markOut(range: nil, playheadNs: 3 * NS) == TimelineRange(startNs: 0, endNs: 3 * NS))
        #expect(
            EditorEdits.markIn(range: b, playheadNs: 5 * NS, durationNs: 6 * NS)
                == TimelineRange(startNs: 5 * NS, endNs: 5 * NS))
    }

    @Test func retimeTextKeepsEveryOtherField() throws {
        let fixture = try EditorFixtures.decode(EditorState.self, "editor-state.json")
        let item = try #require(fixture.doc.text.first)
        let op = try #require(EditorEdits.retimeText(doc: fixture.doc, id: item.id, startNs: 10, endNs: 20))
        guard case .upsertText(let out) = op else {
            Issue.record("expected upsert_text, got \(op.op)")
            return
        }
        var want = item
        want.start_tl_ns = 10
        want.end_tl_ns = 20
        #expect(out == want)
        #expect(EditorEdits.retimeText(doc: fixture.doc, id: "missing", startNs: 0, endNs: 1) == nil)
    }

    @Test func retimeBlurMeasuresInRecordingTime() throws {
        var d = try Self.doc()
        let box = Redaction(
            id: "r1", start_rec_ns: 0, end_rec_ns: NS, rect_norm: RectNorm(x: 0.1, y: 0.1, w: 0.2, h: 0.2),
            style: .pixelate)
        d.redactions = [box]
        // Moved onto clip "b" (recording 2…4 s) at timeline 2.5 s for 0.5 s.
        let op = try #require(EditorEdits.retimeBlur(doc: d, id: "r1", startNs: 2_500_000_000, endNs: 3 * NS))
        guard case .upsertRedaction(let out) = op else {
            Issue.record("expected upsert_redaction, got \(op.op)")
            return
        }
        #expect(out.start_rec_ns == 2_500_000_000)
        #expect(out.end_rec_ns == 3 * NS)
        #expect(out.rect_norm == box.rect_norm)
    }

    @Test func selectionTapsAndPruning() throws {
        var s = EditorEdits.select(.clip("a"), additive: false, in: [])
        #expect(s == [.clip("a")])
        s = EditorEdits.select(.clip("b"), additive: true, in: s)
        #expect(s == [.clip("a"), .clip("b")])
        s = EditorEdits.select(.clip("a"), additive: true, in: s)
        #expect(s == [.clip("b")])
        // Adding a text item to a clip selection starts a new selection of that kind.
        #expect(EditorEdits.select(.text("t"), additive: true, in: s) == [.text("t")])
        #expect(EditorEdits.select(nil, additive: false, in: s).isEmpty)
        let d = try Self.doc()
        #expect(EditorEdits.prune([.clip("a"), .clip("gone"), .text("t")], doc: d) == [.clip("a")])
    }
}

/// Reads the Rust-written fixtures bundled with the tests.
enum EditorFixtures {
    static func url(_ name: String) throws -> URL {
        let bundle = Bundle(for: MirrorBundleToken.self)
        let dir = try #require(bundle.url(forResource: "fixtures", withExtension: nil))
        return dir.appendingPathComponent(name)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try EngineJSON.decode(T.self, from: try Data(contentsOf: try url(name)))
    }
}
