import CoreGraphics
import Foundation
import Testing

@testable import SimpleCapture

/// The pure parts of the import: upright size and transform, frame rate, spec, kind.
@Suite struct ImportClipInfoTests {
    @Test func portraitTransformGivesAnUprightSizeStartingAtTheOrigin() {
        // The camera app's portrait transform without its translation: the box must still be
        // moved back to the origin.
        let t = CGAffineTransform(rotationAngle: .pi / 2)
        let up = ImportClipInfo.upright(natural: CGSize(width: 1920, height: 1080), preferredTransform: t)
        #expect(up.width == 1080 && up.height == 1920)
        let box = CGRect(x: 0, y: 0, width: 1920, height: 1080).applying(up.transform)
        #expect(abs(box.minX) < 0.001 && abs(box.minY) < 0.001)
    }

    @Test func upsideDownAndIdentityKeepTheirSize() {
        let flip = ImportClipInfo.upright(
            natural: CGSize(width: 1280, height: 720),
            preferredTransform: CGAffineTransform(rotationAngle: .pi))
        #expect(flip.width == 1280 && flip.height == 720)
        let box = CGRect(x: 0, y: 0, width: 1280, height: 720).applying(flip.transform)
        #expect(abs(box.minX) < 0.001 && abs(box.minY) < 0.001)
        let same = ImportClipInfo.upright(
            natural: CGSize(width: 886, height: 1920), preferredTransform: .identity)
        #expect(same.width == 886 && same.height == 1920)
    }

    @Test func oddSizesRoundToEvenAndHugeClipsScaleTo4K() {
        let odd = ImportClipInfo.upright(
            natural: CGSize(width: 887, height: 1921), preferredTransform: .identity)
        #expect(odd.width % 2 == 0 && odd.height % 2 == 0)
        let big = ImportClipInfo.upright(
            natural: CGSize(width: 7680, height: 4320), preferredTransform: .identity)
        #expect(big.width == 3840 && big.height == 2160)
        let box = CGRect(x: 0, y: 0, width: 7680, height: 4320).applying(big.transform)
        #expect(abs(box.width - 3840) < 0.01)
    }

    @Test func frameRatesAreWholeAndAtMost60() {
        #expect(ImportClipInfo.outputFps(nominal: 29.97) == 30)
        #expect(ImportClipInfo.outputFps(nominal: 59.94) == 60)
        #expect(ImportClipInfo.outputFps(nominal: 240) == 60)
        #expect(ImportClipInfo.outputFps(nominal: 0) == 30)
        #expect(ImportClipInfo.outputFps(nominal: .nan) == 30)
    }

    static func info(audio: Int) -> ImportClipInfo {
        ImportClipInfo(
            naturalWidth: 1920, naturalHeight: 886, preferredTransform: .identity, width: 886, height: 1920,
            renderTransform: .identity, fps: 60, durationNs: 10_000_000_000, audioTrackCount: audio,
            isHDR: false)
    }

    @Test func specFollowsTheImportRowsOfG1() throws {
        let spec = Self.info(audio: 2).spec(kind: .screenRecording)
        #expect(spec.recordingCase == .importScreenRecording)
        #expect(spec.title == "Screen recording")
        #expect(spec.device == nil)
        #expect(spec.tracks.map(\.id) == ["screen-000", "device_audio"])
        #expect(spec.tracks[0].video == RecordingVideoSpec(width: 886, height: 1920, fps: 60))
        #expect(spec.tracks[1].audio == RecordingAudioSpec(sampleRate: 48_000, channels: 2))
        let silent = Self.info(audio: 0).spec(kind: .video)
        #expect(silent.recordingCase == .importVideo)
        #expect(silent.tracks.map(\.id) == ["screen-000"])
        let json = try RecordingJSON.encode(silent)
        #expect(json.contains(#""case":"import_video""#))
    }

    @Test func spaceRuleNeeds500MBPlusTheEstimate() {
        let info = Self.info(audio: 1)
        #expect(info.estimatedBytes > 0)
        #expect(ImportJob.spaceVerdict(info: info, available: nil) == .enough)
        #expect(ImportJob.spaceVerdict(info: info, available: 100_000_000_000) == .enough)
        let short = ImportJob.spaceVerdict(info: info, available: 500_000_000)
        #expect(short == .insufficient(neededBytes: info.estimatedBytes))
    }

    @Test func photosSubtypeWinsOverTheChoiceWhenKnown() {
        #expect(ImportClassifier.kind(chosen: .video, isScreenRecording: true) == .screenRecording)
        #expect(ImportClassifier.kind(chosen: .screenRecording, isScreenRecording: false) == .video)
        #expect(ImportClassifier.kind(chosen: .screenRecording, isScreenRecording: nil) == .screenRecording)
        #expect(ImportClassifier.kind(chosen: .video, isScreenRecording: nil) == .video)
        #expect(ImportClassifier.photosSaysScreenRecording(itemIdentifier: nil) == nil)
    }

    @Test func pickedFilesAreCopiedIntoTheScratchFolder() throws {
        let src = FileManager.default.temporaryDirectory.appendingPathComponent(
            "picked-\(UUID().uuidString).MOV")
        try Data("x".utf8).write(to: src)
        defer { try? FileManager.default.removeItem(at: src) }
        let copy = try PickedMovie.copyIn(src)
        #expect(
            copy.deletingLastPathComponent().standardizedFileURL.path
                == PickedMovie.incomingDir.standardizedFileURL.path)
        #expect(copy.pathExtension == "MOV")
        PickedMovie(url: copy).remove()
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }
}
