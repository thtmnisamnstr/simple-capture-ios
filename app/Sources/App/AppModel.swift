import Foundation
import Observation
import UIKit

/// App-wide state: where things live, the one `EngineClient`, the event hub, navigation and the
/// launch sequence. Created once by `SimpleCaptureApp` and passed to every screen.
@Observable
final class AppModel {
    let paths: AppPaths
    let launch: LaunchArguments
    private(set) var client: EngineClient?
    private(set) var startupError: String?
    let router = AppRouter()
    private(set) var lifecycle: AppLifecycle?
    /// Copy to Mac (docs/PLAN.md M9.3); nil when the engine did not start.
    private(set) var link: LinkService?
    /// Screen recordings from the broadcast extension (ADR-058); nil when the engine did not
    /// start.
    private(set) var screenRecordings: ScreenRecordings?
    /// This device as a client of the other paired devices (ADR-061); nil without the link.
    private(set) var deviceLinks: DeviceLinks?
    /// Sends new recordings to a chosen device (ADR-091); nil without the link.
    private(set) var autoSend: AutoSend?
    /// Captions new recordings (ADR-097); nil when the engine did not start.
    private(set) var autoCaptions: AutoCaptions?
    /// Copies through the person's iCloud (ADR-098); nil in a build that isn't signed for it.
    private(set) var cloud: CloudCopies?
    /// The "arrived from another device" notice is showing (ADR-061).
    /// The last thing another device sent, shown until dismissed (the link's own status moves
    /// on as soon as the next connection starts).
    private(set) var receivedNotice: ReceivedNotice?
    private var lastReceivedStatus: LinkService.Status?

    /// The `-scDemo 1` demo project while it is being made (debug builds).
    enum DemoState: Equatable {
        case none
        case making
        case ready(projectDir: String)
        case failed(String)
    }

    private(set) var demo: DemoState = .none
    private var launched = false
    private var hubSubscription: EngineEventSubscription?

    var hub: EngineEventHub { EngineEventHub.shared }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    init(paths: AppPaths = .standard(), launch: LaunchArguments = .current) {
        self.paths = paths
        self.launch = launch
        #if DEBUG
            if launch.storeShots { StoreShotReady.clear() }
            if launch.fresh {
                Self.deleteAllProjects(in: paths.projects)
                // The last export's settings are remembered, so one UI test's would be the next one's.
                try? FileManager.default.removeItem(at: paths.data.appendingPathComponent("export.json"))
            }
            if launch.noAnimations { UIView.setAnimationsEnabled(false) }
        #endif
        do {
            let client = try EngineClient(paths: paths, appVersion: Self.appVersion)
            self.client = client
            lifecycle = AppLifecycle(client: client)
            #if DEBUG
                if let cloud = launch.cloud { Self.resetCloud(on: cloud != "off", dataDir: paths.data) }
            #endif
            cloud = CloudCopies.place(launch: launch, dataDir: paths.data).map {
                CloudCopies(backend: client, place: $0, dataDir: paths.data)
            }
            link = LinkService.make(paths: paths, client: client, router: router)
            deviceLinks = link.map { DeviceLinks(service: $0) }
            let router = self.router
            let autoSend = deviceLinks.map {
                AutoSend(
                    links: $0, outbox: paths.data.appendingPathComponent("link/outbox", isDirectory: true))
            }
            self.autoSend = autoSend
            let captions = AutoCaptions(backend: client)
            self.autoCaptions = captions
            autoSend?.isPaused = { router.isWorking }
            captions.isPaused = { router.isWorking }
            autoSend?.isUnfinished = { router.awaitsCamera($0) || captions.awaits($0) }
            captions.awaitsCamera = { router.awaitsCamera($0) }
            captions.onSettled = { autoSend?.settle() }
            router.onChange = { autoSend?.settle() }
            screenRecordings = ScreenRecordings(
                inbox: BroadcastInbox.live(), backend: EngineRecordingBackend(client: client),
                projectsDir: paths.projects
            ) { summary, request, cameraAdded in
                let camera = cameraAdded ? nil : request?.camera
                Self.recorded(summary.dir, unfinished: camera != nil, captions: captions, autoSend: autoSend)
                router.arrive(dir: summary.dir, camera: camera, message: "Your screen recording is saved.")
            }
        } catch {
            startupError = EngineErrorText.of(error)
        }
    }

