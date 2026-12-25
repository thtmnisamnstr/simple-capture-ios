import Foundation
import Observation
import SCLink
import SCLinkProtocol
import UIKit

/// This device as a client of other simple-capture devices (ADR-076): it finds them nearby,
/// pairs by showing a code that another device scans or types, and opens a session with a
/// paired device to fetch or send projects and videos. Browsing runs only while the Your Devices
/// screen is open; nothing here starts at launch.
@Observable
final class DeviceLinks {
    enum Showing: Equatable {
        case idle
        /// The code on screen, and when it stops working.
        case waiting(code: PairingCode, until: Date)
        case paired(name: String)
        case failed(String)
    }

    /// Nearby simple-capture devices (their listeners), from Bonjour.
    private(set) var services: [LinkBrowser.Service] = []
    private(set) var showing: Showing = .idle

    let service: LinkService
    private var browser: LinkBrowser?
    private var browsers = 0
    private var showTask: Task<Void, Never>?
    /// Open sessions; a busy one outlives the screen that started it (ADR-063).
    private(set) var sessions: [PeerSession] = []
    /// Local Network access is off for this app (iOS settings).
    private(set) var localNetworkDenied = false
    private var awake = false
    /// Showing a code holds one of the browsing counts.
    private var showBrowsing = false
    private var endBackground: (() -> Void)?
    /// Whether the app is on screen; tests set it.
    @ObservationIgnored var inFront: () -> Bool = { UIApplication.shared.applicationState == .active }
    private let continued: ContinuedCopy

    /// Copies running now, for the app-wide progress notice.
    var busySessions: [PeerSession] { sessions.filter(\.isBusy) }
    /// Tests pair against a listener on 127.0.0.1 instead of browsing (trap 22).
    var pairingEndpoints: (@MainActor () -> [LinkEndpoint])?

    /// Pair keys (desktop ADR-091) when the other device offers them; otherwise pairing goes the
    /// ADR-076 way, as before.
    static let clientOptions = LinkClient.Options(
        app: "simple-capture \(AppModel.appVersion)", usesPairKeys: true)

    init(service: LinkService, continued: ContinuedCopy = ContinuedCopy()) {
        self.service = service
        self.continued = continued
        service.onServedChange = { [weak self] in self?.updateCopyActivity() }
        continued.onStopped = { [weak self] in self?.stopCopies() }
        service.onForgot = { [weak self] in self?.dropForgotten() }
    }

    /// A device was forgotten and its copies ended.
    @ObservationIgnored var onForgot: (() -> Void)?

    private func dropForgotten() {
        for s in sessions where !service.macs.contains(where: { $0.mac_id == s.mac.mac_id }) {
            Task { await s.cancel() }
        }
        onForgot?()
    }

    /// The system's Stop button, or iOS ending the background time. iOS also ends a task that
    /// seems stalled; with the app in front the copy needs no task, so it goes on.
    private func stopCopies() {
        guard !inFront() else { return }
        for s in busySessions {
            Task { await s.cancel(saying: "The copy was stopped. Try again to carry on.") }
        }
        updateCopyActivity()
    }

    /// The options for connecting to and pairing with another device as this one.
    private var options: LinkClient.Options {
        var o = Self.clientOptions
        o.identity = service.ownIdentity
        o.usesPairKeys = service.options.usesPairKeys
        return o
    }

    // MARK: Finding devices

    /// Starts finding devices; balanced by `stopBrowsing()` (screens can overlap).
    func startBrowsing() {
        browsers += 1
        guard browser == nil, service.options.advertise, service.enabled else { return }
        let b = LinkBrowser(
            onState: { [weak self] state in
                Task { @MainActor in self?.browserChanged(state) }
            },
            onServices: { [weak self] list in
                Task { @MainActor in self?.services = list }
            })
        browser = b
        b.start()
    }

    private func browserChanged(_ state: LinkBrowser.State) {
        localNetworkDenied = state == .denied
        guard case .failed = state else { return }
        Task {
            try? await Task.sleep(for: .seconds(2))
            restartBrowsing()
        }
    }

