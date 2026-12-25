import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import os

/// How often a GIF plays, as the desktop's `GifSettings.repeat` (`Loop`) and its export sheet
/// say it: `times(n)` plays n times in all.
nonisolated enum GifRepeat: Equatable, Sendable {
    case forever
    case once
    case times(UInt32)

    /// ImageIO counts plays in all: 0 loops forever, 1 writes no NETSCAPE extension, n writes n − 1.
    var imageIOLoopCount: Int {
        switch self {
        case .forever: 0
        case .once: 1
        case .times(let n): Int(min(max(n, 1), UInt32(UInt16.max)))
        }
    }
}

/// Pulls RGBA8 frames from an `ExportFrameSource` into an ImageIO GIF, each frame carrying its own
/// delay (docs/PLAN.md D.7 "Export"). Runs on its own serial queue; `pause()` stops pulling until
/// `resume()`. ImageIO keeps every added frame uncompressed until it finalizes, so an export whose
/// frames would not fit `memoryBudget()` is refused before the first pull.
nonisolated final class GifExportWriter: @unchecked Sendable {
    static let fallbackMemoryBudget: UInt64 = 600 << 20

    let outputURL: URL
    let loop: GifRepeat
    private let source: any ExportFrameSource
    private let info: ExportInfoValue
    private let memoryBudget: UInt64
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
        loop: GifRepeat = .forever,
        memoryBudget: UInt64 = GifExportWriter.memoryBudget(),
        progress: @escaping @Sendable (ExportWriteProgress) -> Void = { _ in },
        completion: @escaping @Sendable (Result<URL, ExportWriterError>) -> Void
    ) {
        self.source = source
        self.info = source.info()
        self.outputURL = outputURL
        self.loop = loop
        self.memoryBudget = memoryBudget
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

    /// Bytes ImageIO holds before `CGImageDestinationFinalize`: every frame as RGBA8.
    static func memoryEstimate(_ info: ExportInfoValue) -> UInt64 {
        let frame = UInt64(info.width).multipliedReportingOverflow(by: UInt64(info.height) * 4)
        let all = frame.partialValue.multipliedReportingOverflow(by: info.frames)
        return frame.overflow || all.overflow ? .max : all.partialValue
    }

    /// Half of what this process may still allocate before the system ends it, or
    /// `fallbackMemoryBudget` where the system does not say (the simulator, macOS).
    static func memoryBudget() -> UInt64 {
        let available = UInt64(os_proc_available_memory())
        return available > 0 ? available / 2 : fallbackMemoryBudget
    }

    static func validate(_ info: ExportInfoValue, memoryBudget: UInt64 = GifExportWriter.memoryBudget())
        -> String?
    {
        guard info.kind == .gif else { return "a video export needs the video writer" }
        guard info.width > 0, info.height > 0, info.frames > 0 else {
            return "\(info.width)x\(info.height), \(info.frames) frames"
        }
        let need = memoryEstimate(info)
        guard need <= memoryBudget else {
            return
                "a \(info.width)x\(info.height) GIF of \(info.frames) frames needs about \((need >> 20) + 1) MB of memory "
                + "while it is written, and about \(memoryBudget >> 20) MB can be used; "
                + "pick a smaller size or a shorter range"
        }
        return nil
    }

    private func run(generation: Int) {
        if let problem = Self.validate(info, memoryBudget: memoryBudget) {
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
            kCGImagePropertyGIFDictionary as String: [
                kCGImagePropertyGIFLoopCount as String: loop.imageIOLoopCount
            ]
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
                fail(.source(EngineErrorText.of(error)))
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
                fail(.badFrame(EngineErrorText.of(error)))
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
