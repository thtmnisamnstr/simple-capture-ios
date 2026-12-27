import Foundation
import Testing

@testable import SimpleCapture

private let NS: Int64 = 1_000_000_000

/// The camera, frame and sound op builders against the REAL editor session: a demo project with a
/// camera (`debug_make_demo` `camera: true`), every op the panels and the preview bubble send,
/// the document after it, and Undo. Also proves that a drag's coalesced edits undo in one step
/// and that a picked picture goes through `background_image` into the project.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct CameraFrameSoundEngineTests {
    @MainActor final class Session {
        let env: EngineTestEnvironment
        let dir: String
        private(set) var doc: Doc
        let state: EditorState

        init() async throws {
            env = try EngineTestEnvironment()
            let args = try EngineJSON.args(["seconds": 4, "title": "Camera Proof", "camera": true])
            dir = try EngineJSON.decode(
                ProjectSummary.self, from: try await env.client.app("debug_make_demo", argsJSON: args)
            ).dir
            _ = try await env.client.openEditor(dir: dir)
            state = try EngineJSON.decode(
                EditorState.self, from: try await env.client.editorRaw("state", argsJSON: "{}"))
            doc = state.doc
        }

        func close() async {
            await env.client.closeEditor()
            env.remove()
        }

        @discardableResult
        func edit(_ op: EditOp?, coalesce: String? = nil, sourceLocation: SourceLocation = #_sourceLocation)
            async throws -> Doc
        {
            let op = try #require(op, sourceLocation: sourceLocation)
            return try await apply("edit", try EngineArgs.edit(op, coalesce: coalesce))
        }

        @discardableResult
        func undo() async throws -> Doc { try await apply("undo", "{}") }

        func seal() async throws { _ = try await env.client.editorRaw("seal", argsJSON: "{}") }

        private func apply(_ action: String, _ args: String) async throws -> Doc {
            let u = try EngineJSON.decode(
                DocUpdate.self, from: try await env.client.editorRaw(action, argsJSON: args))
            if let d = u.doc { doc = d }
            return doc
        }

        func target(at playhead: Int64) throws -> CameraTarget {
            try #require(CameraTarget(doc: doc, frame: nil, playheadNs: playhead))
        }
    }

    @Test func cameraOptionsKeyframesAndUndo() async throws {
        let s = try await Session()
        let original = s.doc
        var t = try s.target(at: 2 * NS)
        #expect(t.overlay.keyframes.count == 1)

        // Every option the panel has, each one undo step.
        let changes: [(CameraKey) -> CameraKey] = [
            { CameraEdits.shapeChange($0, .rounded) }, { CameraEdits.sized($0, 0.36) },
            { CameraEdits.corner($0, canvasPx: GeoSize(w: 1280, h: 720), .topLeft) },
            { CameraEdits.zoomed($0, 2.5) },
            { CameraEdits.bordered($0, true) }, { CameraEdits.shadowed($0, 0.5) },
            {
                var k = $0
                k.mirror.toggle()
                k.visible = false
                return k
            },
        ]
        for change in changes {
            let before = s.doc
            let want = change(t.key)
            let after = try await s.edit(CameraEdits.set(t.overlay, want))
            #expect(after.camera_layout.overlays[0].keyframes == [want])
            #expect(try await s.undo() == before)
        }

        // Add a keyframe at the playhead, delete it, add again, then Use Everywhere.
        let added = try await s.edit(CameraEdits.addKey(t.overlay, CameraEdits.sized(t.key, 0.5), at: t.rec))
        #expect(added.camera_layout.overlays[0].keyframes.map(\.t_rec_ns) == [0, t.rec])
        t = try s.target(at: 2 * NS)
        #expect(t.keyHere && t.key.size_norm == 0.5 && t.key.easing == .linear)
        try await s.edit(CameraEdits.deleteKey(t.overlay, t.key, at: t.rec))
        #expect(s.doc.camera_layout.overlays[0].keyframes.count == 1)
        try await s.undo()
        t = try s.target(at: 2 * NS)
        try await s.edit(CameraEdits.useEverywhere(t.overlay, t.key))
        #expect(s.doc.camera_layout.overlays[0].keyframes.map(\.t_rec_ns) == [0])
        #expect(s.doc.camera_layout.overlays[0].keyframes[0].size_norm == 0.5)
        try await s.undo()
        try await s.undo()
        #expect(s.doc == original)
        await s.close()
    }

    @Test func aDragIsOneUndoStep() async throws {
        let s = try await Session()
        let original = s.doc
        let t = try s.target(at: 0)
        let m = PreviewMapping(ratio: Geo.ratio(16, 9), drawable: SizePx(w: 1280, h: 720), scale: 2)
        for dx in stride(from: 10.0, through: 120, by: 10) {
            try await s.edit(
                CameraEdits.set(
                    t.overlay,
                    CameraBubbleGeometry.moved(t.key, by: CGSize(width: dx, height: -dx / 3), mapping: m)),
                coalesce: "cam-drag")
        }
        try await s.seal()
        let moved = s.doc.camera_layout.overlays[0].keyframes[0]
        #expect(moved.center_norm != t.key.center_norm)
        // A pinch after the drag is its own step.
        try await s.edit(
            CameraEdits.set(t.overlay, CameraBubbleGeometry.pinched(moved, scale: 1.4, mapping: m)),
            coalesce: "cam-drag")
        try await s.seal()
        try await s.undo()
        #expect(s.doc.camera_layout.overlays[0].keyframes[0] == moved)
        try await s.undo()
        #expect(s.doc == original)
        await s.close()
    }

    @Test func unlinkSlideAndLinkAgain() async throws {
        let s = try await Session()
        #expect(s.doc.linked)
        try await s.edit(CameraEdits.setLinked(false))
        #expect(!s.doc.linked)
        try await s.edit(.split(at_tl_ns: 2 * NS, track: .camera))
        let cam = try #require(s.doc.camera_edl).clips
        #expect(cam.count == 2)
        try await s.edit(.deleteClips(ids: [cam[0].id]))
        #expect(s.doc.camera_edl?.clips.first?.hidden == true)
        let second = try #require(CameraEdits.slidable(doc: s.doc, selection: [.cameraClip(cam[1].id)]))
        let before = s.doc
        try await s.edit(CameraEdits.slide(second, byNs: -NS))
        let gap = try #require(s.doc.camera_edl?.clips.first)
        #expect(gap.hidden && gap.src_out_rec_ns - gap.src_in_rec_ns == NS)
        try await s.undo()
        #expect(s.doc == before)
        try await s.edit(CameraEdits.setLinked(true))
        #expect(s.doc.linked)
        try await s.undo()
        #expect(!s.doc.linked)
        await s.close()
    }

    @Test func frameShapeFitSectionAndBackgroundPicture() async throws {
        let s = try await Session()
        let original = s.doc
        for a in FrameEdits.aspects where a != s.doc.output.canvas.aspect {
            try await s.edit(FrameEdits.setAspect(s.doc.output.canvas, a))
            #expect(s.doc.output.canvas.aspect == a)
            try await s.undo()
        }
        try await s.edit(FrameEdits.setFit(s.doc.output.canvas, .cover))
        #expect(s.doc.output.canvas.fit == .cover)
        try await s.undo()
        let g = FrameEdits.gradients[2]
        try await s.edit(FrameEdits.setBackground(s.doc.output.canvas, FrameEdits.linear(g.from, g.to)))
        #expect(FrameEdits.isGradient(s.doc.output.canvas.background, from: g.from, to: g.to))
        try await s.undo()

        let segment = try #require(s.state.segments.first).id
        try await s.edit(FrameEdits.setFraming(segment: segment, .cover))
        #expect(FrameEdits.sectionFit(FrameEdits.ownFraming(s.doc, segment: segment)) == .cover)
        try await s.edit(
            FrameEdits.setFraming(segment: segment, .cover, focus: PointF(x: 0.1, y: 0.9)),
            coalesce: "focus-x")
        #expect(FrameEdits.ownFraming(s.doc, segment: segment)?.focus_norm == PointF(x: 0.1, y: 0.9))
        try await s.edit(FrameEdits.setFraming(segment: segment, .standard))
        #expect(FrameEdits.ownFraming(s.doc, segment: segment) == nil)
        for _ in 0..<3 { try await s.undo() }
        #expect(s.doc == original)

        // The picked picture: a temporary JPEG, stored by `background_image`, then `set_canvas`.
        let data = try FrameEditsTests.image(w: 320, h: 200, alpha: false, type: .jpeg, orientation: 6)
        let file = try BackgroundImageFile.write(data, in: s.env.paths.tmp)
        let bg = try EngineJSON.decode(
            Background.self,
            from: try await s.env.client.editorRaw(
                "background_image", argsJSON: try EngineArgs.picture(path: file.path)))
        try FileManager.default.removeItem(at: file)
        guard case .image(let asset, _, _, _) = bg else {
            Issue.record("background_image answered \(bg)")
            return
        }
        #expect(FileManager.default.fileExists(atPath: (s.dir as NSString).appendingPathComponent(asset)))
        try await s.edit(FrameEdits.setBackground(s.doc.output.canvas, bg))
        #expect(s.doc.output.canvas.background == bg)
        #expect(FrameEdits.summary(s.doc.output.canvas.background) == "Image")
        try await s.undo()
        #expect(s.doc == original)
        await s.close()
    }

    @Test func soundVolumeAndMute() async throws {
        let s = try await Session()
        let mic = try #require(AudioMixEdits.tracks(s.state.tracks, in: s.state.doc).first)
        #expect(mic.kind == .mic)
        let before = s.doc
        try await s.edit(AudioMixEdits.setGain(mic.id, -12))
        #expect(AudioMixEdits.mix(s.doc, mic.id) == AudioMixEntry(gain_db: -12, muted: false))
        try await s.edit(AudioMixEdits.setOn(mic.id, false, AudioMixEdits.mix(s.doc, mic.id)))
        #expect(AudioMixEdits.mix(s.doc, mic.id) == AudioMixEntry(gain_db: -12, muted: true))
        try await s.undo()
        try await s.undo()
        #expect(s.doc == before)
        await s.close()
    }
}
