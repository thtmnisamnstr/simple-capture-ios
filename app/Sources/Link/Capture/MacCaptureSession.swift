import Foundation
import Observation
import SCLink
import SCLinkProtocol

/// The link's capture error (`error{code, message}` on the wire); the app's own `CaptureError`
/// is the recorder's.
typealias LinkCaptureError = SCLink.CaptureError

/// What "Record for this Mac" offers: the microphone, a camera, or both.
nonisolated struct CaptureOfferRoles: Equatable, Sendable {
    var mic: Bool
    /// nil: no camera.
    var camera: CaptureLens?

    var isEmpty: Bool { !mic && camera == nil }
    /// Bonjour TXT `cap` (`m`, `c` or `mc`).
    var txt: String? { CaptureRoles(mic: mic, camera: camera != nil).txt }
}

/// What a capture for a Mac needs from the device, behind closures so the state machine is
/// tested with synthetic sources, a fake audio session and an injected clock.
struct MacCaptureEnvironment {
    /// A source for one take: camera `lens` with its microphone, or the microphone alone (nil).
    /// The camera (nil: none), with the microphone when it was chosen on this device.
    var makeSource: (_ lens: CaptureLens?, _ microphone: Bool) -> any CaptureSource
    var audioSession: any RecordAudioSessionControlling
    var recorderEnvironment: RecorderEnvironment
    /// This phone, for `capture.json` `device`.
    var device: CaptureDevice
    /// The phone's host clock (mach time), at which `cap_sync` models are applied.
    var hostNs: () -> Int64 = { HostTime.nowNs() }
    /// Wall time, for the `mac_lost` timer and the 7-day rule.
    var now: () -> Date = { Date() }
    /// Without any word from the Mac for this long, a capture stops as `mac_lost` (owner
    /// decision 6).
    var macLostAfter: TimeInterval = 600
    /// How often the `mac_lost` timer looks.
    var watchdogEvery: Duration = .seconds(10)
    /// Keeps the screen awake (`ScreenAwake` holder `capture`).
    var setScreenAwake: (Bool) -> Void = { ScreenAwake.shared.set("capture", $0) }

    /// The cameras and microphone on a device; synthetic sources and no audio session in the
    /// simulator (and with `-scSyntheticCamera 1`).
    static func live(device: CaptureDevice, synthetic: Bool = RecordLaunchOptions.current.synthetic)
        -> MacCaptureEnvironment
    {
        MacCaptureEnvironment(
            makeSource: { lens, microphone in
                if synthetic { return syntheticSource(camera: lens != nil, microphone: microphone) }
                guard let lens else { return MicCaptureSource() }
                return CameraCaptureSource(
                    options: CameraCaptureSource.Options(
                        mode: lens == .back ? .back : .front, microphone: microphone))
            },
            audioSession: synthetic ? NoAudioSession() : RecordAudioSession(),
            recorderEnvironment: .live, device: device)
    }

    /// Generated frames and tone, small enough for the simulator's software encoder.
    static func syntheticSource(camera: Bool, microphone: Bool) -> any CaptureSource {
        var o = SyntheticCaptureSource.Options()
        o.microphone = microphone
        o.mainWidth = camera ? 320 : 64
        o.mainHeight = camera ? 180 : 36
        o.cameraSize = nil
        o.fps = camera ? 30 : 10
        let source = SyntheticCaptureSource(options: o)
        return camera ? source : MicOnlyCaptureSource(source)
    }
}

/// A source with its audio tracks only (the synthetic stand-in for `MicCaptureSource`): video
/// frames still arrive but no track takes them.
nonisolated final class MicOnlyCaptureSource: CaptureSource, @unchecked Sendable {
    let inner: any CaptureSource

    init(_ inner: any CaptureSource) {
        self.inner = inner
    }

    var hardwareCost: Double { 0 }

    func prepare() async throws -> CaptureConfiguration {
        var config = try await inner.prepare()
        config.tracks = config.tracks.filter { $0.audio != nil }
        return config
    }

    func start(sink: any CaptureSink, queue: DispatchQueue) async throws {
        try await inner.start(sink: sink, queue: queue)
    }

    func stop() async { await inner.stop() }
    func endSession() async { await inner.endSession() }
}

