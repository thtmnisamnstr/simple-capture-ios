import AVFoundation
import SCLink
import SCLinkProtocol
import SwiftUI

/// Your Devices › a Mac › Record for This Mac (desktop ADR-086, ADR-071): this phone offers its
/// microphone and/or a camera to the Mac's recorder, then follows the Mac: waiting, connected,
/// ready (the Mac's countdown), recording or paused, sending, done. Camera mode shows a preview
/// for framing and can dim the screen; Mic mode goes on with the phone locked. Captures the Mac
/// has not collected yet are listed and can be deleted.
struct CaptureForMacScreen: View {
    let capture: MacCaptureSession
    let macName: String
    /// The Mac's link device id; nil accepts any paired Mac.
    let macID: String?

    @AppStorage("capture.mic") private var mic = true
    @AppStorage("capture.camera") private var camera = false
    @AppStorage("capture.lens") private var lens = Lens.front
    @State private var dimmed = false
    @State private var confirmStop = false
    @State private var confirmLeave = false
    @State private var deleting: CaptureRecord?
    @State private var permissionText: String?
    @State private var starting = false

    enum Lens: String, CaseIterable, Identifiable {
        case front, back
        var id: Self { self }
        var title: String { self == .front ? "Front" : "Back" }
        var wire: CaptureLens { self == .front ? .front : .back }
    }

    private var inMode: Bool { capture.roles != nil }
    private var live: Bool { capture.holdsListener }
    private var shownMac: String { capture.macName ?? macName }
    private var device: String { LinkDeviceDescription.name() }

