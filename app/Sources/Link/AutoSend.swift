import Foundation
import Observation
import SCLink

/// Sends each new recording to one chosen device by itself (ADR-091). A recording waits in
/// `outbox` as a clone, which takes no space while the original exists and stays as recorded
/// while the original is edited, until that device is nearby and the app is open.
@Observable
final class AutoSend {
    /// The paired device new recordings go to; nil when off.
    private(set) var targetID: String?
    /// Recordings not sent yet.
    private(set) var waiting = 0
    /// Why the last try failed, until one works.
    private(set) var problem: String?

    /// Tests connect to 127.0.0.1 instead of finding the device (trap 22).
    @ObservationIgnored var endpoint: ((PairedMac) -> LinkEndpoint?)?
    /// A recording or an export is running: nothing new starts meanwhile.
    @ObservationIgnored var isPaused: () -> Bool = { false }

    private let links: DeviceLinks
    private let outbox: URL
    private let defaults: UserDefaults
    private let pause: Duration
    private var sending: Task<Void, Never>?

    static let targetKey = "link.autoSendTo"

    init(links: DeviceLinks, outbox: URL, defaults: UserDefaults = .standard, pause: Duration = .seconds(2)) {
        self.links = links
        self.outbox = outbox
        self.defaults = defaults
        self.pause = pause
        targetID = defaults.string(forKey: Self.targetKey)
        waiting = entries().count
    }

    /// Devices that can be chosen: those this one can connect to.
    var choices: [PairedMac] { links.service.macs.filter(\.bothWays) }

    var target: PairedMac? { choices.first { $0.device_id == targetID } }

    /// Turning it off forgets the recordings still waiting; they stay in the Library.
    func choose(_ deviceID: String?) {
        targetID = deviceID
        defaults.set(deviceID, forKey: Self.targetKey)
        problem = nil
        if deviceID == nil {
            sending?.cancel()
            sending = nil
            try? FileManager.default.removeItem(at: outbox)
            waiting = 0
        } else {
            resume()
        }
    }

    /// A recording was saved in `dir`.
    func recorded(_ dir: String) {
        guard target != nil else { return }
        let source = URL(fileURLWithPath: dir)
        guard let id = LibraryProjectProvider.projectID(source) else { return }
        let slot = outbox.appendingPathComponent(id, isDirectory: true)
        let fm = FileManager.default
        try? fm.removeItem(at: slot)
        do {
            try fm.createDirectory(at: slot, withIntermediateDirectories: true)
            var root = outbox
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? root.setResourceValues(values)
            let copy = slot.appendingPathComponent(source.lastPathComponent)
            do {
                try fm.copyItem(at: source, to: copy)
            } catch {
                // A thumbnail replaced while its folder is being copied fails the copy.
                try? fm.removeItem(at: copy)
                try fm.copyItem(at: source, to: copy)
            }
        } catch {
            try? fm.removeItem(at: slot)
            problem = "\u{201C}\(Self.title(source))\u{201D} could not be prepared for sending."
            return
        }
        waiting = entries().count
        resume(afterRecording: true)
    }

    /// Sends what waits, once the device is nearby. Called when the app comes to the front and
    /// after each recording.
    func resume(afterRecording: Bool = false) {
        guard sending == nil, waiting > 0, targetID != nil else { return }
        sending = Task { [weak self] in
            self?.links.startBrowsing()
            await self?.sendAll(afterRecording: afterRecording)
            self?.links.stopBrowsing()
            if !Task.isCancelled { self?.sending = nil }
        }
    }

    private enum Outcome { case sent, failed, cancelled }

    private func sendAll(afterRecording: Bool) async {
        var failures = 0
        while !Task.isCancelled, let mac = target, let next = await nextStillInLibrary() {
            guard !isPaused(), links.busySessions.isEmpty, endpoint?(mac) != nil || links.online(mac) != nil
            else {
                try? await Task.sleep(for: pause)
                continue
            }
            switch await send(next, to: mac, afterRecording: afterRecording) {
            case .sent:
                failures = 0
                problem = nil
                try? FileManager.default.removeItem(at: next.deletingLastPathComponent())
                waiting = entries().count
            case .failed:
                failures += 1
                try? await Task.sleep(for: pause * (1 << min(failures, 8)))
            case .cancelled:
                return
            }
        }
    }

    private func send(_ dir: URL, to mac: PairedMac, afterRecording: Bool) async -> Outcome {
        do {
            let session = try await links.connect(to: mac, endpoint: endpoint?(mac))
            session.mayContinueInBackground = afterRecording
            defer { links.release(session) }
            await session.send(project: dir, title: Self.title(dir))
            if case .failed(let why) = session.activity {
                problem = why
                return session.wasCancelled ? .cancelled : .failed
            }
            return .sent
        } catch {
            problem = PeerSession.describe(error)
            return .failed
        }
    }

    /// The oldest waiting recording; ones deleted from the Library meanwhile are dropped.
    private func nextStillInLibrary() async -> URL? {
        guard let ids = await links.service.libraryProjectIDs() else { return entries().first }
        for dir in entries() where !ids.contains(dir.deletingLastPathComponent().lastPathComponent) {
            try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
        }
        let left = entries()
        waiting = left.count
        return left.first
    }

    /// `<outbox>/<project id>/<folder>.sc`, oldest first.
    private func entries() -> [URL] {
        let fm = FileManager.default
        let slots =
            (try? fm.contentsOfDirectory(at: outbox, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let created = { (u: URL) in
            (try? u.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
        }
        return slots.sorted { created($0) < created($1) }.compactMap { slot in
            (try? fm.contentsOfDirectory(at: slot, includingPropertiesForKeys: nil))?
                .first { $0.pathExtension == "sc" }
        }
    }

    private static func title(_ dir: URL) -> String {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("project.json")),
            let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let title = o["title"] as? String, !title.isEmpty
        else { return dir.deletingPathExtension().lastPathComponent }
        return title
    }
}
