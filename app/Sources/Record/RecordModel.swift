import CoreVideo
import Foundation
import Observation

/// The Record screen's state machine (docs/PLAN.md D.6, D.7, D.8, M2.6).
///
/// checking → (explain camera → explain microphone →) preparing → ready → starting → recording
/// ⇄ paused → finishing → done (`onDone(dir)`), or `stopped` when the recorder stopped by itself
/// (interruption, heat, storage) so the message is read first. `denied` and `failed` end in
/// Close (`onDone(nil)`).
///
/// The recorder's own state is the truth during a take: its events only prompt `sync()`, which
/// reads `Recorder.state`, so the order events reach the main actor does not matter.
@Observable
final class RecordModel {
    enum Phase: Equatable {
        case checking
        case explain(CapturePermissionKind)
        case denied(CapturePermissionKind)
        case preparing
        case ready
        case starting
        case recording
        case paused
        case finishing
        /// The take was stopped automatically and saved; `message` says why.
        case stopped(dir: String, message: String)
        case done
        case failed(String)
    }

    static let lowSpaceRefusalPrefix = "Not enough storage to record."
    static let tooHotRefusal = "Your device is too hot to record. Let it cool down, then try again."
    static let microphoneDeniedNotice =
        "Microphone access is off, so takes have no sound. You can change this in Settings."

    private(set) var phase: Phase = .checking
    private(set) var mode: CameraCaptureSource.Mode
    private(set) var microphoneOn: Bool
    private(set) var microphoneDenied = false
    /// Frames per second of the next take (Settings; not changed on this screen).
    let fps: Int
    /// Seconds counted down before a take starts (Settings; 0 = start at once).
    let countdownSeconds: Int
    /// The countdown showing now; tapping Record again cancels it.
    private(set) var countdown: Int?
    private var countdownRun = 0
    /// The microphone choice saved as the default: changed only by the microphone button, never
    /// by a refusal.
    private var microphoneWanted: Bool
    /// How long the take plays so far: frozen while paused.
    private(set) var elapsedNs: Int64 = 0
    /// The clips of the running take.
    private(set) var clips = TakeClips()
    /// The speed of the next clip.
    private(set) var speed = TakeSpeed.normal
    private(set) var limit: TakeLimit
    /// Each clip's last frame, outlined, to line up the next one.
    private(set) var lineUps: [Data?] = []
    var linesUp = true
    let camera = CameraPanelModel()
    /// Microphone level, 0…1.
    private(set) var level: Double = 0
    /// Thermal warning while recording continues.
    private(set) var warning: String?
    /// A refusal or hint shown over the ready screen.
    private(set) var notice: String?
    /// The running source the preview shows; replaced when the mode or microphone changes.
    private(set) var source: (any CaptureSource)?
    /// Bumped whenever `source` changes, so preview views rebuild.
    private(set) var sourceGeneration = 0

    let feed = PreviewFeed()
    let services: RecordServices
    private let onDone: (String?) -> Void
    private(set) var recorder: Recorder?
    private var ticker: Task<Void, Never>?
    private var finishTask: Task<Void, Never>?
    private var completed = false
    private var autostarted = false

    init(services: RecordServices, onDone: @escaping (String?) -> Void) {
        self.services = services
        self.onDone = onDone
        let d = services.defaults
        let fallback: CameraCaptureSource.Mode = services.multiCamSupported ? .both : .back
        self.mode = Self.modes(multiCam: services.multiCamSupported).contains(d.mode) ? d.mode : fallback
        self.microphoneOn = d.microphone
        self.microphoneWanted = d.microphone
        self.fps = d.fps
        self.countdownSeconds = d.countdown
        self.limit = d.limit
        camera.steadiness = d.steadiness
        camera.setScreenBright = services.setScreenBright
    }

    static func modes(multiCam: Bool) -> [CameraCaptureSource.Mode] {
        multiCam ? [.both, .back, .front] : [.back, .front]
    }

    var availableModes: [CameraCaptureSource.Mode] {
        Self.modes(multiCam: services.multiCamSupported)
    }

    /// A take exists and is not finished yet: Close is hidden and settings are fixed.
    var isTakeActive: Bool {
        switch phase {
        case .starting, .recording, .paused, .finishing: true
        default: false
        }
    }

    var isPaused: Bool { phase == .paused }

    /// The clips are as long as the limit: stop, or delete one.
    var isFull: Bool { isPaused && clips.isFull }