/// "Record for this Mac" (desktop ADR-086, iOS ADR-071): the phone records its microphone or
/// camera for a Mac's recording, in Mac time, and serves the result as `cap-<session>`.
///
/// States (`CaptureState`): `idle` (not in the mode) → `waiting` → `connected` (a Mac said
/// `cap_hello`) → `armed` (`cap_arm`: the source runs, nothing is written) → `recording` ⇄
/// `paused` → `finishing` → `finished` | `failed`. A session belongs to the device that armed it;
/// the same device on any connection may go on with it (the link server closes its old
/// connection), another device hears `busy`. Requests may arrive late or twice (the Mac replays
/// its log after a reconnect): a start, pause or resume already heard changes nothing, and a
/// stop or cancel of a capture that is already finished answers as before. With no word from
/// the owner for `macLostAfter` the capture stops as `mac_lost`.
@Observable
final class MacCaptureSession {
    /// `cap_arm` refuses with `no_space` under these (desktop `DirectoryCaptureProvider`).
    static let minFreeWithCamera: Int64 = 2_000_000_000
    static let minFreeMicOnly: Int64 = 500_000_000
    /// Apple's required-reason rules keep a device's free space on the device. The field stays in
    /// the protocol; 0 is "unknown", and no Mac reads it (`cap_arm` answers `no_space`).
    static let freeBytesNotSent: Int64 = 0

    private(set) var state: CaptureState = .idle
    /// What the mode offers; nil outside it.
    private(set) var roles: CaptureOfferRoles?
    /// The Mac this mode records for, from Your Devices.
    private(set) var targetName: String?
    private(set) var targetID: String?
    /// The Mac that said hello or armed, by name.
    private(set) var macName: String?
    /// The capture being recorded, or the last one in this mode.
    private(set) var session: String?
    /// Why the last capture ended (`CaptureEnded`).
    private(set) var ended: String?
    /// Why the last capture failed.
    private(set) var failure: String?
    /// A warning while recording (the device is hot).
    private(set) var warning: String?
    /// How much of the last capture the Mac has read (0 to 1), once it started.
    private(set) var sending: Double?
    /// The Mac merged the last capture (`done`).
    private(set) var merged = false
    /// Every capture folder on the phone, newest first.
    private(set) var captures: [CaptureRecord] = []
    /// The camera previewing in Camera mode (nil in the simulator, where sources are synthetic).
    private(set) var cameraSource: CameraCaptureSource?
    /// Called on each change of `state` or `roles` (LinkService: TXT and the background hold).
    var onChange: (() -> Void)?

    let store: CaptureStore
    private var env: MacCaptureEnvironment
    private var recorder: Recorder?
    private var owner: String?
    private var armedTracks: [CaptureTrackInfo] = []
    private var startMacNs: Int64?
    private var lastContact: Date?
    private var watchdog: Task<Void, Never>?
    private var arming = false
    private var audioBegun = false
    private var previewLens: CaptureLens?
    /// Whether Record for This Mac is on screen. Off it, only a take already under way goes on.
    private(set) var onScreen = false
    /// The camera's newest small picture for the Mac's preview bubble (desktop ADR-088).
    nonisolated let previewFrames = PreviewJPEGStore()
    private let previewQueue = DispatchQueue(label: "capture.preview.frames", qos: .utility)

    init(store: CaptureStore, environment: MacCaptureEnvironment) {
        self.store = store
        self.env = environment
        try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        store.removeExpired(now: environment.now())
        captures = store.all()
    }

    /// A capture is under way: the listener must keep running in the background.
    var holdsListener: Bool { Self.live.contains(state) }

    /// Bonjour TXT keys while in the mode.
    var txt: [String: String] {
        roles?.txt.map { [CaptureRoles.txtKey: $0] } ?? [:]
    }

    /// Recording time as the Mac's timer shows it (pauses left out).
    var elapsedNs: Int64 { recorder?.elapsedNs ?? 0 }

    /// Captures the Mac has not collected, other than the one in progress.
    var uncollected: [CaptureRecord] {
        captures.filter { !$0.merged && !((holdsListener || state == .finished) && $0.session == session) }
    }

    private static let live: Set<CaptureState> = [.armed, .recording, .paused, .finishing]

    // MARK: The mode

