import AVFoundation
import Observation
import SwiftUI
import UIKit

/// "Add yourself afterward" (docs/PLAN.md D.7, M7.4): place the camera bubble on the project's
/// first frame and confirm (there is no undo, ADR-084), then the project's clip plays while the
/// camera and microphone record; the new tracks are appended with `add_tracks`, the bubble
/// where it was placed, and `onDone(projectDir)` reopens the editor.
struct AddYourselfScreen: View {
    let app: AppModel
    let projectDir: String
    var camera: BroadcastRequest.Camera = .front
    /// Called with the project folder after the new tracks were added, or nil when cancelled.
    var onDone: (String?) -> Void

    @State private var model: AddYourselfModel?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    AddYourselfContent(model: model, onDone: onDone)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Add Yourself")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if let model, model.stage.allowsCancel {
                        Button("Cancel") {
                            Task {
                                await model.cancel()
                                onDone(nil)
                            }
                        }
                        .accessibilityIdentifier("add-yourself-cancel")
                    }
                }
            }
        }
        .interactiveDismissDisabled(model?.stage.isBusy == true)
        .onChange(of: scenePhase) { _, phase in
            // D.6: leaving the app stops the take and keeps what was recorded; while placing the
            // bubble the camera is let go and taken again on return.
            switch phase {
            case .background:
                model?.stop(onDone: onDone)
                Task { await model?.releaseCamera() }
            case .active: model?.prepareCamera()
            default: break
            }
        }
        .onAppear {
            if model == nil {
                let m = AddYourselfModel(app: app, projectDir: projectDir, camera: camera)
                model = m
                m.load()
                #if DEBUG
                    // `-scAddYourselfStart 1` skips the confirm tap (screenshots of the take).
                    if ProcessInfo.processInfo.arguments.contains("-scAddYourselfStart") {
                        m.start(onDone: onDone)
                    }
                #endif
            }
        }
    }
}

@Observable
final class AddYourselfModel {
    enum Stage: Equatable {
        case loading
        case confirm
        case starting
        case recording
        case saving
        case failed(String)

        var isBusy: Bool { self == .starting || self == .recording || self == .saving }
        var allowsCancel: Bool { self != .saving }
    }

    private(set) var stage: Stage = .loading
    private(set) var clip: AddYourselfClip?
    private(set) var headphones = AudioRoute.headphonesConnected
    private(set) var elapsedNs: Int64 = 0
    private(set) var session: AddYourselfSession?
    /// The composed first frame to place the bubble on (ADR-084); nil until rendered, or when
    /// it could not be (the bubble then starts at the default place).
    private(set) var still: ComposeStill?
    private(set) var stillImage: UIImage?
    /// The bubble as the user placed it: the engine's default camera key, moved and resized.
    var placementKey: CameraKey?
    private var prepareTask: Task<Void, Never>?
    let app: AppModel
    let projectDir: String
    /// Front unless Screen + Camera chose Back; a USB camera can be chosen before starting.
    var camera: CameraChoice
    var microphone = RecordingDefaults.load().microphone
    private var routeObserver: (any NSObjectProtocol)?
    private var ticker: Task<Void, Never>?
    private var cancelled = false
    private var doneHandler: ((String?) -> Void)?

    init(app: AppModel, projectDir: String, camera: BroadcastRequest.Camera = .front) {
        self.app = app
        self.projectDir = projectDir
        self.camera = CameraChoice(camera)
    }

    /// "front camera", "back camera" or the USB camera's name, for the instructions.
    var cameraName: String { camera.spokenName }

    var durationNs: Int64 { clip?.durationNs ?? 0 }

    /// The capture session to preview, when the source is the real camera.
    var previewSession: AVCaptureSession? {
        (session?.recorder.source as? CameraCaptureSource)?.session
    }