    /// Looks for devices afresh: iOS can end the search while the app is suspended.
    func restartBrowsing() {
        guard browsers > 0, let old = browser else { return }
        old.stop()
        browser = nil
        browsers -= 1
        startBrowsing()
    }

    func stopBrowsing() {
        browsers = max(browsers - 1, 0)
        guard browsers == 0 else { return }
        browser?.stop()
        browser = nil
        services = []
    }

    /// Restarts browsing after copying was turned on while a screen was browsing.
    func refreshBrowsing() {
        guard browsers > 0 else { return }
        if service.enabled, browser == nil {
            browsers -= 1
            startBrowsing()
        } else if !service.enabled {
            browser?.stop()
            browser = nil
            services = []
        }
    }

    /// The service of a paired device that is listening now (not in pairing mode).
    func online(_ mac: PairedMac) -> LinkBrowser.Service? {
        services.first { $0.id == mac.mac_id && !$0.pairing }
    }

    // MARK: Showing a code

    /// Shows a new code (QR and typed) and pairs with the device that scans or types it: this
    /// device looks for listeners in pairing mode and tries the code on each until one accepts,
    /// for as long as the code lives.
    func showCode() {
        cancelShowing()
        let me = service.ownIdentity
        let code: PairingCode
        let key: Data
        do {
            code = try PairingCode.generate(shownBy: String(me.deviceID.prefix(8)), name: me.deviceName)
            key = try service.ownKey()
        } catch {
            showing = .failed("A pairing code could not be made. Try again.")
            return
        }
        let until = Date().addingTimeInterval(LinkConstants.pairSecretLifetime.seconds)
        showing = .waiting(code: code, until: until)
        showBrowsing = true
        startBrowsing()
        showTask = Task { [weak self] in
            // Each device in pairing mode is tried once while it stays listed, and again when it
            // reappears (as the Mac does), so one that was still starting gets another chance.
            var tried: Set<String> = []
            while !Task.isCancelled, Date() < until {
                guard let self else { return }
                let candidates =
                    self.pairingEndpoints?()
                    ?? self.services.filter(\.pairing).map(\.endpoint)
                tried.formIntersection(candidates.map { "\($0)" })
                for endpoint in candidates where !tried.contains("\(endpoint)") {
                    tried.insert("\(endpoint)")
                    if let peer = await self.tryPair(at: endpoint, code: code, me: me, key: key) {
                        self.showing = .paired(name: peer.deviceName)
                        self.endShowBrowsing()
                        return
                    }
                }
                try? await Task.sleep(for: .milliseconds(700))
            }
            guard !Task.isCancelled else { return }
            self?.showing = .failed("The code expired before another device used it. Show a new code.")
            self?.endShowBrowsing()
        }
    }

    /// Pairs with the device at `endpoint`. The peer is saved before `pair_done` goes back, so
    /// the other device records this one only once this one has kept the key (with a pair key,
    /// desktop ADR-091, `key` is never handed over).
    private func tryPair(at endpoint: LinkEndpoint, code: PairingCode, me: SCLink.DeviceInfo, key: Data) async
        -> PairedPeer?
    {
        var options = self.options
        options.identity = me
        let service = service
        return try? await LinkClient.pair(
            at: endpoint, code: code, ownIdentity: me, ownKey: key, options: options
        ) { peer in
            try await service.storePeer(
                deviceID: peer.deviceID, name: peer.deviceName, model: peer.model, role: peer.role,
                key: peer.key,
                keyID: peer.keyID)
        }
    }

    func cancelShowing() {
        showTask?.cancel()
        showTask = nil
        showing = .idle
        endShowBrowsing()
    }

    /// Balances the `startBrowsing()` that showing a code made.
    private func endShowBrowsing() {
        guard showBrowsing else { return }
        showBrowsing = false
        stopBrowsing()
    }

    // MARK: Sessions

    /// Connects to a paired device. Throws when it is not nearby or refuses the key.
    func connect(to mac: PairedMac, endpoint: LinkEndpoint? = nil) async throws -> PeerSession {
        let client = try await open(mac, endpoint: endpoint)
        let session = PeerSession(mac: mac, client: client, links: self, endpoint: endpoint)
        session.features = await client.peer.features
        sessions.append(session)
        return session
    }

