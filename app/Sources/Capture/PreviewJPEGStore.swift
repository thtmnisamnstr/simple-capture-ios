import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO

/// The camera's latest picture as a small JPEG, for the Mac's preview bubble while the phone
/// records for it (desktop ADR-088, `cap_preview`). It takes camera frames as a `CaptureSink`
/// (the camera before arming, the recorder's tap while recording), encodes at most a few a
/// second at no more than `maxSide` pixels, and keeps only the newest. Frames stay in memory.
nonisolated final class PreviewJPEGStore: CaptureSink, @unchecked Sendable {
    nonisolated struct Frame: Equatable, Sendable {
        var seq: Int64
        var jpeg: Data
        var width: Int
        var height: Int
    }

    static let maxSide: CGFloat = 320
    static let quality: CGFloat = 0.6
    /// The Mac asks every 250 ms; encoding a little faster keeps the picture fresh.
    static let every: TimeInterval = 0.2
    /// The protocol's limit for one picture.
    static let maxBytes = 256 * 1024

    private let lock = NSLock()
    private var latest: Frame?
    private var lastEncode = Date.distantPast
    private var encoding = false
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let queue = DispatchQueue(label: "capture.preview.jpeg", qos: .utility)
    private let clock: @Sendable () -> Date

    init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    /// The newest picture, if any.
    var current: Frame? { lock.withLock { latest } }

    /// Forgets the picture (the camera stopped or the mode ended).
    func clear() {
        lock.withLock { latest = nil }
    }

    /// A picture newer than `since`, waiting up to `wait` for one; otherwise the newest there is,
    /// or nil when there is none at all.
    func frame(since: Int64?, wait: Duration = .milliseconds(500)) async -> Frame? {
        let deadline = ContinuousClock.now + wait
        while true {
            let f = current
            if let f, since.map({ f.seq > $0 }) ?? true { return f }
            if ContinuousClock.now >= deadline { return f }
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    /// Stores an already-encoded picture (tests and the synthetic camera).
    func put(jpeg: Data, width: Int, height: Int) {
        lock.withLock {
            let seq = (latest?.seq ?? 0) + 1
            latest = Frame(seq: seq, jpeg: jpeg, width: width, height: height)
        }
    }

    // MARK: CaptureSink

    func captureVideo(_ pixelBuffer: CVPixelBuffer, trackID: String, hostNs: Int64) {
        let now = clock()
        let go = lock.withLock { () -> Bool in
            guard !encoding, now.timeIntervalSince(lastEncode) >= Self.every else { return false }
            encoding = true
            lastEncode = now
            return true
        }
        guard go else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        queue.async { [self] in
            defer { lock.withLock { encoding = false } }
            guard let (data, w, h) = encode(image) else { return }
            put(jpeg: data, width: w, height: h)
        }
    }

    func captureAudio(_ sampleBuffer: CMSampleBuffer, trackID: String, hostNs: Int64) {}
    func captureDropped(trackID: String, count: Int) {}
    func captureInterrupted(_ interruption: CaptureInterruption) {}

    /// Scales to fit `maxSide` and encodes as JPEG, smaller if it would pass `maxBytes`.
    func encode(_ image: CIImage) -> (Data, Int, Int)? {
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return nil }
        let scale = min(1, Self.maxSide / max(e.width, e.height))
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let w = Int((e.width * scale).rounded())
        let h = Int((e.height * scale).rounded())
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        for q in [Self.quality, 0.4, 0.25] {
            let opts = [
                CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): q
            ]
            if let data = context.jpegRepresentation(of: scaled, colorSpace: space, options: opts),
                data.count <= Self.maxBytes
            {
                return (data, w, h)
            }
        }
        return nil
    }
}
