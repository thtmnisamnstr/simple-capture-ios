import Foundation
import SCLink
import SCLinkProtocol

/// What the phone keeps beside a capture's files (iOS ADR-071): `<session>/.sc-capture.json`, a
/// dot file, so the link never sends it.
nonisolated struct CaptureRecordFile: Codable, Equatable, Sendable {
    var v = 1
    var session: String
    var mac_device_id: String
    var mac_name: String?
    var mac_project_id: String?
    var title: String?
    var created_at: Date
    /// When the Mac said `done`: the capture is merged and is deleted 7 days later.
    var merged_at: Date?
}

/// One capture folder as the phone lists it.
nonisolated struct CaptureRecord: Equatable, Sendable, Identifiable {
    var session: String
    var info: CaptureRecordFile?
    /// `capture.json` is written: the capture is finished and can be pulled.
    var complete: Bool
    /// `capture.json` `ended`.
    var ended: String?
    var bytes: Int64

    var id: String { session }
    var merged: Bool { info?.merged_at != nil }
    var createdAt: Date? { info?.created_at }
}

/// The captures recorded for a Mac (`<Application Support>/simple-capture/captures/<session>/`,
/// desktop ADR-086 §3): what `cap_list` reports and `CaptureProjectProvider` serves as
/// `cap-<session>`. A finished folder never changes, so its file list and hashes are kept once
/// computed. Thread-safe: the link server's actor and the main actor both use it.
nonisolated final class CaptureStore: @unchecked Sendable {
    static let recordFile = ".sc-capture.json"
    /// Merged captures are deleted this long after the Mac's `done` (owner decision 6).
    static let keepMerged: TimeInterval = 7 * 24 * 60 * 60

    let root: URL
    private let lock = NSLock()
    private var hashed: [String: [FileEntry]] = [:]

    init(root: URL) {
        self.root = root
    }

    func folder(_ session: String) -> URL {
        root.appendingPathComponent(session, isDirectory: true)
    }

    /// The folder of a finished capture (one with `capture.json`), or nil.
    func finishedFolder(_ session: String) -> URL? {
        let dir = folder(session)
        let manifest = dir.appendingPathComponent(CaptureManifest.fileName)
        return FileManager.default.fileExists(atPath: manifest.path) ? dir : nil
    }

    func record(_ session: String) -> CaptureRecord? {
        guard CaptureSessionID.isValid(session) else { return nil }
        let dir = folder(session)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        let info = (try? Data(contentsOf: dir.appendingPathComponent(Self.recordFile))).flatMap {
            try? JSONDecoder.link.decode(CaptureRecordFile.self, from: $0)
        }
        let manifestURL = dir.appendingPathComponent(CaptureManifest.fileName)
        let manifest = (try? Data(contentsOf: manifestURL)).flatMap {
            try? EngineJSON.decode(CaptureManifest.self, from: $0)
        }
        return CaptureRecord(
            session: session, info: info, complete: manifest != nil, ended: manifest?.ended,
            bytes: Self.size(of: dir))
    }

    /// Every capture folder, newest first.
    func all() -> [CaptureRecord] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.compactMap { record($0) }.sorted {
            ($0.createdAt ?? .distantPast, $0.session) > ($1.createdAt ?? .distantPast, $1.session)
        }
    }

    func write(_ info: CaptureRecordFile) throws {
        let data = try JSONEncoder.link.encode(info)
        try data.write(to: folder(info.session).appendingPathComponent(Self.recordFile), options: .atomic)
    }

    /// The Mac merged the capture. False when there is no such finished capture.
    @discardableResult
    func markMerged(_ session: String, at date: Date) -> Bool {
        guard finishedFolder(session) != nil, var info = record(session)?.info else { return false }
        if info.merged_at == nil {
            info.merged_at = date
            try? write(info)
        }
        return true
    }

    func delete(_ session: String) {
        guard CaptureSessionID.isValid(session) else { return }
        lock.withLock { hashed[session] = nil }
        try? FileManager.default.removeItem(at: folder(session))
    }

    /// Deletes the captures merged more than `keepMerged` before `now`; returns their sessions.
    @discardableResult
    func removeExpired(now: Date) -> [String] {
        let old = all().filter { r in
            guard let at = r.info?.merged_at else { return false }
            return now.timeIntervalSince(at) >= Self.keepMerged
        }
        for r in old { delete(r.session) }
        return old.map(\.session)
    }

    /// The files of a finished capture with their sizes and SHA-256, hashed once.
    func files(session: String) throws -> [FileEntry] {
        if let cached = lock.withLock({ hashed[session] }) { return cached }
        guard let dir = finishedFolder(session) else { throw ProviderError.notReady }
        let base = dir.standardizedFileURL.resolvingSymlinksInPath().path
        guard
            let walker = FileManager.default.enumerator(
                at: URL(fileURLWithPath: base), includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        else { throw ProviderError.io("cannot read the capture") }
        var out: [FileEntry] = []
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true else { continue }
            let full = url.resolvingSymlinksInPath().path
            guard full.hasPrefix(base + "/") else { continue }
            let rel = String(full.dropFirst(base.count + 1))
            guard LinkPath.isSent(rel), LinkPath.isValid(rel) else { continue }
            do {
                out.append(
                    FileEntry(
                        path: rel, bytes: Int64(values?.fileSize ?? 0), sha256: try FileHash.sha256(of: url)))
            } catch {
                throw ProviderError.io("cannot hash \(rel)")
            }
        }
        let ordered = LinkPath.transferOrder(out)
        lock.withLock { hashed[session] = ordered }
        return ordered
    }

    /// Bytes of the files the link would send.
    static func size(of dir: URL) -> Int64 {
        guard
            let walker = FileManager.default.enumerator(
                at: dir, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true, !url.lastPathComponent.hasPrefix(".") else { continue }
            total += Int64(values?.fileSize ?? 0)
        }
        return total
    }
}