    /// The picture to line the next clip up with.
    var lineUp: Data? { isPaused && linesUp ? lineUps.last ?? nil : nil }

    // MARK: Appear and permissions

    func appear() async {
        guard phase == .checking else { return }
        if services.backend == nil {
            phase = .failed(services.startupError ?? "The recording engine could not start.")
            return
        }
        await checkPermissions()
    }

    /// Explainers come before the system prompts; the camera is required, the microphone is not.
    private func checkPermissions() async {
        switch services.permissionStatus(.camera) {
        case .notDetermined:
            phase = .explain(.camera)
            return
        case .denied:
            phase = .denied(.camera)
            return
        case .granted:
            break
        }
        if microphoneOn {
            switch services.permissionStatus(.microphone) {
            case .notDetermined:
                phase = .explain(.microphone)
                return
            case .denied:
                microphoneDenied = true
                microphoneOn = false
            case .granted:
                break
            }
        }
        await prepare()
    }

    /// "Continue" on an explainer: the system prompt, then the next step.
    func continuePermission() async {
        guard case .explain(let kind) = phase else { return }
        let granted = await services.requestPermission(kind)
        switch (kind, granted) {
        case (.camera, false):
            phase = .denied(.camera)
            return
        case (.microphone, false):
            microphoneDenied = true
            microphoneOn = false
        default:
            break
        }
        await checkPermissions()
    }

    func openSettings() {
        services.openSettings()
    }

    // MARK: Preview

    private func prepare() async {
        phase = .preparing
        await teardownSource()
        if microphoneOn {
            do {
                try services.audioSession.begin()
            } catch {
                notice = "The microphone could not be set up: \(error.localizedDescription)"
            }
        }
        let src = services.makeSource(
            .init(mode: mode, microphone: microphoneOn, fps: fps, allLenses: true))
        do {
            _ = try await src.prepare()
            try await src.start(sink: feed, queue: feed.queue)
        } catch {
            await src.stop()
            phase = .failed("The camera could not start: \(error.localizedDescription)")
            return
        }
        await camera.connect(src.controls)
        await src.controls?.setFrameRate(speed.frameRate(for: fps))
        source = src
        sourceGeneration += 1
        phase = .ready
        startTicker()
        if services.autostart, !autostarted {
            autostarted = true
            await record()
        }
    }

    private func teardownSource() async {
        guard let src = source else { return }
        source = nil
        sourceGeneration += 1
        feed.resetLevel()
        await camera.disconnect()
        if let camera = src as? CameraCaptureSource {
            await camera.endSession()
        } else {
            await src.stop()
        }
    }

    func setMode(_ m: CameraCaptureSource.Mode) async {
        guard phase == .ready, m != mode, availableModes.contains(m) else { return }
        mode = m
        notice = nil
        rememberChoices()
        await prepare()
    }

    func setMicrophone(_ on: Bool) async {
        guard phase == .ready, on != microphoneOn else { return }
        notice = nil
        microphoneWanted = on
        rememberChoices()
        if !on {
            microphoneOn = false
            await prepare()
            return
        }
        switch services.permissionStatus(.microphone) {
        case .denied:
            microphoneDenied = true
            notice = Self.microphoneDeniedNotice
        case .notDetermined:
            microphoneOn = true
            await teardownSource()
            phase = .explain(.microphone)
        case .granted:
            microphoneDenied = false
            microphoneOn = true
            await prepare()
        }
    }

    /// The user's own camera and microphone choices become the Settings defaults, as the
    /// desktop's recording panel saves its choices. A microphone turned off by a refusal is
    /// not a choice and is not saved.
    private func rememberChoices() {
        services.saveDefaults(
            RecordingDefaults(
                mode: mode, microphone: microphoneWanted, fps: fps, countdown: countdownSeconds,
                limit: limit, steadiness: camera.steadiness))
    }

    // MARK: Clips

    private var betweenClips: Bool { phase == .ready || phase == .paused }

    func setSpeed(_ s: TakeSpeed) async {
        guard betweenClips, s != speed else { return }
        speed = s
        recorder?.setSpeed(s.speed)
        await source?.controls?.setFrameRate(s.frameRate(for: fps))
    }

    func setLimit(_ l: TakeLimit) {
        guard phase == .ready, l != limit else { return }
        limit = l
        rememberChoices()
    }

