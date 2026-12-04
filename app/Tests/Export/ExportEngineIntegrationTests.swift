import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import SimpleCapture

/// docs/PLAN.md M0.10 (spike S9) in the app: the demo project goes through the REAL engine
/// (`debug_make_demo`, `open_editor`, `export_estimate`, `start_export`, `ExportRun`) and the
/// REAL writers, the way the export sheet drives them, and the files are checked with AVFoundation
/// and ImageIO.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct ExportEngineIntegrationTests {
    @Test func h264MP4OfTheDemoProject() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let dir = try await env.makeDemo(seconds: 2)
        let backend = EngineExportBackend(client: env.client, projectDir: dir)
        let options = try await backend.loadOptions()
        #expect(options.recording_fps == 30)

        var settings = ExportChoices.defaults(for: .mp4)
        settings.size = .width(640)
        let estimate = try await backend.estimate(settings)
        #expect(estimate.canvas == SizePx(w: 640, h: 360))
        #expect(estimate.frames == 60)
        #expect(estimate.audio)

        let url = env.paths.tmp.appendingPathComponent("proof.mp4")
        let source = try await backend.startExport(settings, outURL: url)
        let info = source.info()
        #expect(info.kind == .video)
        #expect(info.container == "mp4")
        #expect(info.videoCodec == "h264")
        #expect(Int(info.width) == estimate.canvas.w)
        #expect(Int(info.height) == estimate.canvas.h)
        #expect(Int64(info.frames) == estimate.frames)
        #expect(info.hasAudio)

        let box = ExportCompletionBox()
        let writer = ExportWriters.make(
            source: source, outputURL: url,
            audioBitrate: ExportChoices.audioBitrate(settings, durationNs: estimate.duration_ns),
            progress: { box.report($0) }, completion: { box.complete($0) })
        writer.start()
        let result = try #require(await box.wait())
        #expect(try result.get() == url)
        #expect(box.progress?.framesDone == info.frames)

        let asset = AVURLAsset(url: url)
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let (formats, size, rate, range) = try await video.load(
            .formatDescriptions, .naturalSize, .nominalFrameRate, .timeRange)
        let format = try #require(formats.first)
        #expect(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264)
        #expect(Int(size.width) == 640)
        #expect(Int(size.height) == 360)
        #expect(abs(Double(rate) - 30) < 0.01)
        let planned = Double(info.frames) / Double(info.fps)
        #expect(abs(range.duration.seconds - planned) <= 1.0 / 30, "video \(range.duration.seconds) s")
        #expect(
            CMFormatDescriptionGetExtension(
                format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries)
                as? String == kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String)
        #expect(
            CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix)
                as? String == kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String)
        #expect(try countVideoSamples(asset: asset, track: video) == Int(info.frames))

        let audio = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let (audioFormats, audioRange) = try await audio.load(.formatDescriptions, .timeRange)
        let audioFormat = try #require(audioFormats.first)
        let asbd = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(audioFormat)?.pointee)
        #expect(asbd.mFormatID == kAudioFormatMPEG4AAC)
        #expect(asbd.mSampleRate == 48_000)
        #expect(asbd.mChannelsPerFrame == 2)
        #expect(abs(audioRange.duration.seconds - range.duration.seconds) <= 0.021)

        // Frame 0 against the engine's own RGBA render of the same frame (a GIF run at the same
        // size hands out RGBA before any quantising).
        var gifSettings = ExportChoices.defaults(for: .gif)
        gifSettings.size = .width(640)
        gifSettings.fps = 30
        let reference = try await backend.startExport(
            gifSettings, outURL: env.paths.tmp.appendingPathComponent("reference.gif"))
        let refInfo = reference.info()
        #expect(refInfo.width == info.width && refInfo.height == info.height)
        let rgba = try #require(try reference.nextGif()).rgba
        reference.cancel()
        let decoded = try firstFrameRGBA(asset: asset, track: video)
        let diff = meanDifference(rgba, decoded, width: Int(info.width), height: Int(info.height))
        #expect(diff.max() ?? 255 <= 4, "mean channel difference \(diff)")

        await backend.close()
        #expect(await env.client.openSessionDir == nil)
    }

    /// ADR-063: Include Sound off writes an MP4 with no audio track.
    @Test func anMP4WithoutSound() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let dir = try await env.makeDemo(seconds: 1)
        let backend = EngineExportBackend(client: env.client, projectDir: dir)
        _ = try await backend.loadOptions()
        var settings = ExportChoices.defaults(for: .mp4)
        settings.size = .width(320)
        settings.audio = .none
        #expect(ExportChoices.phoneSettings(settings).audio == .none, "kept through the whitelist")
        let estimate = try await backend.estimate(settings)
        let url = env.paths.tmp.appendingPathComponent("silent.mp4")
        let source = try await backend.startExport(settings, outURL: url)
        #expect(!source.info().hasAudio)
        let box = ExportCompletionBox()
        let writer = ExportWriters.make(
            source: source, outputURL: url,
            audioBitrate: ExportChoices.audioBitrate(settings, durationNs: estimate.duration_ns),
            progress: { box.report($0) }, completion: { box.complete($0) })
        writer.start()
        let result = try #require(await box.wait())
        #expect(try result.get() == url)
        let asset = AVURLAsset(url: url)
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)
    }

    @Test func shortGifOfTheDemoProject() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let dir = try await env.makeDemo(seconds: 2)
        let backend = EngineExportBackend(client: env.client, projectDir: dir)
        _ = try await backend.loadOptions()

        var settings = ExportChoices.defaults(for: .gif)
        settings.size = .sizeClass(240)
        settings.fps = 10
        settings.gif.repeat_ = .times(3)
        let estimate = try await backend.estimate(settings)
        let url = env.paths.tmp.appendingPathComponent("proof.gif")
        let source = try await backend.startExport(settings, outURL: url)
        let info = source.info()
        #expect(info.kind == .gif)
        #expect(Int64(info.frames) == estimate.frames)
        #expect(info.frames == 20)

        let box = ExportCompletionBox()
        let writer = ExportWriters.make(
            source: source, outputURL: url, gifLoop: ExportChoices.gifRepeat(settings.gif.repeat_),
            completion: { box.complete($0) })
        writer.start()
        let result = try #require(await box.wait())
        #expect(try result.get() == url)

        let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetType(image) as String? == UTType.gif.identifier)
        #expect(CGImageSourceGetCount(image) == Int(info.frames))
        let first = try #require(CGImageSourceCreateImageAtIndex(image, 0, nil))
        #expect(first.width == Int(info.width))
        #expect(first.height == Int(info.height))
        #expect(first.width == estimate.canvas.w)
        let props = CGImageSourceCopyProperties(image, nil) as? [String: Any]
        let gif = props?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
        #expect(gif?[kCGImagePropertyGIFLoopCount as String] as? Int == 3)
        await backend.close()
    }

    @Test func anExportThroughTheEngineRemembersTheFormat() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let dir = try await env.makeDemo(seconds: 2)
        let backend = EngineExportBackend(client: env.client, projectDir: dir)
        _ = try await backend.loadOptions()
        var settings = ExportChoices.defaults(for: .mov)
        settings.video = .hevc
        settings.size = .sizeClass(480)
        let source = try await backend.startExport(
            settings, outURL: env.paths.tmp.appendingPathComponent("m.mov"))
        source.cancel()
        let options = try await backend.loadOptions()
        #expect(options.store.last_format == .mov)
        let model = ExportSheetModel(
            backend: backend, services: ExportSheetModel.Services(exportsDir: env.paths.tmp))
        await model.load()
        #expect(model.settings.format == .mov)
        #expect(model.settings.video == .hevc)
        #expect(model.settings.size == .sizeClass(480))

        let store = try await backend.savePreset(name: "Small MOV", settings: settings)
        #expect(store.presets.map(\.name) == ["Small MOV"])
        let after = try await backend.deletePreset(name: "Small MOV")
        #expect(after.presets.isEmpty)
        await backend.close()
    }

    /// The sheet's model on the real engine and writers: leaving the app mid-export stops the
    /// pulls (no progress while inactive), coming back finishes the file with every frame.
    @Test func theSheetExportsThroughTheEngineAndPausesWhileInactive() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let dir = try await env.makeDemo(seconds: 6)
        let backend = EngineExportBackend(client: env.client, projectDir: dir)
        let out = env.paths.tmp.appendingPathComponent("exported", isDirectory: true)
        var services = ExportSheetModel.Services(
            exportsDir: env.paths.tmp.appendingPathComponent("exports", isDirectory: true))
        services.estimateDelay = .milliseconds(1)
        let model = ExportSheetModel(backend: backend, services: services, destination: .folder(out))
        await model.load()
        #expect(model.phase == .choosing)
        model.settings.size = .width(320)
        model.settingsChanged()
        await model.refreshEstimate()
        #expect(model.canStart)
        let frames = try #require(model.estimate?.frames)

        model.sceneActiveChanged(false)
        await model.start()
        #expect(model.phase == .exporting)
        try await Task.sleep(for: .milliseconds(1500))
        #expect(model.fraction == 0, "an export started while inactive pulls nothing")
        model.sceneActiveChanged(true)

        #expect(await waitFor(seconds: 120) { model.fraction > 0 })
        if model.phase == .exporting && model.fraction < 0.9 {
            model.sceneActiveChanged(false)
            try await Task.sleep(for: .milliseconds(300))
            let held = model.fraction
            try await Task.sleep(for: .milliseconds(1500))
            #expect(model.fraction == held, "no frames are pulled while inactive")
            #expect(model.phase == .exporting)
            model.sceneActiveChanged(true)
        }

        #expect(await waitFor(seconds: 240) { model.phase != .exporting })
        guard case .finished(let message) = model.phase else {
            Issue.record("ended as \(model.phase)")
            return
        }
        let name = String(message.dropFirst("Saved to ".count))
        #expect(name.hasSuffix(".mp4"))
        let asset = AVURLAsset(url: out.appendingPathComponent(name))
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try countVideoSamples(asset: asset, track: video) == Int(frames))
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
        await model.close()
        #expect(await env.client.openSessionDir == nil)
    }

    // MARK: Helpers

    private func waitFor(seconds: Double, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private func countVideoSamples(asset: AVURLAsset, track: AVAssetTrack) throws -> Int {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        guard reader.startReading() else { return -1 }
        var n = 0
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { n += 1 }
        }
        return n
    }

    private func firstFrameRGBA(asset: AVURLAsset, track: AVAssetTrack) throws -> Data {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        guard reader.startReading(), let sample = output.copyNextSampleBuffer(),
            let image = CMSampleBufferGetImageBuffer(sample)
        else { throw IntegrationFailure.noFrame }
        defer { reader.cancelReading() }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let w = CVPixelBufferGetWidth(image)
        let h = CVPixelBufferGetHeight(image)
        let stride = CVPixelBufferGetBytesPerRow(image)
        guard let base = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else {
            throw IntegrationFailure.noFrame
        }
        var out = Data(count: w * h * 4)
        out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            let d = dst.bindMemory(to: UInt8.self)
            for y in 0..<h {
                for x in 0..<w {
                    let s = y * stride + x * 4
                    let o = (y * w + x) * 4
                    d[o] = base[s + 2]
                    d[o + 1] = base[s + 1]
                    d[o + 2] = base[s]
                    d[o + 3] = 255
                }
            }
        }
        return out
    }

    /// Mean absolute difference per channel (R, G, B) over every other pixel of every other row.
    private func meanDifference(_ a: Data, _ b: Data, width: Int, height: Int) -> [Double] {
        guard a.count >= width * height * 4, b.count >= width * height * 4 else { return [255, 255, 255] }
        var sums = [0, 0, 0]
        var n = 0
        a.withUnsafeBytes { (pa: UnsafeRawBufferPointer) in
            b.withUnsafeBytes { (pb: UnsafeRawBufferPointer) in
                for y in stride(from: 0, to: height, by: 2) {
                    for x in stride(from: 0, to: width, by: 2) {
                        let i = (y * width + x) * 4
                        for c in 0..<3 {
                            sums[c] += abs(Int(pa[i + c]) - Int(pb[i + c]))
                        }
                        n += 1
                    }
                }
            }
        }
        return sums.map { Double($0) / Double(max(1, n)) }
    }
}

enum IntegrationFailure: Error {
    case noFrame
}

/// A private engine with its own projects, data and tmp folders (the bundled fonts are shared).
@MainActor
final class EngineTestEnvironment {
    let root: URL
    let paths: AppPaths
    let client: EngineClient

    init() throws {
        let fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent(
            "export-engine-\(UUID().uuidString)", isDirectory: true)
        let fonts = try #require(Bundle.main.resourceURL).appendingPathComponent("fonts", isDirectory: true)
        paths = AppPaths(
            projects: root.appendingPathComponent("Documents", isDirectory: true),
            data: root.appendingPathComponent("data", isDirectory: true),
            tmp: root.appendingPathComponent("tmp", isDirectory: true), fonts: fonts)
        for d in [paths.projects, paths.data, paths.tmp] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        client = try EngineClient(paths: paths, appVersion: "0.1.0-test")
    }

    /// `debug_make_demo`: 1280×720 at 30 fps with a click track (docs/FFI.md).
    func makeDemo(seconds: Int) async throws -> String {
        let args = try EngineJSON.args(["seconds": seconds, "title": "Export Proof"])
        let data = try await client.appRaw("debug_make_demo", argsJSON: args)
        return try EngineJSON.decode(LibraryItem.self, from: data).dir
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
