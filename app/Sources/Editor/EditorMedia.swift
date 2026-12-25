import Foundation
import ImageIO
import UIKit

/// Reads what `editor-media` announces (docs/FFI.md "Thumbnails and waveforms"): waveform peak
/// files and thumbnail PNGs in `<project>/thumbs/`. Decoding runs on its own serial queue, never
/// on the main thread; decoded images live in a memory cache the timeline's `thumbnail` closure
/// reads (the timeline contract: return an image already in memory, or nil).
nonisolated final class EditorMediaLoader: @unchecked Sendable {
    nonisolated enum Lane: Hashable, Sendable {
        case screen
        case camera
        /// A camera take, by its camera track id.
        case take(String)

        var prefix: String {
            switch self {
            case .screen: "t"
            case .camera: "c"
            case .take(let id): "k-\(id)-"
            }
        }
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

    /// The peak files, read off the main thread: every track, the microphone, device and system
    /// sound, and each camera take's microphone.
    nonisolated struct Peaks: Sendable {
        var all: [UInt8] = []
        var mic: [UInt8] = []
        var system: [UInt8] = []
        var takes: [String: [UInt8]] = [:]
        var voices: [String: [UInt8]] = [:]
    }

    /// Reads the peak files off the main thread; `takes` and `voices` are
    /// the camera takes' and voice-overs' track ids.
    func loadPeaks(takes: [String], voices: [String], done: @escaping @MainActor @Sendable (Peaks) -> Void) {
        queue.async { [dir] in
            func read(_ name: String) -> [UInt8] {
                (try? Data(contentsOf: dir.appendingPathComponent(name))).map { [UInt8]($0) } ?? []
            }
            var p = Peaks(
                all: read("peaks-v1.bin"), mic: read("peaks-mic-v1.bin"), system: read("peaks-system-v1.bin"))
            for id in takes {
                let v = read("peaks-take-\(id)-v1.bin")
                if !v.isEmpty { p.takes[id] = v }
            }
            for id in voices {
                let v = read("peaks-take-\(id)-v1.bin")
                if !v.isEmpty { p.voices[id] = v }
            }
            let peaks = p
            DispatchQueue.main.async { MainActor.assumeIsolated { done(peaks) } }
        }
    }

    /// Memory warning (docs/PLAN.md D.6): drop every decoded image.
    func dropImages() {
        cache.removeAllObjects()
    }
}
