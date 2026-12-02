import Foundation
import ImageIO
import UIKit

/// Reads what `editor-media` announces (docs/FFI.md "Thumbnails and waveforms"): waveform peak
/// files and thumbnail PNGs in `<project>/thumbs/`. Decoding runs on its own serial queue, never
/// on the main thread; decoded images live in a memory cache the timeline's `thumbnail` closure
/// reads (the timeline contract: return an image already in memory, or nil).
nonisolated final class EditorMediaLoader: @unchecked Sendable {
    nonisolated enum Lane: Sendable {
        case screen
        case camera

        var prefix: String { self == .screen ? "t" : "c" }
    }

    private let dir: URL
    private let queue = DispatchQueue(label: "editor.media", qos: .userInitiated)
    private let cache = NSCache<NSString, UIImage>()

    init(projectDir: String) {
        dir = URL(fileURLWithPath: projectDir, isDirectory: true).appendingPathComponent("thumbs")
        // About 500 of the 170 × 96 thumbnails; evicted ones are decoded again when asked for.
        cache.totalCostLimit = 32 << 20
    }

    static func key(_ lane: Lane, stepMs: Int, index: Int) -> NSString {
        "\(lane.prefix)\(stepMs)-\(index)" as NSString
    }

    func thumbnailURL(_ lane: Lane, stepMs: Int, index: Int) -> URL {
        dir.appendingPathComponent("\(lane.prefix)\(stepMs)-\(index).png")
    }

    /// The decoded image, if it is in memory. Main-thread safe; never touches the disk.
    func cached(_ lane: Lane, stepMs: Int, index: Int) -> UIImage? {
        cache.object(forKey: Self.key(lane, stepMs: stepMs, index: index))
    }

    /// Decodes thumbnails off the main thread; `done` gets the indexes now in memory, on the main
    /// actor.
    func decode(
        _ lane: Lane, stepMs: Int, indexes: [Int], done: @escaping @MainActor @Sendable ([Int]) -> Void
    ) {
        guard !indexes.isEmpty else { return }
        queue.async { [self] in
            var ok: [Int] = []
            for i in indexes {
                let key = Self.key(lane, stepMs: stepMs, index: i)
                if cache.object(forKey: key) != nil {
                    ok.append(i)
                    continue
                }
                guard let img = Self.decodeImage(at: thumbnailURL(lane, stepMs: stepMs, index: i)) else {
                    continue
                }
                let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
                cache.setObject(img, forKey: key, cost: cost)
                ok.append(i)
            }
            let decoded = ok
            DispatchQueue.main.async { MainActor.assumeIsolated { done(decoded) } }
        }
    }

    /// A PNG decoded into memory now (not lazily at first draw).
    static func decodeImage(at url: URL) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let cg = CGImageSourceCreateImageAtIndex(src, 0, opts) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Reads the three peak files off the main thread.
    func loadPeaks(
        done: @escaping @MainActor @Sendable (_ all: [UInt8], _ mic: [UInt8], _ system: [UInt8]) -> Void
    ) {
        queue.async { [dir] in
            func read(_ name: String) -> [UInt8] {
                (try? Data(contentsOf: dir.appendingPathComponent(name))).map { [UInt8]($0) } ?? []
            }
            let all = read("peaks-v1.bin")
            let mic = read("peaks-mic-v1.bin")
            let system = read("peaks-system-v1.bin")
            DispatchQueue.main.async { MainActor.assumeIsolated { done(all, mic, system) } }
        }
    }

    /// Memory warning (docs/PLAN.md D.6): drop every decoded image.
    func dropImages() {
        cache.removeAllObjects()
    }
}
