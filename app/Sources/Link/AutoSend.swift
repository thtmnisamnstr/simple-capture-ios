import Foundation
import Observation
import SCLink

/// Sends each new recording to one chosen device by itself (ADR-091). A recording waits in
/// `outbox` as a clone, which takes no space while the original exists and stays as recorded
/// while the original is edited, until that device is nearby and the app is open. Choosing Off
/// or another device, or forgetting the device, stops the copy under way at once.
@Observable
final class AutoSend {
    /// The paired device new recordings go to; nil when off.
    private(set) var targetID: String?
    /// Recordings not sent yet.
    private(set) var waiting = 0
    /// Why the last try failed, until one works.
    private(set) var problem: String?
    /// A waiting recording's copy was cancelled; it stays until Try Again.
    private(set) var holding = false

    /// Tests connect to 127.0.0.1 instead of finding the device (trap 22).
    @ObservationIgnored var endpoint: ((PairedMac) -> LinkEndpoint?)?
    /// The device is busy recording or exporting: nothing new starts meanwhile.
    @ObservationIgnored var isPaused: () -> Bool = { false }
    /// Whether the camera for the recording in a folder is still to be recorded or refused.
    @ObservationIgnored var awaitsCamera: (String) -> Bool = { _ in false }

    private let links: DeviceLinks
    private let outbox: URL
    private let defaults: UserDefaults
    private let pause: Duration
    private var sending: Task<Void, Never>?
    private var session: PeerSession?
    private var rest: Task<Void, Never>?
    /// Recordings that failed since the last one that worked, so the others get their turn.
    private var failed: Set<String> = []
    private var rounds = 0
    /// Recordings the last look at the Library did not find.
    private var missing: Set<String> = []

    static let targetKey = "link.autoSendTo"
    /// Project ids of Screen + Camera recordings whose camera is not settled yet.
    static let undecidedKey = "link.autoSendUndecided"
    private static let heldName = "held"
    private static let partPrefix = ".part-"

    private struct Waiting {
        var id: String
        var slot: URL
        var dir: URL
        var held: Bool
    }

    init(links: DeviceLinks, outbox: URL, defaults: UserDefaults = .standard, pause: Duration = .seconds(2)) {
        self.links = links
        self.outbox = outbox
        self.defaults = defaults
        self.pause = pause
        targetID = defaults.string(forKey: Self.targetKey)
        for left in contents(outbox) where left.lastPathComponent.hasPrefix(Self.partPrefix) {
            try? FileManager.default.removeItem(at: left)
        }
        if targetID != nil, target == nil { choose(nil) }
        count()
        links.onForgot = { [weak self] in
            guard let self, self.targetID != nil, self.target == nil else { return }
            self.choose(nil)
        }
    }

    /// Devices that can be chosen: those this one can connect to.
    var choices: [PairedMac] { links.service.macs.filter(\.bothWays) }

    var target: PairedMac? { choices.first { $0.device_id == targetID } }

    /// Turning it off forgets the recordings still waiting; they stay in the Library.
    func choose(_ deviceID: String?) {
        guard deviceID != targetID else { return }
        stopSending()
        targetID = deviceID
        defaults.set(deviceID, forKey: Self.targetKey)
        if deviceID == nil {
            try? FileManager.default.removeItem(at: outbox)
            defaults.removeObject(forKey: Self.undecidedKey)
            problem = nil
            count()
        } else {
            retry()
        }
    }

    // MARK: New recordings

