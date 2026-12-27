import Foundation

@testable import SimpleCapture

/// A stand-in for the Rust `ExportRun`: NV12 frames split into four flat quadrants whose BT.709
/// limited-range values are known, a 1 kHz tone at 48 kHz stereo, and flat-colour RGBA GIF frames.
/// The top-left quadrant's luma also carries the frame index (`markerY`), so decoding the first
/// frame of a file shows whether it is the source's frame 0.
final class SyntheticFrameSource: ExportFrameSource, @unchecked Sendable {
    struct YCbCr: Equatable {
        var y: UInt8
        var cb: UInt8
        var cr: UInt8
    }

    /// Top-left, top-right, bottom-left, bottom-right.
    static let quadrants: [YCbCr] = [
        YCbCr(y: 60, cb: 100, cr: 160),
        YCbCr(y: 180, cb: 150, cr: 90),
        YCbCr(y: 120, cb: 128, cr: 128),
        YCbCr(y: 220, cb: 80, cr: 140),
    ]

    static let toneHz = 1_000.0
    static let toneAmplitude: Float = 0.25

    var coverURL: URL?
    private let exportInfo: ExportInfoValue
    private let gifDelays: [UInt32]
    private let pullDelay: TimeInterval
    private let frameBytes: Data
    private let lock = NSLock()

    private var videoIndex: UInt64 = 0
    private var audioSent: UInt64 = 0
    private var gifIndex: UInt64 = 0
    private var regressPending = false
    private var failure: (any Error)?
    private var holdPending = false
    private var holding = false
    private let holdRelease = DispatchSemaphore(value: 0)
    private var cancelled = false
    private var pulls = 0
    private var restartCalls = 0
    private var cancelCalls = 0
    private var finishCalls: [String?] = []

    init(info: ExportInfoValue, gifDelays: [UInt32] = [], pullDelay: TimeInterval = 0) {
        self.exportInfo = info
        self.gifDelays = gifDelays
        self.pullDelay = pullDelay
        self.frameBytes =
            info.kind == .video ? Self.nv12(width: Int(info.width), height: Int(info.height)) : Data()
    }

    static func video(
        width: UInt32, height: UInt32, fps: UInt32, frames: UInt64, codec: String, container: String,
        bitrate: UInt64 = 0, hasAudio: Bool = true, pullDelay: TimeInterval = 0
    ) -> SyntheticFrameSource {
        SyntheticFrameSource(
            info: ExportInfoValue(
                kind: .video, width: width, height: height, fps: fps, frames: frames, hasAudio: hasAudio,
                sampleRate: 48_000, channels: 2, videoCodec: codec, bitrate: bitrate, container: container),
            pullDelay: pullDelay)
    }

    static func gif(width: UInt32, height: UInt32, delays: [UInt32], pullDelay: TimeInterval = 0)
        -> SyntheticFrameSource
    {
        SyntheticFrameSource(
            info: ExportInfoValue(
                kind: .gif, width: width, height: height, fps: 10, frames: UInt64(delays.count),
                hasAudio: false, sampleRate: 48_000, channels: 2, videoCodec: "", bitrate: 0, container: "gif"
            ),
            gifDelays: delays, pullDelay: pullDelay)
    }

    var totalAudioFrames: UInt64 {
        exportInfo.frames * UInt64(exportInfo.sampleRate) / UInt64(exportInfo.fps)
    }

    var videoPulls: Int { lock.withLock { pulls } }
    var restarts: Int { lock.withLock { restartCalls } }
    var cancels: Int { lock.withLock { cancelCalls } }
    var finishes: [String?] { lock.withLock { finishCalls } }
    var isHolding: Bool { lock.withLock { holding } }

    /// The next video pull takes its frame index, then blocks inside `nextVideo` until
    /// `releaseHold()`, as a slow render would.
    func holdNextVideo() {
        lock.withLock { holdPending = true }
    }

    func releaseHold() {
        holdRelease.signal()
    }

    /// Top-left luma for frame `index`: 60 for frame 0, 8 levels more per frame up to 180.
    static func markerY(_ index: UInt64) -> UInt8 {
        UInt8(60 + 8 * min(index, 15))
    }

    /// The next video pull hands back frame 0 again, a timestamp that goes backwards, which makes
    /// AVAssetWriter fail.
    func fail(_ error: any Error) {
        lock.withLock { failure = error }
    }

    func regressNextFrame() {
        lock.withLock { regressPending = true }
    }

    static func gifColor(_ index: UInt64) -> (r: UInt8, g: UInt8, b: UInt8) {
        let palette: [(UInt8, UInt8, UInt8)] = [(220, 40, 40), (40, 200, 60), (30, 60, 220), (240, 220, 30)]
        return palette[Int(index % UInt64(palette.count))]
    }

