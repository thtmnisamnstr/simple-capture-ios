import AVFoundation
import Observation
import SwiftUI

nonisolated enum TakeKind: String, Identifiable, Sendable {
    case camera
    case voice

    var id: String { rawValue }
}

/// Records a camera take in the editor (desktop ADR-080, iOS ADR-065): the camera and microphone
/// record while the timeline plays from the playhead (silent unless asked, so the microphone
/// hears only you); on Stop, or at the end of the timeline, the take goes on the camera lane at
/// that playhead as one undo step. Any number of takes; each can then be cut, moved and placed.
/// A voice-over (desktop ADR-106) is the same with the microphone alone and a lane of its own.
@Observable
final class TakeModel {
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
    let kind: TakeKind
    var camera: CameraChoice = .front
    var microphone = RecordingDefaults.load().microphone
    var playSound = AudioRoute.headphonesConnected
    private(set) var stage: Stage = .ready
    private(set) var recorder: AddYourselfRecorder?
    private var t0: Int64 = 0
    private var startPlayhead: Int64 = 0
    /// The take being recorded, or one that could not be added yet.
    private var pending: KeptTake?
    var canRetry: Bool { pending != nil && stage.isFailed }
    private var audio = false
    private var watcher: Task<Void, Never>?
    /// Counts takes and cancels, so a start that was cancelled meanwhile knows to stop.
    private var attempt = 0

    init(editor: EditorModel, kind: TakeKind = .camera) {
        self.editor = editor
        self.kind = kind
    }

    /// The capture session to preview (the real camera only).
    var previewSession: AVCaptureSession? { (recorder?.source as? CameraCaptureSource)?.session }

    var elapsedNs: Int64 { recorder?.elapsedNs ?? 0 }

    func record() {
        guard stage == .ready || stage.isFailed else { return }
        pending = nil
        stage = .starting
        attempt += 1
        let mine = attempt
        Task { await start(mine) }
    }

    private func start(_ mine: Int) async {
        let denied =
            kind == .voice
            ? await AddYourselfSession.requestVoiceAccess()
            : await AddYourselfSession.requestAccess(microphone: microphone)
        guard mine == attempt else { return }
        if let denied {
            stage = .failed(denied)
            return
        }
        let source =
            kind == .voice
            ? AddYourselfSession.makeVoiceSource()
            : AddYourselfSession.makeSource(camera: camera, microphone: microphone)
        let r = AddYourselfRecorder(
            source: source, workDir: KeptTake.newFolder(in: editor.projectDir), voiceOnly: kind == .voice)
        r.setInterruptionHandler { [weak self] _ in
            Task { @MainActor in await self?.interrupted() }
        }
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
            guard mine == attempt else { return }
            await fail(
                "The \(kind == .voice ? "microphone" : "camera") could not start: \(error.localizedDescription)"
            )
            return
        }
        guard mine == attempt else { return }
        if editor.playing { await editor.pause() }
        guard mine == attempt else { return }
        for n in [3, 2, 1] {
            stage = .countdown(n)
            try? await Task.sleep(for: .seconds(1))
            guard mine == attempt else { return }
        }
        startPlayhead = editor.playheadNs
        await editor.setPlaybackMuted(!playSound)
        guard mine == attempt else { return }
        await editor.play()
        guard mine == attempt else {
            await editor.pause()
            return
        }
        t0 = HostTime.nowNs()
        let left = max(editor.durationNs - startPlayhead, 0)
        r.arm(t0HostNs: t0, durationNs: left)
        keep(r.draft(), endRecNs: left, finished: false)
        stage = .recording
        Announce.say(kind == .voice ? "Recording your voice." : "Recording your camera.")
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
            keep(
                try await r.finish(stopHostNs: stopHost), endRecNs: max(stopHost - t0, 0), finished: true)
        } catch {
            if (try? await pending?.ready()) != nil {
                recorder = nil
                stage = .failed("The take was cut short. \(EngineErrorText.of(error))")
                return
            }
            await fail("The take could not be saved. \(EngineErrorText.of(error))")
            return
        }
        await add()
    }

    private func keep(_ spec: AddTracksSpec, endRecNs: Int64, finished: Bool) {
        guard let recorder else { return }
        let mic = spec.tracks.first { $0.kind == .mic }
        let note: KeptTake.Note
        if kind == .voice {
            guard let mic else { return }
            let voice = VoiceSpec(
                mic: mic, device: recorder.configuration?.tracks.first { $0.kind == .mic }?.device,
                atTlNs: startPlayhead)
            note = .init(voice: voice, finished: finished)
        } else {
            guard let camera = spec.tracks.first(where: { $0.kind == .camera }) else { return }
            let take = TakeSpec(
                camera: camera, mic: mic, device: spec.device, t0RecNs: 0, endRecNs: endRecNs,
                atTlNs: startPlayhead)
            note = .init(take: take, finished: finished)
        }
        let kept = KeptTake(folder: recorder.workDir, note: note)
        try? kept.save()
        pending = kept
    }

    /// Another app or a call took the camera: what was recorded until then is the take.
    private func interrupted() async {
        if stage == .recording { await stop() } else if stage.busy, stage != .saving { await cancel() }
    }

    /// Adds a take that could not be added before.
    func retry() async {
        guard canRetry else { return }
        stage = .saving
        await add()
    }

    private func add() async {
        guard let take = pending else { return }
        do {
            try await editor.add(take)
            pending = nil
            recorder = nil
            stage = .ready
            Announce.say(kind == .voice ? "The voice-over was added." : "The camera take was added.")
        } catch {
            recorder = nil
            stage = .failed("The take could not be added. \(EngineErrorText.of(error))")
        }
    }

    /// The sheet or the editor went away: a take being recorded ends and is kept.
    func leave() async {
        guard stage == .recording, let r = recorder else {
            if stage != .saving { await cancel() }
            return
        }
        let stopHost = HostTime.nowNs()
        attempt += 1
        watcher?.cancel()
        stage = .saving
        endAudio()
        if let spec = try? await r.finish(stopHostNs: stopHost) {
            keep(spec, endRecNs: max(stopHost - t0, 0), finished: true)
        }
        recorder = nil
        pending = nil
        stage = .ready
    }

    /// Throws a take being recorded away. One that could not be added stays in the project.
    func cancel() async {
        attempt += 1
        watcher?.cancel()
        if stage == .recording {
            await editor.pause()
        }
        await editor.setPlaybackMuted(false)
        await recorder?.cancel()
        recorder = nil
        endAudio()
        pending = nil
        stage = .ready
    }

    private func fail(_ message: String) async {
        await recorder?.cancel()
        recorder = nil
        endAudio()
        pending = nil
        stage = .failed(message)
    }

    private func endAudio() {
        if audio { AudioSessionCoordinator.shared.endRecording() }
        audio = false
    }
}