    /// A bare connection for the remote (desktop ADR-085): not a copy session, so it neither
    /// holds the screen awake nor shows in the copy notice.
    func remoteClient(for mac: PairedMac) async throws -> LinkClient {
        try await open(mac, endpoint: nil)
    }

    /// Connects with the pair key, or the device's link key for one paired the earlier way
    /// (desktop ADR-091), and keeps the name and model it now gives.
    fileprivate func open(_ mac: PairedMac, endpoint: LinkEndpoint?) async throws -> LinkClient {
        guard let credential = try service.credential(for: mac) else { throw PeerSession.Failure.notBothWays }
        guard let where_ = endpoint ?? online(mac)?.endpoint else { throw PeerSession.Failure.notNearby }
        let client = try await LinkClient.connect(to: where_, credential: credential, options: options)
        let hello = await client.peer
        if let id = mac.device_id, hello.deviceID == id {
            service.peerSaid(
                deviceID: id, name: hello.deviceName, model: hello.model,
                provenKeyID: mac.usesLinkKey ? nil : mac.key_id)
        }
        return client
    }

    /// The screen that opened `session` went away: close it now, or when its copy finishes.
    func release(_ session: PeerSession) {
        if session.isBusy || session.inBatch {
            session.closeWhenIdle = true
        } else {
            sessions.removeAll { $0 === session }
            Task { await session.close() }
        }
    }

    /// A session's activity changed: keep the screen awake and ask for background time while
    /// anything is copying, and close released sessions that are done.
    func sessionChanged(_ session: PeerSession) {
        if !session.isBusy, !session.inBatch, session.closeWhenIdle {
            sessions.removeAll { $0 === session }
            Task { await session.close() }
        }
        let busy = sessions.contains(where: \.isBusy)
        updateCopyActivity()
        guard busy != awake else { return }
        awake = busy
        if busy {
            ScreenAwake.shared.set("copy", true)
            let task = BackgroundTask()
            endBackground = { task.end() }
        } else {
            ScreenAwake.shared.set("copy", false)
            endBackground?()
            endBackground = nil
        }
    }
}

extension DeviceLinks {
    /// What the copying Live Activity and the transfer banner show: this device's own copy, else
    /// one another device is sending to it (desktop ADR-091).
    var copyNow: (text: String, fraction: Double?)? {
        if let s = busySessions.first, let text = s.workingText { return (text, s.workingFraction) }
        if let r = service.served.receiving { return (r.text, r.fraction) }
        return nil
    }

    /// A copy that may go on after the phone locks (ADR-090). iOS gives that time only to work a
    /// person started here, so a copy another device started never asks for it.
    private var continuing: (text: String, fraction: Double?)? {
        guard let s = busySessions.first(where: \.mayContinueInBackground), let text = s.workingText
        else { return nil }
        return (text, s.workingFraction)
    }

    func updateCopyActivity() {
        if let now = continuing {
            continued.copying(now.text, fraction: now.fraction)
        } else {
            continued.idle()
        }
        // iOS shows a continued task's progress itself, where the Live Activity would be.
        if let now = copyNow, !continued.isRunning {
            LiveActivities.shared.copying(now.text, fraction: now.fraction)
        } else {
            LiveActivities.shared.copyEnded()
        }
    }
}

/// Where a Library project was copied from (`imported_from` in its project.json).
nonisolated struct CopyOrigin: Equatable, Sendable {
    var deviceID: String
    var projectID: String

    init(deviceID: String, projectID: String) {
        self.deviceID = deviceID
        self.projectID = projectID
    }

    /// Nil for a project recorded or imported here.
    init?(of dir: URL) {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("project.json")),
            let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let from = o["imported_from"] as? [String: Any],
            let device = from["device_id"] as? String, !device.isEmpty,
            let project = from["project_id"] as? String, !project.isEmpty,
            from["rev"] is String
        else { return nil }
        self.init(deviceID: device, projectID: project)
    }
}

