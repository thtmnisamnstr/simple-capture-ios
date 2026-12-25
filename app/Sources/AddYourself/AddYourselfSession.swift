import AVFoundation
import Foundation

/// One "Add yourself afterward" take (docs/PLAN.md D.7, M7.4, G.3): close the editor, play the
/// project's clip from a known host time `T` while the front camera and microphone record with
/// `t0 = T`, then `add_tracks`. The screen drives it; tests drive it with the synthetic source.
final class AddYourselfSession {
    /// How far ahead of "now" the clip and the clock start, so the player and camera are both
    /// running at `T`.
    static let startLeadNs: Int64 = 350_000_000
    /// After the clip's end, how long frames already in the pipeline may still arrive.
    static let tailNs: Int64 = 200_000_000

    let client: EngineClient
    private(set) var projectDir: String
    private let projectID: String?
    private var kept: KeptTake?
    /// A finished take is waiting to be added (again).
    var hasTake: Bool { finished && kept != nil }
    /// The camera recorded: the front one, the back one chosen for Screen + Camera, or a USB
    /// camera.
    var camera: CameraChoice = .front
    /// Whether the source was made with the microphone, so the screen can tell a stale one.
    var microphone = true
    /// Where the user placed the bubble before recording (ADR-084); nil: the default.
    var placement: AddTracksPlacement?
    let clip: AddYourselfClip
    let recorder: AddYourselfRecorder
    let player = ClipPlayer()
    /// When true the clip plays aloud (headphones), else muted.
    private(set) var audible = false
    private(set) var t0HostNs: Int64?
    /// Whether this take switched the shared audio session to recording.
    private var recordingAudio = false
    private var routeObserver: (any NSObjectProtocol)?
    private var finished = false
    private var prepared = false

    init(
        client: EngineClient, projectDir: String, clip: AddYourselfClip, source: any CaptureSource,
        workDir: URL? = nil
    ) {
        self.client = client
        self.projectDir = projectDir
        projectID = LibraryProjectProvider.projectID(URL(fileURLWithPath: projectDir))
        self.clip = clip
        self.recorder = AddYourselfRecorder(
            source: source, workDir: workDir ?? KeptTake.newFolder(in: projectDir))
    }

    var durationNs: Int64 { clip.durationNs }

    /// The host time the clip ends, once started.
    var endHostNs: Int64? { t0HostNs.map { $0 + clip.durationNs } }

    var elapsedNs: Int64 { min(recorder.elapsedNs, clip.durationNs) }

    /// Closes the editor and starts the camera and microphone, so the bubble shows the camera
    /// while the user places it (ADR-084). Samples are dropped until `start` sets `T`. `start`
    /// calls it when it was not called first.
    func prepare() async throws {
        guard !prepared, !finished else { return }
        await client.closeEditor()
        do {
            try AudioSessionCoordinator.shared.beginRecording()
            recordingAudio = true
        } catch {
            recordingAudio = false
        }
        do {
            try await recorder.start()
        } catch {
            await abandon()
            throw error
        }
        prepared = true
    }