    /// Enters "Record for this Mac" for the Mac `macName` (`macID` its link device id; nil
    /// accepts any paired Mac). In Camera mode the camera starts previewing.
    func enter(_ roles: CaptureOfferRoles, macID: String?, macName: String) async {
        guard !roles.isEmpty, !holdsListener else { return }
        self.roles = roles
        onScreen = true
        targetID = macID
        targetName = macName
        state = .waiting
        resetOutcome()
        session = nil
        store.removeExpired(now: env.now())
        refresh()
        changed()
        if let lens = roles.camera {
            beginAudio()
            await startPreview(lens)
        }
    }

    func screenShown() { onScreen = true }

    /// The screen went away: a take under way goes on, anything else ends the mode.
    func screenHidden() async {
        onScreen = false
        guard roles != nil, !holdsListener else { return }
        await retire()
    }

    /// Turns the camera and microphone off and takes no more recordings, keeping the last one's
    /// outcome for the Mac to ask about.
    private func retire() async {
        roles = nil
        targetID = nil
        targetName = nil
        if state != .finished, state != .failed { state = .idle }
        await endPreview()
        endAudio()
        changed()
    }

    private func retireIfHidden() {
        guard !onScreen, roles != nil else { return }
        Task { if !onScreen, !holdsListener { await retire() } }
    }

    /// Leaves the mode; a capture under way stops first (as `user`).
    func leave() async {
        if holdsListener { await stopFromPhone() }
        roles = nil
        targetID = nil
        targetName = nil
        state = .idle
        stopWatchdog()
        await endPreview()
        endAudio()
        changed()
    }

    /// The user stopped on the phone: the take ends as `user`; an armed one is put away.
    func stopFromPhone() async {
        guard let recorder, holdsListener else { return }
        if state == .armed {
            await discardCurrent()
            return
        }
        _ = try? await recorder.stop(atMac: nil, ended: CaptureEnded.user)
        finished(recorder)
    }

    /// Deletes a capture that is not in progress.
    func delete(_ session: String) {
        guard !(holdsListener && session == self.session) else { return }
        store.delete(session)
        refresh()
    }

    /// The link heard from a device (a new connection's `hello`).
    func heard(from peer: ConnectedPeer) {
        touch(peer)
    }

    /// iOS interrupted the audio session (a call): the take ends as `interrupted:<reason>`; an
    /// armed one is put away.
    func interrupted(_ reason: String) async {
        guard let recorder, holdsListener else { return }
        if state == .armed {
            await discardCurrent()
            failure = "The recording was put away: \(Self.describe(CaptureEnded.interrupted(reason)))"
            return
        }
        _ = try? await recorder.stop(atMac: nil, ended: CaptureEnded.interrupted(reason))
        finished(recorder)
    }

    /// The `mac_lost` rule: without a word from the owner for `macLostAfter`, a recording stops
    /// as `mac_lost` and an armed capture is put away.
    func checkMacLost() async {
        guard let recorder, holdsListener, state != .finishing, let last = lastContact,
            env.now().timeIntervalSince(last) >= env.macLostAfter
        else { return }
        if state == .armed {
            await discardCurrent()
            failure = Self.describe(CaptureEnded.macLost)
            return
        }
        _ = try? await recorder.stop(atMac: nil, ended: CaptureEnded.macLost)
        finished(recorder)
    }

    /// The link served bytes of capture `session`.
    func sendingProgress(_ session: String, _ fraction: Double) {
        guard session == self.session else { return }
        sending = fraction
    }

    /// The Mac said `done` for capture `session`.
    func markedMerged(_ session: String) {
        if session == self.session {
            merged = true
            sending = 1
        }
        refresh()
    }

    // MARK: CaptureProvider (through `MacCaptureLink`)

    func hello(from peer: ConnectedPeer) throws -> CaptureOffer {
        let roles = try ready(peer)
        touch(peer)
        if state == .waiting {
            state = .connected
            macName = peer.deviceName ?? targetName
            changed()
        }
        return CaptureOffer(
            mic: roles.mic, camera: roles.camera, state: state, session: holdsListener ? session : nil,
            freeBytes: Self.freeBytesNotSent)
    }