/// One open connection to another device: its projects and videos, fetching and sending.
@Observable
final class PeerSession {
    enum Failure: LocalizedError {
        case notBothWays
        case notNearby

        var errorDescription: String? {
            switch self {
            case .notBothWays:
                "This device can copy to you, but you can't reach it from here. Pair again from this device."
            case .notNearby:
                "This device isn't nearby. Open simple-capture on it, with copying turned on."
            }
        }
    }

    enum Activity: Equatable {
        case idle
        case working(String, Double?)
        case done(String)
        case failed(String)
    }

    let mac: PairedMac
    private var client: LinkClient
    private let endpoint: LinkEndpoint?
    private weak var links: DeviceLinks?
    /// What the other device offers (`hello_ok.features`), e.g. `remote` on a Mac.
    var features: [String] = []
    private(set) var projects: [SCLinkProtocol.ProjectSummary] = []
    /// How their copies compare with the ones here, by project id (desktop ADR-114).
    private(set) var others: [String: OtherCopy] = [:]
    private(set) var exports: [ExportSummary] = []
    private(set) var activity: Activity = .idle {
        didSet { links?.sessionChanged(self) }
    }
    /// A person started this copy, so it may go on after the phone locks (ADR-090).
    var mayContinueInBackground = true
    /// Close once the running copy ends (its screen was closed).
    var closeWhenIdle = false
    private var canceled: String?
    /// Several items are being sent one after another: the session stays open between them.
    private(set) var inBatch = false

    func batch(_ body: () async -> Void) async {
        inBatch = true
        await body()
        inBatch = false
        links?.sessionChanged(self)
    }

    /// Cancelling closes the connection, so the next action opens a new one.
    private func reconnect() async throws {
        guard canceled != nil, let links else { return }
        client = try await links.open(mac, endpoint: endpoint)
        canceled = nil
    }

    var isBusy: Bool {
        if case .working = activity { return true }
        return false
    }

    /// What is running, for the progress notice.
    var workingText: String? {
        if case .working(let text, _) = activity { return text }
        return nil
    }

    var workingFraction: Double? {
        if case .working(_, let f) = activity { return f }
        return nil
    }

    var wasCancelled: Bool { canceled != nil }

    /// Stops the running copy; nothing half-copied is kept (staging is resumable or removed).
    func cancel(saying words: String = "Cancelled.") async {
        guard isBusy else { return }
        canceled = words
        await client.close(reason: .user)
        activity = .failed(words)
    }
    private(set) var loaded = false

    init(mac: PairedMac, client: LinkClient, links: DeviceLinks, endpoint: LinkEndpoint? = nil) {
        self.mac = mac
        self.endpoint = endpoint
        self.client = client
        self.links = links
    }

    var service: LinkService? { links?.service }

    func reload() async {
        do {
            try await reconnect()
            projects = try await client.list().filter { $0.state == .ready }
            await compare()
            exports = (try? await client.exports()) ?? []
            loaded = true
        } catch {
            activity = .failed(PeerSession.describe(error))
        }
    }