    func load() {
        do {
            clip = try AddYourselfClip.load(projectDir: projectDir)
            stage = .confirm
            stillAtNs = Self.defaultStillNs(durationNs: clip?.durationNs ?? 0)
            Task { await loadStill() }
            prepareCamera()
        } catch {
            stage = .failed(error.localizedDescription)
        }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshRoute() }
        }
    }

    private func refreshRoute() {
        headphones = AudioRoute.headphonesConnected
    }

    /// The time of the frame to compose on. A screen recording usually starts on simple-capture's
    /// own Record screen, so it starts a third of the way in; the scrubber moves it.
    var stillAtNs: Int64 = 0
    private var stillRequest = 0

    /// A third of the way into a clip of a few seconds or more, else the middle.
    nonisolated static func defaultStillNs(durationNs: Int64) -> Int64 {
        guard durationNs > 0 else { return 0 }
        return durationNs >= 6_000_000_000 ? durationNs / 3 : durationNs / 2
    }

    /// The composed frame at `stillAtNs` and, the first time, the default bubble (ADR-084).
    /// `pause` is for the slider: after a flick iOS reports each value it glides through as the end
    /// of a drag.
    func loadStill(after pause: Duration = .zero) async {
        guard let client = app.client else { return }
        stillRequest += 1
        let request = stillRequest
        try? await Task.sleep(for: pause)
        guard request == stillRequest else { return }
        do {
            let key = try await client.appDecoded("default_camera_key", as: CameraKey.self)
            let name = URL(fileURLWithPath: projectDir).lastPathComponent
            let data = try await client.app("compose_still", ["name": name, "at_ns": stillAtNs])
            let reply = try JSONDecoder().decode(ComposeStill.Reply.self, from: data)
            defer { try? FileManager.default.removeItem(atPath: reply.path) }
            guard request == stillRequest else { return }
            stillImage = UIImage(contentsOfFile: reply.path)
            still = ComposeStill(canvasPx: reply.canvas_px, screenPx: reply.screen)
            if placementKey == nil { placementKey = key }
        } catch {
            if request == stillRequest { still = nil }
        }
    }

    private func makeSession(client: EngineClient, clip: AddYourselfClip, source: any CaptureSource)
        -> AddYourselfSession
    {
        let s = AddYourselfSession(client: client, projectDir: projectDir, clip: clip, source: source)
        s.camera = camera
        s.microphone = microphone
        // Cleared in stop(), cancel() and releaseCamera(), which breaks the model → session →
        // handler cycle.
        s.recorder.setInterruptionHandler { _ in
            Task { @MainActor in self.interrupted() }
        }
        return s
    }

    /// Starts the camera while the user places the bubble, so it shows them live (ADR-084).
    /// Without access, or when it fails, the bubble shows a placeholder and Start tries again.
    func prepareCamera() {
        guard stage == .confirm, session == nil, prepareTask == nil, !cancelled, let clip,
            let client = app.client
        else { return }
        prepareTask = Task {
            defer { prepareTask = nil }
            if await AddYourselfSession.requestAccess(microphone: microphone) != nil { return }
            if cancelled || stage != .confirm { return }
            let source = AddYourselfSession.makeSource(camera: camera, microphone: microphone)
            let s = makeSession(client: client, clip: clip, source: source)
            do {
                try await s.prepare()
            } catch {
                s.recorder.setInterruptionHandler(nil)
                await s.cancel()
                return
            }
            if cancelled || stage != .confirm {
                s.recorder.setInterruptionHandler(nil)
                await s.cancel()
                return
            }
            session = s
        }
    }

    /// Lets the camera go while still placing the bubble (the app went to the background, or
    /// the camera was interrupted).
    func releaseCamera() async {
        await prepareTask?.value
        guard stage == .confirm, let s = session else { return }
        session = nil
        s.recorder.setInterruptionHandler(nil)
        await s.cancel()
    }

    /// Another camera was chosen, or the microphone switched, while placing the bubble: the
    /// camera starts again with the new choice.
    func inputsChanged() {
        Task {
            await releaseCamera()
            prepareCamera()
        }
    }

    private func interrupted() {
        switch stage {
        case .recording: stopAfterInterruption()
        case .confirm: Task { await releaseCamera() }
        default: break
        }
    }

    func start(onDone: @escaping (String?) -> Void) {
        guard stage == .confirm, let clip else { return }
        guard let client = app.client else {
            stage = .failed(app.startupError ?? "The engine did not start.")
            return
        }
        stage = .starting
        doneHandler = onDone
        Task {
            await prepareTask?.value
            if let stale = session, stale.camera != camera || stale.microphone != microphone {
                session = nil
                stale.recorder.setInterruptionHandler(nil)
                await stale.cancel()
            }
            let s: AddYourselfSession
            if let ready = session {
                s = ready
            } else {
                if let denied = await AddYourselfSession.requestAccess(microphone: microphone) {
                    stage = .failed(denied)
                    return
                }
                let source = AddYourselfSession.makeSource(camera: camera, microphone: microphone)
                if cancelled { return }
                s = makeSession(client: client, clip: clip, source: source)
                session = s
            }
            s.placement = placementKey.map(AddYourselfPlacement.placement)
            do {
                try await s.start()
            } catch {
                session = nil
                if !cancelled { stage = .failed("Recording could not start: \(error.localizedDescription)") }
                return
            }
            if cancelled {
                await s.cancel()
                return
            }
            ScreenAwake.shared.set("add-yourself", true)
            refreshRoute()
            stage = .recording
            ticker = Task {
                while self.stage == .recording {
                    self.elapsedNs = s.elapsedNs
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            await s.waitForClipEnd()
            stop(onDone: onDone)
        }
    }

    private func stopAfterInterruption() {
        if let doneHandler { stop(onDone: doneHandler) }
    }

    /// Stops (early, or at the clip's end) and adds the tracks.
    func stop(onDone: @escaping (String?) -> Void) {
        guard stage == .recording, let session else { return }
        stage = .saving
        ticker?.cancel()
        session.recorder.setInterruptionHandler(nil)
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
        save(session, onDone: onDone) { try await session.finish() }
    }

    /// Whether a recorded take is waiting to be added after a failure.
    var canRetry: Bool { session?.hasTake == true }

    func retry(onDone: @escaping (String?) -> Void) {
        guard case .failed = stage, let session, session.hasTake else { return }
        stage = .saving
        save(session, onDone: onDone) { try await session.add() }
    }

    private func save(
        _ session: AddYourselfSession, onDone: @escaping (String?) -> Void,
        _ work: @escaping () async throws -> RecordingSummary
    ) {
        Task {
            defer { ScreenAwake.shared.set("add-yourself", false) }
            do {
                _ = try await work()
                onDone(session.projectDir)
            } catch {
                stage = .failed("You could not be added: \(EngineErrorText.of(error))")
            }
        }
    }

    func cancel() async {
        cancelled = true
        await prepareTask?.value
        ticker?.cancel()
        ScreenAwake.shared.set("add-yourself", false)
        session?.recorder.setInterruptionHandler(nil)
        if let session { await session.cancel() }
        session = nil
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
    }

    static func time(_ ns: Int64) -> String {
        let s = max(ns, 0) / 1_000_000_000
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct AddYourselfContent: View {
    let model: AddYourselfModel
    let onDone: (String?) -> Void

    var body: some View {
        switch model.stage {
        case .loading:
            ProgressView("Reading the project…")
        case .confirm:
            AddYourselfConfirm(model: model, onStart: { model.start(onDone: onDone) })
        case .starting:
            ProgressView("Starting the camera…")
                .accessibilityIdentifier("add-yourself-starting")
        case .recording:
            AddYourselfRecording(model: model, onStop: { model.stop(onDone: onDone) })
        case .saving:
            ProgressView("Adding you to the project…")
                .accessibilityIdentifier("add-yourself-saving")
        case .failed(let message):
            AddYourselfFailed(
                message: message,
                onRetry: model.canRetry ? { model.retry(onDone: onDone) } : nil,
                onDelete: {
                    Task {
                        await model.cancel()
                        onDone(nil)
                    }
                },
                onClose: { onDone(nil) })
        }
    }
}

/// Place the bubble, then confirm (ADR-084): the composed first frame with the camera bubble on
/// it, the instructions and Start Recording.
private struct AddYourselfConfirm: View {
    @Bindable var model: AddYourselfModel
    let onStart: () -> Void
    @State private var cameras = ExternalCameras()
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    composer(height: composerHeight(geo.size.height))
                    details
                }
                .padding()
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) { startBar }
        .onChange(of: cameras.options) { _, options in
            model.camera = CameraChoices.resolve(model.camera, in: options)
        }
        .onChange(of: model.camera) { model.inputsChanged() }
        .onChange(of: model.microphone) { model.inputsChanged() }
    }

    /// Most of the screen, so the bubble is easy to place; less at accessibility text sizes.
    private func composerHeight(_ available: CGFloat) -> CGFloat {
        max(available * (typeSize.isAccessibilitySize ? 0.45 : 0.6), 220)
    }

    @ViewBuilder private func composer(height: CGFloat) -> some View {
        if let still = model.still {
            VStack(alignment: .leading, spacing: 8) {
                AddYourselfComposer(model: model, still: still, image: model.stillImage)
                    .frame(height: height)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                if model.durationNs > 1_000_000_000 { frameScrubber }
                Text("Drag the bubble to where you want to appear. Pinch or drag a corner to resize it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Image(systemName: "person.crop.square.badge.video")
                .font(.system(size: 48))
                .foregroundStyle(.tint)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
    }

    /// Which frame of the recording to place the bubble on.
    private var frameScrubber: some View {
        HStack(spacing: 10) {
            Image(systemName: "film").foregroundStyle(.secondary).accessibilityHidden(true)
            Slider(
                value: Binding(
                    get: { Double(model.stillAtNs) },
                    set: { model.stillAtNs = Int64($0) }),
                in: 0...Double(max(model.durationNs - 1, 1))
            ) { editing in
                if !editing { Task { await model.loadStill(after: .milliseconds(100)) } }
            }
            .accessibilityLabel("Frame to compose on")
            .accessibilityValue(AddYourselfModel.time(model.stillAtNs))
            .accessibilityIdentifier("add-yourself-frame")
            Text(AddYourselfModel.time(model.stillAtNs))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var details: some View {
        Text(
            "Record yourself while \u{201C}\(model.clip?.title ?? "this project")\u{201D} plays. "
                + (model.microphone
                    ? "The \(model.cameraName) and microphone are added to the project as a camera bubble "
                        + "and a sound track."
                    : "The \(model.cameraName) is added to the project as a camera bubble, without sound.")
        )
        .fixedSize(horizontal: false, vertical: true)
        // ADR-080: with a USB camera plugged into the iPad, choose which camera records.
        if cameras.options.count > 2 {
            LabeledContent("Camera") {
                CameraChoicePicker(choice: $model.camera, options: cameras.options)
            }
            .accessibilityIdentifier("add-yourself-camera")
        }
        Toggle("Microphone", isOn: $model.microphone)
            .accessibilityIdentifier("add-yourself-microphone")
        if model.headphones {
            Label("Headphones are connected, so the clip plays aloud.", systemImage: "headphones")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("add-yourself-headphones")
        } else {
            Label(
                model.microphone
                    ? "No headphones: the clip plays silently so the microphone records only you. "
                        + "Connect headphones to hear it."
                    : "No headphones: the clip plays silently. Connect headphones to hear it.",
                systemImage: "speaker.slash"
            )
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("add-yourself-headphones")
        }
        if let notice = AddYourselfSession.noSoundNotice(microphone: model.microphone) {
            Label(notice, systemImage: "mic.slash")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("add-yourself-no-sound")
        }
        Label("This can't be undone.", systemImage: "exclamationmark.triangle")
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Always in view below the composer, so it never needs a scroll on a phone.
    private var startBar: some View {
        Button(action: onStart) {
            Label("Start Recording", systemImage: "record.circle")
                .frame(maxWidth: 720, minHeight: 44)
        }
        .buttonStyle(.borderedProminent).tint(.accentFill)
        .accessibilityHint(
            "Plays the clip and records you with the \(model.cameraName)\(model.microphone ? " and microphone" : "")."
        )
        .accessibilityIdentifier("add-yourself-start")
        .padding(.horizontal)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
        .overlay(alignment: .top) { Divider() }
    }
}

private struct AddYourselfRecording: View {
    let model: AddYourselfModel
    let onStop: () -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let still = model.still, let player = model.session?.player.player {
            composed(still, player)
        } else {
            plain
        }
    }

    /// The clip framed as the editor frames it, the bubble where it was placed (ADR-084).
    private func composed(_ still: ComposeStill, _ player: AVPlayer) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 12) {
                status
                AddYourselfComposer(
                    model: model, still: still, image: model.stillImage, interactive: false, player: player
                )
                .frame(maxHeight: .infinity)
                stopButton
            }
            .padding()
        }
        .environment(\.colorScheme, .dark)
        .toolbarBackground(.black, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private var stopButton: some View {
        Button(action: onStop) {
            Label("Stop", systemImage: "stop.fill")
                .font(.headline)
                .frame(minWidth: 140, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .accessibilityLabel("Stop and add the recording")
        .accessibilityIdentifier("add-yourself-stop")
    }

    /// Without the composed frame: the clip fills the screen, the bubble in the corner.
    private var plain: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            if let player = model.session?.player.player {
                ClipPlayerView(player: player)
                    .ignoresSafeArea(edges: .horizontal)
            }
            VStack(spacing: 12) {
                // At accessibility text sizes the status gets the full width, the bubble goes
                // under it.
                let top =
                    typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 12))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                top {
                    status
                    bubble
                }
                Spacer(minLength: 0)
                stopButton
            }
            .padding()
        }
        // The take is shown on black, like the camera: keep the bar and the overlays dark in
        // light mode too, so nothing is black on black.
        .environment(\.colorScheme, .dark)
        .toolbarBackground(.black, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private var time: String {
        "\(AddYourselfModel.time(model.elapsedNs)) of \(AddYourselfModel.time(model.durationNs))"
    }

    private var status: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "record.circle.fill")
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text("Recording")
                    Text(time).monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recording")
                    Text(time).monospacedDigit()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if !model.headphones {
                Image(systemName: "speaker.slash.fill")
                    .accessibilityLabel("Clip muted")
            }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("add-yourself-status")
    }

    @ViewBuilder private var bubble: some View {
        let size: CGFloat = sizeClass == .regular ? 160 : 110
        Group {
            if let session = model.previewSession {
                CameraBubbleView(session: session)
            } else {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement()
                .accessibilityLabel("Camera")
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 2))
    }
}

private struct AddYourselfFailed: View {
    let message: String
    let onRetry: (() -> Void)?
    let onDelete: () -> Void
    let onClose: () -> Void
    @State private var asking = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Label {
                    Text(message)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("add-yourself-error")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Error")
                }
                if let onRetry {
                    Text(
                        "Your recording is kept. The editor also offers to add it when you open the project."
                    )
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    Button(action: onRetry) {
                        Text("Try Again").frame(minWidth: 120, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).tint(.accentFill)
                    .accessibilityIdentifier("add-yourself-retry")
                }
                Button(action: onClose) {
                    Text(onRetry == nil ? "Close" : "Add Later").frame(minWidth: 120, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("add-yourself-close")
                if onRetry != nil {
                    Button(role: .destructive) {
                        asking = true
                    } label: {
                        Text("Delete Recording…").frame(minWidth: 120, minHeight: 44)
                    }
                    .accessibilityIdentifier("add-yourself-delete")
                    .confirmationDialog(
                        "Delete this recording of you?", isPresented: $asking, titleVisibility: .visible
                    ) {
                        Button("Delete Recording", role: .destructive, action: onDelete)
                    }
                }
            }
            .padding()
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }
}
