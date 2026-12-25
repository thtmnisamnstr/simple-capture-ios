import Foundation
import Observation
import SCLink
import SCLinkProtocol
import UIKit

/// Copy to Mac, the phone side of the device link (docs/PLAN.md M9.3, G.5, D.6).
///
/// - The listener runs only while Copy to Mac is on and the app is active. Nothing touches the
///   network before the user turns it on, so the Local Network prompt appears in context.
/// - Pairing: the scanned (or, in debug builds, pasted) `SCPAIR1` code switches the listener to
///   pairing mode for at most 120 s; when the Mac sends `pair_done` the Mac is remembered and the
///   listener goes back to normal mode.
/// - Resigning active says `bye{background}` to a connected Mac and stops listening; becoming
///   active starts it again (D.6).
/// - The screen stays awake while a Mac is connected.
/// - "Record for this Mac" (desktop ADR-086, iOS ADR-071): `capture` is the link's capture
///   provider and its finished captures are served as `cap-<session>`. While a capture is under
///   way (`holdForCapture`) entering the background leaves the listener running, so a Mic
///   capture goes on with the phone locked; once it ends there, the usual grace lets the Mac pull.
/// - Keys stay in the Keychain and in `LinkServer`; nothing here logs or shows them (trap 31).
/// - Desktop ADR-091: pairing with a device of that build makes a key for the pair alone, so
///   Forget locks that device out; devices paired before keep the link keys until they pair
///   again. Items other devices copy with this one report their bytes (`served`).
@Observable
final class LinkService {
    enum Status: Equatable, Sendable {
        case off
        case starting
        /// Waiting for a paired Mac.
        case listening
        /// Pairing mode: waiting for the Mac named in the scanned code.
        case pairing(macName: String)
        case connected
        case preparing(title: String)
        case sending(title: String)
        case copied(title: String)
        /// The Mac sent a project or an export (ADR-059).
        case received(name: String, project: Bool, already: Bool)
        /// Pairing finished on this side, the side that typed the code (ADR-061).
        case paired(name: String)
        /// The app is not active; the listener is stopped until it is.
        case paused
        case failed(String)
    }

    /// Where and how the listener runs. The app uses `.standard`; tests listen on 127.0.0.1
    /// without Bonjour (trap 22) and keep their own key, Macs and switch.
    nonisolated struct Options: Sendable {
        var advertise = true
        var loopbackOnly = false
        var port: UInt16 = 0
        var keyAccount = "link-key"
        var peerFileName = "peers.json"
        var enabledKey = "link.enabled"
        var pairingLifetime: Duration = LinkConstants.pairSecretLifetime
        /// How long a device that is copying may finish after the app enters the background.
        var backgroundGrace: Duration = .seconds(25)
        /// Pair keys (desktop ADR-091), when the other device has them too. Tests turn it off to
        /// play a phone of the build before, which pairs the ADR-076 way.
        var usesPairKeys = true

        static let standard = Options()

        /// `-scLinkLoopback <port>` (debug builds, UI tests): 127.0.0.1 only, no Bonjour, a test
        /// key and test Macs that start empty, Copy to Mac off.
        static func loopback(port: UInt16) -> Options {
            Options(
                advertise: false, loopbackOnly: true, port: port, keyAccount: "link-key-uitest",
                peerFileName: "peers-uitest.json", enabledKey: "link.enabled.uitest")
        }
    }

    private(set) var status: Status = .off
    private(set) var enabled: Bool
    private(set) var macs: [PairedMac]
    private(set) var connected = false
    /// Changes on each move to or from the background, so a stale wait does nothing.
    private var backgroundGeneration: UInt64 = 0
    /// The port of the running listener (tests connect to it).
    private(set) var port: UInt16?
    /// What the listener did, oldest first, without secrets (tests and the Lab).
    private(set) var log: [String] = []
    /// Who is connected to this device's listener, from its `hello` (ADR-076).
    private(set) var connectedPeerName: String? {
        didSet { if let connectedPeerName { lastPeerName = connectedPeerName } }
    }
    /// The last device that connected, for "… is on <device>" after it has gone.
    private(set) var lastPeerName: String?
    /// Items other devices are copying with this one now (desktop ADR-091), one per transfer.
    private(set) var served = ServedProgressList()
    /// Called on the main actor whenever `served` changes (the copying Live Activity).
    var onServedChange: (@MainActor () -> Void)?