    private func compare() async {
        let copies = projects.map { CopyElsewhere(id: $0.id, edited: $0.edited) }
        guard let found = try? await service?.compare(copies) else { return }
        others = Dictionary(
            zip(copies, found).compactMap { c, o in o.map { (c.id, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    /// Copies a project into this device's Library, and returns its folder there.
    @discardableResult
    func get(_ p: SCLinkProtocol.ProjectSummary) async -> String? {
        guard let service else { return nil }
        guard LinkPath.isPlainID(p.id) else {
            activity = .failed(PeerSession.describe(LinkClientError.badPath(p.id)))
            return nil
        }
        activity = .working("Copying \u{201C}\(p.title)\u{201D}…", 0)
        let part = service.incomingRoot.appendingPathComponent("from-peer/\(p.id).part", isDirectory: true)
        do {
            try await reconnect()
            try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
            let manifest = try await client.pull(project: p.id, into: part) { progress in
                Task { @MainActor [weak self] in
                    self?.progress("Copying \u{201C}\(p.title)\u{201D}…", progress)
                }
            }
            let landed = try await service.landProject(
                staged: part, deviceID: mac.device_id, rev: manifest.rev)
            activity = .done(
                landed.already
                    ? "\u{201C}\(p.title)\u{201D} was already here."
                    : "\u{201C}\(p.title)\u{201D} is in your Library.")
            await compare()
            return landed.dir
        } catch {
            activity = .failed(canceled ?? PeerSession.describe(error))
            return nil
        }
    }

    /// Copies a video into this device's Exports.
    func get(_ e: ExportSummary) async {
        guard let service else { return }
        activity = .working("Copying \u{201C}\(e.name)\u{201D}…", 0)
        let tmp = service.incomingRoot.appendingPathComponent(
            "from-peer/videos-\(UUID().uuidString)", isDirectory: true)
        do {
            try await reconnect()
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            let file = try await client.pullExport(id: e.id, to: tmp) { progress in
                Task { @MainActor [weak self] in
                    self?.progress("Copying \u{201C}\(e.name)\u{201D}…", progress)
                }
            }
            if let twin = PhoneLinkReceiver.twin(of: file, named: e.name, in: service.exportsFolder) {
                try? FileManager.default.removeItem(at: tmp)
                activity = .done("\u{201C}\(twin)\u{201D} was already in Exports.")
                return
            }
            let kept = try service.exportsFolder.adopt(file)
            try? FileManager.default.removeItem(at: tmp)
            activity = .done("\u{201C}\(kept.lastPathComponent)\u{201D} is in Exports.")
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            activity = .failed(canceled ?? PeerSession.describe(error))
        }
    }

    /// Sends a project folder or a video file to the other device.
    func send(project dir: URL, title: String) async {
        await send(.project, dir, title)
    }

    func send(video url: URL) async {
        await send(.export, url, url.lastPathComponent)
    }

    /// Sends an edited copy back to take the place of the project it was copied from (desktop
    /// ADR-096). A device of an earlier version gets nothing: the sheet offers a copy instead.
    func sendBack(project dir: URL, title: String, to origin: CopyOrigin) async {
        guard features.contains(LinkFeature.sendBack) else {
            activity = .failed(
                "\(mac.mac_name) has an earlier simple-capture that can't replace the original. Update it "
                    + "there, or send a copy.")
            return
        }
        await send(.project, dir, title, replaces: origin.projectID)
    }

    /// What to say once a project was sent back.
    private func sentBack(_ r: LandResult, _ title: String) -> String {
        let there = mac.mac_name
        if r.replaced, r.already { return "\u{201C}\(title)\u{201D} was already up to date on \(there)." }
        if r.replaced {
            let kept = mac.isMac ? "the Trash" : "Recently Deleted"
            return
                "\u{201C}\(title)\u{201D} is updated on \(there). The version it replaced is in \(kept) there."
        }
        if r.kept == "changed" {
            return "\u{201C}\(title)\u{201D} was added to \(there) as a copy, because the original there is "
                + "not the version you copied."
        }
        return "The original was no longer on \(there), so \u{201C}\(title)\u{201D} was added there."
    }

    private func send(_ kind: PushKind, _ url: URL, _ title: String, replaces: String? = nil) async {
        activity = .working("Sending \u{201C}\(title)\u{201D}…", 0)
        let copyID = replaces == nil ? nil : LibraryProjectProvider.projectID(url)
        let edited = replaces == nil ? nil : await service?.edit(of: url)
        let report: @Sendable (PullProgress) -> Void = { progress in
            Task { @MainActor [weak self] in self?.progress("Sending \u{201C}\(title)\u{201D}…", progress) }
        }
        do {
            try await reconnect()
            let r: LandResult
            if kind == .project, let cache = service?.hashCache {
                // Desktop ADR-091: hashes from the cache, so the project is not read twice. A
                // stale one makes the other device refuse the file (`io`); then the cached hashes
                // of this project are dropped and the push runs once more reading every file.
                do {
                    r = try await client.push(
                        kind: kind, source: url, hashes: cache.pushHashes(folder: url), replaces: replaces,
                        progress: report)
                } catch LinkClientError.remote(let code, _) where code == .io {
                    await cache.forget(
                        folder: url.standardizedFileURL.resolvingSymlinksInPath().lastPathComponent)
                    r = try await client.push(kind: kind, source: url, replaces: replaces, progress: report)
                }
                await cache.save()
            } else {
                r = try await client.push(kind: kind, source: url, progress: report)
            }
            if let replaces {
                if r.replaced, let rev = r.rev {
                    for _ in 0..<2 {
                        do {
                            try await service?.basedOn(
                                url, id: copyID, projectID: replaces, rev: rev, editedAt: edited?.at)
                            break
                        } catch {
                            try? await Task.sleep(for: .milliseconds(300))
                        }
                    }
                }
                activity = .done(sentBack(r, title))
                return
            }
            activity = .done(
                r.already
                    ? "\u{201C}\(title)\u{201D} was already on \(mac.mac_name)."
                    : "Sent \u{201C}\(title)\u{201D} to \(mac.mac_name).")
        } catch LinkClientError.remote(let code, let why) where code == .notReady && replaces != nil {
            activity = .failed(
                "\(mac.mac_name) can't replace the original of \u{201C}\(title)\u{201D} now. "
                    + (why.isEmpty ? "" : "\(why) ") + "Send it back again when it is free.")
        } catch {
            activity = .failed(canceled ?? PeerSession.describe(error))
        }
    }

    private func progress(_ text: String, _ p: PullProgress) {
        guard case .working = activity else { return }
        let f = p.totalBytes > 0 ? Double(p.doneBytes) / Double(p.totalBytes) : nil
        activity = .working(text, f)
    }

    func close() async {
        await client.close()
    }

    nonisolated static func describe(_ error: any Error) -> String {
        if let f = error as? Failure { return f.errorDescription ?? "Copying failed." }
        if let e = error as? LinkClientError { return describe(e) }
        return "Copying failed: \(error.localizedDescription)"
    }

    /// Plain words for what went wrong on the link, saying what to do next. What was copied so
    /// far is kept, so trying again carries on.
    nonisolated static func describe(_ e: LinkClientError) -> String {
        let again = "Try again to carry on where it stopped."
        switch e {
        case .peerBye(let reason) where reason == .background:
            return
                "The other device left simple-capture, so copying paused. Open simple-capture on it. \(again)"
        case .peerBye:
            return "The other device stopped the copy."
        case .transport(.timeout), .transport(.closed), .transport(.network):
            return "The connection to the other device was lost. Keep both devices nearby and awake. \(again)"
        case .transport(.connectFailed):
            return
                "The other device didn't accept the connection. Make sure both are on the same Wi-Fi and simple-capture is open on it."
        case .insufficientSpace(let needed, let available):
            let f = ByteCountFormatter()
            return
                "There isn't enough space: this needs \(f.string(fromByteCount: needed)) and \(f.string(fromByteCount: available)) is free."
        case .shaMismatch:
            return "A file arrived damaged and was thrown away. \(again)"
        case .remote(let code, _) where code == .busy:
            return "The other device is busy with another copy. \(again) in a moment."
        case .remote(let code, _) where code == .changed:
            return "The project changed on the other device while it was being copied. Try again."
        case .remote(let code, _) where code == .notReady:
            return
                "That project is still being recorded or changed on the other device. Try again when it's finished."
        case .remote(let code, _) where code == .notFound:
            return "That project or video is no longer on the other device."
        case .remote(let code, _) where code == .versionUnsupported:
            return "The other device needs a newer version of simple-capture."
        case .remote(_, let message) where !message.isEmpty:
            return "Copying failed: \(message)"
        case .transport(.frame), .protocolViolation, .badPath, .remote:
            return
                "The other device sent something this version can't read. Update simple-capture on both devices."
        case .io(let why):
            return "Copying failed: \(why)"
        }
    }
}

extension Duration {
    nonisolated var seconds: TimeInterval {
        let (s, atto) = components
        return TimeInterval(s) + TimeInterval(atto) / 1e18
    }
}