    /// Starts playback and recording. Returns once both run (the clip starts at `T`, a moment
    /// later).
    func start() async throws {
        try await prepare()
        do {
            try await player.load(clip)
        } catch {
            await abandon()
            throw error
        }
        applyRoute()
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyRoute() }
        }
        let t = HostTime.nowNs() + Self.startLeadNs
        recorder.arm(t0HostNs: t, durationNs: clip.durationNs)
        player.start(atHostNs: t)
        t0HostNs = t
        keep(recorder.draft(), finished: false)
    }

    private func keep(_ spec: AddTracksSpec, finished: Bool) {
        var spec = spec
        spec.mirror = camera.mirrors
        spec.placement = placement
        let take = KeptTake(folder: recorder.workDir, note: .init(tracks: spec, finished: finished))
        try? take.save()
        kept = take
    }

    /// The headphone rule, re-applied whenever the audio route changes (headphones unplugged
    /// mid-take mute the clip at once).
    private func applyRoute() {
        audible = AudioRoute.headphonesConnected
        player.isMuted = !audible
    }

    /// Waits until the clip has played to its end (or `finish`/`cancel` was called).
    func waitForClipEnd() async {
        guard let end = endHostNs else { return }
        while !finished {
            let left = end + Self.tailNs - HostTime.nowNs()
            if left <= 0 { return }
            try? await Task.sleep(for: .nanoseconds(min(left, 50_000_000)))
        }
    }

    /// Stops recording (at the clip's end at the latest), writes the files and appends them to
    /// the project with `add_tracks`.
    func finish() async throws -> RecordingSummary {
        guard !finished else { throw CaptureError.message("This take has already ended.") }
        finished = true
        let stop = HostTime.nowNs()
        player.stop()
        endAudio()
        do {
            keep(try await recorder.finish(stopHostNs: stop), finished: true)
        } catch {
            if (try? await kept?.ready()) == nil {
                kept = nil
                await recorder.cancel()
            }
            throw error
        }
        return try await add()
    }

    /// Adds the finished take to the project. When that fails the take is kept, so this can be
    /// called again, now or from the editor; `cancel` throws it away.
    func add() async throws -> RecordingSummary {
        guard kept != nil else { throw CaptureError.message("There is no take to add.") }
        await followProject()
        guard let take = kept, let spec = try await take.ready().tracks else {
            throw CaptureError.message("There is no take to add.")
        }
        let json = try await client.addTracks(dir: projectDir, specJSON: try RecordingJSON.encode(spec))
        kept = nil
        take.delete()
        return try RecordingJSON.decode(RecordingSummary.self, from: json)
    }

    /// The project's folder may have been renamed since the take started.
    private func followProject() async {
        guard let projectID, LibraryProjectProvider.projectID(URL(fileURLWithPath: projectDir)) != projectID,
            let items = try? await EngineLibraryBackend(client: client).library().items,
            let now = items.first(where: {
                LibraryProjectProvider.projectID(URL(fileURLWithPath: $0.dir)) == projectID
            })
        else { return }
        if let folder = kept?.folder, folder.path.hasPrefix(projectDir + "/") {
            kept?.folder = URL(fileURLWithPath: now.dir)
                .appendingPathComponent(
                    String(folder.path.dropFirst(projectDir.count + 1)), isDirectory: true)
        }
        projectDir = now.dir
    }

    /// Throws the take away; the project is unchanged.
    func cancel() async {
        let take = kept
        kept = nil
        guard !finished else {
            take?.delete()
            return
        }
        finished = true
        await abandon()
    }

    private func abandon() async {
        player.stop()
        endAudio()
        await recorder.cancel()
    }

    private func endAudio() {
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
        if recordingAudio { AudioSessionCoordinator.shared.endRecording() }
        recordingAudio = false
    }

    /// The camera on a device; the synthetic source in the simulator, which has no camera. Call
    /// `requestAccess` first: without microphone access the take has no sound.
    nonisolated static func makeSource(camera: CameraChoice = .front, microphone: Bool) -> any CaptureSource {
        #if targetEnvironment(simulator)
            syntheticSource(microphone: microphone)
        #else
            CameraCaptureSource(
                options: camera.sourceOptions(
                    microphone: microphone
                        && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized))
        #endif
    }

    nonisolated static func makeVoiceSource() -> any CaptureSource {
        #if targetEnvironment(simulator)
            syntheticSource()
        #else
            MicCaptureSource()
        #endif
    }

    /// Microphone access for a voice-over; returns a message to show when it is refused.
    static func requestVoiceAccess() async -> String? {
        #if targetEnvironment(simulator)
            return nil
        #else
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                return
                    "simple-capture can't use the microphone, which a voice-over needs. You can change this in Settings."
            }
            return nil
        #endif
    }

    /// A small portrait picture (the simulator encodes HEVC in software) and the click track.
    nonisolated static func syntheticSource(microphone: Bool = true) -> SyntheticCaptureSource {
        SyntheticCaptureSource(
            options: .init(
                mainWidth: 288, mainHeight: 512, cameraSize: nil, fps: 30, microphone: microphone,
                sampleRate: 48_000, cameraOffsetNs: 0))
    }

    /// Camera access, and microphone access when it is switched on, asked for when first needed. Returns a message to show when
    /// the camera is refused; a refused microphone only means a take without sound (ADR-092).
    static func requestAccess(microphone: Bool) async -> String? {
        #if targetEnvironment(simulator)
            return nil
        #else
            return await requestAccess(microphone: microphone) {
                await AVCaptureDevice.requestAccess(for: $0)
            }
        #endif
    }

    static func requestAccess(microphone: Bool, _ ask: (AVMediaType) async -> Bool) async -> String? {
        guard await ask(.video) else {
            return
                "simple-capture can't use the camera, which this recording needs. You can change this in Settings."
        }
        if microphone { _ = await ask(.audio) }
        return nil
    }

    /// Shown before and while recording when the microphone is switched on but iOS refuses it.
    static func noSoundNotice(microphone: Bool) -> String? {
        #if targetEnvironment(simulator)
            nil
        #else
            noSoundNotice(microphone: microphone, status: AVCaptureDevice.authorizationStatus(for: .audio))
        #endif
    }

    nonisolated static func noSoundNotice(microphone: Bool, status: AVAuthorizationStatus) -> String? {
        guard microphone else { return nil }
        return switch status {
        case .denied:
            "The microphone is off for simple-capture, so this has no sound. You can change this in Settings."
        case .restricted: "The microphone isn't allowed on this device, so this has no sound."
        default: nil
        }
    }
}
