import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import Testing

@testable import SimpleCapture

/// docs/PLAN.md M7.1: clips generated in the test go through the real import (re-encode,
/// `recording_begin`/`recording_finish` on a real engine), and the project the engine made is
/// checked with AVFoundation and the engine's own `library_item`.
@Suite(.serialized) struct ImportJobTests {
    static func clipURL(_ name: String = #function) -> URL {
        let safe = name.filter { $0.isLetter || $0.isNumber }
        return TestEngine.paths.tmp.appendingPathComponent("clip-\(safe)-\(UUID().uuidString).mov")
    }

    static func importClip(_ url: URL, kind: ImportKind) async throws -> RecordingSummary {
        let job = ImportJob(
            source: url, kind: kind, backend: EngineRecordingBackend(client: TestEngine.client),
            projectsDir: TestEngine.paths.projects, freeBytes: { _ in 50_000_000_000 })
        return try await job.run()
    }

    static func tracksDir(_ summary: RecordingSummary) -> URL {
        URL(fileURLWithPath: summary.dir).appendingPathComponent("tracks")
    }

    @Test func rotatedH264WithSoundComesOutUprightHevcBt709AndStereo48k() async throws {
        let src = Self.clipURL()
        defer { try? FileManager.default.removeItem(at: src) }
        var o = TestClips.Options()
        o.transform = TestClips.portrait(storedHeight: o.height)
        o.audio = (44_100, 1)
        _ = try await TestClips.make(src, o)

        let summary = try await Self.importClip(src, kind: .video)
        #expect(abs(Double(summary.durationNs) / 1e9 - 1.0) < 0.05, "duration \(summary.durationNs)")

        let video = try await ImportedFile.video(
            Self.tracksDir(summary).appendingPathComponent("screen-000.mov"))
        #expect(video.codec == "hvc1")
        #expect(video.width == 176 && video.height == 320, "upright size \(video.width)×\(video.height)")
        #expect(video.primaries == (kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String))
        #expect(video.transfer == (kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String))
        #expect(video.matrix == (kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String))
        #expect(video.hevcProfile == 1, "HEVC Main (8-bit)")
        #expect(video.bitDepthLuma == 8)
        #expect(video.chromaFormat == 1, "4:2:0")
        #expect(abs(video.frames - 30) <= 1, "frames \(video.frames)")
        let h = try await ImportedFile.halves(
            Self.tracksDir(summary).appendingPathComponent("screen-000.mov"))
        #expect(h.top > h.bottom + 100, "the stored left half is now the top: \(h)")

        let audio = try await CaptureTestSupport.audioInfo(
            Self.tracksDir(summary).appendingPathComponent("device_audio.mov"))
        #expect(audio.codec == "aac ")
        #expect(audio.sampleRate == 48_000)
        #expect(audio.channels == 2)
        #expect(abs(audio.durationS - 1.0) < 0.1, "audio \(audio.durationS) s")

        let project = try TestEngine.project(dir: summary.dir)
        #expect(project.state == .finalized)
        #expect(project.recording.ios == IosProvenance(origin: "import", kind: "video"))
        #expect(project.recording.tracks.map(\.id).sorted() == ["device_audio", "screen-000"])
        #expect(project.audio_mix["device_audio"] != nil)
        let item = try #require(try await TestEngine.libraryItem(dir: summary.dir))
        #expect(item.state == .finalized)
        #expect(item.title == "Video")
        #expect(!item.has_camera)
    }

