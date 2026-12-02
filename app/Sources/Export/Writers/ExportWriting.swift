import Foundation

/// What the export sheet drives, whichever writer the export kind needs.
nonisolated protocol ExportWriting: AnyObject, Sendable {
    var outputURL: URL { get }
    func start()
    /// Synchronous: returns once nothing is being rendered (call on scene resign active).
    func pause()
    func resume()
    func cancel()
}

nonisolated extension VideoExportWriter: ExportWriting {}
nonisolated extension GifExportWriter: ExportWriting {}

nonisolated enum ExportWriters {
    /// `mp4`, `mov` or `gif`, from the plan's container.
    static func fileExtension(for info: ExportInfoValue) -> String {
        info.kind == .gif ? "gif" : (info.container == "mov" ? "mov" : "mp4")
    }

    /// The writer for `source.info().kind`. Call `start()` on the result.
    static func make(
        source: any ExportFrameSource,
        outputURL: URL,
        gifLoop: GifRepeat = .forever,
        audioBitrate: Int = VideoExportWriter.defaultAudioBitrate,
        progress: @escaping @Sendable (ExportWriteProgress) -> Void = { _ in },
        completion: @escaping @Sendable (Result<URL, ExportWriterError>) -> Void
    ) -> any ExportWriting {
        switch source.info().kind {
        case .video:
            VideoExportWriter(
                source: source, outputURL: outputURL, audioBitrate: audioBitrate, progress: progress,
                completion: completion)
        case .gif:
            GifExportWriter(
                source: source, outputURL: outputURL, loop: gifLoop, progress: progress,
                completion: completion)
        }
    }
}