    func setSteadiness(_ s: Steadiness) async {
        guard phase == .ready else { return }
        await camera.setSteadiness(s)
        rememberChoices()
    }

    /// Takes the last clip off the take. Without another one there is no take left.
    func deleteLastClip() async {
        guard phase == .paused, let r = recorder else { return }
        if clips.clips.count <= 1 {
            await discard()
            return
        }
        r.removeLastClip()
        lineUps = Array(lineUps.prefix(r.clips.clips.count))
        sync()
        elapsedNs = r.elapsedNs
        Announce.say("Clip deleted. \(Self.spokenElapsed(elapsedNs)) left.")
    }

    /// Outlines the clip that just ended, once its last frame is here: a steadied camera hands
    /// frames over late.
    private func outlineLastClip() {
        guard let r = recorder else { return }
        let index = r.clips.clips.count - 1
        guard index >= 0, lineUps.count <= index else { return }
        lineUps += Array(repeating: nil, count: index + 1 - lineUps.count)
        let wait: Duration = camera.appliedSteadiness == .strong ? .milliseconds(900) : .milliseconds(120)
        Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let frame = r.lastFrame else { return }
            let box = FrameBox(frame: frame)
            let picture = await Task.detached { LineUpPicture.make(from: box.frame) }.value
            guard let self, self.recorder === r, self.lineUps.indices.contains(index) else { return }
            self.lineUps[index] = picture
        }
    }

    private nonisolated struct FrameBox: @unchecked Sendable {
        let frame: CVPixelBuffer
    }

    // MARK: Take

    func record() async {
        guard phase == .ready, source != nil, services.backend != nil else { return }
        if countdown != nil {
            countdown = nil
            return
        }
        if countdownSeconds > 0 {
            countdown = countdownSeconds
            countdownRun += 1
            let run = countdownRun
            while let left = countdown, left > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard run == countdownRun else { return }
                guard countdown != nil, phase == .ready else {
                    countdown = nil
                    return
                }
                countdown = left - 1
            }
            countdown = nil
            guard phase == .ready else { return }
        }
        guard let src = source, let backend = services.backend else { return }
        notice = nil
        warning = nil
        if let free = services.freeBytes(), free < Recorder.minimumFreeBytes {
            notice = Self.lowSpaceRefusal(freeBytes: free)
            return
        }
        if services.thermalState() == .critical {
            notice = Self.tooHotRefusal
            return
        }
        phase = .starting
        services.orientation.lock()
        services.setIdleTimerDisabled(true)
        await src.stop()
        let r = Recorder(source: src, backend: backend, environment: services.recorderEnvironment)
        r.setTap(feed)
        r.setSpeed(speed.speed)
        r.setLimit(limit.ns)
        clips = TakeClips()
        lineUps = []
        r.setEventHandler { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        recorder = r
        elapsedNs = 0
        do {
            try await r.start()
            sync()
        } catch {
            endTakeChrome()
            if case .failed(let text) = r.state {
                phase = .failed(text)
            } else {
                phase = .failed("Recording could not start: \(EngineErrorText.of(error))")
            }
        }
    }

    func togglePause() {
        guard let r = recorder else { return }
        switch phase {
        case .recording: r.pause()
        case .paused: r.resume()
        default: return
        }
        sync()
    }

    /// Stops and saves the take, then hands it to the editor.
    func stop() async {
        guard isTakeActive, phase != .starting else { return }
        await finishTake()
    }

    private var discarding = false

    /// The Mac's Discard: stops and deletes this take, and the camera preview comes back.
    func discard() async {
        guard isTakeActive, phase != .starting, finishTask == nil, let r = recorder else { return }
        phase = .finishing
        // The recorder reports finishing while it stops; that must not save the take.
        discarding = true
        defer { discarding = false }
        do {
            try await r.discard()
        } catch {
            notice = "The take could not be deleted: \(EngineErrorText.of(error))"
        }
        recorder = nil
        elapsedNs = 0
        warning = nil
        clips = TakeClips()
        lineUps = []
        endTakeChrome()
        await prepare()
    }

    /// The Mac's Restart: throws this take away and records again.
    func restart() async {
        await discard()
        guard phase == .ready else { return }
        await record()
    }

    /// The scene went to the background (D.6): stop and finalize the take now.
    func sceneEnteredBackground() {
        countdown = nil
        guard isTakeActive, finishTask == nil else { return }
        let end = services.beginBackgroundTask()
        finishTask = Task {
            await self.runFinish()
            end()
        }
    }

    /// After an automatic stop: open the saved take.
    func openStoppedTake() {
        guard case .stopped(let dir, _) = phase else { return }
        complete(dir)
    }

    /// Close without a take (Close, or after a failure).
    func close() async {
        guard !isTakeActive, !completed else { return }
        if case .stopped(let dir, _) = phase {
            complete(dir)
            return
        }
        completed = true
        await teardown()
        onDone(nil)
    }

    /// "Try Again" after a failure.
    func retry() async {
        guard case .failed = phase, services.backend != nil else { return }
        recorder = nil
        finishTask = nil
        notice = nil
        await checkPermissions()
    }

    /// The screen went away: a take still running is saved (it would be recovered otherwise).
    func disappear() async {
        if isTakeActive { await finishTake() }
        await teardown()
    }

    private func handle(_ event: Recorder.Event) {
        if case .warning(let text) = event { warning = text }
        sync()
    }

    /// Brings `phase` in line with the recorder.
    private func sync() {
        guard let r = recorder, !discarding else { return }
        let now = r.clips
        if clips != now { clips = now }
        switch r.state {
        case .recording:
            if phase == .starting || phase == .paused { phase = .recording }
        case .paused:
            if phase == .recording || phase == .starting {
                phase = .paused
                elapsedNs = r.elapsedNs
                outlineLastClip()
                if clips.isFull { Announce.say(limit.reached) }
            }
        case .finishing, .done:
            if isTakeActive, finishTask == nil {
                finishTask = Task { await self.runFinish() }
            }
        case .failed(let text):
            if isTakeActive, phase != .starting, finishTask == nil {
                endTakeChrome()
                phase = .failed(text)
            }
        case .idle, .starting:
            break
        }
    }

    private func finishTake() async {
        if finishTask == nil {
            finishTask = Task { await self.runFinish() }
        }
        await finishTask?.value
    }

    private func runFinish() async {
        guard let r = recorder else { return }
        phase = .finishing
        do {
            let summary = try await r.stop()
            services.recorded(summary.dir)
            elapsedNs = r.elapsedNs
            endTakeChrome()
            if let message = r.stopMessage {
                phase = .stopped(dir: summary.dir, message: message)
            } else {
                complete(summary.dir)
            }
        } catch {
            endTakeChrome()
            var text: String
            if case .failed(let t) = r.state { text = t } else { text = EngineErrorText.of(error) }
            if r.projectDir != nil {
                if !text.hasSuffix(".") { text += "." }
                text += " The take will be recovered the next time simple-capture opens."
            }
            phase = .failed(text)
        }
    }

    private func endTakeChrome() {
        services.orientation.unlock()
        services.setIdleTimerDisabled(false)
    }

    private func complete(_ dir: String) {
        guard !completed else { return }
        completed = true
        phase = .done
        Task {
            await teardown()
        }
        onDone(dir)
    }

    private func teardown() async {
        ticker?.cancel()
        ticker = nil
        await teardownSource()
        services.audioSession.end()
        endTakeChrome()
    }

    // MARK: Elapsed time and level

    private func startTicker() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func tick() {
        level = microphoneOn ? feed.level : 0
        if let r = recorder, phase == .recording || phase == .paused {
            elapsedNs = r.elapsedNs
            sync()
        }
    }

    static func lowSpaceRefusal(freeBytes: Int64) -> String {
        let free = ByteCountFormatter.string(fromByteCount: max(freeBytes, 0), countStyle: .file)
        return "\(lowSpaceRefusalPrefix) At least 500 MB must be free; \(free) is free now."
    }

    /// "m:ss", or "h:mm:ss" from an hour (the desktop's `formatElapsed`).
    static func formatElapsed(_ ns: Int64) -> String {
        let total = max(0, ns / 1_000_000_000)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        let ss = s < 10 ? "0\(s)" : "\(s)"
        if h > 0 {
            let mm = m < 10 ? "0\(m)" : "\(m)"
            return "\(h):\(mm):\(ss)"
        }
        return "\(m):\(ss)"
    }

    /// Spoken form of the elapsed time ("1 minute, 5 seconds").
    static func spokenElapsed(_ ns: Int64) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.hour, .minute, .second]
        f.unitsStyle = .full
        f.zeroFormattingBehavior = .dropLeading
        return f.string(from: TimeInterval(max(0, ns / 1_000_000_000))) ?? "0 seconds"
    }
}
