import AVFoundation
import Observation
import SwiftUI

/// Records a camera take in the editor (desktop ADR-080, iOS ADR-065): the camera and microphone
/// record while the timeline plays from the playhead (silent unless asked, so the microphone
/// hears only you); on Stop, or at the end of the timeline, the take goes on the camera lane at
/// that playhead as one undo step. Any number of takes; each can then be cut, moved and placed.
@Observable
final class CameraTakeModel {
    enum Stage: Equatable {
        case ready
        case starting
        case countdown(Int)
        case recording
        case saving
        case failed(String)

        var busy: Bool { self != .ready && !isFailed }
        var isFailed: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    let editor: EditorModel
    var camera: CameraChoice = .front
    var playSound = AudioRoute.headphonesConnected
    private(set) var stage: Stage = .ready
    private(set) var recorder: AddYourselfRecorder?
    private var t0: Int64 = 0
    private var startPlayhead: Int64 = 0
    private var workDir: URL?
    private var audio = false
    private var watcher: Task<Void, Never>?

    init(editor: EditorModel) {
        self.editor = editor
    }

    /// The capture session to preview (the real camera only).
    var previewSession: AVCaptureSession? { (recorder?.source as? CameraCaptureSource)?.session }

    var elapsedNs: Int64 { recorder?.elapsedNs ?? 0 }

    func record() {
        guard stage == .ready || stage.isFailed else { return }
        stage = .starting
        Task { await start() }
    }