    var body: some View {
        List {
            if inMode {
                statusSection
                if capture.roles?.camera != nil { previewSection }
                controlsSection
            } else {
                setupSection
            }
            capturesSection
        }
        .accessibilityIdentifier("capture-screen")
        .safeAreaInset(edge: .bottom) {
            if !inMode {
                Button {
                    Task { await start() }
                } label: {
                    Label("Start", systemImage: "record.circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(.accentFill)
                .controlSize(.large)
                .disabled((!mic && !camera) || starting)
                .accessibilityIdentifier("capture-start")
                .padding()
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .background(.bar)
            } else if capture.state == .recording || capture.state == .paused {
                Button {
                    confirmStop = true
                } label: {
                    Label("Stop Recording Here", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(.accentFill)
                .controlSize(.large)
                .accessibilityHint("Stops this \(UIDevice.current.model)'s part; the Mac keeps recording.")
                .accessibilityIdentifier("capture-stop")
                .padding()
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
        }
        .navigationTitle("Record for This Mac")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if dimmed { dimOverlay }
        }
        .onAppear { capture.screenShown() }
        .onDisappear { Task { await capture.screenHidden() } }
        .confirmationDialog(
            "Stop recording on this \(UIDevice.current.model)?", isPresented: $confirmStop,
            titleVisibility: .visible
        ) {
            Button("Stop Recording", role: .destructive) { Task { await capture.stopFromPhone() } }
        } message: {
            Text("\(shownMac) keeps recording without it. What was recorded so far is kept for \(shownMac).")
        }
        .confirmationDialog(
            "Stop recording for \(shownMac)?", isPresented: $confirmLeave, titleVisibility: .visible
        ) {
            Button("Stop and Finish", role: .destructive) { Task { await capture.leave() } }
        } message: {
            Text("\(shownMac) keeps recording without this \(UIDevice.current.model).")
        }
        .confirmationDialog(
            "Delete this recording?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { record in
            Button("Delete", role: .destructive) { capture.delete(record.session) }
        } message: { record in
            Text("\(record.info?.mac_name ?? "The Mac") hasn't collected it yet.")
        }
    }

    // MARK: Setup

    private var setupSection: some View {
        Section {
            Toggle(isOn: $mic) {
                Label {
                    Self.wrapping("Mic for Mac")
                } icon: {
                    Image(systemName: "mic")
                }
            }
            .accessibilityIdentifier("capture-mic")
            Toggle(isOn: $camera) {
                Label {
                    Self.wrapping("Camera for Mac")
                } icon: {
                    Image(systemName: "video")
                }
            }
            .accessibilityIdentifier("capture-camera")
            if camera {
                Picker("Camera", selection: $lens) {
                    ForEach(Lens.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("capture-lens")
            }
            if let permissionText {
                VStack(alignment: .leading, spacing: 8) {
                    Label(permissionText, systemImage: "exclamationmark.triangle")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("capture-permission")
            }
        } footer: {
            Text(
                "\(shownMac) records with this \(UIDevice.current.model)'s microphone or camera, in step with the "
                    + "screen, and collects the recording when it stops. Only what is switched on here is recorded. With "
                    + "the microphone, recording goes on "
                    + "when this \(UIDevice.current.model) is locked; with the camera, keep simple-capture open."
            )
        }
    }

    private func start() async {
        starting = true
        defer { starting = false }
        permissionText = nil
        if mic, !(await Self.allowed(.audio)) {
            permissionText = "simple-capture can't use the microphone. You can change this in Settings."
            return
        }
        if camera, !(await Self.allowed(.video)) {
            permissionText = "simple-capture can't use the camera. You can change this in Settings."
            return
        }
        await capture.enter(
            CaptureOfferRoles(mic: mic, camera: camera ? lens.wire : nil), macID: macID, macName: macName)
    }

    /// Asks for the microphone or camera; synthetic sources (the simulator) need neither.
    private static func allowed(_ media: AVMediaType) async -> Bool {
        if RecordLaunchOptions.current.synthetic { return true }
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: media)
        default: return false
        }
    }

    // MARK: In the mode

    private var statusSection: some View {
        Section {
            SwiftUI.TimelineView(.periodic(from: .now, by: 1)) { _ in
                let text = Self.statusText(
                    state: capture.state, device: device, mac: shownMac, elapsedNs: capture.elapsedNs,
                    sending: capture.sending, merged: capture.merged, failure: capture.failure)
                Label {
                    Text(text)
                        .font(.title3.bold())
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: Self.symbol(capture.state, merged: capture.merged))
                        .foregroundStyle(capture.state == .recording ? .red : .accentColor)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    Self.spokenStatus(
                        state: capture.state, text: text, mac: shownMac, elapsedNs: capture.elapsedNs)
                )
                .accessibilityIdentifier("capture-status")
            }
            if capture.state == .finished, let ended = capture.ended, ended != CaptureEnded.stopped {
                Text(MacCaptureSession.describe(ended) + " What was recorded is kept for \(shownMac).")
                    .accessibilityIdentifier("capture-ended")
            }
            if let warning = capture.warning, live {
                Label(warning, systemImage: "thermometer.high").accessibilityIdentifier("capture-warning")
            }
            if capture.state == .finished, !capture.merged {
                if let f = capture.sending { ProgressView(value: f).accessibilityLabel("Sent") }
            }
        } footer: {
            Text(Self.hint(roles: capture.roles, state: capture.state, device: UIDevice.current.model))
        }
    }

    @ViewBuilder private var previewSection: some View {
        Section {
            if let source = capture.cameraSource {
                CameraPreview(source: source, branch: .main)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .listRowInsets(EdgeInsets())
                    .accessibilityLabel("Camera preview")
                    .accessibilityIdentifier("capture-preview")
            } else {
                Label("No camera preview here.", systemImage: "video.slash")
                    .accessibilityIdentifier("capture-preview")
            }
        }
    }

    private var controlsSection: some View {
        Section {
            if capture.roles?.camera != nil {
                Button {
                    dimmed = true
                } label: {
                    Label {
                        Self.wrapping("Dim Screen")
                    } icon: {
                        Image(systemName: "moon")
                    }
                }
                .accessibilityHint(
                    "Darkens the screen while the camera keeps recording. Tap to show it again."
                )
                .accessibilityIdentifier("capture-dim")
            }
            Button {
                if live { confirmLeave = true } else { Task { await capture.leave() } }
            } label: {
                Label {
                    Self.wrapping(live ? "Stop and Finish" : "Finish")
                } icon: {
                    Image(systemName: "xmark.circle")
                }
            }
            .accessibilityIdentifier("capture-finish")
        }
    }

    private var dimOverlay: some View {
        Button {
            dimmed = false
        } label: {
            ZStack {
                Color.black
                Text(live ? "Still recording. Tap to show." : "Tap to show.")
                    .font(.footnote)
                    .foregroundStyle(Color(white: 0.6))
                    .padding()
            }
        }
        .buttonStyle(.plain)
        .ignoresSafeArea()
        .accessibilityLabel(live ? "Screen dimmed, still recording" : "Screen dimmed")
        .accessibilityHint("Shows the screen again.")
        .accessibilityIdentifier("capture-dimmed")
    }

    // MARK: Captures not yet collected

    @ViewBuilder private var capturesSection: some View {
        let list = capture.uncollected
        if !list.isEmpty {
            Section("Not Yet Collected") {
                ForEach(list) { record in
                    let text = Self.row(record)
                    VStack(alignment: .leading) {
                        Text(text.title)
                        Text(text.detail).font(.subheadline).foregroundStyle(
                            Color(uiColor: .label).opacity(0.72))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAction(named: "Delete") { deleting = record }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = record }
                    }
                    .accessibilityIdentifier("capture-row")
                }
            }
        }
    }

    // MARK: Text

    /// A row title that wraps at large text sizes instead of being cut off.
    static func wrapping(_ text: String) -> some View {
        Text(text).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
    }

    /// The status line (spec Feature 2 §1).
    static func statusText(
        state: CaptureState, device: String, mac: String, elapsedNs: Int64, sending: Double?, merged: Bool,
        failure: String?
    ) -> String {
        switch state {
        case .waiting, .idle: return "Choose \(device) in the Mac's Camera or Microphone menu"
        case .connected: return "Connected to \(mac)"
        case .armed: return "Ready"
        case .recording: return "● Recording \(clock(elapsedNs)) for \(mac)"
        case .paused: return "Paused"
        case .finishing: return "Saving…"
        case .finished:
            if merged { return "Done" }
            guard let sending else { return "Sending to \(mac)" }
            return "Sending to \(mac) \(Int((sending * 100).rounded(.down)))%"
        case .failed: return failure ?? "The recording failed."
        default: return state.rawValue
        }
    }

    /// What VoiceOver reads: the elapsed time in words, without the dot.
    static func spokenStatus(state: CaptureState, text: String, mac: String, elapsedNs: Int64) -> String {
        guard state == .recording else { return text }
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.allowedUnits = [.hour, .minute, .second]
        let spoken = f.string(from: TimeInterval(elapsedNs / 1_000_000_000)) ?? clock(elapsedNs)
        return "Recording \(spoken) for \(mac)"
    }

    /// `mm:ss`, or `h:mm:ss` past an hour.
    static func clock(_ ns: Int64) -> String {
        let s = Int(max(ns, 0) / 1_000_000_000)
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    static func symbol(_ state: CaptureState, merged: Bool) -> String {
        switch state {
        case .waiting, .idle: "antenna.radiowaves.left.and.right"
        case .connected: "laptopcomputer"
        case .armed: "checkmark.circle"
        case .recording: "record.circle.fill"
        case .paused: "pause.circle"
        case .finishing: "hourglass"
        case .finished: merged ? "checkmark.circle.fill" : "laptopcomputer.and.arrow.down"
        default: "exclamationmark.triangle"
        }
    }

    static func hint(roles: CaptureOfferRoles?, state: CaptureState, device: String) -> String {
        guard let roles else { return "" }
        switch state {
        case .waiting, .connected, .armed:
            return roles.camera != nil
                ? "Keep simple-capture open: the camera stops if you leave it or lock this \(device)."
                : "Once recording starts you can lock this \(device); recording goes on."
        case .recording, .paused:
            return roles.camera != nil
                ? "Keep simple-capture open: the camera stops if you leave it or lock this \(device)."
                : "You can lock this \(device); recording goes on."
        case .finished:
            return "Keep simple-capture open until the Mac has the recording."
        default:
            return ""
        }
    }

    static func row(_ r: CaptureRecord) -> (title: String, detail: String) {
        let title =
            r.info?.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Recording for \(r.info?.mac_name ?? "a Mac")"
        var parts: [String] = []
        if let at = r.createdAt { parts.append(at.formatted(date: .abbreviated, time: .shortened)) }
        parts.append(ByteCountFormatter.string(fromByteCount: r.bytes, countStyle: .file))
        if !r.complete { parts.append("incomplete") }
        return (title, parts.joined(separator: " · "))
    }
}

#if DEBUG
    /// `-scCaptureFake flow|recording` (debug builds, UI tests): a scripted Mac drives "Record for
    /// This Mac" without the network, calling the session as the link server would and reading
    /// the finished capture through `CaptureProjectProvider` as a pull would. `flow` runs
    /// connected → ready → recording → paused → recording → sending → done; `recording` stops
    /// once recording (the accessibility audit).
    @MainActor
    final class CaptureFakeMac {
        static let peer = ConnectedPeer(
            role: "mac", app: "simple-capture (fake)", deviceID: "fa4efa4efa4efa4e", deviceName: "Test Mac",
            model: "Mac15,3")

        enum Script: String {
            case flow, recording
        }

        let session: MacCaptureSession
        let projects: any ProjectProvider
        let script: Script
        private var task: Task<Void, Never>?

        init(session: MacCaptureSession, projects: any ProjectProvider, script: Script) {
            self.session = session
            self.projects = projects
            self.script = script
        }

        func start() {
            guard task == nil else { return }
            task = Task { [weak self] in await self?.run() }
        }

        private func pause(_ seconds: Double) async {
            try? await Task.sleep(for: .seconds(seconds))
        }

        private func run() async {
            let peer = Self.peer
            while session.state != .waiting {
                if Task.isCancelled { return }
                await pause(0.2)
            }
            let roles = session.roles ?? CaptureOfferRoles(mic: true, camera: nil)
            await pause(2.5)
            _ = try? session.hello(from: peer)
            await pause(3)
            let id = String(format: "%016llx", UInt64.random(in: 1...UInt64.max))
            guard
                (try? await session.arm(
                    CapArmRequest(
                        id: 1, session: id, mic: roles.mic, camera: roles.camera, title: "Fake recording"),
                    from: peer)) != nil
            else { return }
            let now = HostClock.nowNs()
            _ = try? session.sync(
                CapSyncRequest(
                    id: 2, session: id, anchorMacNs: now, offsetNs: 0, skewPpm: 0, rttNs: 1_000_000),
                from: peer)
            await pause(3)
            _ = try? session.start(
                CapStartRequest(id: 3, session: id, startMacNs: HostClock.nowNs()), from: peer)
            guard script == .flow else { return }
            await pause(4)
            _ = try? session.pause(
                CapPauseRequest(id: 4, session: id, atMacNs: HostClock.nowNs()), from: peer)
            await pause(3)
            _ = try? session.resume(
                CapResumeRequest(id: 5, session: id, atMacNs: HostClock.nowNs()), from: peer)
            await pause(3)
            guard
                (try? await session.stop(
                    CapStopRequest(id: 6, session: id, atMacNs: HostClock.nowNs()), from: peer))
                    != nil
            else { return }
            await pause(1)
            await pull(CaptureSessionID.project(id))
        }

        /// Reads every file slowly, as a pull over a slow network would, then says `done`.
        private func pull(_ project: String) async {
            guard let files = try? await projects.files(of: project) else { return }
            for f in files {
                guard let reader = try? await projects.openFile(project: project, path: f.path, offset: 0)
                else { return }
                let piece = max(Int(f.bytes / 4), 1)
                while let data = try? await reader.read(upTo: piece), !data.isEmpty {
                    await pause(0.8)
                }
                await reader.close()
            }
            await pause(1)
            try? await projects.markDone(project: project, rev: Rev.compute(files))
        }
    }

    /// The `-scCaptureFake` sheet: Record for This Mac for "Test Mac", driven by `CaptureFakeMac`.
    /// Earlier fake captures are deleted first, so each UI test starts with none.
    struct CaptureFakeSheet: View {
        let link: LinkService
        @State private var fake: CaptureFakeMac

        init(link: LinkService, script: CaptureFakeMac.Script) {
            self.link = link
            _fake = State(
                initialValue: CaptureFakeMac(session: link.capture, projects: link.projects, script: script))
        }

        var body: some View {
            NavigationStack {
                CaptureForMacScreen(
                    capture: link.capture, macName: CaptureFakeMac.peer.deviceName ?? "Test Mac",
                    macID: CaptureFakeMac.peer.deviceID)
            }
            .onAppear {
                for r in link.capture.captures { link.capture.delete(r.session) }
                fake.start()
            }
        }
    }
#endif

/// "Recording for <Mac>" over every other screen while a take a Mac started goes on after its
/// screen was closed: the camera and microphone are on, so the way to stop them stays in view.
struct CaptureForMacBanner: View {
    let link: LinkService?

    var body: some View {
        if let capture = link?.capture, capture.holdsListener, !capture.onScreen {
            HStack(spacing: 12) {
                Label("Recording for \(capture.targetName ?? "your Mac")", systemImage: "record.circle")
                    .foregroundStyle(.red)
                    .font(.headline)
                Spacer(minLength: 0)
                Button("Stop") { Task { await capture.stopFromPhone() } }
                    .buttonStyle(.borderedProminent).tint(.red)
                    .accessibilityLabel("Stop recording for \(capture.targetName ?? "your Mac")")
                    .accessibilityIdentifier("capture-banner-stop")
            }
            .padding(14)
            .frame(maxWidth: 520)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .padding()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("capture-banner")
        }
    }
}