    func arm(_ r: CapArmRequest, from peer: ConnectedPeer) async throws -> [CaptureTrackInfo] {
        let roles = try ready(peer)
        let who = peer.deviceID ?? ""
        if let current = session, holdsListener {
            guard owner == who else {
                throw LinkCaptureError(.busy, "another Mac is recording with this phone")
            }
            if current == r.session {
                touch(peer)
                return armedTracks
            }
            guard state == .armed else {
                throw LinkCaptureError(.changed, "the phone is recording another session")
            }
            await discardCurrent()
        }
        guard !arming else { throw LinkCaptureError(.changed, "the phone is getting ready already") }
        guard r.mic || r.camera != nil else {
            throw LinkCaptureError(.badRequest, "neither the microphone nor the camera was asked for")
        }
        guard r.camera == nil || roles.camera != nil else {
            throw LinkCaptureError(.notReady, "the phone does not offer its camera")
        }
        guard !r.mic || roles.mic else {
            throw LinkCaptureError(.notReady, "the phone does not offer its microphone")
        }
        if store.record(r.session) != nil {
            // The Mac resends its whole log after a reconnect (desktop ADR-086), arm included,
            // even once this take has ended: answer as the first time and change nothing.
            if r.session == session, owner == who {
                touch(peer)
                return armedTracks
            }
            throw LinkCaptureError(.changed, "the phone already has this session")
        }
        let need = r.camera == nil ? Self.minFreeMicOnly : Self.minFreeWithCamera
        if let free = freeBytes, free < need {
            throw LinkCaptureError(.noSpace, "not enough free space on the phone")
        }
        arming = true
        defer { arming = false }
        owner = who
        touch(peer)
        macName = peer.deviceName ?? targetName
        beginAudio()
        env.audioSession.onInterruption { [weak self] reason in
            Task { await self?.interrupted(reason) }
        }
        let source: any CaptureSource
        if let lens = r.camera, let preview = cameraSource, previewLens == lens {
            source = preview
        } else {
            if r.camera == nil { await endPreview() }
            source = env.makeSource(r.camera, roles.mic)
        }
        let backend = CaptureFolderBackend(
            root: store.root, session: r.session, macDeviceID: who, device: env.device)
        let rec = Recorder(
            source: source, backend: backend, title: r.title, environment: env.recorderEnvironment,
            timebase: .linked(LinkedRecordingClock()))
        rec.setEventHandler { [weak self] event in
            Task { @MainActor in self?.recorderEvent(event, from: rec) }
        }
        // While recording, the Mac's preview bubble gets its picture from the recorder's frames.
        if r.camera != nil { rec.setTap(previewFrames) }
        let tracks: [CaptureTrackInfo]
        do {
            tracks = Self.tracks(try await source.prepare())
            try await rec.start()
        } catch {
            if roles.camera == nil { endAudio() }
            throw LinkCaptureError(.io, "the phone could not start recording: \(error.localizedDescription)")
        }
        guard self.roles != nil else {
            try? await rec.discard()
            endAudio()
            throw LinkCaptureError(.notReady, "the phone left Record for this Mac")
        }
        try? store.write(
            CaptureRecordFile(
                session: r.session, mac_device_id: who, mac_name: peer.deviceName ?? targetName,
                mac_project_id: r.macProjectID, title: r.title, created_at: env.now()))
        recorder = rec
        session = r.session
        armedTracks = tracks
        startMacNs = nil
        resetOutcome()
        state = .armed
        startWatchdog()
        refresh()
        changed()
        return tracks
    }

    func sync(_ r: CapSyncRequest, from peer: ConnectedPeer) throws -> CaptureState {
        if let done = settled(r.session) { return done }
        let rec = try own(r.session, peer)
        rec.sync(
            LinkedClockModel(anchorMacNs: r.anchorMacNs, offsetNs: r.offsetNs, skewPpm: r.skewPpm),
            atPhoneNs: env.hostNs())
        return state
    }

    func start(_ r: CapStartRequest, from peer: ConnectedPeer) throws -> CaptureState {
        if let done = settled(r.session) { return done }
        let rec = try own(r.session, peer)
        if let s = startMacNs {
            guard s == r.startMacNs else {
                throw LinkCaptureError(.changed, "the capture started at another time")
            }
            return state
        }
        rec.start(atMac: r.startMacNs)
        startMacNs = r.startMacNs
        if state == .armed {
            state = .recording
            changed()
        }
        return state
    }