    private func start() async {
        if let denied = await AddYourselfSession.requestAccess() {
            stage = .failed(denied)
            return
        }
        let source = AddYourselfSession.makeSource(camera: camera)
        let dir = URL(fileURLWithPath: editor.projectDir).appendingPathComponent(".takes", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        workDir = dir
        let r = AddYourselfRecorder(source: source, workDir: dir)
        recorder = r
        do {
            try AudioSessionCoordinator.shared.beginRecording()
            audio = true
        } catch {
            audio = false
        }
        do {
            try await r.start()
        } catch {
            await fail("The camera could not start: \(error.localizedDescription)")
            return
        }
        if editor.playing { await editor.pause() }
        for n in [3, 2, 1] {
            stage = .countdown(n)
            try? await Task.sleep(for: .seconds(1))
            if stage != .countdown(n) { return }
        }
        startPlayhead = editor.playheadNs
        await editor.setPlaybackMuted(!playSound)
        await editor.play()
        t0 = HostTime.nowNs()
        r.arm(t0HostNs: t0, durationNs: max(editor.durationNs - startPlayhead, 0))
        stage = .recording
        Announce.say("Recording your camera.")
        watcher = Task { [weak self] in
            // The end of the timeline stops the take.
            while let self, self.stage == .recording {
                try? await Task.sleep(for: .milliseconds(200))
                if self.stage == .recording, !self.editor.playing { await self.stop() }
            }
        }
    }

    func stop() async {
        guard stage == .recording, let r = recorder else { return }
        stage = .saving
        let stopHost = HostTime.nowNs()
        watcher?.cancel()
        await editor.pause()
        await editor.setPlaybackMuted(false)
        endAudio()
        do {
            let spec = try await r.finish(stopHostNs: stopHost)
            guard let camera = spec.tracks.first(where: { $0.kind == .camera }) else {
                throw CaptureError.message("No video arrived from the camera.")
            }
            let take = TakeSpec(
                camera: camera, mic: spec.tracks.first { $0.kind == .mic }, device: spec.device, t0RecNs: 0,
                endRecNs: max(stopHost - t0, 0), atTlNs: startPlayhead)
            try await editor.addTake(take)
            cleanUp()
            recorder = nil
            stage = .ready
            Announce.say("The camera take was added.")
        } catch {
            await fail("The take could not be added. \(EngineErrorText.of(error))")
        }
    }

    /// Throws the take away (Cancel, or leaving the editor).
    func cancel() async {
        watcher?.cancel()
        if stage == .recording {
            await editor.pause()
        }
        await editor.setPlaybackMuted(false)
        await recorder?.cancel()
        recorder = nil
        endAudio()
        cleanUp()
        stage = .ready
    }

    private func fail(_ message: String) async {
        await recorder?.cancel()
        recorder = nil
        endAudio()
        cleanUp()
        stage = .failed(message)
    }

    private func endAudio() {
        if audio { AudioSessionCoordinator.shared.endRecording() }
        audio = false
    }

    private func cleanUp() {
        if let workDir { try? FileManager.default.removeItem(at: workDir) }
        workDir = nil
    }
}

/// The controls for recording a take, in a short sheet over the editor so its preview stays in
/// view while the timeline plays.
struct CameraTakeSheet: View {
    @State var model: CameraTakeModel
    @State private var cameras = ExternalCameras()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                HStack(alignment: .center, spacing: 16) {
                    bubble
                    VStack(alignment: .leading, spacing: 8) {
                        status
                        if !model.stage.busy {
                            CameraChoicePicker(choice: $model.camera, options: cameras.options)
                                .accessibilityIdentifier("take-camera")
                            Toggle("Play the video's sound", isOn: $model.playSound)
                                .accessibilityHint("Use headphones, or the microphone records it too.")
                                .accessibilityIdentifier("take-sound")
                        }
                    }
                }
                button
            }
            .padding()
            .navigationTitle("Record Camera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        Task {
                            await model.cancel()
                            dismiss()
                        }
                    }
                    .disabled(model.stage == .saving)
                    .accessibilityIdentifier("take-cancel")
                }
            }
        }
        .presentationDetents([.height(300), .medium])
        .presentationBackgroundInteraction(.enabled(upThrough: .height(300)))
        .interactiveDismissDisabled(model.stage.busy)
        .onDisappear { Task { await model.cancel() } }
        .onChange(of: cameras.options) { _, options in
            if !model.stage.busy { model.camera = CameraChoices.resolve(model.camera, in: options) }
        }
        .accessibilityIdentifier("take-sheet")
    }

    @ViewBuilder private var bubble: some View {
        ZStack {
            Circle().fill(Color(uiColor: .secondarySystemBackground))
            if let session = model.previewSession {
                CameraBubbleView(session: session).clipShape(Circle())
            } else {
                Image(systemName: "person.fill").font(.largeTitle).foregroundStyle(.secondary)
            }
            if case .countdown(let n) = model.stage {
                Text("\(n)").font(.system(size: 56, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .shadow(radius: 6)
                    .accessibilityLabel("Starts in \(n)")
            }
        }
        .frame(width: 110, height: 110)
    }

    @ViewBuilder private var status: some View {
        switch model.stage {
        case .ready:
            Text("Records from the playhead while the video plays. Stop when you're done.")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            if let notice = AddYourselfSession.noSoundNotice {
                Label(notice, systemImage: "mic.slash")
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("take-no-sound")
            }
        case .starting: Text("Starting the camera…")
        case .countdown: Text("Get ready…")
        case .recording:
            SwiftUI.TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Label(RecordModel.formatElapsed(model.elapsedNs), systemImage: "record.circle")
                    .foregroundStyle(.red)
                    .font(.headline.monospacedDigit())
            }
            .accessibilityIdentifier("take-recording")
        case .saving: Label("Adding the take…", systemImage: "hourglass")
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("take-failed")
        }
    }

    @ViewBuilder private var button: some View {
        if model.stage == .recording {
            Button {
                Task { await model.stop() }
            } label: {
                Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .accessibilityLabel("Stop and add the take")
            .accessibilityIdentifier("take-stop")
        } else {
            Button {
                model.record()
            } label: {
                Label("Record", systemImage: "record.circle").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(model.stage.busy)
            .accessibilityIdentifier("take-record")
        }
    }
}

/// Front and Back as a segmented control; a menu once a USB camera is connected (ADR-080), since
/// its name may be long.
struct CameraChoicePicker: View {
    @Binding var choice: CameraChoice
    let options: [CameraChoice]

    var body: some View {
        if options.count > 2 {
            Picker("Camera", selection: $choice) {
                ForEach(options) { c in
                    Label(c.title, systemImage: c.isExternal ? "video" : "camera").tag(c)
                }
            }
            .pickerStyle(.menu)
        } else {
            Picker("Camera", selection: $choice) {
                ForEach(options) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }
}
