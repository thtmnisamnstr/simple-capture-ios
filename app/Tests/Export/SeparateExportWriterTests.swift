import AVFoundation
import Foundation
import Testing

@testable import SimpleCapture

/// Two short videos and one sound; the sound is a small text file.
final class FakeSeparateSource: SeparateExportSource, @unchecked Sendable {
    let folder: URL
    let videos: [URL]
    let frames: UInt64
    private let pullDelay: TimeInterval
    private let soundsError: String?
    private let lock = NSLock()
    private var counts = (started: 0, sounds: 0, cancels: 0, finishes: 0)

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    init(
        in dir: URL, names: [String] = ["Screen.mp4", "Camera.mp4"], frames: UInt64 = 6,
        pullDelay: TimeInterval = 0, soundsError: String? = nil
    ) throws {
        folder = dir.appendingPathComponent("My Video", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        videos = names.map { [folder] in folder.appendingPathComponent($0) }
        self.frames = frames
        self.pullDelay = pullDelay
        self.soundsError = soundsError
    }

    var started: Int { lock.withLock { counts.started } }
    var sounds: Int { lock.withLock { counts.sounds } }
    var cancels: Int { lock.withLock { counts.cancels } }
    var finishes: Int { lock.withLock { counts.finishes } }

    func startVideo(_ index: Int) throws -> any ExportFrameSource {
        lock.withLock { counts.started += 1 }
        return SyntheticFrameSource.video(
            width: 64, height: 36, fps: 30, frames: frames, codec: "h264", container: "mp4",
            hasAudio: false, pullDelay: pullDelay)
    }

    func writeSounds() throws {
        lock.withLock { counts.sounds += 1 }
        if let soundsError { throw Failure(errorDescription: soundsError) }
        try Data("sound".utf8).write(to: folder.appendingPathComponent("Microphone.wav"))
    }

    func cancel() { lock.withLock { counts.cancels += 1 } }
    func finish() { lock.withLock { counts.finishes += 1 } }
}

struct SeparateExportWriterTests {
    private func temporary() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("separate-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Runs the export to its end; `began` gets the writer after it started.
    private func run(
        _ source: FakeSeparateSource, progress: @escaping @Sendable (ExportWriteProgress) -> Void = { _ in },
        began: (SeparateExportWriter) async throws -> Void = { _ in }
    ) async throws -> Result<URL, ExportWriterError> {
        let (results, feed) = AsyncStream<Result<URL, ExportWriterError>>.makeStream()
        let writer = SeparateExportWriter(source: source, progress: progress) {
            feed.yield($0)
            feed.finish()
        }
        writer.start()
        try await began(writer)
        var all = results.makeAsyncIterator()
        return try #require(await all.next())
    }

    @Test func writesEachVideoThenTheSounds() async throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try FakeSeparateSource(in: dir)
        let log = Progress()
        let result = try await run(source, progress: { log.add($0) })

        #expect(result == .success(source.folder))
        let made = try FileManager.default.contentsOfDirectory(atPath: source.folder.path).sorted()
        #expect(made == ["Camera.mp4", "Microphone.wav", "Screen.mp4"])
        for url in source.videos {
            let seconds = try await AVURLAsset(url: url).load(.duration).seconds
            #expect(abs(seconds - 0.2) < 0.01)
        }
        #expect(source.finishes == 1)
        let fractions = log.all.map(\.fraction)
        #expect(fractions == fractions.sorted())
        #expect(log.all.contains { $0.framesDone == 6 && $0.framesTotal == 12 })
        #expect(fractions.last == 1)
    }

    @Test func aSoundThatFailsEndsTheExport() async throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try FakeSeparateSource(in: dir, names: [], soundsError: "no room")
        #expect(try await run(source) == .failure(.source("no room")))
        #expect(source.finishes == 1)
    }

    @Test func cancellingStopsBeforeTheNextFile() async throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try FakeSeparateSource(in: dir, frames: 600, pullDelay: 0.01)
        let result = try await run(
            source,
            began: { writer in
                while source.started == 0 { try await Task.sleep(for: .milliseconds(5)) }
                writer.cancel()
            })
        #expect(result == .failure(.cancelled))
        #expect(source.started == 1)
        #expect(source.sounds == 0)
        #expect(source.cancels == 1)
        #expect(source.finishes == 1)
    }

    @Test func aPauseHoldsTheVideoAndResumeCarriesOn() async throws {
        let dir = try temporary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try FakeSeparateSource(in: dir)
        let result = try await run(
            source,
            began: { writer in
                writer.pause()
                try await Task.sleep(for: .milliseconds(200))
                #expect(source.sounds == 0)
                writer.resume()
            })
        #expect(result == .success(source.folder))
    }

    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [ExportWriteProgress] = []
        var all: [ExportWriteProgress] { lock.withLock { seen } }
        func add(_ p: ExportWriteProgress) { lock.withLock { seen.append(p) } }
    }
}
