import CoreGraphics
import EngineFFI
import Foundation
import ImageIO
import Testing

@testable import SimpleCapture

/// docs/PLAN.md M6.2: the ImageIO GIF writer.
@Suite(.serialized, .timeLimit(.minutes(1)))
struct GifExportWriterTests {
    @Test func framesDelaysAndLoopCount() async throws {
        let delays: [UInt32] = [100, 50, 200, 70]
        let source = SyntheticFrameSource.gif(width: 64, height: 48, delays: delays)
        let box = ExportCompletionBox()
        let url = scratchURL("anim.gif")
        let writer = GifExportWriter(
            source: source, outputURL: url, progress: { box.report($0) }, completion: { box.complete($0) })
        writer.start()
        let result = try #require(await box.wait())
        #expect((try? result.get()) == url)
        #expect(source.finishes == [nil])
        #expect(box.progress?.framesDone == 4)

        let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetType(image) as String? == "com.compuserve.gif")
        #expect(CGImageSourceGetCount(image) == delays.count)
        let file = try #require(CGImageSourceCopyProperties(image, nil) as? [String: Any])
        let fileGif = try #require(file[kCGImagePropertyGIFDictionary as String] as? [String: Any])
        #expect(fileGif[kCGImagePropertyGIFLoopCount as String] as? Int == 0)
        for (i, ms) in delays.enumerated() {
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(image, i, nil) as? [String: Any])
            let gif = try #require(props[kCGImagePropertyGIFDictionary as String] as? [String: Any])
            let delay = try #require(gif[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double)
            #expect(abs(delay - Double(ms) / 1000) < 0.006, "frame \(i) delay \(delay)")
            #expect(props[kCGImagePropertyPixelWidth as String] as? Int == 64)
            #expect(props[kCGImagePropertyPixelHeight as String] as? Int == 48)
            let frame = try #require(CGImageSourceCreateImageAtIndex(image, i, nil))
            let (r, g, b) = try centrePixel(frame)
            let want = SyntheticFrameSource.gifColor(UInt64(i))
            #expect(
                abs(Int(r) - Int(want.r)) <= 8 && abs(Int(g) - Int(want.g)) <= 8
                    && abs(Int(b) - Int(want.b)) <= 8,
                "frame \(i) centre (\(r), \(g), \(b)) vs \(want)")
        }
        try? FileManager.default.removeItem(at: url)
    }

    @Test func cancelLeavesNoFile() async throws {
        let source = SyntheticFrameSource.gif(
            width: 64, height: 48, delays: Array(repeating: 40, count: 200), pullDelay: 0.01)
        let box = ExportCompletionBox()
        let url = scratchURL("cancel.gif")
        let writer = GifExportWriter(source: source, outputURL: url, completion: { box.complete($0) })
        writer.start()
        #expect(await waitUntil { source.videoPulls >= 3 })
        writer.cancel()
        let result = try #require(await box.wait())
        #expect(result == .failure(.cancelled))
        try await Task.sleep(for: .milliseconds(100))
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(source.cancels == 1)
        #expect(source.finishes.isEmpty)
        #expect(box.callCount == 1)
    }

    @Test func pauseStopsPullingAndResumeCompletes() async throws {
        let source = SyntheticFrameSource.gif(
            width: 32, height: 32, delays: Array(repeating: 50, count: 40), pullDelay: 0.005)
        let box = ExportCompletionBox()
        let url = scratchURL("pause.gif")
        let writer = GifExportWriter(source: source, outputURL: url, completion: { box.complete($0) })
        writer.start()
        #expect(await waitUntil { source.videoPulls >= 5 })
        writer.pause()
        let atPause = source.videoPulls
        try await Task.sleep(for: .milliseconds(200))
        #expect(source.videoPulls == atPause)
        writer.resume()
        let result = try #require(await box.wait())
        #expect((try? result.get()) == url)
        let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetCount(image) == 40)
        try? FileManager.default.removeItem(at: url)
    }

    @Test func videoInfoIsRefused() async throws {
        let source = SyntheticFrameSource.video(
            width: 64, height: 48, fps: 30, frames: 4, codec: "h264", container: "mp4")
        let box = ExportCompletionBox()
        let writer = GifExportWriter(
            source: source, outputURL: scratchURL("x.gif"), completion: { box.complete($0) })
        writer.start()
        let result = try #require(await box.wait())
        guard case .failure(.unsupported) = result else {
            Issue.record("expected unsupported, got \(result)")
            return
        }
    }

    /// The desktop's Forever / Play once / Several times (n plays in all) reach the file: ImageIO
    /// writes no NETSCAPE loop extension for one play and n − 1 repeats for n.
    @Test(arguments: [
        (GifRepeat.forever, 0, UInt16?(0)), (.once, 1, nil), (.times(3), 3, 2), (.times(2), 2, 1),
    ])
    func loopSettingReachesTheFile(loop: GifRepeat, imageIOCount: Int, netscape: UInt16?) async throws {
        #expect(loop.imageIOLoopCount == imageIOCount)
        let source = SyntheticFrameSource.gif(width: 16, height: 16, delays: [50, 50])
        let box = ExportCompletionBox()
        let url = scratchURL("loop.gif")
        let writer = GifExportWriter(
            source: source, outputURL: url, loop: loop, completion: { box.complete($0) })
        writer.start()
        let result = try #require(await box.wait())
        #expect((try? result.get()) == url)
        let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let file = try #require(CGImageSourceCopyProperties(image, nil) as? [String: Any])
        let fileGif = try #require(file[kCGImagePropertyGIFDictionary as String] as? [String: Any])
        #expect(fileGif[kCGImagePropertyGIFLoopCount as String] as? Int == imageIOCount)
        let bytes = try Data(contentsOf: url)
        let found = bytes.range(of: Data("NETSCAPE2.0".utf8)).map { range -> UInt16 in
            let at = range.upperBound + 2
            return UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8
        }
        #expect(found == netscape)
        try? FileManager.default.removeItem(at: url)
    }

    @Test func memoryEstimateCountsEveryRGBAFrame() {
        let info = SyntheticFrameSource.gif(
            width: 960, height: 540, delays: Array(repeating: 66, count: 150)
        ).info()
        #expect(GifExportWriter.memoryEstimate(info) == 960 * 540 * 4 * 150)
        #expect(GifExportWriter.validate(info, memoryBudget: 960 * 540 * 4 * 150) == nil)
        #expect(GifExportWriter.validate(info, memoryBudget: 200 << 20) != nil)
        #expect(GifExportWriter.memoryBudget() > 0)
    }

    @Test func aGifOverTheMemoryBudgetIsRefusedBeforeAnyPull() async throws {
        let source = SyntheticFrameSource.gif(width: 64, height: 48, delays: Array(repeating: 50, count: 10))
        let box = ExportCompletionBox()
        let url = scratchURL("big.gif")
        let writer = GifExportWriter(
            source: source, outputURL: url, memoryBudget: 64 * 48 * 4 * 9, completion: { box.complete($0) })
        writer.start()
        let result = try #require(await box.wait())
        guard case .failure(.unsupported(let message)) = result else {
            Issue.record("expected unsupported, got \(result)")
            return
        }
        #expect(message.contains("MB"))
        #expect(source.videoPulls == 0)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    private func centrePixel(_ image: CGImage) throws -> (UInt8, UInt8, UInt8) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let drawn = pixel.withUnsafeMutableBytes { raw -> Bool in
            guard
                let ctx = CGContext(
                    data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            let x = CGFloat(image.width / 2)
            let y = CGFloat(image.height / 2)
            ctx.draw(
                image, in: CGRect(x: -x, y: -y, width: CGFloat(image.width), height: CGFloat(image.height)))
            return true
        }
        #expect(drawn)
        return (pixel[0], pixel[1], pixel[2])
    }
}