    func pause(_ r: CapPauseRequest, from peer: ConnectedPeer) throws -> CaptureState {
        if let done = settled(r.session) { return done }
        let rec = try own(r.session, peer)
        guard startMacNs != nil else { throw LinkCaptureError(.changed, "the capture has not started") }
        rec.pause(atMac: r.atMacNs)
        followPause(rec)
        return state
    }

    func resume(_ r: CapResumeRequest, from peer: ConnectedPeer) throws -> CaptureState {
        if let done = settled(r.session) { return done }
        let rec = try own(r.session, peer)
        guard startMacNs != nil else { throw LinkCaptureError(.changed, "the capture has not started") }
        rec.resume(atMac: r.atMacNs)
        followPause(rec)
        return state
    }

    func stop(_ r: CapStopRequest, from peer: ConnectedPeer) async throws -> CaptureStopResult {
        if let result = finishedResult(r.session) { return result }
        if state == .failed, session == r.session {
            throw LinkCaptureError(.io, failure ?? "the capture failed")
        }
        let rec = try own(r.session, peer)
        guard startMacNs != nil else { throw LinkCaptureError(.changed, "the capture has not started") }
        if state != .finishing {
            state = .finishing
            changed()
        }
        do {
            _ = try await rec.stop(atMac: r.atMacNs, ended: CaptureEnded.stopped)
        } catch {
            failed(rec, rec.stopMessage ?? error.localizedDescription)
            throw LinkCaptureError(.io, failure ?? "the capture could not be saved")
        }
        finished(rec)
        guard let result = finishedResult(r.session) else {
            throw LinkCaptureError(.io, "the capture could not be saved")
        }
        return result
    }

    func cancel(_ r: CapCancelRequest, from peer: ConnectedPeer) async throws -> CaptureState {
        if session == r.session, holdsListener {
            guard owner == (peer.deviceID ?? "") else {
                throw LinkCaptureError(.busy, "another Mac owns this session")
            }
            touch(peer)
            await discardCurrent()
            return state
        }
        if store.record(r.session) != nil {
            store.delete(r.session)
            if session == r.session {
                session = nil
                state = roles == nil ? .idle : .connected
                resetOutcome()
                changed()
            }
            refresh()
        }
        return state
    }

    func status(from peer: ConnectedPeer) -> CaptureStatusResult {
        touch(peer)
        let over = state == .finished || state == .failed
        return CaptureStatusResult(
            state: state, session: holdsListener || over ? session : nil, elapsedNs: elapsedNs,
            freeBytes: Self.freeBytesNotSent, warning: warning, ended: over ? ended : nil)
    }

    func list(from peer: ConnectedPeer) -> [CaptureSummary] {
        touch(peer)
        refresh()
        return captures.map { c in
            let current = c.session == session && (holdsListener || state == .failed)
            return CaptureSummary(
                session: c.session, project: CaptureSessionID.project(c.session),
                macProjectID: c.info?.mac_project_id,
                state: current ? state : (c.complete ? .finished : .failed), bytes: c.bytes, merged: c.merged)
        }
    }

    // MARK: Internals

    private var freeBytes: Int64? { env.recorderEnvironment.freeBytes(store.root) }

    private func ready(_ peer: ConnectedPeer) throws -> CaptureOfferRoles {
        guard let roles else {
            throw LinkCaptureError(.notReady, "the phone is not in Record for this Mac")
        }
        let who = peer.deviceID ?? ""
        if let target = targetID, who != target, !(holdsListener && owner == who) {
            throw LinkCaptureError(.notReady, "the phone is recording for \(targetName ?? "another Mac")")
        }
        return roles
    }

    /// The recorder of the live session `s` that `peer` owns.
    private func own(_ s: String, _ peer: ConnectedPeer) throws -> Recorder {
        guard s == session, holdsListener, let recorder else {
            throw LinkCaptureError(.notReady, "no such session")
        }
        guard owner == (peer.deviceID ?? "") else {
            throw LinkCaptureError(.busy, "another Mac owns this session")
        }
        touch(peer)
        return recorder
    }

