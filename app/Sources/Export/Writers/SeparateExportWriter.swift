import Foundation

/// What `SeparateExportWriter` makes files from: the UniFFI `SeparateExport` in the app
/// (rust/sc-mobile/src/export_separate.rs), a stand-in in tests.
nonisolated protocol SeparateExportSource: AnyObject, Sendable {
    var folder: URL { get }
    /// Where each video goes, in the order to make them.
    var videos: [URL] { get }
    /// Of each video: they are equally long.
    var frames: UInt64 { get }
    func startVideo(_ index: Int) throws -> any ExportFrameSource
    /// Blocks until the sounds are written.
    func writeSounds() throws
    /// Stops `writeSounds`.
    func cancel()
    func finish()
}

/// Makes the screen, the camera and each sound as files of their own (desktop ADR-125): the
/// videos one after another, then the sounds.
nonisolated final class SeparateExportWriter: ExportWriting, @unchecked Sendable {
    var outputURL: URL { source.folder }

    private let source: any SeparateExportSource
    private let videos: [URL]
    private let frames: UInt64
    private let audioBitrate: Int
    private let progress: @Sendable (ExportWriteProgress) -> Void
    private let completion: @Sendable (Result<URL, ExportWriterError>) -> Void
    private let queue = DispatchQueue(label: "simple-capture.export.separate", qos: .userInitiated)

    private let lock = NSLock()
    private var current: VideoExportWriter?
    private var paused = false
    private var cancelled = false
    private var done = false
    /// Restarts of the videos already made.
    private var restarts = 0

    init(
        source: any SeparateExportSource, audioBitrate: Int = VideoExportWriter.defaultAudioBitrate,
        progress: @escaping @Sendable (ExportWriteProgress) -> Void = { _ in },
        completion: @escaping @Sendable (Result<URL, ExportWriterError>) -> Void
    ) {
        self.source = source
        self.videos = source.videos
        self.frames = source.frames
        self.audioBitrate = audioBitrate
        self.progress = progress
        self.completion = completion
    }

    func start() {
        queue.async { self.make(0) }
    }

    func pause() {
        let writer = lock.withLock {
            paused = true
            return current
        }
        writer?.pause()
    }

    func resume() {
        let writer = lock.withLock {
            paused = false
            return current
        }
        writer?.resume()
    }

    func cancel() {
        let (first, writer) = lock.withLock {
            defer { cancelled = true }
            return (!cancelled && !done, current)
        }
        guard first else { return }
        source.cancel()
        writer?.cancel()
        queue.async { if self.lock.withLock({ self.current == nil }) { self.end(.failure(.cancelled)) } }
    }

    private func make(_ index: Int) {
        guard !lock.withLock({ cancelled || done }) else { return end(.failure(.cancelled)) }
        guard index < videos.count else { return sounds() }
        let video: any ExportFrameSource
        do {
            video = try source.startVideo(index)
        } catch {
            return end(.failure(.source(EngineErrorText.of(error))))
        }
        let before = UInt64(index) * frames
        let total = UInt64(videos.count) * frames
        let earlier = lock.withLock { restarts }
        let writer = VideoExportWriter(
            source: video, outputURL: videos[index], audioBitrate: audioBitrate,
            progress: { [progress] p in
                progress(
                    ExportWriteProgress(
                        framesDone: before + p.framesDone, framesTotal: total, restarts: earlier + p.restarts)
                )
            },
            // Holds this writer until the video ends, so a cancel still tidies up.
            completion: { result in self.queue.async { self.made(index, result) } })
        // Pausing before the start keeps a video from beginning while the app is away.
        let (hold, stop) = lock.withLock {
            current = writer
            return (paused, cancelled)
        }
        if hold { writer.pause() }
        writer.start()
        if stop { writer.cancel() }
    }

    private func made(_ index: Int, _ result: Result<URL, ExportWriterError>) {
        lock.withLock {
            restarts += current?.restartCount ?? 0
            current = nil
        }
        switch result {
        case .success: make(index + 1)
        case .failure(let e): end(.failure(e))
        }
    }

    private func sounds() {
        progress(ExportWriteProgress(framesDone: 1, framesTotal: 1, restarts: lock.withLock { restarts }))
        do {
            try source.writeSounds()
        } catch {
            return end(.failure(.source(EngineErrorText.of(error))))
        }
        end(.success(source.folder))
    }

    private func end(_ result: Result<URL, ExportWriterError>) {
        let stopped: Bool? = lock.withLock {
            guard !done else { return nil }
            done = true
            return cancelled
        }
        guard let stopped else { return }
        source.finish()
        completion(stopped ? .failure(.cancelled) : result)
    }
}