    /// `status.text` with the other device's name where the status is about it.
    var statusText: String {
        let who = connectedPeerName ?? lastPeerName
        switch status {
        case .connected: return who.map { "Connected to \($0)." } ?? status.text
        case .sending(let title): return who.map { "Copying “\(title)” to \($0)…" } ?? status.text
        case .copied(let title): return who.map { "“\(title)” is on \($0)." } ?? status.text
        default: return status.text
        }
    }

    let options: Options
    let provider: LibraryProjectProvider
    /// "Record for this Mac" (ADR-071).
    let capture: MacCaptureSession
    /// What the server serves: the Library and the finished captures.
    let projects: CaptureProjectProvider
    /// A capture is under way: entering the background does not stop the listener.
    private(set) var holdForCapture = false
    /// The app is in the background (the listener may still run for a capture).
    private var inBackground: Bool
    /// Exports served to the Mac and received from it, and projects received (ADR-059).
    let exportsFolder: ExportsFolder
    private let receiver: PhoneLinkReceiver
    private let libraryBackend: any LibraryBackend
    private let stagingRoot: URL
    private let keys: LinkKeyStore
    private let peers: LinkPeerFile
    /// File hashes by path, size and modification time; pushes take theirs from it.
    let hashCache: LinkHashCache
    private let defaults: UserDefaults
    private let deviceID: String
    private let keepsScreenAwakeElsewhere: @MainActor () -> Bool
    private let setIdleTimerDisabled: @MainActor (Bool) -> Void

    private var active: Bool
    private var pairingCode: PairingCode?
    private var pairingTimeout: Task<Void, Never>?
    private var server: LinkServer?
    private var serverMode: LinkServer.Mode?
    /// The link key the running listener was made with (a listener's keys are fixed).
    private var serverLinkKey: Data?
    private var queue: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []
    private var hubSubscription: EngineEventSubscription?
    private var warming: Task<Void, Never>?
    private var warmAgain = false
    private var heldScreenAwake = false

    init(
        paths: AppPaths, backend: any LibraryBackend, activity: any ProjectActivitySource,
        options: Options = .standard, defaults: UserDefaults = .standard,
        keepsScreenAwakeElsewhere: @escaping @MainActor () -> Bool = { false },
        setIdleTimerDisabled: @escaping @MainActor (Bool) -> Void = {
            ScreenAwake.shared.set("link", $0)
        },
        captureEnvironment: MacCaptureEnvironment? = nil
    ) {
        self.options = options
        self.defaults = defaults
        self.keepsScreenAwakeElsewhere = keepsScreenAwakeElsewhere
        self.setIdleTimerDisabled = setIdleTimerDisabled
        let dir = paths.data.appendingPathComponent("link", isDirectory: true)
        keys = LinkKeyStore(account: options.keyAccount)
        peers = LinkPeerFile(directory: dir, name: options.peerFileName)
        let contents = peers.load()
        deviceID = contents.device_id
        macs = contents.macs
        enabled = defaults.bool(forKey: options.enabledKey)
        let isActive = UIApplication.shared.applicationState != .background
        active = isActive
        inBackground = !isActive
        let cache = LinkHashCache(url: dir.appendingPathComponent("hashes.json"))
        hashCache = cache
        let sink = ActivitySink()
        let library = LibraryProjectProvider(
            backend: backend, activity: activity, cache: cache, onActivity: { a in sink.send(a) })
        provider = library
        exportsFolder = ExportsFolder(projects: paths.projects)
        receiver = PhoneLinkReceiver(
            backend: backend, exports: exportsFolder, projects: paths.projects,
            activity: activity)
        libraryBackend = backend
        stagingRoot = paths.projects.appendingPathComponent(".sc-incoming", isDirectory: true)
            .appendingPathComponent("from-mac", isDirectory: true)
        let capture = MacCaptureSession(
            store: CaptureStore(root: CaptureFolderBackend.root(in: paths)),
            environment: captureEnvironment
                ?? .live(
                    device: CaptureDevice(
                        name: LinkDeviceDescription.name(defaults: defaults),
                        model: LinkDeviceDescription.model(),
                        id: contents.device_id)))
        self.capture = capture
        projects = CaptureProjectProvider(
            base: library, store: capture.store,
            onSending: { session, fraction in
                Task { @MainActor in capture.sendingProgress(session, fraction) }
            },
            onMerged: { session in
                Task { @MainActor in capture.markedMerged(session) }
            })
        sink.target = self
        capture.onChange = { [weak self] in self?.captureChanged() }
    }

