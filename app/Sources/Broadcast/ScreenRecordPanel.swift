import SwiftUI
import UserNotifications

/// The Record screen for Screen and Screen + Camera (ADR-058): what part of the screen to keep,
/// which camera to add, and Record, which opens iOS's screen-recording sheet. While the
/// recording runs (the user is usually in another app) this shows its time and a Stop button;
/// when it ends, the recording is saved as a project and the editor opens.
struct ScreenRecordPanel: View {
    let app: AppModel
    @Binding var source: RecordSource
    var onClose: () -> Void

    @State private var defaults = ScreenRecordingDefaults.load()
    @State private var picker = BroadcastPickerHandle()
    /// The system's own broadcast button, shown when it can't be pressed for the user.
    @State private var systemButtonShown = false
    @State private var editingSelection = false
    @State private var notice: String?
    @State private var liveCamera: LiveScreenCamera?
    @State private var cameraError: String?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var recordings: ScreenRecordings? { app.screenRecordings }
    private var live: BroadcastInbox.Entry? { recordings?.live }
    private var saving: Double? { recordings?.saving }
    private var busy: Bool { live != nil || saving != nil }
    private var withCamera: Bool { source == .screenCamera }
    private var liveCameraSupported: Bool { LiveScreenCamera.isSupported }

