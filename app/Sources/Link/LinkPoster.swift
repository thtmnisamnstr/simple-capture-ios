import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The `@poster` JPEG (docs/PLAN.md G.5: at most 480 px wide), made from the engine's poster PNG
/// (`thumbs/poster-v1.png`, 480 px wide) and cached beside it as `thumbs/poster-link.jpg`.
/// `thumbs/**` is never sent as a project file.
nonisolated enum LinkPoster {
    static let maxWidth = 480
    static let cacheName = "thumbs/poster-link.jpg"

    /// The JPEG for `png`, from the cache when it is newer than the PNG.
    static func jpeg(fromPNG png: URL, projectDir: URL) -> Data? {
        let cache = projectDir.appendingPathComponent(cacheName)
        let fm = FileManager.default
        if let c = try? fm.attributesOfItem(atPath: cache.path)[.modificationDate] as? Date,
            let p = try? fm.attributesOfItem(atPath: png.path)[.modificationDate] as? Date, c >= p,
            let data = try? Data(contentsOf: cache)
        {
            return data
        }
        guard let data = encode(png) else { return nil }
        try? fm.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cache, options: [.atomic])
        return data
    }

    /// Re-encodes any image ImageIO reads as a JPEG no wider than `maxWidth`.
    static func encode(_ url: URL) -> Data? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
            let w = props[kCGImagePropertyPixelWidth] as? Int,
            let h = props[kCGImagePropertyPixelHeight] as? Int,
            w > 0, h > 0
        else { return nil }
        let image: CGImage?
        if w > maxWidth {
            let longest = Int((Double(max(w, h)) * Double(maxWidth) / Double(w)).rounded(.down))
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: longest,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
        guard let image else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)
        else {
            return nil
        }
        CGImageDestinationAddImage(
            dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}