    /// A fresh start for UI tests: Copy to Mac off and no paired Macs.
    func resetForTests() throws {
        defaults.set(false, forKey: options.enabledKey)
        enabled = false
        macs = try peers.removeAllMacs().macs
    }

    /// A device was forgotten (`DeviceLinks` ends its copies).
    @ObservationIgnored var onForgot: (() -> Void)?

    // MARK: Lifecycle

    /// Starts following the app's lifecycle (D.6: the listener stops when the app enters the
    /// background, not when Control Center, a banner or an alert makes it inactive) and the
    /// Library, and listens when sharing is on.
    func start(center: NotificationCenter = .default) {
        guard observers.isEmpty else { return }
        observe(UIApplication.didEnterBackgroundNotification, center) { $0.enteredBackground() }
        observe(UIApplication.didBecomeActiveNotification, center) { $0.didBecomeActive() }
        hubSubscription = EngineEventHub.shared.subscribe { [weak self] event in
            if case .libraryChanged = event { self?.warm() }
        }
        apply()
    }

    func stop(center: NotificationCenter = .default) {
        for o in observers { center.removeObserver(o) }
        observers.removeAll()
        hubSubscription?.cancel()
        hubSubscription = nil
        active = false
        apply()
    }

    /// The app went to the background: a device that is copying gets up to `backgroundGrace`
    /// to finish, then hears bye{background} before iOS suspends the app.
    func enteredBackground() {
        guard active else { return }
        inBackground = true
        if holdForCapture {
            record("background, held for capture")
            return
        }
        beginBackgroundGrace()
    }

    private func beginBackgroundGrace() {
        backgroundGeneration &+= 1
        let generation = backgroundGeneration
        record("background")
        let task = LinkBackgroundTask()
        task.id = UIApplication.shared.beginBackgroundTask(withName: "link-bye") { [weak self] in
            MainActor.assumeIsolated { self?.stopForBackground(generation) }
            task.end()
        }
        Task { [weak self] in
            let deadline = ContinuousClock.now + (self?.options.backgroundGrace ?? .zero)
            while let self, self.backgroundGeneration == generation, self.connected,
                ContinuousClock.now < deadline
            {
                try? await Task.sleep(for: .milliseconds(250))
            }
            self?.stopForBackground(generation)
            self?.enqueue { task.end() } ?? task.end()
        }
    }

    private func stopForBackground(_ generation: UInt64) {
        guard active, backgroundGeneration == generation else { return }
        active = false
        record("inactive")
        apply()
    }

    func didBecomeActive() {
        backgroundGeneration &+= 1
        inBackground = false
        guard !active else { return }
        active = true
        record("active")
        apply()
    }

