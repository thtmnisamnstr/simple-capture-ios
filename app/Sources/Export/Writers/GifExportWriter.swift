import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pulls RGBA8 frames from an `ExportFrameSource` into an ImageIO GIF that loops forever, each
/// frame carrying its own delay (docs/PLAN.md D.7 "Export"). Runs on its own serial queue;
/// `pause()` stops pulling until `resume()`.
nonisolated final class GifExportWriter: @unchecked Sendable {
    let outputURL: URL
    private let source: any ExportFrameSource
    private let info: ExportInfoValue
    private let progress: @Sendable (ExportWriteProgress) -> Void
    private let completion: @Sendable (Result<URL, ExportWriterError>) -> Void

    private let gate = ExportPullGate()
    private let queue = DispatchQueue(label: "simple-capture.export.gif", qos: .userInitiated)
    private let lock = NSLock()
    private var started = false
    private var done = false

    init(
        source: any ExportFrameSource,
        outputURL: URL,
        progress: @escaping @Sendable (ExportWriteProgress) -> Void = { _ in },
        completion: @escaping @Sendable (Result<URL, ExportWriterError>) -> Void
    ) {
        self.source = source
        self.info = source.info()
        self.outputURL = outputURL
        self.progress = progress
        self.completion = completion
    }

    var isPaused: Bool { gate.isPaused }

    func start() {
        let go = lock.withLock { () -> Bool in
            guard !started, !done else { return false }
            started = true
            return true
        }
        guard go else { return }
        let generation = gate.beginGeneration()
        queue.async { self.run(generation: generation) }
    }

    /// Stops pulling frames. Returns once no frame is being rendered or added.
    func pause() {
        gate.pause()
    }

    func resume() {
        gate.resume()
    }

    /// Stops the export, deletes any partial file and completes with `.cancelled`.
    func cancel() {
        guard claimCompletion() else { return }
        source.cancel()
        queue.async {
            self.gate.stop()
            try? FileManager.default.removeItem(at: self.outputURL)
            self.completion(.failure(.cancelled))
        }
        gate.stop(timeout: 0)
    }

    private func claimCompletion() -> Bool {
        lock.withLock { () -> Bool in
            guard !done else { return false }
            done = true
            return true
        }
    }

    static func validate(_ info: ExportInfoValue) -> String? {
        guard info.kind == .gif else { return "a video export needs the video writer" }
        guard info.width > 0, info.height > 0, info.frames > 0 else {
            return "\(info.width)x\(info.height), \(info.frames) frames"
        }
        return nil
    }

    private func run(generation: Int) {
        if let problem = Self.validate(info) {
            fail(.unsupported(problem))
            return
        }
        try? FileManager.default.removeItem(at: outputURL)
        guard
            let destination = CGImageDestinationCreateWithURL(
                outputURL as CFURL, UTType.gif.identifier as CFString, Int(info.frames), nil)
        else {
            fail(.writer("ImageIO cannot create a GIF at \(outputURL.lastPathComponent)"))
            return
        }
        let fileProperties: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFLoopCount as String: 0]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        var written: UInt64 = 0
        while true {
            guard gate.enter(generation: generation) else { return }
            let frame: GifFrameValue?
            do {
                frame = try source.nextGif()
            } catch {
                gate.leave()
                fail(.source("\(error)"))
                return
            }
            guard let frame else {
                gate.leave()
                break
            }
            let image: CGImage
            do {
                image = try Self.image(frame.rgba, width: Int(info.width), height: Int(info.height))
            } catch let error as ExportWriterError {
                gate.leave()
                fail(error)
                return
            } catch {
                gate.leave()
                fail(.badFrame("\(error)"))
                return
            }
            CGImageDestinationAddImage(destination, image, Self.frameProperties(delayMs: frame.delayMs))
            gate.leave()
            written += 1
            progress(ExportWriteProgress(framesDone: written, framesTotal: info.frames, restarts: 0))
        }
        guard written > 0 else {
            fail(.source("the export produced no GIF frames"))
            return
        }
        guard !gate.isStopped else { return }
        guard CGImageDestinationFinalize(destination) else {
            fail(.writer("ImageIO could not finish the GIF"))
            return
        }
        guard claimCompletion() else {
            try? FileManager.default.removeItem(at: outputURL)
            return
        }
        gate.stop(timeout: 0)
        source.finish(error: nil)
        completion(.success(outputURL))
    }

    private func fail(_ error: ExportWriterError) {
        guard claimCompletion() else { return }
        gate.stop(timeout: 0)
        try? FileManager.default.removeItem(at: outputURL)
        source.finish(error: error.message)
        completion(.failure(error))
    }

    static func frameProperties(delayMs: UInt32) -> CFDictionary {
        let seconds = Double(delayMs) / 1000
        let gif: [String: Any] = [
            kCGImagePropertyGIFDelayTime as String: seconds,
            kCGImagePropertyGIFUnclampedDelayTime as String: seconds,
        ]
        return [kCGImagePropertyGIFDictionary as String: gif] as CFDictionary
    }

    static func image(_ rgba: Data, width: Int, height: Int) throws -> CGImage {
        let need = width * height * 4
        guard rgba.count >= need else {
            throw ExportWriterError.badFrame(
                "\(rgba.count) bytes of RGBA, \(need) needed for \(width)x\(height)")
        }
        guard let provider = CGDataProvider(data: rgba as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else {
            throw ExportWriterError.badFrame("CoreGraphics rejected a \(width)x\(height) RGBA frame")
        }
        return image
    }
}