    var body: some View {
        ZStack {
            if !systemButtonShown {
                BroadcastPicker(handle: picker)
                    .frame(width: 1, height: 1)
                    .opacity(0.02)
                    .accessibilityHidden(true)
            }
            ScrollView {
                VStack(spacing: 20) {
                    topBar
                    if !busy {
                        SourcePicker(source: $source)
                    }
                    ScreenSketch(
                        area: defaults.area, selection: defaults.selection, camera: withCamera,
                        liveCamera: liveCamera
                    )
                    .frame(maxWidth: 420, maxHeight: 300)
                    .padding(.vertical, 4)
                    if busy {
                        status
                    } else {
                        options
                    }
                    if let message = notice ?? cameraError ?? recordings?.failure {
                        Banner(symbol: "exclamationmark.circle", text: message)
                            .accessibilityIdentifier("record.screen.notice")
                    }
                    if systemButtonShown {
                        VStack(spacing: 8) {
                            BroadcastPicker(handle: picker)
                                .frame(width: 72, height: 72)
                                .background(Circle().fill(Color(uiColor: .secondarySystemBackground)))
                                .accessibilityLabel("Screen recording")
                            Text("Tap to choose simple-capture and start recording.")
                                .font(.footnote)
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("record.system-button")
                    } else {
                        recordButton
                    }
                    Text(footnote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("record.screen.footnote")
                }
                .frame(maxWidth: 560)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .sheet(isPresented: $editingSelection) {
            SelectionEditor(selection: $defaults.selection) {
                defaults.area = .selection
                defaults.save()
            }
        }
        .task(id: cameraKey) { await syncLiveCamera() }
        .task {
            // The Record control or the Live Activity's Stop: the system sheet at once.
            if ControlRequests.shared.takeOpenSheet() {
                try? await Task.sleep(for: .milliseconds(400))
                if live != nil { picker.open() } else { start() }
            }
        }
        .sensoryFeedback(trigger: live?.manifest.id) { old, new in
            new != nil && old == nil ? .start : nil
        }
        .onChange(of: live?.manifest.id) { old, new in
            if new != nil, old == nil { Announce.say("Recording your screen.") }
        }
        .onDisappear {
            // A camera not yet tied to a recording is not needed any more.
            if let cam = liveCamera, cam.broadcastID == nil {
                Task { await cam.cancel() }
                if recordings?.liveCamera === cam { recordings?.liveCamera = nil }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("record.screen-panel")
    }

    private var cameraKey: String { "\(source.rawValue)-\(defaults.camera.rawValue)-\(cameraWaits)" }
    private var cameraWaits: Bool { busy || recordings?.cameraInUse == true }

    // MARK: Parts

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }
            .accessibilityShowsLargeContentViewer()
            .accessibilityLabel("Close")
            .accessibilityHint(busy ? "The screen recording goes on." : "Leaves without recording.")
            .accessibilityIdentifier("record.close")
            Spacer(minLength: 0)
            if let live {
                LiveStatusPill(entry: live)
            }
            Spacer(minLength: 0)
            Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var options: some View {
        VStack(spacing: 12) {
            CapsuleChoices(
                label: "Record", choices: ScreenArea.allCases, selected: defaults.area, title: \.title,
                id: { "record.area.\($0.rawValue)" }
            ) { area in
                defaults.area = area
                defaults.save()
                if area == .selection { editingSelection = true }
            }
            if defaults.area == .selection {
                Button {
                    editingSelection = true
                } label: {
                    Label("Adjust Selection", systemImage: "crop")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("record.selection.edit")
            }
            if withCamera {
                CapsuleChoices(
                    label: "Camera", choices: BroadcastRequest.Camera.allCases, selected: defaults.camera,
                    title: { $0 == .front ? "Front" : "Back" }, id: { "record.screen-camera.\($0.rawValue)" }
                ) { cam in
                    defaults.camera = cam
                    defaults.save()
                }
            }
        }
    }

    private var status: some View {
        VStack(spacing: 8) {
            if let saving {
                ProgressView(value: saving)
                    .accessibilityLabel("Saving the screen recording")
                    .accessibilityIdentifier("record.screen.saving")
                Text("Saving your screen recording…")
                    .font(.headline)
            } else {
                Text("Recording your screen")
                    .font(.headline)
                    .accessibilityIdentifier("record.screen.live")
                Text(
                    "Switch to any app to record it. To stop, tap Stop here, or the red indicator at the top of the screen."
                )
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var recordButton: some View {
        let recording = live != nil
        return Button {
            if recording { picker.open() } else { start() }
        } label: {
            ZStack {
                Circle().strokeBorder(.primary, lineWidth: 4).frame(width: 76, height: 76)
                if recording {
                    RoundedRectangle(cornerRadius: 8).fill(.red).frame(width: 32, height: 32)
                } else {
                    Circle().fill(.red).frame(width: 62, height: 62)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(saving != nil || recordings?.isAvailable != true)
        .accessibilityLabel(recording ? "Stop recording" : "Record the screen")
        .accessibilityHint(
            recording
                ? "Opens the screen recording sheet, where you stop."
                : "Opens the screen recording sheet. Tap Start Broadcast there."
        )
        .accessibilityIdentifier("record.toggle")
    }

    private var footnote: String {
        let selection =
            defaults.area == .selection
            ? " Only the clear part is kept. iOS doesn't let apps draw over other apps, so it isn't outlined "
                + "while you record."
            : ""
        return base + selection
    }

    private var base: String {
        if withCamera {
            return liveCameraSupported
                ? "Your camera stays in a small window while you use other apps, and becomes a bubble in "
                    + "the recording. Turn on the microphone in the sheet that opens."
                : "After you stop, you record your camera while the screen recording plays back, and it "
                    + "becomes a bubble. Turn on the microphone in the sheet that opens."
        }
        return "Records everything on your screen, including other apps, and their sound. Turn on the "
            + "microphone in the sheet that opens."
    }

    // MARK: Actions

    private func start() {
        notice = nil
        recordings?.clearFailure()
        defaults.save()
        let camera = withCamera ? defaults.camera : nil
        let request = BroadcastRequest(
            camera: camera, liveCamera: camera != nil && liveCamera?.running == true,
            region: defaults.area == .selection ? defaults.selection : nil, fps: RecordingDefaults.load().fps,
            requestedAt: Date())
        recordings?.request(request)
        Task {
            await Self.askForSavedNotice()
            openPicker()
        }
    }

    /// Asks once whether simple-capture may say "Screen recording saved" when a recording ends
    /// while you're in another app (ADR-063).
    private static func askForSavedNotice() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert])
    }

    private func openPicker() {
        if !picker.open() {
            systemButtonShown = true
        }
    }

    /// Screen + Camera on a device that keeps the camera running in other apps: the camera
    /// starts here, so the bubble is live.
    private func syncLiveCamera() async {
        guard !cameraWaits else { return }
        let wanted = withCamera && liveCameraSupported
        if let cam = liveCamera, !wanted || !cam.running || cam.camera != defaults.camera {
            liveCamera = nil
            // A camera that recorded belongs to its recording now.
            if cam.broadcastID == nil {
                if recordings?.liveCamera === cam { recordings?.liveCamera = nil }
                await cam.cancel()
            }
        }
        guard wanted, liveCamera == nil else { return }
        let cam = LiveScreenCamera(
            camera: defaults.camera,
            workDir: app.paths.tmp.appendingPathComponent("live-camera", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true))
        do {
            try await cam.start()
            guard !Task.isCancelled else {
                await cam.cancel()
                return
            }
            liveCamera = cam
            recordings?.liveCamera = cam
            cameraError = nil
        } catch {
            if !Task.isCancelled { cameraError = error.localizedDescription }
        }
    }
}

/// Screen, Camera, or Screen + Camera: three tiles, an icon over each name, so all three fit
/// side by side on an iPhone (a column at accessibility text sizes).
struct SourcePicker: View {
    @Binding var source: RecordSource
    var folded = false

    var body: some View {
        if folded {
            ChoiceMenu(
                label: "Source", symbol: source.symbol, choices: RecordSource.allCases, title: \.title,
                selection: $source
            )
            .accessibilityIdentifier("record.sources")
        } else {
            buttons
        }
    }

    private var buttons: some View {
        RowOrColumn(spacing: 6) {
            ForEach(RecordSource.allCases, id: \.self) { s in
                let on = s == source
                Button {
                    source = s
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: s.symbol)
                            .font(.title3)
                            .accessibilityHidden(true)
                        Text(s.title)
                            .font(.footnote.weight(on ? .bold : .regular))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(minWidth: 88, minHeight: 56)
                    .foregroundStyle(on ? Color(uiColor: .systemBackground) : Color(uiColor: .label))
                    .background(
                        on ? Color(uiColor: .label) : Color.clear, in: RoundedRectangle(cornerRadius: 16))
                }
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("record.source.\(s.rawValue)")
            }
        }
        .padding(6)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Source")
    }
}

/// A row of capsule buttons, one selected; a column at large text sizes.
struct CapsuleChoices<Choice: Hashable>: View {
    let label: String
    let choices: [Choice]
    let selected: Choice
    let title: (Choice) -> String
    let id: (Choice) -> String
    let pick: (Choice) -> Void

    var body: some View {
        RowOrColumn(spacing: 8) {
            ForEach(choices, id: \.self) { c in
                let on = c == selected
                Button {
                    pick(c)
                } label: {
                    HStack(spacing: 4) {
                        if on { Image(systemName: "checkmark").accessibilityHidden(true) }
                        Text(title(c)).fontWeight(on ? .bold : .regular)
                    }
                    .padding(.horizontal, 14)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(on ? AnyShapeStyle(.thickMaterial) : AnyShapeStyle(.clear), in: Capsule())
                }
                .foregroundStyle(.primary)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier(id(c))
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// A picture of the screen: the part that will be kept, and the camera bubble.
struct ScreenSketch: View {
    let area: ScreenArea
    let selection: CGRect
    let camera: Bool
    let liveCamera: LiveScreenCamera?

    var body: some View {
        GeometryReader { geo in
            let screen = SelectionEditor.screenRect(in: geo.size)
            let kept =
                area == .selection
                ? CGRect(
                    x: screen.minX + selection.minX * screen.width,
                    y: screen.minY + selection.minY * screen.height,
                    width: selection.width * screen.width, height: selection.height * screen.height)
                : screen
            ZStack(alignment: .topLeading) {
                HomeScreenPicture()
                    .frame(width: screen.width, height: screen.height)
                    .offset(x: screen.minX, y: screen.minY)
                if area == .selection {
                    OutsideDimming(screen: screen, kept: kept)
                    Rectangle()
                        .strokeBorder(.white, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .frame(width: kept.width, height: kept.height)
                        .offset(x: kept.minX, y: kept.minY)
                }
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(.secondary, lineWidth: 2)
                    .frame(width: screen.width, height: screen.height)
                    .offset(x: screen.minX, y: screen.minY)
                if camera {
                    let d = min(kept.width, kept.height) * 0.32
                    bubble
                        .frame(width: d, height: d)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(.primary, lineWidth: 2))
                        .offset(x: kept.maxX - d - 10, y: kept.maxY - d - 10)
                }
            }
        }
        .frame(minHeight: 200, idealHeight: 280)
        .accessibilityElement()
        .accessibilityLabel(
            area == .selection ? "Recording a selection of the screen" : "Recording the entire screen"
        )
        .accessibilityValue(camera ? "With a camera bubble" : "")
        .accessibilityIdentifier("record.screen.sketch")
    }

    @ViewBuilder
    private var bubble: some View {
        if let liveCamera {
            LivePreview(view: liveCamera.pip.sourceView)
        } else {
            ZStack {
                Circle().fill(Color(uiColor: .tertiarySystemFill))
                Image(systemName: "person.fill").foregroundStyle(.secondary)
            }
        }
    }
}

struct LivePreview: UIViewRepresentable {
    let view: SampleDisplayView

    func makeUIView(context: Context) -> SampleDisplayView { view }
    func updateUIView(_ uiView: SampleDisplayView, context: Context) {}
}

/// "Recording 01:23" for a recording in progress.
struct LiveStatusPill: View {
    let entry: BroadcastInbox.Entry

    var body: some View {
        SwiftUI.TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let ns = entry.manifest.t0HostNs.map { max(HostTime.nowNs() - $0, 0) } ?? 0
            HStack(spacing: 8) {
                Image(systemName: "record.circle").foregroundStyle(.red).accessibilityHidden(true)
                Text("Recording").font(.headline)
                Text(RecordModel.formatElapsed(ns)).font(.headline.monospacedDigit())
                    .accessibilityLabel("Elapsed time")
                    .accessibilityValue(RecordModel.spokenElapsed(ns))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("record.screen.status")
        }
    }
}

/// The screen recording's state wherever the Record screen is not showing (ADR-063): running
/// (with the time and a way back to Stop), being saved, or failed.
struct ScreenRecordingStatus: View {
    let recordings: ScreenRecordings
    var openRecord: () -> Void

    var body: some View {
        if let live = recordings.live {
            HStack(spacing: 12) {
                LiveStatusPill(entry: live)
                Spacer(minLength: 0)
                Button("Stop…", action: openRecord)
                    .buttonStyle(.bordered)
                    .accessibilityHint("Opens the Record screen, where you stop the screen recording.")
                    .accessibilityIdentifier("library.recording.stop")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("library.recording")
        } else if let saving = recordings.saving {
            VStack(alignment: .leading, spacing: 6) {
                Text("Saving your screen recording…").font(.callout)
                ProgressView(value: saving)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("library.recording.saving")
        } else if let failure = recordings.failure {
            HStack(alignment: .top) {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Dismiss") { recordings.clearFailure() }
                    .buttonStyle(.bordered)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("library.recording.failed")
        }
    }
}