    // MARK: User actions

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        defaults.set(on, forKey: options.enabledKey)
        if !on { endPairing() }
        record(on ? "enabled" : "disabled")
        apply()
    }

    /// Starts pairing with the Mac whose QR code reads `text`. Throws when it is not an `SCPAIR1`
    /// code. Turns Copy to Mac on.
    /// The name of the device that made a pairing code, or nil when the code has none.
    nonisolated static func pairingName(codeText text: String) throws -> String? {
        let name = try PairingCode.parse(text.trimmingCharacters(in: .whitespacesAndNewlines)).macName
        return name.isEmpty ? nil : name
    }

    func pair(codeText text: String) throws {
        let code = try PairingCode.parse(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if !enabled {
            enabled = true
            defaults.set(true, forKey: options.enabledKey)
        }
        pairingCode = code
        pairingTimeout?.cancel()
        let lifetime = options.pairingLifetime
        pairingTimeout = Task { [weak self] in
            try? await Task.sleep(for: lifetime)
            guard !Task.isCancelled else { return }
            self?.pairingExpired()
        }
        record("pairing")
        apply()
    }

    func cancelPairing() {
        guard pairingCode != nil else { return }
        endPairing()
        record("pairing-canceled")
        apply()
    }

    var isPairing: Bool { pairingCode != nil }

    // MARK: Peers (ADR-076)

    /// Who this device is, for `hello` and `pair` when it connects to another device.
    var ownIdentity: SCLink.DeviceInfo {
        SCLink.DeviceInfo(
            deviceID: deviceID, deviceName: deviceName,
            model: LinkDeviceDescription.model(),
            app: "simple-capture \(AppModel.appVersion)", role: "phone")
    }

    // MARK: Name (ADR-081)

    /// What other devices call this one: Your Devices › Name, else the model name iOS reports.
    var deviceName: String { LinkDeviceDescription.name(defaults: defaults) }

    /// Stores a new name (empty goes back to the model name). With no device connected the
    /// listener restarts, so `hello_ok`, `pair_ok` and the Bonjour name carry it at once;
    /// otherwise from the next time the listener starts.
    func rename(to text: String) {
        let before = deviceName
        LinkDeviceDescription.setName(text, defaults: defaults)
        guard deviceName != before, !connected else { return }
        restart(reason: .user)
    }

    /// This device's long-term link key (handed to a device it pairs with).
    func ownKey() throws -> Data { try keys.key() }

    /// Where the key of a device paired both ways is kept: its link key, or for a device with a
    /// `key_id` the pair's secret (desktop ADR-091).
    func peerKey(_ deviceID: String) -> LinkKeyStore {
        LinkKeyStore(account: "\(options.keyAccount)-peer-\(deviceID)")
    }

    /// What to connect to `mac` with: the pair key, or the device's link key for one paired the
    /// earlier way. Nil when this device cannot connect to it (paired one way, or no key kept).
    func credential(for mac: PairedMac) throws -> LinkCredential? {
        guard let id = mac.device_id, let key = try peerKey(id).read() else { return nil }
        if let keyID = mac.key_id, !mac.usesLinkKey {
            return .pairKey(LinkPairKey(id: keyID, secret: key, deviceID: id))
        }
        return .linkKey(key)
    }

    /// The keys the listener accepts (desktop ADR-091, as `PeerStore.serverKeys`): every pair
    /// key, and this device's link key while any device paired the earlier way is remembered
    /// (including a Mac paired one way, G.5).
    func serverKeys() -> (pairKeys: [LinkPairKey], acceptsLinkKey: Bool) {
        var pairKeys: [LinkPairKey] = []
        for m in macs where !m.usesLinkKey {
            guard let keyID = m.key_id, let id = m.device_id, let secret = try? peerKey(id).read() else {
                continue
            }
            pairKeys.append(LinkPairKey(id: keyID, secret: secret, deviceID: id))
        }
        return (pairKeys, macs.contains { $0.usesLinkKey })
    }

    /// `Documents/.sc-incoming`: where copies are staged before they land (the Library skips it).
    var incomingRoot: URL { stagingRoot.deletingLastPathComponent() }

    /// Moves a project fetched from another device into the Library.
    func landProject(staged: URL, deviceID: String?, rev: String?) async throws -> LibraryLandResult {
        try await libraryBackend.land(staged: staged.path, deviceID: deviceID, rev: rev)
    }

    /// The Library's projects, id to folder; nil when the Library can't be read.
    func libraryProjects() async -> [String: String]? {
        guard let dirs = try? await libraryBackend.library().items.map(\.dir) else { return nil }
        return await Task.detached {
            var out: [String: String] = [:]
            for dir in dirs {
                if let id = LibraryProjectProvider.projectID(URL(fileURLWithPath: dir)) { out[id] = dir }
            }
            return out
        }.value
    }

    func compare(_ copies: [CopyElsewhere]) async throws -> [OtherCopy?] {
        try await libraryBackend.compare(copies)
    }

    /// Desktop ADR-096: the copy in `dir` replaced its original, which is now at `rev`.
    /// The copy (`id`) may have been renamed while it was being sent.
    func basedOn(_ dir: URL, id: String?, projectID: String, rev: String, editedAt: Int64?) async throws {
        let now = id == nil ? nil : await libraryProjects()?[id ?? ""]
        let name = now.map { URL(fileURLWithPath: $0).lastPathComponent } ?? dir.lastPathComponent
        try await libraryBackend.basedOn(name: name, projectID: projectID, rev: rev, editedAt: editedAt)
    }

    func edit(of dir: URL) async -> ProjectEdit? {
        try? await libraryBackend.edit(name: dir.lastPathComponent)
    }

    /// Remembers a device paired both ways (either side showed the code).
    func savePeer(
        deviceID: String, name: String, model: String, role: String?, key: Data, keyID: String? = nil
    ) {
        do {
            try storePeer(deviceID: deviceID, name: name, model: model, role: role, key: key, keyID: keyID)
        } catch {
            status = .failed("The paired device could not be saved. Try pairing again.")
        }
    }

    /// Saves a paired device's key and row (`keyID`: the pair key's id, desktop ADR-091; `key`
    /// is then the pair's secret), replacing an earlier pairing with it, and gives the listener
    /// the keys it now accepts.
    func storePeer(deviceID: String, name: String, model: String, role: String?, key: Data, keyID: String?)
        throws
    {
        try peerKey(deviceID).set(key)
        let mac = PairedMac(
            mac_id: String(deviceID.prefix(8)).lowercased(), mac_name: name, paired_at: Date(),
            device_id: deviceID, model: model, role: role, key_id: keyID)
        macs = try peers.add(mac).macs
        record(keyID == nil ? "saved peer" : "saved peer with pair key")
        refreshKeys()
    }

    /// Forgets one device: its key and its row. A device paired with a pair key (desktop
    /// ADR-091) is locked out at once: its key leaves the listener and its open connection ends.
    /// One paired the earlier way holds this device's link key, which keeps working while any
    /// such device is paired; when the last one goes the link key is replaced and no longer
    /// accepted, so none of them can connect.
    func forget(_ mac: PairedMac) throws {
        if let id = mac.device_id { try? peerKey(id).delete() }
        var c = peers.load()
        c.macs.removeAll { $0.mac_id == mac.mac_id }
        try peers.save(c)
        macs = c.macs
        record("forgot one")
        if mac.usesLinkKey, !macs.contains(where: \.usesLinkKey) {
            _ = try keys.replace()
            record("link key replaced")
        }
        refreshKeys()
        onForgot?()
    }

    /// A paired device said who it is (desktop ADR-091 update): keeps its new name and model. A
    /// device with a pair key is renamed only by a connection made with that key
    /// (`provenKeyID`), so another paired device cannot relabel it.
    func peerSaid(deviceID: String?, name: String?, model: String?, provenKeyID: String?) {
        guard let deviceID, let mac = macs.first(where: { $0.device_id == deviceID }) else { return }
        if !mac.usesLinkKey, mac.key_id != provenKeyID { return }
        if let c = try? peers.update(deviceID: deviceID, name: name, model: model) {
            macs = c.macs
            record("renamed peer")
        }
    }

    /// Replaces the link key and forgets every device; they all need to pair again.
    func forgetAllMacs() throws {
        endPairing()
        _ = try keys.replace()
        for m in macs { if let id = m.device_id { try? peerKey(id).delete() } }
        macs = try peers.removeAllMacs().macs
        record("forgot-all")
        restart(reason: .user)
        onForgot?()
    }

    // MARK: Listener

    /// Brings the listener in line with the switch, the app state and pairing.
    private func apply() {
        let wanted: LinkServer.Mode?
        if !enabled || !active {
            wanted = nil
        } else if let code = pairingCode {
            wanted = .pairing(secret: code.secret)
        } else {
            wanted = .normal
        }
        let reason: ByeReason = active ? .user : .background
        enqueue { await self.reconcile(wanted, reason: reason) }
    }

    /// Stops the listener and starts it again in the wanted mode (a new key, for example).
    private func restart(reason: ByeReason) {
        enqueue { await self.reconcile(nil, reason: reason) }
        apply()
    }

    private func enqueue(_ op: @escaping @MainActor () async -> Void) {
        let previous = queue
        queue = Task {
            await previous?.value
            await op()
        }
    }

    /// The Bonjour TXT record the listener advertises, or nil when it is stopped (tests).
    func advertisedTXT() async -> [String: String]? {
        await settle()
        return await server?.advertisedTXT()
    }

    /// Gives the running listener the keys it now accepts (after a pairing or a Forget). Its
    /// link key is fixed when it starts, so a listener that must accept a link key it was not
    /// made with (replaced since, then handed to a device paired the earlier way) starts again.
    private func refreshKeys() {
        enqueue { await self.applyKeys() }
    }

    private func applyKeys() async {
        guard let server, serverMode == .normal else { return }
        let accepted = serverKeys()
        if accepted.acceptsLinkKey, let key = try? keys.key(), key != serverLinkKey {
            record("restart for link key")
            restart(reason: .user)
            return
        }
        do {
            try await server.setKeys(pairKeys: accepted.pairKeys, acceptsLinkKey: accepted.acceptsLinkKey)
            record("keys \(accepted.pairKeys.count) \(accepted.acceptsLinkKey ? "+link" : "-link")")
        } catch {
            record("keys failed")
        }
    }

    /// Waits until every queued listener change has finished (tests).
    func settle() async {
        while let q = queue {
            await q.value
            if queue == q { return }
        }
    }

    private func reconcile(_ wanted: LinkServer.Mode?, reason: ByeReason) async {
        if server != nil, serverMode == wanted { return }
        if let old = server {
            server = nil
            serverMode = nil
            port = nil
            await old.stop(reason: reason)
            record("stopped \(reason.rawValue)")
            setConnected(false)
            if !served.items.isEmpty {
                served.removeAll()
                onServedChange?()
            }
        }
        guard let wanted else {
            status = enabled ? .paused : .off
            return
        }
        status = .starting
        let key: Data
        do {
            key = try keys.key()
        } catch {
            status = .failed("The link key could not be read from the Keychain.")
            return
        }
        let device = SCLink.DeviceInfo(
            deviceID: deviceID, deviceName: deviceName,
            model: LinkDeviceDescription.model(),
            app: "simple-capture \(AppModel.appVersion)")
        exportsFolder.ensure()
        let accepted = serverKeys()
        let new = LinkServer(
            provider: projects, exports: DirectoryExportProvider(folder: exportsFolder.url),
            receiver: receiver, capture: MacCaptureLink(session: capture),
            stagingRoot: stagingRoot, device: device,
            configuration: .init(
                mode: wanted, linkKey: key, port: options.port, advertise: options.advertise,
                loopbackOnly: options.loopbackOnly, txt: capture.txt, pairKeys: accepted.pairKeys,
                acceptsLinkKey: accepted.acceptsLinkKey, offersPairKeys: options.usesPairKeys))
        server = new
        serverMode = wanted
        serverLinkKey = key
        let events = new.events
        Task { [weak self] in
            for await e in events {
                guard let self else { return }
                self.handle(e, from: new)
            }
        }
        do {
            let bound = try await new.start()
            guard server === new else { return }
            port = bound
            record(wanted == .normal ? "listening" : "pairing")
            if case .paired = status, wanted == .normal {
            } else {
                status = idleStatus
            }
            if wanted == .normal { warm() }
        } catch {
            guard server === new else { return }
            server = nil
            serverMode = nil
            await new.stop(reason: .user)
            status = .failed(Self.failureText(error))
            record("failed")
        }
    }

    private var idleStatus: Status {
        if let code = pairingCode { return .pairing(macName: code.macName) }
        return .listening
    }

    private func handle(_ event: LinkServerEvent, from source: LinkServer) {
        guard source === server else { return }
        switch event {
        case .listening:
            break
        case .transferProgress(let t):
            servedProgress(t)
        case .transferEnded(let t, let completed):
            servedEnded(t, completed: completed)
        case .connected:
            record("connected")
            setConnected(true)
            if pairingCode == nil { status = .connected }
        case .identified(let peer):
            connectedPeerName = peer.deviceName
            capture.heard(from: peer)
            peerSaid(
                deviceID: peer.deviceID, name: peer.deviceName, model: peer.model, provenKeyID: peer.pairKeyID
            )
        case .disconnected:
            record("disconnected")
            connectedPeerName = nil
            setConnected(false)
            if case .copied = status {
            } else if case .received = status {
            } else if case .paired = status {
            } else {
                status = idleStatus
            }
        case .paired(let macID, let macName):
            record("paired")
            let name = pairingCode?.macName ?? macName
            if let saved = try? peers.add(PairedMac(mac_id: macID, mac_name: name, paired_at: Date())) {
                macs = saved.macs
            }
            endPairing()
            apply()
        case .pairedBothWays(let peer):
            record("paired both ways")
            savePeer(
                deviceID: peer.deviceID,
                name: pairingCode.map { $0.macName.isEmpty ? peer.deviceName : $0.macName }
                    ?? peer.deviceName, model: peer.model, role: peer.role, key: peer.key, keyID: peer.keyID)
            endPairing()
            apply()
            status = .paired(name: peer.deviceName)
        case .pairingFailed(let code):
            record("pairing failed")
            endPairing()
            status = .failed(
                code == "wrong_code"
                    ? "The code didn't match. Show a new code on the other device and try again."
                    : "Pairing didn't finish. Try again with a new code.")
            apply()
        case .markedDone:
            record("done")
        case .received(let kind, let name, let already):
            record(kind == .project ? "received project" : "received export")
            status = .received(name: Self.displayName(name), project: kind == .project, already: already)
            if kind == .project, !already { EngineEventHub.shared.deliver(.libraryChanged) }
        case .failed(let message):
            status = .failed(Self.failureText(message))
        }
    }

    // MARK: Served items (desktop ADR-091)

    /// Bytes of an item another device is copying with this one: one entry per transfer id.
    func servedProgress(_ t: ServedTransfer) {
        let known = served.title(of: t.id)
        guard served.progress(t, title: known ?? Self.servedTitle(t)) else { return }
        if known == nil {
            record("progress \(t.direction.rawValue) \(t.kind.rawValue)")
            if t.direction == .sending, t.kind == .project {
                let provider = provider
                let id = t.id
                let project = t.name
                Task { [weak self] in
                    guard let title = await provider.title(of: project), let self else { return }
                    self.served.retitle(id, title)
                    self.onServedChange?()
                }
            }
        }
        onServedChange?()
    }

    func servedEnded(_ t: ServedTransfer, completed: Bool) {
        guard ServedProgress.isShown(t) else { return }
        served.ended(t.id)
        record("ended \(t.direction.rawValue) \(t.kind.rawValue) \(completed ? "completed" : "stopped")")
        onServedChange?()
    }

    /// The name an item is shown under until a better one is known: a received project's folder
    /// as people read it, a video's file name; a project copied from here is reported by id, so
    /// its Library title is looked up.
    nonisolated static func servedTitle(_ t: ServedTransfer) -> String {
        guard t.kind == .project else { return t.name }
        return t.direction == .receiving ? displayName(t.name) : "Project"
    }

    /// A received item's name as people read it: a project folder `2026-12-01 09.30.00 Walk.sc`
    /// reads "Walk"; an export keeps its file name.
    nonisolated static func displayName(_ name: String) -> String {
        guard name.hasSuffix(".sc") else { return name }
        let stem = String(name.dropLast(3))
        let dated = stem.range(of: #"^\d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.\d{2} "#, options: .regularExpression)
        return dated.map { String(stem[$0.upperBound...]) } ?? stem
    }

    /// Provider activity, on the main actor.
    fileprivate func providerActivity(_ a: ProviderActivity) {
        switch a {
        case .preparing(let title): if connected { status = .preparing(title: title) }
        case .sending(let title): if connected { status = .sending(title: title) }
        case .copied(let title): status = .copied(title: title)
        case .markersChanged: EngineEventHub.shared.deliver(.libraryChanged)
        }
    }

    /// The capture's roles or state changed: the Bonjour TXT `cap` follows the roles, and the
    /// background hold follows the state. A capture that ends in the background gets the usual
    /// grace (a background task) so the Mac can pull it.
    private func captureChanged() {
        let txt = capture.txt
        enqueue { await self.server?.setTXT(txt) }
        let hold = capture.holdsListener
        guard hold != holdForCapture else { return }
        holdForCapture = hold
        record(hold ? "capture hold" : "capture released")
        if !hold, inBackground, active { beginBackgroundGrace() }
    }

    private func setConnected(_ on: Bool) {
        connected = on
        if on {
            if !heldScreenAwake {
                heldScreenAwake = true
                setIdleTimerDisabled(true)
            }
        } else if heldScreenAwake {
            heldScreenAwake = false
            if !keepsScreenAwakeElsewhere() { setIdleTimerDisabled(false) }
        }
    }

    private func endPairing() {
        pairingCode = nil
        pairingTimeout?.cancel()
        pairingTimeout = nil
    }

    private func pairingExpired() {
        guard pairingCode != nil else { return }
        endPairing()
        record("pairing-expired")
        apply()
    }

    /// Hashes new takes ahead of time while Copy to Mac is on, one pass at a time.
    private func warm() {
        guard enabled, active, pairingCode == nil else { return }
        if warming != nil {
            warmAgain = true
            return
        }
        let provider = provider
        warming = Task { [weak self] in
            await provider.warm()
            guard let self else { return }
            self.warming = nil
            if self.warmAgain {
                self.warmAgain = false
                self.warm()
            }
        }
    }

    private func record(_ what: String) {
        log.append(what)
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    private func observe(
        _ name: Notification.Name, _ center: NotificationCenter,
        _ action: @escaping @MainActor (LinkService) -> Void
    ) {
        observers.append(
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    action(self)
                }
            })
    }

    nonisolated static func failureText(_ error: any Error) -> String {
        failureText(String(describing: error))
    }

    nonisolated static func failureText(_ message: String) -> String {
        if message.contains("PolicyDenied") || message.contains("-65570") {
            return
                "simple-capture can't use the local network. You can change this in Settings › Privacy & "
                + "Security › Local Network."
        }
        return "Your Devices could not start. Turn Let Other Devices Copy off and on again."
    }
}

