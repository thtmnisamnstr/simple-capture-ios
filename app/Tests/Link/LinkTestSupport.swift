import CoreGraphics
import Foundation
import ImageIO
import SCLink
import SCLinkProtocol
import Testing
import UniformTypeIdentifiers

@testable import SimpleCapture

/// Collects provider activity.
final class ActivityLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ProviderActivity] = []

    func add(_ a: ProviderActivity) { lock.withLock { items.append(a) } }
    var all: [ProviderActivity] { lock.withLock { items } }
}

enum LinkFixtures {
    static func tempDir(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func bytes(_ count: Int, seed: UInt8) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) })
    }

    /// A project folder with the files G.5 sends and the ones it must not send.
    @discardableResult
    static func project(in root: URL, folder: String, id: String, extra: [String: Data] = [:]) throws -> URL {
        let dir = root.appendingPathComponent(folder)
        var files: [String: Data] = [
            "tracks/screen-000.mov": bytes(200_000, seed: 1),
            "tracks/device_audio.mov": bytes(30_001, seed: 2),
            "journal.jsonl": Data("{}\n".utf8),
            "project.json": Data(#"{"schema_version":1,"id":"\#(id)","title":"T"}"#.utf8),
            "thumbs/strip.png": Data([1, 2, 3]),
            ".DS_Store": Data([4]),
            "tracks/.hidden": Data([5]),
        ]
        files.merge(extra) { _, new in new }
        for (path, data) in files {
            let url = dir.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        return dir
    }

    static func item(
        _ dir: URL, title: String, state: SimpleCapture.ProjectState = .finalized, created: String
    )
        -> SimpleCapture.ProjectSummary
    {
        SimpleCapture.ProjectSummary(
            dir: dir.path, title: title, created_at: created, state: state, duration_ns: 6_000_000_000,
            edited_ns: 0, bytes: 1, has_camera: false, modified_s: 1)
    }

    static func png(width: Int, height: Int, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        // Thrown to who asked: posters are also drawn in the background, after a test has ended.
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Width, height and type of an encoded image.
    static func imageInfo(_ data: Data) -> (width: Int, height: Int, type: String)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
            let w = props[kCGImagePropertyPixelWidth] as? Int,
            let h = props[kCGImagePropertyPixelHeight] as? Int,
            let type = CGImageSourceGetType(src) as String?
        else { return nil }
        return (w, h, type)
    }

    /// Polls `condition` on the main actor until it holds or `timeout` passes.
    @MainActor
    static func waitUntil(
        _ what: String, timeout: Duration = .seconds(10), _ condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out waiting for \(what)")
                throw LinkTestTimeout(what: what)
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

struct LinkTestTimeout: Error {
    var what: String
}
