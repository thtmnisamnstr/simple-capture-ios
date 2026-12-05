import AVFoundation
import Observation
import SwiftUI
import UIKit

/// "Add yourself afterward" (docs/PLAN.md D.7, M7.4): confirm (there is no undo), then the
/// project's clip plays while the front camera and microphone record; the new tracks are
/// appended with `add_tracks` and `onDone(projectDir)` reopens the editor.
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
            // D.6: leaving the app stops the take and keeps what was recorded.
            if phase == .background { model?.stop(onDone: onDone) }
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
    let app: AppModel
    let projectDir: String
    /// Front unless Screen + Camera chose Back; a USB camera can be chosen before starting.
    var camera: CameraChoice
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

    func start(onDone: @escaping (String?) -> Void) {
        guard stage == .confirm, let clip else { return }
        guard let client = app.client else {
            stage = .failed(app.startupError ?? "The engine did not start.")
            return
        }
        stage = .starting
        doneHandler = onDone
        Task {
            let source = AddYourselfSession.makeSource(camera: camera)
            if let denied = await AddYourselfSession.requestAccess(for: source) {
                stage = .failed(denied)
                return
            }
            if cancelled { return }
            let work = app.paths.tmp.appendingPathComponent("add-yourself", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            let s = AddYourselfSession(
                client: client, projectDir: projectDir, clip: clip, source: source, workDir: work)
            s.camera = camera
            // Cleared in stop() and cancel(), which breaks the model → session → handler cycle.
            s.recorder.setInterruptionHandler { _ in
                Task { @MainActor in self.stopAfterInterruption() }
            }
            session = s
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
        Task {
            defer { ScreenAwake.shared.set("add-yourself", false) }
            do {
                _ = try await session.finish()
                onDone(projectDir)
            } catch {
                stage = .failed("You could not be added: \(error.localizedDescription)")
            }
        }
    }

    func cancel() async {
        cancelled = true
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
            AddYourselfFailed(message: message, onClose: { onDone(nil) })
        }
    }
}

private struct AddYourselfConfirm: View {
    @Bindable var model: AddYourselfModel
    let onStart: () -> Void
    @State private var cameras = ExternalCameras()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "person.crop.square.badge.video")
                    .font(.system(size: 48))
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                Text(
                    "Record yourself while \u{201C}\(model.clip?.title ?? "this project")\u{201D} plays. "
                        + "The \(model.cameraName) and microphone are added to the project as a camera bubble "
                        + "and a sound track."
                )
                .fixedSize(horizontal: false, vertical: true)
                // ADR-080: with a USB camera plugged into the iPad, choose which camera records.
                if cameras.options.count > 2 {
                    LabeledContent("Camera") {
                        CameraChoicePicker(choice: $model.camera, options: cameras.options)
                    }
                    .accessibilityIdentifier("add-yourself-camera")
                }
                if model.headphones {
                    Label("Headphones are connected, so the clip plays aloud.", systemImage: "headphones")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("add-yourself-headphones")
                } else {
                    Label(
                        "No headphones: the clip plays silently so the microphone records only you. "
                            + "Connect headphones to hear it.",
                        systemImage: "speaker.slash"
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("add-yourself-headphones")
                }
                Label("This can't be undone.", systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onStart) {
                    Label("Start Recording", systemImage: "record.circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(.accentFill)
                .accessibilityHint(
                    "Plays the clip and records you with the \(model.cameraName) and microphone."
                )
                .accessibilityIdentifier("add-yourself-start")
            }
            .padding()
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: cameras.options) { _, options in
            model.camera = CameraChoices.resolve(model.camera, in: options)
        }
    }
}

private struct AddYourselfRecording: View {
    let model: AddYourselfModel
    let onStop: () -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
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
    let onClose: () -> Void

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
                Button(action: onClose) {
                    Text("Close").frame(minWidth: 120, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("add-yourself-close")
            }
            .padding()
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }
}