    /// Runs once, from `RootView`'s first appearance: the lifecycle observers and audio session
    /// (D.6), the `-scDemo 1` demo project, then the `-scScreen` route (D.3).
    func startLaunch() async {
        guard !launched else { return }
        launched = true
        lifecycle?.start()
        link?.start()
        screenRecordings?.start()
        followForAutoSend()
        autoCaptions?.resume()
        #if DEBUG
            // Before the demo project: `-scScreen editor` opens the newest one.
            if launch.second, let client {
                _ = try? await client.appDecoded(
                    "debug_make_demo", ["title": "Second", "camera": true, "newer": false],
                    as: ProjectSummary.self)
            }
        #endif
        if launch.demo { await ensureDemo() }
        #if DEBUG
            if launch.kept, case .ready(let dir) = demo { try? Self.keepTake(in: dir) }
            if launch.offer, case .ready(let dir) = demo {
                let mac = Handoff.Info(
                    projectID: "demo", folder: "Demo.sc", title: "Demo", deviceID: "demo",
                    deviceName: "Studio Mac")
                handoffOffer = Handoff.Offer(dir: dir, info: mac, other: .newer)
            }
            if launch.cloud == "other", let client, case .ready(let dir) = demo {
                try? await CloudCopies.seedFromAnotherDevice(
                    dir, client: client, folder: Self.cloudStandIn(paths.data))
            }
        #endif
        if let cloud { Task(priority: .utility) { await cloud.start() } }
        await route(to: launch.screen)
        #if DEBUG
            if let script = launch.captureFake, link != nil { router.present(.captureFake(script: script)) }
            // The editor says when its preview is drawn; other screens get a few seconds.
            if launch.storeShots, launch.screen != .editor { StoreShotReady.mark(after: .seconds(3)) }
        #endif
    }

    /// A recording made here was saved in `dir`.
    func recorded(_ dir: String) {
        guard let autoCaptions else { return }
        Self.recorded(dir, unfinished: false, captions: autoCaptions, autoSend: autoSend)
    }

    private static func recorded(
        _ dir: String, unfinished: Bool, captions: AutoCaptions, autoSend: AutoSend?
    ) {
        if captions.recorded(dir) || unfinished {
            autoSend?.recordedUnfinished(dir)
        } else {
            autoSend?.recorded(dir)
        }
    }

