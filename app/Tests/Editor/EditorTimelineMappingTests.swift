import Foundation
import Testing
import UIKit

@testable import SimpleCapture

/// The document and `editor-media` state map onto the timeline the way the desktop editor feeds
/// its Timeline component (engine/ui/src/routes/Editor.svelte).
@Suite struct EditorTimelineMappingTests {
    static func fixture() throws -> EditorState {
        try EditorFixtures.decode(EditorState.self, "editor-state.json")
    }

    @Test func mapsTheFixtureDocument() throws {
        let st = try Self.fixture()
        let media = EditorMediaState(
            peaksAll: [1, 2], peaksMic: [3], peaksSystem: [4],
            thumbs: TimelineThumbs(stepMs: 1000, count: 3, w: 170, h: 96, ready: [0, 2]),
            cameraThumbs: TimelineThumbs(stepMs: 1000, count: 3, w: 96, h: 96, ready: [1]))
        let m = EditorTimelineMapping.timeline(doc: st.doc, tracks: st.tracks, media: media)

        #expect(m.clips.map(\.id) == st.doc.edl.clips.map(\.id))
        #expect(m.clips.map(\.srcInRecNs) == st.doc.edl.clips.map(\.src_in_rec_ns))
        #expect(m.clips.map(\.srcOutRecNs) == st.doc.edl.clips.map(\.src_out_rec_ns))
        // The fixture's camera is unlinked and has its own clips.
        #expect(m.linked == false)
        #expect(m.cameraClips?.map(\.id) == st.doc.camera_edl?.clips.map(\.id))
        #expect(m.durationNs == 3_000_000_000)

        #expect(m.text.count == 1)
        #expect(m.text.first?.id == "text-1")
        #expect(m.text.first?.label == "Hello there")
        #expect(m.text.first?.startTlNs == 250_000_000)
        #expect(m.text.first?.endTlNs == 1_750_000_000)

        // Black box over recording 0.3…1.3 s: one appearance, in the first clip.
        #expect(m.blurs.map(\.id) == ["blur-1#0"])
        #expect(m.blurs.first?.ownerID == "blur-1")
        #expect(m.blurs.first?.style == .black)
        #expect(m.blurs.first?.startTlNs == 300_000_000)
        #expect(m.blurs.first?.endTlNs == 1_300_000_000)

        #expect(m.cameraKeyMarks == [0])
        // With a camera: device sound under the screen (none in this project), the microphone
        // under the camera.
        #expect(m.audio.map(\.id) == ["mic"])
        #expect(m.audio.first?.follows == .camera)
        #expect(m.audio.first?.peaks == [3])
        #expect(m.audio.first?.muted == false)
        #expect(m.thumbs?.ready == [0, 2])
        #expect(m.cameraThumbs?.ready == [1])
    }

    @Test func withoutACameraEverySoundIsOneLaneUnderTheVideo() throws {
        var doc = try Self.fixture().doc
        doc.camera_layout.overlays = []
        doc.camera_edl = nil
        doc.audio_mix["mic"] = AudioMixEntry(gain_db: 0, muted: true)
        let tracks = [EditorTrack(id: "screen-000", kind: .screen), EditorTrack(id: "mic", kind: .mic)]
        let media = EditorMediaState(
            peaksAll: [9, 9], cameraThumbs: TimelineThumbs(stepMs: 1000, count: 1, w: 1, h: 1, ready: [0]))
        let m = EditorTimelineMapping.timeline(doc: doc, tracks: tracks, media: media)
        #expect(m.cameraClips == nil)
        #expect(m.linked)
        #expect(m.cameraThumbs == nil)
        #expect(m.cameraKeyMarks.isEmpty)
        #expect(m.audio.count == 1)
        #expect(m.audio.first?.id == "all")
        #expect(m.audio.first?.title == "Sound")
        #expect(m.audio.first?.peaks == [9, 9])
        #expect(m.audio.first?.muted == true)
        #expect(m.audio.first?.follows == .main)
    }

    @Test func deviceAudioGoesUnderTheScreenWithACamera() throws {
        let doc = try Self.fixture().doc
        let tracks = [
            EditorTrack(id: "screen-000", kind: .screen), EditorTrack(id: "camera", kind: .camera),
            EditorTrack(id: "mic", kind: .mic), EditorTrack(id: "device_audio", kind: .deviceAudio),
        ]
        let m = EditorTimelineMapping.timeline(
            doc: doc, tracks: tracks, media: EditorMediaState(peaksMic: [1], peaksSystem: [2]))
        #expect(m.audio.map(\.id) == ["system", "mic"])
        #expect(m.audio.map(\.title) == ["Device sound", "Microphone"])
        #expect(m.audio.map(\.follows) == [.main, .camera])
        #expect(m.audio.map(\.peaks) == [[2], [1]])
    }

    @Test func speedMuteAndGapsCarryOver() throws {
        var doc = try Self.fixture().doc
        doc.edl.clips[0].speed = Speed(num: 2, den: 1)
        doc.edl.clips[0].muted = true
        doc.edl.clips[1].hidden = true
        let m = EditorTimelineMapping.timeline(doc: doc, tracks: [], media: EditorMediaState())
        #expect(m.clips[0].speed == TimelineSpeed(num: 2, den: 1))
        #expect(m.clips[0].muted)
        #expect(m.clips[1].hidden)
        // 2 s at 2× plus the 1 s gap.
        #expect(EditorTimelineMapping.duration(doc) == 2_000_000_000)
        #expect(m.audio.isEmpty)
    }

    @Test func thumbnailsAreDecodedOffTheMainThreadIntoMemory() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let thumbs = dir.appendingPathComponent("thumbs")
        try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: CGSize(width: 17, height: 9), format: format).pngData { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 17, height: 9))
        }
        try png.write(to: thumbs.appendingPathComponent("t1000-2.png"))
        try png.write(to: thumbs.appendingPathComponent("c500-0.png"))

        let loader = EditorMediaLoader(projectDir: dir.path)
        #expect(loader.cached(.screen, stepMs: 1000, index: 2) == nil)
        let done: [Int] = await withCheckedContinuation { c in
            loader.decode(.screen, stepMs: 1000, indexes: [2, 3]) { c.resume(returning: $0) }
        }
        // Index 3 has no file yet.
        #expect(done == [2])
        #expect(loader.cached(.screen, stepMs: 1000, index: 2)?.size == CGSize(width: 17, height: 9))
        let cam: [Int] = await withCheckedContinuation { c in
            loader.decode(.camera, stepMs: 500, indexes: [0]) { c.resume(returning: $0) }
        }
        #expect(cam == [0])
        loader.dropImages()
        #expect(loader.cached(.screen, stepMs: 1000, index: 2) == nil)
    }

    @Test func peaksAreReadFromTheThumbsFolder() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let thumbs = dir.appendingPathComponent("thumbs")
        try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data([1, 2, 3]).write(to: thumbs.appendingPathComponent("peaks-v1.bin"))
        try Data([4]).write(to: thumbs.appendingPathComponent("peaks-mic-v1.bin"))
        let loader = EditorMediaLoader(projectDir: dir.path)
        let got: ([UInt8], [UInt8], [UInt8]) = await withCheckedContinuation { c in
            loader.loadPeaks { a, m, s in c.resume(returning: (a, m, s)) }
        }
        #expect(got.0 == [1, 2, 3])
        #expect(got.1 == [4])
        #expect(got.2 == [])
    }
}
