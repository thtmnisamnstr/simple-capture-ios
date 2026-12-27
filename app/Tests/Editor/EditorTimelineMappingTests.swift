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
        // 2 s, 1 s along a speed curve of 2.35 on average, and half a second.
        #expect(m.durationNs == 2_925_531_914)

        #expect(m.text.count == 1)
        #expect(m.text.first?.id == "text-1")
        #expect(m.text.first?.label == "Hello there")
        #expect(m.text.first?.startTlNs == 250_000_000)
        #expect(m.text.first?.endTlNs == 1_750_000_000)

        // Black box over recording 0.3…1.3 s: in the first clip, and in the last one's 0…0.5 s.
        #expect(m.blurs.map(\.id) == ["blur-1#0", "blur-1#1"])
        #expect(m.blurs.last?.startTlNs == 2_725_531_914)
        #expect(m.blurs.last?.endTlNs == 2_925_531_914)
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
        doc.edl.clips = [
            EditorEditsTests.clip("a", 0, 2_000_000_000),
            EditorEditsTests.clip("b", 2_000_000_000, 3_000_000_000),
        ]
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
        try Data([7, 8]).write(to: thumbs.appendingPathComponent("peaks-take-camera-2-v1.bin"))
        try Data([5]).write(to: thumbs.appendingPathComponent("peaks-take-voice-1-v1.bin"))
        let loader = EditorMediaLoader(projectDir: dir.path)
        let got: EditorMediaLoader.Peaks = await withCheckedContinuation { c in
            loader.loadPeaks(takes: ["camera-2", "camera-3"], voices: ["voice-1"]) { c.resume(returning: $0) }
        }
        #expect(got.all == [1, 2, 3])
        #expect(got.mic == [4])
        #expect(got.system == [])
        // camera-3 has no waveform yet.
        #expect(got.takes == ["camera-2": [7, 8]])
        #expect(got.voices == ["voice-1": [5]])
    }

    /// Desktop ADR-106: voice-overs have a lane of their own and are not one of the recording's sounds.
    @Test func voiceOversHaveTheirOwnLane() throws {
        let st = try Self.fixture()
        var doc = st.doc
        doc.sounds = [
            Sound(
                id: "v1", track_id: "voice-1", start_tl_ns: 500_000_000, src_in_ns: 100_000_000,
                src_out_ns: 1_100_000_000)
        ]
        let tracks = st.tracks + [EditorTrack(id: "voice-1", kind: .voiceOver)]
        let m = EditorTimelineMapping.timeline(
            doc: doc, tracks: tracks, media: EditorMediaState(peaksMic: [3], voicePeaks: ["voice-1": [5]]))
        let v = try #require(m.voices.first)
        #expect(m.voices.count == 1)
        #expect(v.startTlNs == 500_000_000 && v.endTlNs == 1_500_000_000)
        #expect(v.track == "voice-1" && v.srcInNs == 100_000_000)
        #expect(v.label == "Voice-over")
        #expect(m.voicePeaks == ["voice-1": [5]])
        #expect(m.audio.map(\.id) == ["mic"])
    }

    /// Desktop ADR-121 and ADR-122: pictures and music have lanes of their own, too.
    @Test func picturesAndMusicHaveTheirOwnLanes() throws {
        let st = try Self.fixture()
        var doc = st.doc
        doc.pictures = [
            Picture(
                id: "p1", file: "assets/logo.png", px: SizePx(w: 400, h: 200), start_tl_ns: 0,
                end_tl_ns: 3_000_000_000, center_norm: PointF(x: 0.5, y: 0.5), size_norm: 0.5)
        ]
        doc.sounds = [
            Sound(id: "v1", track_id: "voice-1", start_tl_ns: 0, src_in_ns: 0, src_out_ns: 1_000_000_000),
            Sound(id: "m1", track_id: "music-1", start_tl_ns: 0, src_in_ns: 0, src_out_ns: 2_000_000_000),
        ]
        let tracks =
            st.tracks + [
                EditorTrack(id: "voice-1", kind: .voiceOver),
                EditorTrack(id: "music-1", kind: .music, name: "Sunny Day"),
            ]
        let m = EditorTimelineMapping.timeline(doc: doc, tracks: tracks, media: EditorMediaState())
        #expect(m.pictures.map(\.id) == ["p1"])
        #expect(m.voices.map(\.id) == ["v1"])
        #expect(m.music.map(\.id) == ["m1"])
        #expect(m.music.first?.label == "Sunny Day")
        #expect(m.audio.map(\.id) == ["mic"])

        let layout = TimelineGeometry(model: m, metrics: TimelineMetrics(style: .tall))
        #expect(layout.lanes.contains { $0.kind == .picture && $0.title == "Pictures" })
        #expect(layout.lanes.contains { $0.kind == .music && $0.title == "Music" })
    }

    @Test func aTransitionIsNamedOnTheClipItLeadsInto() throws {
        var doc = try Self.fixture().doc
        doc.edl.clips[1].transition = Transition(kind: "dissolve", len_ns: 500_000_000)
        let m = EditorTimelineMapping.timeline(doc: doc, tracks: [], media: EditorMediaState())
        #expect(
            m.clips.map(\.transition) == [nil, "Dissolve, 0.5 s"] + m.clips.dropFirst(2).map { _ in nil })
    }

    /// Desktop ADR-080: a take's clips show the take's own pictures and microphone, and the
    /// take's microphone is not part of the recording's sound lanes.
    @Test func cameraTakesShowTheirOwnThumbnailsAndWaveform() throws {
        let st = try Self.fixture()
        var doc = st.doc
        var take = try #require(doc.camera_edl?.clips.first)
        take.id = "take-clip"
        take.source = "camera-2"
        doc.camera_edl?.clips.append(take)
        doc.audio_mix["mic"] = AudioMixEntry(gain_db: 0, muted: true)
        let tracks =
            st.tracks + [
                EditorTrack(id: "camera-2", kind: .camera, take: "camera-2"),
                EditorTrack(id: "mic-2", kind: .mic, take: "camera-2"),
            ]
        let takeThumbs = TimelineThumbs(stepMs: 500, count: 2, w: 96, h: 96, ready: [0])
        let media = EditorMediaState(
            peaksMic: [3], cameraThumbs: TimelineThumbs(stepMs: 1000, count: 3, w: 96, h: 96, ready: [1]),
            takePeaks: ["camera-2": [9]], takeThumbs: ["camera-2": takeThumbs])
        let m = EditorTimelineMapping.timeline(doc: doc, tracks: tracks, media: media)

        #expect(m.cameraClips?.last?.take == "camera-2")
        #expect(m.thumbSet(.cameraClip, take: "camera-2") == takeThumbs)
        #expect(m.thumbSet(.cameraClip, take: nil)?.ready == [1])
        #expect(m.thumbSet(.cameraClip, take: "camera-9") == nil)
        let mic = try #require(m.audio.first { $0.id == "mic" })
        #expect(mic.peaks(take: nil) == [3])
        #expect(mic.peaks(take: "camera-2") == [9])
        #expect(mic.peaks(take: "camera-9") == [], "never the recording's microphone under a take")
        // Muting the recording's microphone mutes the lane; the take's own track doesn't count.
        #expect(mic.muted)
    }

    @Test func takeThumbnailsAreTheirOwnFiles() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let thumbs = dir.appendingPathComponent("thumbs")
        try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        try png.write(to: thumbs.appendingPathComponent("k-camera-2-1000-0.png"))
        let loader = EditorMediaLoader(projectDir: dir.path)
        let done: [Int] = await withCheckedContinuation { c in
            loader.decode(.take("camera-2"), stepMs: 1000, indexes: [0]) { c.resume(returning: $0) }
        }
        #expect(done == [0])
        #expect(loader.cached(.take("camera-2"), stepMs: 1000, index: 0) != nil)
        #expect(loader.cached(.camera, stepMs: 1000, index: 0) == nil)
    }

    @Test func theTakeThumbnailsEventDecodes() throws {
        let json = """
            {"session":3,"take_thumbs":{"step_ms":1000,"count":2,"w":96,"h":96,"ready":[0,1],"take":"camera-2"}}
            """
        let m = try EngineJSON.decode(EditorMedia.self, from: json)
        #expect(m.take_thumbs?.take == "camera-2")
        #expect(m.take_thumbs?.ready == [0, 1])
    }
}