@Suite struct ExportWritersTests {
    @Test func whatTheEngineSaysIsShownAsItIs() async throws {
        for source in [
            SyntheticFrameSource.gif(width: 8, height: 8, delays: [50, 50]),
            SyntheticFrameSource.video(
                width: 320, height: 180, fps: 30, frames: 30, codec: "h264", container: "mp4"),
        ] {
            source.fail(ScError.Message(text: "clip.mov is missing"))
            let box = ExportCompletionBox()
            let writer = ExportWriters.make(
                source: source, outputURL: scratchURL("a.\(source.info().container)"),
                completion: { box.complete($0) })
            writer.start()
            let result = try #require(await box.wait())
            guard case .failure(let error) = result else {
                Issue.record("expected a failure, got \(result)")
                return
            }
            #expect(error.message.contains("clip.mov is missing"))
            #expect(!error.message.contains("Message("))
        }
    }

    @Test func picksTheWriterAndExtensionForTheKind() {
        let gif = SyntheticFrameSource.gif(width: 8, height: 8, delays: [10])
        let mov = SyntheticFrameSource.video(
            width: 8, height: 8, fps: 30, frames: 1, codec: "hevc", container: "mov")
        let mp4 = SyntheticFrameSource.video(
            width: 8, height: 8, fps: 30, frames: 1, codec: "h264", container: "mp4")
        #expect(
            ExportWriters.make(source: gif, outputURL: scratchURL("a.gif"), completion: { _ in })
                is GifExportWriter)
        #expect(
            ExportWriters.make(source: mov, outputURL: scratchURL("a.mov"), completion: { _ in })
                is VideoExportWriter)
        #expect(ExportWriters.fileExtension(for: gif.info()) == "gif")
        #expect(ExportWriters.fileExtension(for: mov.info()) == "mov")
        #expect(ExportWriters.fileExtension(for: mp4.info()) == "mp4")
    }
}