    /// The state to answer for a session that is over: `finished` for any finished capture,
    /// `failed` for the last one when it failed.
    private func settled(_ s: String) -> CaptureState? {
        if s == session {
            return state == .finished || state == .failed ? state : nil
        }
        return store.finishedFolder(s) != nil ? .finished : nil
    }

    /// `cap_stop`'s answer for a finished capture (the first answer again for a replay).
    private func finishedResult(_ s: String) -> CaptureStopResult? {
        if s == session, state != .finished { return nil }
        guard let r = store.record(s), r.complete else { return nil }
        return CaptureStopResult(
            project: CaptureSessionID.project(s), totalBytes: r.bytes, ended: r.ended ?? CaptureEnded.stopped)
    }

    private func touch(_ peer: ConnectedPeer) {
        guard owner == nil || owner == (peer.deviceID ?? "") else { return }
        lastContact = env.now()
    }

    private func followPause(_ rec: Recorder) {
        guard state == .recording || state == .paused else { return }
        let paused: CaptureState = rec.linkedClock?.isPaused == true ? .paused : .recording
        if paused != state {
            state = paused
            changed()
        }
    }

    private func recorderEvent(_ event: Recorder.Event, from rec: Recorder) {
        guard rec === recorder else { return }
        switch event {
        case .state(.finishing):
            if holdsListener, state != .finishing {
                state = .finishing
                changed()
            }
        case .state(.done):
            finished(rec)
        case .state(.failed(let text)):
            failed(rec, text)
        case .warning(let text):
            warning = text
        case .autoStopped, .state:
            break
        }
    }

    /// The take is complete (idempotent: the stop and the recorder's event both land here).
    private func finished(_ rec: Recorder) {
        guard rec === recorder, case .done = rec.state, state != .finished else { return }
        ended = rec.ended
        state = .finished
        settle()
    }

    private func failed(_ rec: Recorder, _ text: String) {
        guard rec === recorder, state != .failed else { return }
        failure = text
        ended = rec.ended
        state = .failed
        settle()
    }

    private func settle() {
        stopWatchdog()
        env.audioSession.onInterruption(nil)
        if roles?.camera == nil { endAudio() }
        refresh()
        changed()
        retireIfHidden()
    }

    /// Throws the live capture away; back to `connected` (or `idle` outside the mode).
    private func discardCurrent() async {
        guard let rec = recorder else { return }
        recorder = nil
        try? await rec.discard()
        if let s = session { store.delete(s) }
        session = nil
        owner = nil
        startMacNs = nil
        armedTracks = []
        stopWatchdog()
        env.audioSession.onInterruption(nil)
        if roles?.camera == nil { endAudio() }
        state = roles == nil ? .idle : .connected
        refresh()
        changed()
        retireIfHidden()
    }

    private func resetOutcome() {
        ended = nil
        failure = nil
        warning = nil
        sending = nil
        merged = false
    }

    private func refresh() {
        captures = store.all()
    }

    private func changed() {
        env.setScreenAwake(wantsScreenAwake)
        onChange?()
    }

    /// In the mode the screen stays awake, so the Mac can find the phone and Camera mode keeps
    /// its camera; a Mic capture lets the phone lock once it records (it goes on in the
    /// background).
    var wantsScreenAwake: Bool {
        guard let roles else { return false }
        return roles.camera != nil || ![.recording, .paused, .finishing].contains(state)
    }

    private func beginAudio() {
        guard !audioBegun, roles?.mic == true else { return }
        do {
            try env.audioSession.begin()
            audioBegun = true
        } catch {
            audioBegun = false
        }
    }

    private func endAudio() {
        guard audioBegun else { return }
        audioBegun = false
        env.audioSession.end()
    }

    /// Whether `peer` may see the camera: only the Mac the mode was started for.
    func allowPreview(to peer: ConnectedPeer) throws { _ = try ready(peer) }

    private func startPreview(_ lens: CaptureLens) async {
        guard let camera = env.makeSource(lens, roles?.mic == true) as? CameraCaptureSource else { return }
        cameraSource = camera
        previewLens = lens
        // Delivers frames (not only the on-screen preview), so the Mac's bubble shows the
        // picture before recording; the recorder takes the camera over at arm.
        if (try? await camera.prepare()) != nil {
            try? await camera.start(sink: previewFrames, queue: previewQueue)
        }
    }

