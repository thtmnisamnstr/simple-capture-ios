import AVFoundation
import CoreMedia
import EngineFFI
import Foundation
import Testing

@testable import SimpleCapture

enum CaptureTestSupport {
    static func tempDir(_ name: String = #function) throws -> URL {
        let safe = name.filter { $0.isLetter || $0.isNumber }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-tests-\(safe)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Top-level box types of a QuickTime/ISO-BMFF file.
    static func topLevelAtoms(_ url: URL) throws -> [String] {
        let data = try Data(contentsOf: url)
        var out: [String] = []
        var at = 0
        while at + 8 <= data.count {
            let size32 = data[at..<at + 4].reduce(0) { ($0 << 8) | UInt64($1) }
            let type = String(decoding: data[at + 4..<at + 8], as: UTF8.self)
            var size = size32
            if size32 == 1, at + 16 <= data.count {
                size = data[at + 8..<at + 16].reduce(0) { ($0 << 8) | UInt64($1) }
            } else if size32 == 0 {
                size = UInt64(data.count - at)
            }
            out.append(type)
            guard size >= 8 else { break }
            at += Int(size)
        }
        return out
    }

    static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xff) }
        return String(decoding: bytes, as: UTF8.self)
    }

    struct VideoInfo {
        var codec: String
        var width: Int
        var height: Int
        var durationS: Double
        var canContainFragments: Bool
    }

    static func videoInfo(_ url: URL) async throws -> VideoInfo {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let desc = try #require(try await track.load(.formatDescriptions).first)
        let dims = CMVideoFormatDescriptionGetDimensions(desc)
        let duration = try await asset.load(.duration)
        return VideoInfo(
            codec: fourCC(CMFormatDescriptionGetMediaSubType(desc)), width: Int(dims.width),
            height: Int(dims.height),
            durationS: duration.seconds, canContainFragments: try await asset.load(.canContainFragments))
    }

    struct AudioInfo {
        var codec: String
        var sampleRate: Double
        var channels: Int
        var durationS: Double
    }

    static func audioInfo(_ url: URL) async throws -> AudioInfo {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let desc = try #require(try await track.load(.formatDescriptions).first)
        let asbd = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee)
        let duration = try await asset.load(.duration)
        return AudioInfo(
            codec: fourCC(asbd.mFormatID), sampleRate: asbd.mSampleRate,
            channels: Int(asbd.mChannelsPerFrame),
            durationS: duration.seconds)
    }

    /// Decodes frames of the first video track and reads back their synthetic indexes.
    /// Decoding is slow in a loaded simulator, so callers ask for the first few frames only.
    static func decodedIndexes(_ url: URL, firstFrames: Int, fps: Int) async throws -> [Int?] {
        let asset = AVURLAsset(url: url)
        let t = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(
            start: .zero, duration: CMTime(value: CMTimeValue(firstFrames), timescale: CMTimeScale(fps)))
        let out = AVAssetReaderTrackOutput(
            track: t,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: SampleBuffers.pixelFormat420v])
        reader.add(out)
        #expect(reader.startReading())
        var indexes: [Int?] = []
        while let sb = out.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            indexes.append(SyntheticFrameCode.decode(pb))
        }
        return indexes
    }

    /// Polls `condition` every 20 ms until it holds or `timeout` passes.
    static func waitUntil(timeout: Duration = .seconds(10), _ condition: () -> Bool) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }
}

/// A `RecordingBackend` that records its calls. `begin` creates the take folder and returns
/// one file per track under `tracks/`, like Rust's `assemble::begin`.
final class FakeRecordingBackend: RecordingBackend, @unchecked Sendable {
    let root: URL
    var failBegin = false
    var failFinish = false
    /// Runs between a probe of the source and the work on it.
    var onBegin: (@MainActor @Sendable () -> Void)?
    /// Like a `remove_dir_all` that reports NotFound: discarding a folder that is gone throws.
    var failDiscardOfMissingDir = false
    private let lock = NSLock()
    private var callsValue: [String] = []
    private var specValue: RecordingSpec?
    private var resultValue: RecordingResult?
    private var discardedValue: [String] = []

    init(root: URL) {
        self.root = root
    }

    var calls: [String] { lock.withLock { callsValue } }
    var spec: RecordingSpec? { lock.withLock { specValue } }
    var result: RecordingResult? { lock.withLock { resultValue } }
    var discarded: [String] { lock.withLock { discardedValue } }

    func begin(specJSON: String) async throws -> String {
        lock.withLock { callsValue.append("begin") }
        await onBegin?()
        if failBegin { throw CaptureError.message("begin failed on purpose") }
        let spec = try RecordingJSON.decode(RecordingSpec.self, from: specJSON)
        lock.withLock { specValue = spec }
        let dir = root.appendingPathComponent("take.sc", isDirectory: true)
        let tracks = dir.appendingPathComponent("tracks", isDirectory: true)
        try FileManager.default.createDirectory(at: tracks, withIntermediateDirectories: true)
        var files: [String: String] = [:]
        for t in spec.tracks { files[t.id] = tracks.appendingPathComponent("\(t.id).mov").path }
        return try RecordingJSON.encode(RecordingBeginReply(id: "take", dir: dir.path, files: files))
    }

    func finish(dir: String, resultJSON: String) async throws -> String {
        let result = try RecordingJSON.decode(RecordingResult.self, from: resultJSON)
        lock.withLock {
            callsValue.append("finish")
            resultValue = result
        }
        if failFinish { throw ScError.Message(text: "finish failed on purpose") }
        return try RecordingJSON.encode(RecordingSummary(id: "take", dir: dir, durationNs: 0, warnings: []))
    }

    func discard(dir: String) async throws {
        lock.withLock {
            callsValue.append("discard")
            discardedValue.append(dir)
        }
        if failDiscardOfMissingDir, !FileManager.default.fileExists(atPath: dir) {
            throw CaptureError.message("no such folder: \(dir)")
        }
        try? FileManager.default.removeItem(atPath: dir)
    }
}

/// Collects recorder events from any thread.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Recorder.Event] = []

    func append(_ e: Recorder.Event) { lock.withLock { items.append(e) } }

    var events: [Recorder.Event] { lock.withLock { items } }

    var states: [Recorder.State] {
        events.compactMap {
            if case .state(let s) = $0 { return s }
            return nil
        }
    }
}

/// A source that declares a main track (and a microphone) but delivers nothing, and can fail
/// to start.
final class SilentCaptureSource: CaptureSource, @unchecked Sendable {
    let failStart: Bool

    init(failStart: Bool = false) {
        self.failStart = failStart
    }

    var hardwareCost: Double { 0 }

    func prepare() async throws -> CaptureConfiguration {
        CaptureConfiguration(
            recordingCase: .oneCamera,
            tracks: [
                RecordingTrackSpec(
                    id: RecordingTrackID.main, kind: .screen,
                    video: RecordingVideoSpec(width: 320, height: 180, fps: 30), audio: nil),
                RecordingTrackSpec(
                    id: RecordingTrackID.mic, kind: .mic, video: nil,
                    audio: RecordingAudioSpec(sampleRate: 48_000, channels: 1)),
            ],
            device: nil)
    }

    func start(sink: any CaptureSink, queue: DispatchQueue) async throws {
        if failStart { throw CaptureError.message("start failed on purpose") }
    }

    func stop() async {}
}