/// Hands provider activity from the provider's actor to the service on the main actor.
private final class ActivitySink {
    weak var target: LinkService?

    nonisolated func send(_ a: ProviderActivity) {
        Task { @MainActor in self.target?.providerActivity(a) }
    }
}

/// A UIKit background task that ends once.
private final class LinkBackgroundTask {
    var id = UIBackgroundTaskIdentifier.invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

// MARK: Text for the screen

extension LinkService.Status {
    var text: String {
        switch self {
        case .off: "Off"
        case .starting: "Starting…"
        case .listening: "Ready. Your paired devices can copy projects and videos with this one."
        case .pairing(let name):
            name.isEmpty
                ? "Waiting for the other device. Keep this screen open."
                : "Waiting for \(name). Keep this screen open."
        case .connected: "Connected."
        case .preparing(let title): "Preparing “\(title)”…"
        case .sending(let title): "Copying “\(title)” to the other device…"
        case .copied(let title): "“\(title)” is on the other device."
        case .received(let name, let project, let already):
            already
                ? "“\(name)” was already here."
                : project
                    ? "“\(name)” arrived. It is in the Library."
                    : "“\(name)” arrived. It is in Exports."
        case .paired(let name): "Paired with \(name). You can now copy either way."
        case .paused: "Paused while simple-capture is in the background."
        case .failed(let message): message
        }
    }