    private func endPreview() async {
        guard let camera = cameraSource else { return }
        cameraSource = nil
        previewLens = nil
        previewFrames.clear()
        await camera.endSession()
    }

    private func startWatchdog() {
        stopWatchdog()
        let every = env.watchdogEvery
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: every)
                guard !Task.isCancelled else { return }
                await self?.checkMacLost()
            }
        }
    }

    private func stopWatchdog() {
        watchdog?.cancel()
        watchdog = nil
    }

    /// `cap_arm_ok.tracks` for a source's configuration: the camera first.
    nonisolated static func tracks(_ config: CaptureConfiguration) -> [CaptureTrackInfo] {
        config.videoTracks.compactMap { t in
            t.video.map {
                CaptureTrackInfo(
                    kind: "camera", codec: "hevc", width: Int($0.width), height: Int($0.height), fps: $0.fps)
            }
        }
            + config.audioTracks.compactMap { t in
                t.audio.map { CaptureTrackInfo(kind: "mic", codec: "aac", sampleRate: $0.sampleRate) }
            }
    }

    /// How a capture's end reads on the phone.
    static func describe(_ ended: String) -> String {
        switch ended {
        case CaptureEnded.macLost: "There was no word from the Mac for 10 minutes, so the recording stopped."
        case CaptureEnded.noSpace: "This device ran out of storage, so the recording stopped."
        case CaptureEnded.interrupted("call"): "A call stopped the recording."
        case CaptureEnded.interrupted("locked"):
            "The camera stopped when simple-capture left the screen."
        case CaptureEnded.interrupted("thermal"): "The device got too hot, so the recording stopped."
        case CaptureEnded.user: "You stopped the recording on this device."
        default:
            ended.hasPrefix("interrupted:")
                ? "Something else needed the camera or microphone, so the recording stopped."
                : "The recording stopped."
        }
    }
}

/// `MacCaptureSession` as the link server's `CaptureProvider`: each request hops to the main
/// actor.
nonisolated struct MacCaptureLink: CaptureProvider {
    let session: MacCaptureSession

    /// The phone can send its camera's picture for the Mac's preview bubble (desktop ADR-088).
    var offersPreview: Bool { true }

    /// The newest picture, newer than `sinceSeq` when one comes within half a second. Frames are
    /// as the file records them (never the mirrored selfie view), so `mirrored` is false.
    func preview(sinceSeq: Int64?, from peer: ConnectedPeer) async throws -> CapturePreviewFrame {
        try await session.allowPreview(to: peer)
        guard let f = await session.previewFrames.frame(since: sinceSeq) else {
            throw LinkCaptureError(.notReady, "the phone has no camera picture yet")
        }
        return CapturePreviewFrame(
            seq: f.seq, jpeg: f.jpeg, width: f.width, height: f.height, mirrored: false)
    }

    func hello(from peer: ConnectedPeer) async throws -> CaptureOffer {
        try await session.hello(from: peer)
    }

    func arm(_ request: CapArmRequest, from peer: ConnectedPeer) async throws -> [CaptureTrackInfo] {
        try await session.arm(request, from: peer)
    }

    func sync(_ request: CapSyncRequest, from peer: ConnectedPeer) async throws -> CaptureState {
        try await session.sync(request, from: peer)
    }

    func start(_ request: CapStartRequest, from peer: ConnectedPeer) async throws -> CaptureState {
        try await session.start(request, from: peer)
    }

    func pause(_ request: CapPauseRequest, from peer: ConnectedPeer) async throws -> CaptureState {
        try await session.pause(request, from: peer)
    }

    func resume(_ request: CapResumeRequest, from peer: ConnectedPeer) async throws -> CaptureState {
        try await session.resume(request, from: peer)
    }

    func stop(_ request: CapStopRequest, from peer: ConnectedPeer) async throws -> CaptureStopResult {
        try await session.stop(request, from: peer)
    }

    func cancel(_ request: CapCancelRequest, from peer: ConnectedPeer) async throws -> CaptureState {
        try await session.cancel(request, from: peer)
    }

    func status(from peer: ConnectedPeer) async throws -> CaptureStatusResult {
        await session.status(from: peer)
    }

    func list(from peer: ConnectedPeer) async throws -> [CaptureSummary] {
        await session.list(from: peer)
    }
}
