import Foundation
import Observation
import UIKit

/// The app's side of screen recording (ADR-058): watches the App Group for the extension's
/// recording, shows when one is running, and turns finished ones into projects, then opens the
/// editor (or, for Screen + Camera without a live camera, Add Yourself with the chosen camera).
@Observable
final class ScreenRecordings {
    /// The recording in progress, if any.
    private(set) var live: BroadcastInbox.Entry?
    /// 0...1 while a recording is being saved as a project.
    private(set) var saving: Double?
    private(set) var failure: String?

    let inbox: BroadcastInbox?
    private let backend: (any RecordingBackend)?
    private let projectsDir: URL
    private let isActive: () -> Bool
    private let now: () -> Date
    private let onImported: (RecordingSummary, BroadcastRequest?, _ cameraAdded: Bool) -> Void
    /// The Record screen's camera, until a screen recording starts with it.
    var liveCamera: LiveScreenCamera?
    /// Each recording's own camera, by broadcast id, until the recording is saved or deleted.
    private(set) var cameras: [String: LiveScreenCamera] = [:]
    private var importing = false
    /// The app left the screen during the import that runs now.
    private var leftMeanwhile = false
    /// Recordings whose import failed: when, and how many times in a row.
    private var failed: [String: (at: Date, times: Int)] = [:]
    /// Recordings whose files aren't a movie, for as long as the app runs.
    private var unreadable: Set<String> = []
    private var poll: Task<Void, Never>?
    private var activations: Task<Void, Never>?
    private var departures: Task<Void, Never>?
    private var observing = false

    init(
        inbox: BroadcastInbox?, backend: (any RecordingBackend)?, projectsDir: URL,
        isActive: @escaping () -> Bool = { UIApplication.shared.applicationState == .active },
        now: @escaping () -> Date = { Date() },
        onImported: @escaping (RecordingSummary, BroadcastRequest?, Bool) -> Void
    ) {
        self.inbox = inbox
        self.backend = backend
        self.projectsDir = projectsDir
        self.isActive = isActive
        self.now = now
        self.onImported = onImported
    }

    var isAvailable: Bool { inbox != nil && backend != nil }

    /// A recording with a live camera is running, or its first import is still to come.
    var cameraInUse: Bool {
        cameras.keys.contains { failed[$0] == nil && !unreadable.contains($0) }
    }

