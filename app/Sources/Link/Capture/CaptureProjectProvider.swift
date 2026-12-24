import Foundation
import SCLink
import SCLinkProtocol

/// The phone's projects for the link server plus its finished captures (desktop ADR-086, iOS
/// ADR-071): a `cap-<session>` id is a capture folder, pulled with the ordinary `manifest`, `get`
/// and `done`, and never listed; every other id goes to the Library provider. `done` marks the
/// capture merged (deleted 7 days later). Bytes read are reported, so the phone can show
/// "Sending to <Mac> 40%".
nonisolated struct CaptureProjectProvider: ProjectProvider {
    let base: any ProjectProvider
    let store: CaptureStore
    /// A capture was read up to this fraction of its bytes (0 to 1).
    let onSending: @Sendable (_ session: String, _ fraction: Double) -> Void
    /// The Mac said `done` for a capture.
    let onMerged: @Sendable (_ session: String) -> Void
    let now: @Sendable () -> Date
    private let progress = SendProgress()

    init(
        base: any ProjectProvider, store: CaptureStore,
        onSending: @escaping @Sendable (String, Double) -> Void = { _, _ in },
        onMerged: @escaping @Sendable (String) -> Void = { _ in },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.base = base
        self.store = store
        self.onSending = onSending
        self.onMerged = onMerged
        self.now = now
    }

    func projects() async throws -> [SCLinkProtocol.ProjectSummary] {
        try await base.projects()
    }

    func files(of project: String) async throws -> [FileEntry] {
        guard let session = CaptureSessionID.session(ofProject: project) else {
            return try await base.files(of: project)
        }
        let files = try store.files(session: session)
        progress.setTotal(session, files)
        return files
    }

    func localFolder(of project: String) async -> URL? {
        CaptureSessionID.session(ofProject: project) == nil ? await base.localFolder(of: project) : nil
    }

    func openFile(project: String, path: String, offset: Int64) async throws -> any ProjectFileReader {
        guard let session = CaptureSessionID.session(ofProject: project) else {
            return try await base.openFile(project: project, path: path, offset: offset)
        }
        guard let dir = store.finishedFolder(session), LinkPath.isValid(path), LinkPath.isSent(path) else {
            throw ProviderError.notFound
        }
        let reader: FileHandleReader
        do {
            reader = try FileHandleReader(url: dir.appendingPathComponent(path), offset: offset)
        } catch {
            throw ProviderError.notFound
        }
        let report = onSending
        let progress = progress
        return CountingReader(inner: reader, at: offset) { read in
            if let f = progress.update(session, path: path, read: read) { report(session, f) }
        }
    }

    func poster(of project: String) async throws -> Data? {
        guard CaptureSessionID.session(ofProject: project) == nil else { return nil }
        return try await base.poster(of: project)
    }

    func markDone(project: String, rev: String) async throws {
        guard let session = CaptureSessionID.session(ofProject: project) else {
            return try await base.markDone(project: project, rev: rev)
        }
        guard store.markMerged(session, at: now()) else { throw ProviderError.notFound }
        onMerged(session)
    }
}

/// Bytes read per capture file, as a fraction of the capture's total.
private nonisolated final class SendProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var totals: [String: Int64] = [:]
    private var read: [String: [String: Int64]] = [:]

    func setTotal(_ session: String, _ files: [FileEntry]) {
        lock.withLock { totals[session] = files.reduce(0) { $0 + $1.bytes } }
    }

    func update(_ session: String, path: String, read bytes: Int64) -> Double? {
        lock.withLock {
            guard let total = totals[session], total > 0 else { return nil }
            read[session, default: [:]][path] = max(read[session]?[path] ?? 0, bytes)
            let done = read[session]?.values.reduce(0, +) ?? 0
            return min(1, Double(done) / Double(total))
        }
    }
}

/// A reader that reports how far into the file it has read.
private nonisolated final class CountingReader: ProjectFileReader, @unchecked Sendable {
    private let inner: FileHandleReader
    private let lock = NSLock()
    private var at: Int64
    private let report: @Sendable (Int64) -> Void

    init(inner: FileHandleReader, at: Int64, report: @escaping @Sendable (Int64) -> Void) {
        self.inner = inner
        self.at = at
        self.report = report
    }

    func read(upTo count: Int) async throws -> Data {
        let data = try await inner.read(upTo: count)
        let now = lock.withLock { () -> Int64 in
            at += Int64(data.count)
            return at
        }
        report(now)
        return data
    }

    func close() async {
        await inner.close()
    }
}