    /// iOS stops a reader when the app leaves the screen, so its error says nothing about the clip.
    @Test func aReaderThatFailsDoesNotMakeTheClipUnreadable() async throws {
        nonisolated final class Stopped: AVAssetReader, @unchecked Sendable {
            static let why = NSError(
                domain: "test", code: -11847, userInfo: [NSLocalizedDescriptionKey: "Operation Interrupted"])
            override var error: (any Error)? { Self.why }
            override func startReading() -> Bool { false }
        }
        nonisolated final class StoppedMidway: AVAssetReader, @unchecked Sendable {
            private var started = false
            override func startReading() -> Bool {
                started = super.startReading()
                return started
            }
            override var status: AVAssetReader.Status { started ? .failed : super.status }
            override var error: (any Error)? { Stopped.why }
        }
        let src = Self.clipURL()
        defer { try? FileManager.default.removeItem(at: src) }
        _ = try await TestClips.make(src, TestClips.Options())
        let info = try await ImportClipInfo.probe(src)
        let readers: [@Sendable (AVAsset) throws -> AVAssetReader] = [
            { _ in throw Stopped.why }, { try Stopped(asset: $0) }, { try StoppedMidway(asset: $0) },
        ]
        for makeReader in readers {
            let out = Self.clipURL()
            defer { try? FileManager.default.removeItem(at: out) }
            await #expect(throws: ImportError.failed("Operation Interrupted")) {
                _ = try await ImportTranscoder(source: src, info: info, makeReader: makeReader)
                    .run(videoURL: out, audioURL: nil, progress: { _ in })
            }
        }
    }

    @Test func screenRecordingAt60FpsWithoutSoundHasOnlyTheVideoTrack() async throws {
        let src = Self.clipURL()
        defer { try? FileManager.default.removeItem(at: src) }
        var o = TestClips.Options()
        o.fps = 60
        o.audio = nil
        _ = try await TestClips.make(src, o)

        let summary = try await Self.importClip(src, kind: .screenRecording)
        #expect(abs(Double(summary.durationNs) / 1e9 - 1.0) < 0.05, "duration \(summary.durationNs)")
        let tracks = Self.tracksDir(summary)
        #expect(
            !FileManager.default.fileExists(atPath: tracks.appendingPathComponent("device_audio.mov").path))
        let video = try await ImportedFile.video(tracks.appendingPathComponent("screen-000.mov"))
        #expect(video.width == 320 && video.height == 176)
        #expect(abs(video.frames - 60) <= 1, "frames \(video.frames)")
        let h = try await ImportedFile.halves(tracks.appendingPathComponent("screen-000.mov"))
        #expect(h.left > h.right + 100, "an unrotated clip keeps its orientation: \(h)")

        let project = try TestEngine.project(dir: summary.dir)
        #expect(project.recording.ios == IosProvenance(origin: "import", kind: "screen_recording"))
        let main = try #require(project.recording.tracks.first { $0.id == "screen-000" })
        #expect(main.video?.nominal_fps == 60)
        #expect(project.recording.tracks.count == 1)
        let item = try #require(try await TestEngine.libraryItem(dir: summary.dir))
        #expect(item.state == .finalized)
        #expect(item.title == "Screen recording")
    }

    @Test func everyAudioTrackIsMixedIntoOneStereo48kTrack() async throws {
        let src = Self.clipURL()
        defer { try? FileManager.default.removeItem(at: src) }
        var o = TestClips.Options()
        o.audio = (44_100, 2)
        o.audioTracks = 2
        _ = try await TestClips.make(src, o)
        let info = try await ImportClipInfo.probe(src)
        #expect(info.audioTrackCount == 2)

        let summary = try await Self.importClip(src, kind: .video)
        let url = Self.tracksDir(summary).appendingPathComponent("device_audio.mov")
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        #expect(tracks.count == 1, "one mixed track")
        let audio = try await CaptureTestSupport.audioInfo(url)
        #expect(audio.codec == "aac ")
        #expect(audio.sampleRate == 48_000)
        #expect(audio.channels == 2)
        #expect(abs(audio.durationS - 1.0) < 0.1, "audio \(audio.durationS) s")
        let project = try TestEngine.project(dir: summary.dir)
        #expect(project.recording.tracks.map(\.id).sorted() == ["device_audio", "screen-000"])
    }

    @Test func hdrTaggedSourceIsToneMappedTo8BitBt709() async throws {
        let src = Self.clipURL()
        defer { try? FileManager.default.removeItem(at: src) }
        var o = TestClips.Options()
        o.codec = .hevc
        o.hdr = true
        o.audio = nil
        let made = try await TestClips.make(src, o)
        let info = try await ImportClipInfo.probe(src)
        if made == .ok { #expect(info.isHDR, "10-bit HLG HEVC is HDR to AVFoundation") }

        let summary = try await Self.importClip(src, kind: .video)
        let video = try await ImportedFile.video(
            Self.tracksDir(summary).appendingPathComponent("screen-000.mov"))
        #expect(video.primaries == (kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String))
        #expect(video.transfer == (kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String))
        #expect(video.matrix == (kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String))
        #expect(video.bitDepthLuma == 8)
        #expect(video.hevcProfile == 1)
        let h = try await ImportedFile.halves(
            Self.tracksDir(summary).appendingPathComponent("screen-000.mov"))
        #expect(h.left > h.right + 60, "picture survives tone mapping: \(h)")
        print("HDR source variant: \(made), isHDR: \(info.isHDR)")
    }

    @Test func cancelLeavesNoProjectBehind() async throws {
        let src = Self.clipURL()
        defer { try? FileManager.default.removeItem(at: src) }
        var o = TestClips.Options()
        o.seconds = 4
        o.audio = nil
        _ = try await TestClips.make(src, o)
        let before = Set(TestEngine.projectFolders())
        let job = ImportJob(
            source: src, kind: .video, backend: EngineRecordingBackend(client: TestEngine.client),
            projectsDir: TestEngine.paths.projects, freeBytes: { _ in 50_000_000_000 })
        let started = Flag()
        let task = Task { try await job.run { phase in if case .preparing = phase { started.set() } } }
        #expect(try await CaptureTestSupport.waitUntil { started.value })
        job.cancel()
        await #expect(throws: ImportError.cancelled) { try await task.value }
        #expect(Set(TestEngine.projectFolders()) == before, "the half-made project was discarded")
    }

    @Test func refusesWhenSpaceIsShortAndSaysHowMuch() async throws {
        let src = Self.clipURL()
        defer { try? FileManager.default.removeItem(at: src) }
        _ = try await TestClips.make(src, TestClips.Options())
        let before = Set(TestEngine.projectFolders())
        let job = ImportJob(
            source: src, kind: .video, backend: EngineRecordingBackend(client: TestEngine.client),
            projectsDir: TestEngine.paths.projects, freeBytes: { _ in 100_000_000 })
        do {
            _ = try await job.run()
            Issue.record("the import should have been refused")
        } catch let ImportError.notEnoughSpace(needed) {
            #expect(needed >= 400_000_000, "500 MB minimum plus the clip, less the 100 MB free: \(needed)")
            let text = ImportError.notEnoughSpace(neededBytes: needed).localizedDescription
            #expect(text.hasPrefix("There isn't enough free space to import this clip. Free up "))
        }
        #expect(Set(TestEngine.projectFolders()) == before)
    }

    @Test func aFileWithoutVideoIsRefused() async throws {
        let src = TestEngine.paths.tmp.appendingPathComponent("not-a-video-\(UUID().uuidString).mov")
        try Data("not a movie".utf8).write(to: src)
        defer { try? FileManager.default.removeItem(at: src) }
        await #expect(throws: ImportError.self) { _ = try await Self.importClip(src, kind: .video) }
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var value: Bool { lock.withLock { on } }
    func set() { lock.withLock { on = true } }
}
