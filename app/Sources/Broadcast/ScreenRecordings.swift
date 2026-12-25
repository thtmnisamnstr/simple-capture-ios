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
    private let onImported: (RecordingSummary, BroadcastRequest?, _ cameraAdded: Bool) -> Void
    /// The camera the Record screen records live during a Screen + Camera recording.
    var liveCamera: LiveScreenCamera?
    private var importing = false
    /// Recordings whose last import failed: the others go first.
    private var failed: Set<String> = []
    /// Recordings whose picture can't be read, for as long as the app runs.
    private var unreadable: Set<String> = []
    private var poll: Task<Void, Never>?
    private var observing = false

    init(
        inbox: BroadcastInbox?, backend: (any RecordingBackend)?, projectsDir: URL,
        isActive: @escaping () -> Bool = { UIApplication.shared.applicationState == .active },
        onImported: @escaping (RecordingSummary, BroadcastRequest?, Bool) -> Void
    ) {
        self.inbox = inbox
        self.backend = backend
        self.projectsDir = projectsDir
        self.isActive = isActive
        self.onImported = onImported
    }

    var isAvailable: Bool { inbox != nil && backend != nil }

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
        let now = Date()
        let wasLive = live != nil
        live = inbox.live(now: now)
        if let started = live?.manifest.startedAt, !wasLive {
            LiveActivities.shared.recordingStarted(at: started)
        } else if live == nil, wasLive || isActive() {
            LiveActivities.shared.recordingEnded()
        }
        await followLiveCamera(inbox, now: now)
        for e in inbox.empty(now: now) {
            if let cam = liveCamera, cam.broadcastID == e.manifest.id {
                liveCamera = nil
                await cam.cancel()
            }
            if e.manifest.state == .failed, let why = e.manifest.error { failure = why }
            inbox.remove(e)
        }
        guard !importing, isActive() else { return }
        let ready = inbox.ready(now: now).filter { !unreadable.contains($0.manifest.id) }
        guard let next = ready.first(where: { !failed.contains($0.manifest.id) }) ?? ready.first else {
            return
        }
        await importRecording(next)
    }

    /// Ties the camera to the screen recording it was started for, and turns it off as soon as
    /// that recording ends, whichever app is in front.
    private func followLiveCamera(_ inbox: BroadcastInbox, now: Date) async {
        guard let cam = liveCamera else { return }
        if cam.broadcastID == nil {
            guard let live, let t0 = live.manifest.t0HostNs else { return }
            if live.manifest.request?.liveCamera == false {
                liveCamera = nil
                await cam.cancel()
            } else {
                cam.attach(broadcastID: live.manifest.id, t0HostNs: t0)
            }
            return
        }
        guard inbox.ready(now: now).contains(where: { $0.manifest.id == cam.broadcastID }) else { return }
        // Without the camera's Picture in Picture iOS may suspend the app before its file is closed.
        let hold = BackgroundTask()
        _ = await cam.finish()
        hold.end()
    }

    private func importRecording(_ entry: BroadcastInbox.Entry) async {
        guard let inbox, let backend else { return }
        importing = true
        saving = 0
        defer {
            importing = false
            saving = nil
        }
        let id = entry.manifest.id
        let live = liveCamera?.broadcastID == id ? liveCamera : nil
        let camera = await live?.finish()
        let importer = BroadcastImporter(
            entry: entry, inbox: inbox, backend: backend, projectsDir: projectsDir, screen: Self.screenInfo(),
            camera: camera)
        do {
            let summary = try await importer.run { [weak self] phase in
                Task { @MainActor in
                    if case .preparing(let p) = phase { self?.saving = p }
                }
            }
            if let live {
                if liveCamera === live { liveCamera = nil }
                await live.cancel()
            }
            onImported(summary, entry.manifest.request, camera != nil)
        } catch {
            failure = EngineErrorText.of(error)
            failed.insert(id)
            switch error as? ImportError {
            case .noVideo: inbox.remove(entry)
            case .unreadable: unreadable.insert(id)
            default: break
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