    var symbol: String {
        switch self {
        case .off: "laptopcomputer.slash"
        case .starting, .listening: "antenna.radiowaves.left.and.right"
        case .pairing: "number"
        case .connected, .preparing, .sending: "laptopcomputer.and.arrow.down"
        case .copied, .paired: "checkmark.circle"
        case .received: "tray.and.arrow.down"
        case .paused: "pause.circle"
        case .failed: "exclamationmark.triangle"
        }
    }

    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

extension LinkService {
    /// The app's service. Debug builds accept `-scLinkLoopback <port>` (UI tests): the listener
    /// then uses 127.0.0.1 and that port, never Bonjour, with a test key and no paired Macs;
    /// `-scLinkOn 1` then starts with Copy to Mac on (screenshots).
    static func make(paths: AppPaths, client: EngineClient, router: AppRouter) -> LinkService {
        let launch = LinkLaunchOptions.parse(ProcessInfo.processInfo.arguments)
        let activity = ProjectActivity(router: router)
        let service = LinkService(
            paths: paths, backend: EngineLibraryBackend(client: client), activity: activity,
            options: launch.loopbackPort.map(Options.loopback(port:)) ?? .standard,
            keepsScreenAwakeElsewhere: { activity.holdsScreenAwake })
        let incoming = service.incomingRoot
        Task.detached(priority: .utility) { IncomingCleanup.run(root: incoming) }
        if launch.loopbackPort != nil {
            try? service.resetForTests()
            if launch.startOn { service.setEnabled(true) }
        }
        return service
    }
}

/// The link's debug launch arguments; always empty in release builds.
nonisolated struct LinkLaunchOptions: Equatable, Sendable {
    var loopbackPort: UInt16?
    var startOn = false

    static func parse(_ args: [String]) -> LinkLaunchOptions {
        var out = LinkLaunchOptions()
        #if DEBUG
            func value(_ key: String) -> String? {
                guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
                return args[i + 1]
            }
            out.loopbackPort = value("-scLinkLoopback").flatMap(UInt16.init)
            out.startOn = out.loopbackPort != nil && value("-scLinkOn") == "1"
        #endif
        return out
    }
}
