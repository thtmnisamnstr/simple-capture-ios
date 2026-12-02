import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns a picture chosen with the photo picker into a file the session's `background_image`
/// action takes (docs/FFI.md: a PNG or JPEG path, at most 64 MB; Rust copies it into the
/// project's `assets/`). Photos hands over HEIC, rotated JPEGs and 48-megapixel images, so every
/// pick is redrawn upright, at most `maxSide` pixels on its long side, as PNG when it has
/// transparency and JPEG otherwise (docs/adr-drafts/l3-m4-background-image.md).
nonisolated enum BackgroundImageFile {
    /// Twice the largest canvas short side (2160) is more than any export needs.
    static let maxSide = 4096

    enum Failure: Error, LocalizedError, Equatable {
        case notAnImage
        case cannotWrite

        var errorDescription: String? {
            switch self {
            case .notAnImage: "That file is not a picture this app can read."
            case .cannotWrite: "The picture could not be prepared."
            }
        }
    }

    /// Writes `data` as an upright PNG or JPEG in `dir` and returns its URL. The caller deletes
    /// it once `background_image` has copied it.
    static func write(_ data: Data, in dir: URL) throws -> URL {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0
        else {
            throw Failure.notAnImage
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            throw Failure.notAnImage
        }
        let alpha = hasAlpha(image)
        let type = alpha ? UTType.png : UTType.jpeg
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("background-\(UUID().uuidString).\(alpha ? "png" : "jpg")")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        else {
            throw Failure.cannotWrite
        }
        let props: [CFString: Any] = alpha ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.9]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: url)
            throw Failure.cannotWrite
        }
        return url
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }
}
