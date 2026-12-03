import Foundation

/// The App Group's `Broadcasts/` folder as the app sees it (ADR-058): which recording is
/// running, which are ready to become projects, and the request the next one starts with.
nonisolated struct BroadcastInbox: Sendable {
    struct Entry: Equatable, Sendable {
        var dir: URL
        var manifest: BroadcastManifest
    }

    /// The App Group container (`Broadcasts/` and `request.json` live in it).
    let container: URL

    var root: URL { container.appendingPathComponent(BroadcastShared.inboxName, isDirectory: true) }
    var requestURL: URL { container.appendingPathComponent(BroadcastShared.requestName) }

    static func live() -> BroadcastInbox? {
        BroadcastShared.containerURL().map { BroadcastInbox(container: $0) }
    }

    func writeRequest(_ r: BroadcastRequest) throws {
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        try BroadcastShared.write(r, to: requestURL)
    }

    func entries() -> [Entry] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return
            dirs
            .compactMap { dir -> Entry? in
                let url = dir.appendingPathComponent(BroadcastShared.manifestName)
                guard let m = try? BroadcastShared.read(BroadcastManifest.self, from: url) else { return nil }
                return Entry(dir: dir, manifest: m)
            }
            .sorted { $0.manifest.startedAt < $1.manifest.startedAt }
    }

    static func isStale(_ m: BroadcastManifest, now: Date) -> Bool {
        m.state == .recording && now.timeIntervalSince(m.touchedAt) > BroadcastShared.staleAfterS
    }

    /// The recording in progress, if any.
    func live(now: Date = Date()) -> Entry? {
        entries().last { $0.manifest.state == .recording && !Self.isStale($0.manifest, now: now) }
    }

    /// Recordings to import: finished ones, and ones the system cut off (their files are
    /// fragmented movies, readable up to the last second written).
    func ready(now: Date = Date()) -> [Entry] {
        entries().filter { e in
            switch e.manifest.state {
            case .finished: true
            case .recording: Self.isStale(e.manifest, now: now) && e.manifest.t0HostNs != nil
            case .failed: e.manifest.tracks[BroadcastManifest.screen] != nil
            }
        }
    }

    /// Recordings with nothing to import (failed before the first frame, or cut off before it).
    func empty(now: Date = Date()) -> [Entry] {
        entries().filter { e in
            switch e.manifest.state {
            case .finished: false
            case .recording: Self.isStale(e.manifest, now: now) && e.manifest.t0HostNs == nil
            case .failed: e.manifest.tracks[BroadcastManifest.screen] == nil
            }
        }
    }

    func remove(_ e: Entry) {
        try? FileManager.default.removeItem(at: e.dir)
    }

    /// The track files of an entry: what the manifest lists, or, for a recording that was cut
    /// off, whatever files are there (frame counts then come from the files).
    static func tracks(of e: Entry) -> [String: BroadcastManifest.Track] {
        if !e.manifest.tracks.isEmpty { return e.manifest.tracks }
        var out: [String: BroadcastManifest.Track] = [:]
        let files = [
            (BroadcastManifest.screen, BroadcastTake.screenFile),
            (BroadcastManifest.mic, BroadcastTake.micFile),
            (BroadcastManifest.appAudio, BroadcastTake.appAudioFile),
        ]
        for (key, file) in files {
            let url = e.dir.appendingPathComponent(file)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > 0 { out[key] = .init(file: file, firstSampleRecNs: 0, frames: 0, dropped: 0) }
        }
        return out
    }
}