/// The controls for recording a take, in a short sheet over the editor so its preview stays in
/// view while the timeline plays.
struct TakeSheet: View {
    @State var model: TakeModel
    @State private var cameras = ExternalCameras()
    @State private var script = Script()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if script.shown {
                    ScriptPanel(
                        script: script, rolling: model.stage == .recording, takeActive: model.stage.busy
                    )
                    .padding(.horizontal)
                }
                ScrollView {
                    AdaptiveStack(spacing: 16) {
                        if model.kind == .camera { bubble }
                        VStack(alignment: .leading, spacing: 8) {
                            status
                            if !model.stage.busy {
                                if model.kind == .camera {
                                    CameraChoicePicker(choice: $model.camera, options: cameras.options)
                                        .accessibilityIdentifier("take-camera")
                                    Toggle("Microphone", isOn: $model.microphone)
                                        .accessibilityIdentifier("take-microphone")
                                }
                                Toggle("Play the video's sound", isOn: $model.playSound)
                                    .accessibilityHint("Use headphones, or the microphone records it too.")
                                    .accessibilityIdentifier("take-sound")
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.top)
                }
                .scrollBounceBehavior(.basedOnSize)
                button.padding()
            }
            .navigationTitle(model.kind == .voice ? "Record Voice" : "Record Camera")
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
                ToolbarItem(placement: .primaryAction) {
                    Toggle(isOn: $script.shown) { Label("Script", systemImage: "text.bubble") }
                        .accessibilityHint("Shows what you want to say while you record.")
                        .accessibilityIdentifier("take-script")
                }
            }
        }
        .presentationDetents(script.shown ? [.fraction(0.7)] : [.height(340), .medium])
        .presentationBackgroundInteraction(
            .enabled(upThrough: script.shown ? .fraction(0.7) : .height(340))
        )
        .interactiveDismissDisabled(model.stage.busy)
        .onDisappear {
            Task {
                await model.leave()
                model.editor.refreshKept()
            }
        }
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
            noSound
        case .starting: Text(model.kind == .voice ? "Starting the microphone…" : "Starting the camera…")
        case .countdown:
            if case .countdown(let n) = model.stage, model.kind == .voice {
                Text("Starts in \(n)…").font(.headline.monospacedDigit())
            } else {
                Text("Get ready…")
            }
            noSound
        case .recording:
            SwiftUI.TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Label(RecordModel.formatElapsed(model.elapsedNs), systemImage: "record.circle")
                    .foregroundStyle(.red)
                    .font(.headline.monospacedDigit())
            }
            .accessibilityIdentifier("take-recording")
            noSound
        case .saving:
            Label(
                model.kind == .voice ? "Adding the voice-over…" : "Adding the take…", systemImage: "hourglass"
            )
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("take-failed")
            if model.canRetry {
                Button("Try Again") { Task { await model.retry() } }
                    .buttonStyle(.bordered)
                    .accessibilityHint("Adds the take you recorded.")
                    .accessibilityIdentifier("take-retry")
            }
        }
    }

    @ViewBuilder private var noSound: some View {
        if model.kind == .camera, let notice = AddYourselfSession.noSoundNotice(microphone: model.microphone)
        {
            Label(notice, systemImage: "mic.slash")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("take-no-sound")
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