    /// A recording was saved in `dir`.
    func recorded(_ dir: String) {
        guard target != nil else { return }
        let source = URL(fileURLWithPath: dir)
        guard let id = LibraryProjectProvider.projectID(source) else { return }
        let fm = FileManager.default
        let part = outbox.appendingPathComponent(Self.partPrefix + UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: part, withIntermediateDirectories: true)
            var root = outbox
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? root.setResourceValues(values)
            let copy = part.appendingPathComponent(source.lastPathComponent)
            do {
                try fm.copyItem(at: source, to: copy)
            } catch {
                // A thumbnail replaced while its folder is being copied fails the copy.
                try? fm.removeItem(at: copy)
                try fm.copyItem(at: source, to: copy)
            }
            let slot = outbox.appendingPathComponent(id, isDirectory: true)
            try? fm.removeItem(at: slot)
            try fm.moveItem(at: part, to: slot)
        } catch {
            try? fm.removeItem(at: part)
            problem = "\u{201C}\(Self.title(source))\u{201D} could not be prepared for sending."
            return
        }
        count()
        resume()
    }

    /// A Screen + Camera recording was saved in `dir` and its camera comes right after: it goes
    /// once the camera is added or refused, also when that is only known at the next launch.
    func recordedBeforeCamera(_ dir: String) {
        guard target != nil, let id = LibraryProjectProvider.projectID(URL(fileURLWithPath: dir)) else {
            return
        }
        undecided.insert(id)
    }

    private var undecided: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.undecidedKey) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Self.undecidedKey) }
    }

    /// Queues the Screen + Camera recordings whose camera is settled now.
    func settleCameras() {
        guard !undecided.isEmpty else { return }
        Task {
            guard let dirs = await links.service.libraryProjects() else { return }
            for id in undecided {
                if let dir = dirs[id] {
                    if awaitsCamera(dir) { continue }
                    undecided.remove(id)
                    recorded(dir)
                } else {
                    undecided.remove(id)
                }
            }
        }
    }

    // MARK: Sending

    /// Sends what waits, once the device is nearby; a wait after a failure ends now. Called when
    /// the app comes to the front and after each recording.
    func resume() {
        rounds = 0
        failed = []
        rest?.cancel()
        guard sending == nil, targetID != nil, entries().contains(where: { !$0.held }) else { return }
        sending = Task { [weak self] in
            self?.links.startBrowsing()
            await self?.sendAll()
            self?.links.stopBrowsing()
            if !Task.isCancelled { self?.sending = nil }
        }
    }

    /// Try Again: also sends recordings whose copy was cancelled.
    func retry() {
        for e in entries() where e.held {
            try? FileManager.default.removeItem(at: e.slot.appendingPathComponent(Self.heldName))
        }
        problem = nil
        count()
        resume()
    }

    /// The Library changed: a recording deleted there is not sent.
    func libraryChanged() {
        guard waiting > 0 else { return }
        Task {
            await dropDeleted()
            guard !missing.isEmpty else { return }
            try? await Task.sleep(for: pause)
            await dropDeleted()
        }
    }

    private func stopSending() {
        sending?.cancel()
        sending = nil
        rest?.cancel()
        if let session { Task { await session.cancel() } }
        session = nil
    }

    private enum Outcome { case sent, failed, unreachable, cancelled }

    private func sendAll() async {
        while !Task.isCancelled, let mac = target {
            guard !isPaused(), links.busySessions.isEmpty, endpoint?(mac) != nil || links.online(mac) != nil
            else {
                await wait(pause)
                continue
            }
            await dropDeleted()
            guard !Task.isCancelled else { return }
            let left = entries().filter { !$0.held }
            guard !left.isEmpty else { return }
            guard let next = left.first(where: { !failed.contains($0.id) && !missing.contains($0.id) }) else {
                failed = []
                rounds += 1
                await wait(pause * (1 << min(rounds, 8)))
                continue
            }
            let outcome = await send(next.dir, to: mac)
            // Off, another device or Forget while it was sending: the queue is no longer this one's.
            guard !Task.isCancelled else { return }
            switch outcome {
            case .sent:
                rounds = 0
                problem = nil
                try? FileManager.default.removeItem(at: next.slot)
            case .failed:
                failed.insert(next.id)
            case .unreachable:
                failed.formUnion(left.map(\.id))
            case .cancelled:
                FileManager.default.createFile(
                    atPath: next.slot.appendingPathComponent(Self.heldName).path, contents: nil)
            }
            count()
        }
    }

    private func send(_ dir: URL, to mac: PairedMac) async -> Outcome {
        do {
            let s = try await links.connect(to: mac, endpoint: endpoint?(mac))
            defer { links.release(s) }
            guard !Task.isCancelled else { return .cancelled }
            // iOS keeps an app copying after it locks only for a copy a person started.
            s.mayContinueInBackground = false
            session = s
            await s.send(project: dir, title: Self.title(dir))
            if session === s { session = nil }
            if case .failed(let why) = s.activity {
                if !Task.isCancelled { problem = why }
                return s.wasCancelled ? .cancelled : .failed
            }
            return .sent
        } catch {
            if !Task.isCancelled { problem = PeerSession.describe(error) }
            return .unreachable
        }
    }

    /// Waits, until `resume` ends the wait.
    private func wait(_ time: Duration) async {
        let t = Task<Void, Never> { try? await Task.sleep(for: time) }
        rest = t
        await withTaskCancellationHandler {
            await t.value
        } onCancel: {
            t.cancel()
        }
    }

    // MARK: The outbox

    /// Drops recordings deleted from the Library. One is dropped only when two looks in a row
    /// miss it: a folder being renamed is missing for a moment.
    private func dropDeleted() async {
        guard let found = await links.service.libraryProjects() else { return }
        var gone: Set<String> = []
        for e in entries() where found[e.id] == nil {
            if missing.contains(e.id) {
                try? FileManager.default.removeItem(at: e.slot)
            } else {
                gone.insert(e.id)
            }
        }
        missing = gone
        count()
    }

    private func count() {
        let now = entries()
        waiting = now.count
        holding = now.contains(where: \.held)
    }

    /// `<outbox>/<project id>/<folder>.sc`, oldest first.
    private func entries() -> [Waiting] {
        let created = { (u: URL) in
            (try? u.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
        }
        return contents(outbox).filter { !$0.lastPathComponent.hasPrefix(".") }
            .sorted { created($0) < created($1) }
            .compactMap { slot in
                let files = contents(slot)
                guard let dir = files.first(where: { $0.pathExtension == "sc" }) else { return nil }
                return Waiting(
                    id: slot.lastPathComponent, slot: slot, dir: dir,
                    held: files.contains { $0.lastPathComponent == Self.heldName })
            }
    }

    private func contents(_ dir: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey]))
            ?? []
    }

    private static func title(_ dir: URL) -> String {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("project.json")),
            let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let title = o["title"] as? String, !title.isEmpty
        else { return dir.deletingPathExtension().lastPathComponent }
        return title
    }
}