    static func nv12(width: Int, height: Int) -> Data {
        var data = Data(count: width * height * 3 / 2)
        data.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            let p = raw.bindMemory(to: UInt8.self)
            for row in 0..<height {
                for col in 0..<width {
                    p[row * width + col] = quadrant(col: col, row: row, width: width, height: height).y
                }
            }
            let base = width * height
            for row in 0..<(height / 2) {
                for pair in 0..<(width / 2) {
                    let q = quadrant(col: pair * 2, row: row * 2, width: width, height: height)
                    p[base + row * width + pair * 2] = q.cb
                    p[base + row * width + pair * 2 + 1] = q.cr
                }
            }
        }
        return data
    }

    static func quadrant(col: Int, row: Int, width: Int, height: Int) -> YCbCr {
        let right = col >= width / 2
        let bottom = row >= height / 2
        return quadrants[(bottom ? 2 : 0) + (right ? 1 : 0)]
    }

    // MARK: ExportFrameSource

    func info() -> ExportInfoValue { exportInfo }

    func nextVideo() throws -> VideoFrameValue? {
        if pullDelay > 0 { Thread.sleep(forTimeInterval: pullDelay) }
        if let failure = lock.withLock({ failure }) { throw failure }
        let (next, hold) = lock.withLock { () -> (UInt64?, Bool) in
            pulls += 1
            if cancelled || videoIndex >= exportInfo.frames { return (nil, false) }
            let hold = holdPending
            holdPending = false
            holding = hold
            if regressPending {
                regressPending = false
                return (0, hold)
            }
            defer { videoIndex += 1 }
            return (videoIndex, hold)
        }
        if hold {
            holdRelease.wait()
            lock.withLock { holding = false }
        }
        guard let next else { return nil }
        return VideoFrameValue(index: next, nv12: frame(next))
    }

    private func frame(_ index: UInt64) -> Data {
        guard index > 0 else { return frameBytes }
        var data = frameBytes
        let width = Int(exportInfo.width)
        let marker = Self.markerY(index)
        data.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            for row in 0..<(Int(exportInfo.height) / 2) {
                (base + row * width).initializeMemory(as: UInt8.self, repeating: marker, count: width / 2)
            }
        }
        return data
    }

    func nextAudio(maxFrames: UInt32) throws -> AudioBlockValue? {
        let range = lock.withLock { () -> (UInt64, UInt64)? in
            guard !cancelled, exportInfo.hasAudio, audioSent < totalAudioFrames else { return nil }
            let count = min(UInt64(maxFrames), totalAudioFrames - audioSent)
            defer { audioSent += count }
            return (audioSent, count)
        }
        guard let (first, count) = range else { return nil }
        let channels = Int(exportInfo.channels)
        var samples = [Float](repeating: 0, count: Int(count) * channels)
        let rate = Double(exportInfo.sampleRate)
        for i in 0..<Int(count) {
            let t = Double(first + UInt64(i)) / rate
            let v = Self.toneAmplitude * Float(sin(2 * Double.pi * Self.toneHz * t))
            for c in 0..<channels { samples[i * channels + c] = v }
        }
        let bytes = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        return AudioBlockValue(firstFrame: first, pcmF32le: bytes)
    }

    func nextGif() throws -> GifFrameValue? {
        if pullDelay > 0 { Thread.sleep(forTimeInterval: pullDelay) }
        if let failure = lock.withLock({ failure }) { throw failure }
        let next = lock.withLock { () -> UInt64? in
            pulls += 1
            guard !cancelled, gifIndex < UInt64(gifDelays.count) else { return nil }
            defer { gifIndex += 1 }
            return gifIndex
        }
        guard let next else { return nil }
        let (r, g, b) = Self.gifColor(next)
        let count = Int(exportInfo.width) * Int(exportInfo.height)
        var rgba = Data(count: count * 4)
        rgba.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            let p = raw.bindMemory(to: UInt8.self)
            for i in 0..<count {
                p[i * 4] = r
                p[i * 4 + 1] = g
                p[i * 4 + 2] = b
                p[i * 4 + 3] = 255
            }
        }
        return GifFrameValue(index: next, delayMs: gifDelays[Int(next)], rgba: rgba)
    }

    func restart() {
        lock.withLock {
            restartCalls += 1
            videoIndex = 0
            audioSent = 0
            gifIndex = 0
        }
    }

    func cancel() {
        lock.withLock {
            cancelCalls += 1
            cancelled = true
        }
    }

    func finish(error: String?) {
        lock.withLock { finishCalls.append(error) }
    }
}

/// Collects a writer's completion so a test can act while the export runs.
final class ExportCompletionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<URL, ExportWriterError>?
    private var calls = 0
    private var lastProgress: ExportWriteProgress?

    var callCount: Int { lock.withLock { calls } }
    var progress: ExportWriteProgress? { lock.withLock { lastProgress } }

    func complete(_ result: Result<URL, ExportWriterError>) {
        lock.withLock {
            calls += 1
            value = result
        }
    }

    func report(_ progress: ExportWriteProgress) {
        lock.withLock { lastProgress = progress }
    }

    func wait(seconds: Double = 170) async -> Result<URL, ExportWriterError>? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let value = lock.withLock({ value }) { return value }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }
}

final class ExportFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() {
        lock.withLock { value = true }
    }
}

/// Polls `condition` every 5 ms until it holds or `seconds` pass.
func waitUntil(seconds: Double = 30, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

func scratchURL(_ name: String) -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
        "export-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent(name)
}