    private func followForAutoSend() {
        guard let autoSend else { return }
        autoSend.settle()
        autoSend.resume()
        hubSubscription = hub.subscribe { event in
            if case .libraryChanged = event { autoSend.libraryChanged() }
        }
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(
                named: UIApplication.didBecomeActiveNotification
            ).map({ _ in () }) {
                self?.deviceLinks?.restartBrowsing()
                autoSend.resume()
            }
        }
    }

    /// The Library's engine calls. Without an engine (startup failed) every call fails.
    var libraryBackend: any LibraryBackend {
        if let client {
            EngineLibraryBackend(client: client)
        } else {
            NoEngineLibraryBackend(reason: startupError)
        }
    }

    /// The library, in the engine's order. Empty when the engine did not start.
    func library() async throws -> Library {
        guard client != nil else { return Library(root: paths.projects.path, free_bytes: nil, items: []) }
        return try await libraryBackend.library()
    }

    /// Makes the demo project (`debug_make_demo`) unless a project titled "Demo" exists. Writing
    /// it takes about real time (6 s), so it runs on the `EngineClient` actor, off the main actor.
    /// With `-scDemo store` it makes the store screenshots' Library (`debug_make_store_demo`, its
    /// main project portrait on iPhone) unless its "Quarterly plan" exists.
    func ensureDemo() async {
        #if DEBUG
            guard let client, demo == .none else { return }
            demo = .making
            let title = launch.demoStore ? Self.storeDemoTitle : Self.demoTitle
            do {
                if let existing = try await library().items.first(where: { $0.title == title }) {
                    demo = .ready(projectDir: existing.dir)
                    return
                }
                let item =
                    launch.demoStore
                    ? try await client.appDecoded(
                        "debug_make_store_demo", ["portrait": UIDevice.current.userInterfaceIdiom == .phone],
                        as: ProjectSummary.self)
                    : try await client.appDecoded(
                        "debug_make_demo",
                        [
                            "title": Self.demoTitle, "camera": launch.demoCamera, "newer": launch.demoNewer,
                        ],
                        as: ProjectSummary.self)
                demo = .ready(projectDir: item.dir)
            } catch {
                demo = .failed(EngineErrorText.of(error))
            }
        #endif
    }

    static let demoTitle = "Demo"
    static let storeDemoTitle = "Quarterly plan"

    /// Shows the arrival notice when the link reports a new arrival.
    func noteLinkStatus(_ status: LinkService.Status?) {
        guard status != lastReceivedStatus else { return }
        lastReceivedStatus = status
        // Only a new arrival replaces the notice; the status moving on doesn't hide it.
        if let notice = ReceivedNotice(status) { receivedNotice = notice }
    }

    func dismissReceivedNotice() { receivedNotice = nil }

    /// Continues a project from another device (Handoff, ADR-064).
    func continueHandoff(_ info: Handoff.Info) async {
        guard let link else { return }
        handoffOffer = nil
        let here = try? await libraryBackend.nearest(
            projectID: info.projectID, edited: info.edited, folder: info.folder)
        let plan = Handoff.plan(info, here: here, peers: link.macs)
        if case .open(let dir) = plan {
            handoffOffer = await offer(info, dir: dir)
            router.arrive(
                dir: dir, over: router.editing, message: "\u{201C}\(info.title)\u{201D} is ready to continue."
            )
        } else {
            await bring(info, plan, over: router.editing)
        }
    }

    /// The other device's version of the project open in the editor, waiting for an answer
    /// (desktop ADR-114).
    private(set) var handoffOffer: Handoff.Offer?
    private(set) var takingOffer = false

    private func offer(_ info: Handoff.Info, dir: String) async -> Handoff.Offer? {
        let copy = CopyElsewhere(
            id: info.projectID, name: (dir as NSString).lastPathComponent, edited: info.edited)
        guard let other = try? await libraryBackend.compare([copy]).first ?? nil,
            other == .newer || other == .both
        else { return nil }
        return Handoff.Offer(dir: dir, info: info, other: other)
    }

    /// Copies the offered version here as another project and opens it.
    func takeHandoffOffer() async {
        guard let offer = handoffOffer, let link, !takingOffer else { return }
        takingOffer = true
        defer { takingOffer = false }
        let plan = Handoff.plan(offer.info, here: nil, peers: link.macs)
        if await bring(offer.info, plan, over: offer.dir), handoffOffer == offer { handoffOffer = nil }
    }

    func dropHandoffOffer() { handoffOffer = nil }

    /// The editor on `dir` closed.
    func editorClosed(_ dir: String) {
        if handoffOffer?.dir == dir, !takingOffer { handoffOffer = nil }
    }

    /// Returns whether the project is here now. `over` is the project whose editor asked for it.
    @discardableResult
    private func bring(_ info: Handoff.Info, _ plan: Handoff.Plan, over: String? = nil) async -> Bool {
        guard let link, let links = deviceLinks else { return false }
        switch plan {
        case .open:
            break
        case .pairFirst(let name):
            openedMessage = "Pair \(name) in Your Devices to continue its projects here."
        case .copy(let peer):
            guard link.enabled else {
                openedMessage =
                    "Turn on copying in Your Devices to copy \u{201C}\(info.title)\u{201D} from \(peer.mac_name)."
                return false
            }
            links.startBrowsing()
            defer { links.stopBrowsing() }
            for _ in 0..<20 where links.online(peer) == nil { try? await Task.sleep(for: .milliseconds(500)) }
            do {
                let session = try await links.connect(to: peer)
                await session.reload()
                guard let p = session.projects.first(where: { $0.id == info.projectID }) else {
                    openedMessage = "\u{201C}\(info.title)\u{201D} isn't on \(info.deviceName) any more."
                    links.release(session)
                    return false
                }
                let landed = await session.get(p)
                links.release(session)
                if let landed {
                    router.arrive(
                        dir: landed, over: over, message: "\u{201C}\(info.title)\u{201D} is in your Library.")
                    return true
                } else if case .failed(let why) = session.activity {
                    openedMessage = why
                }
            } catch {
                openedMessage = PeerSession.describe(error)
            }
        }
        return false
    }

    /// A pairing code AirDropped from another device (ADR-063). Pairing lets that device copy
    /// to and from this one, so it waits for a yes: anyone nearby can AirDrop a file.
    private func openPairingCode(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            try? FileManager.default.removeItem(at: url)
        }
        guard link != nil, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        do {
            let name = try LinkService.pairingName(codeText: text)
            pendingPairing = PendingPairing(text: text, name: name ?? "another device")
        } catch {
            openedMessage = "That pairing code can't be used. Show a new code on the other device."
        }
    }

    /// A pairing code waiting for the user's yes.
    private(set) var pendingPairing: PendingPairing?

    func confirmPairing() {
        guard let p = pendingPairing, let link else { return }
        pendingPairing = nil
        do {
            try link.pair(codeText: p.text)
            router.present(.link)
        } catch {
            openedMessage = "That pairing code can't be used. Show a new code on the other device."
        }
    }

    func cancelPairing() { pendingPairing = nil }

    /// What the last opened document did, for the notice (ADR-062).
    private(set) var openedMessage: String?

    func clearOpenedMessage() { openedMessage = nil }

    /// A project or video handed over by AirDrop, Files or the share sheet (ADR-062).
    func openIncoming(_ url: URL) async {
        if ControlRequests.shared.handle(url) { return }
        guard client != nil else { return }
        if url.pathExtension.lowercased() == PairingCodeFile.fileExtension {
            openPairingCode(url)
            return
        }
        let incoming = IncomingDocuments(projects: paths.projects, backend: libraryBackend)
        do {
            switch try await incoming.open(url) {
            case .project(let dir, let already):
                if already {
                    router.arrive(dir: dir, camera: nil, message: "That project is already in your Library.")
                } else {
                    router.arrive(dir: dir, camera: nil, message: "A project arrived in your Library.")
                }
            case .video(let name):
                openedMessage = "\u{201C}\(name)\u{201D} is in Exports."
                if !router.isBusy { router.present(.exports) }
            }
        } catch {
            openedMessage = error.localizedDescription
        }
    }

    #if DEBUG
        private static func keepTake(in dir: String) throws {
            let folder = KeptTake.newFolder(in: dir)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = AddYourselfRecorder.cameraFileName
            try Data([0]).write(to: folder.appendingPathComponent(name))
            let camera = AddTracksTrack(
                kind: .camera, file: name, firstSampleRecNs: 0, frames: 60, dropped: 0)
            let take = TakeSpec(
                camera: camera, t0RecNs: 0, endRecNs: 2_000_000_000, atTlNs: 1_000_000_000)
            try KeptTake(folder: folder, note: .init(take: take, finished: true)).save()
        }

        private static func cloudStandIn(_ dataDir: URL) -> URL {
            dataDir.appendingPathComponent("cloud-stand-in", isDirectory: true)
        }

        private static func resetCloud(on: Bool, dataDir: URL) {
            let folder = cloudStandIn(dataDir)
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            UserDefaults.standard.set(on, forKey: CloudCopies.onKey)
        }

        /// `-scFresh 1`: removes every `.sc` folder and Recently Deleted before the engine opens the projects folder.
        static func deleteAllProjects(in projects: URL) {
            let fm = FileManager.default
            let entries = (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
            for url in entries where url.pathExtension == "sc" || url.lastPathComponent == ".recently-deleted"
            {
                try? fm.removeItem(at: url)
            }
        }
    #endif

    /// The newest project that can be opened (readable and not a take still being written).
    func newestProjectDir() async -> String? {
        guard let items = try? await library().items else { return nil }
        return LibraryOrder.newestFirst(items).first { LibraryActions.canEdit($0) }?.dir
    }

    private func route(to screen: LaunchArguments.Screen?) async {
        guard let screen else { return }
        switch screen {
        case .library:
            router.showLibrary()
        case .record:
            router.present(.record)
        case .editor:
            if let dir = await newestProjectDir() { router.openEditor(dir) }
        case .export:
            if let dir = await newestProjectDir() { router.present(.export(projectDir: dir)) }
        case .import:
            router.present(.importer)
        case .addYourself:
            if let dir = await newestProjectDir() { router.present(.addYourself(projectDir: dir)) }
        case .addYourselfArrival:
            if let dir = await newestProjectDir() {
                router.arrive(dir: dir, camera: .front, message: "Screen recording saved")
            }
        case .settings:
            router.present(.settings)
        case .link:
            router.present(.link)
        case .exports:
            router.present(.exports)
        case .cloud:
            if cloud != nil { router.present(.cloud(projectDir: nil)) }
        case .lab:
            #if DEBUG
                router.present(.lab)
            #endif
        }
    }
}

/// A project or video that arrived from another device.
nonisolated struct ReceivedNotice: Equatable, Sendable {
    var name: String
    var project: Bool

    init(name: String, project: Bool) {
        self.name = name
        self.project = project
    }

    /// The notice for a link status that reports a new arrival.
    init?(_ status: LinkService.Status?) {
        guard case .received(let name, let project, let already)? = status, !already else { return nil }
        self.init(name: name, project: project)
    }
}

/// A pairing code opened from a file, waiting for the user's yes.
nonisolated struct PendingPairing: Equatable, Sendable {
    var text: String
    var name: String
}