    /// Starts watching: Darwin notifications from the extension, and a slow poll while the app
    /// is active (a notification can arrive while the app is suspended).
    func start() {
        guard let inbox, !observing else { return }
        observing = true
        try? FileManager.default.createDirectory(at: inbox.root, withIntermediateDirectories: true)
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let me = Unmanaged.passUnretained(self).toOpaque()
        for name in [BroadcastShared.startedNotification, BroadcastShared.finishedNotification] {
            CFNotificationCenterAddObserver(
                center, me,
                { _, observer, _, _, _ in
                    guard let observer else { return }
                    let model = Unmanaged<ScreenRecordings>.fromOpaque(observer).takeUnretainedValue()
                    Task { @MainActor in await model.refresh() }
                }, name as CFString, nil, .deliverImmediately)
        }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                let fast = self?.live != nil
                try? await Task.sleep(for: .seconds(fast ? 1 : 3))
            }
        }
        activations = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(
                named: UIApplication.didBecomeActiveNotification)
            {
                await self?.becameActive()
            }
        }
        departures = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(
                named: UIApplication.didEnterBackgroundNotification)
            {
                self?.leftScreen()
            }
        }
    }

    func leftScreen() { leftMeanwhile = true }

    /// The user may have freed space meanwhile, so failed recordings don't wait for their turn.
    func becameActive() async {
        for id in failed.keys { failed[id]?.times = 1 }
        await refresh()
    }

    /// How long a recording that failed `times` in a row waits: each try reads all of it again.
    static func pause(afterFailures times: Int) -> TimeInterval {
        times < 2 ? 0 : min(15 * pow(2, Double(times)), 600)
    }

    /// Writes what the next recording should be; the extension reads it when it starts.
    func request(_ r: BroadcastRequest) {
        try? inbox?.writeRequest(r)
        failure = nil
    }

    func clearFailure() { failure = nil }

    /// Re-reads the inbox; attaches the live camera to a recording that started, stops it when
    /// the recording ended, and imports finished recordings while the app is in front.
    func refresh() async {
        guard let inbox else { return }
        let now = self.now()
        let wasLive = live != nil
        live = inbox.live(now: now)
        if let started = live?.manifest.startedAt, !wasLive {
            LiveActivities.shared.recordingStarted(at: started)
        } else if live == nil, wasLive || isActive() {
            LiveActivities.shared.recordingEnded()
        }
        await followLiveCamera(inbox, now: now)
        for e in inbox.empty(now: now) {
            if e.manifest.state == .failed, let why = e.manifest.error { failure = why }
            await delete(e)
        }
        guard !importing, isActive() else { return }
        let ready = inbox.ready(now: now).filter { e in
            if unreadable.contains(e.manifest.id) { return false }
            guard let f = failed[e.manifest.id] else { return true }
            return now.timeIntervalSince(f.at) >= Self.pause(afterFailures: f.times)
        }
        func lastFailure(_ e: BroadcastInbox.Entry) -> Date { failed[e.manifest.id]?.at ?? .distantPast }
        guard let next = ready.min(by: { lastFailure($0) < lastFailure($1) }) else { return }
        await importRecording(next)
    }

    private func delete(_ entry: BroadcastInbox.Entry) async {
        inbox?.remove(entry)
        failed[entry.manifest.id] = nil
        await cameras.removeValue(forKey: entry.manifest.id)?.cancel()
    }

    /// Ties the camera to the screen recording it was started for, and turns it off as soon as
    /// that recording ends, whichever app is in front.
    private func followLiveCamera(_ inbox: BroadcastInbox, now: Date) async {
        if let cam = liveCamera, let live, let t0 = live.manifest.t0HostNs {
            liveCamera = nil
            if live.manifest.request?.liveCamera == false {
                await cam.cancel()
            } else {
                cam.attach(broadcastID: live.manifest.id, t0HostNs: t0)
                cameras[live.manifest.id] = cam
            }
        }
        guard cameras.values.contains(where: \.running) else { return }
        for e in inbox.ready(now: now) {
            guard let cam = cameras[e.manifest.id], cam.running else { continue }
            // Without the camera's Picture in Picture iOS may suspend the app before its file is closed.
            let hold = BackgroundTask()
            _ = await cam.finish()
            hold.end()
        }
    }

    private func importRecording(_ entry: BroadcastInbox.Entry) async {
        guard let inbox, let backend else { return }
        importing = true
        leftMeanwhile = false
        saving = 0
        ScreenAwake.shared.set("screen-recording", true)
        defer {
            importing = false
            saving = nil
            ScreenAwake.shared.set("screen-recording", false)
        }
        let id = entry.manifest.id
        let camera = await cameras[id]?.finish()
        let importer = BroadcastImporter(
            entry: entry, inbox: inbox, backend: backend, projectsDir: projectsDir, screen: Self.screenInfo(),
            camera: camera)
        do {
            let summary = try await importer.run { [weak self] phase in
                Task { @MainActor in
                    if case .preparing(let p) = phase { self?.saving = p }
                }
            }
            if failed[id] != nil { failure = nil }
            await delete(entry)
            onImported(summary, entry.manifest.request, camera != nil)
        } catch {
            // iOS stops the decoder and the encoder of an app that leaves the screen, and the error
            // may come only when it is back.
            guard isActive(), !leftMeanwhile else { return }
            failure = EngineErrorText.of(error)
            switch error as? ImportError {
            case .noVideo: await delete(entry)
            case .unreadable: unreadable.insert(id)
            default: failed[id] = (now(), (failed[id]?.times ?? 0) + 1)
            }
        }
    }

    static func screenInfo() -> ScreenInfo {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let bounds = scene?.screen.bounds.size ?? CGSize(width: 390, height: 844)
        let scale = Double(scene?.screen.scale ?? 3)
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        return ScreenInfo(
            name: pad ? "iPad screen" : "iPhone screen", scale: scale,
            portraitSizePt: CGSize(
                width: min(bounds.width, bounds.height), height: max(bounds.width, bounds.height)))
    }
}
