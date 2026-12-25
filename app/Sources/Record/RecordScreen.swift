import SwiftUI

/// The Record screen (docs/PLAN.md D.8): a full-screen camera preview with the other camera as a
/// bubble, record/stop, pause/resume, mode, microphone with a level meter and the elapsed time.
/// Present it full screen; `onDone` gets the finished take's folder, or nil when the user leaves
/// without one.
struct RecordScreen: View {
    let app: AppModel
    /// Called with the finished take's project folder, or nil when the user cancels.
    var onDone: (String?) -> Void
    private let services: RecordServices?

    @State private var model: RecordModel?
    @State private var source: RecordSource
    @Environment(\.scenePhase) private var scenePhase

    init(app: AppModel, onDone: @escaping (String?) -> Void, services: RecordServices? = nil) {
        self.app = app
        self.onDone = onDone
        self.services = services
        _source = State(
            initialValue: services != nil
                ? .camera : (RecordLaunchOptions.current.source ?? ScreenRecordingDefaults.load().source))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if source == .camera {
                if let model {
                    RecordContent(model: model, source: $source)
                }
            } else {
                ScreenRecordPanel(app: app, source: $source) { onDone(nil) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("record.screen")
        .modifier(LargestTextForScreenshots(on: app.launch.largestText))
        .statusBarHidden(source == .camera)
        .persistentSystemOverlays(source == .camera ? .hidden : .automatic)
        .task(id: source) {
            var d = ScreenRecordingDefaults.load()
            d.source = source
            d.save()
            if source == .camera {
                guard model == nil else { return }
                let m = RecordModel(services: services ?? .live(app: app), onDone: onDone)
                model = m
                await m.appear()
            } else if let m = model {
                model = nil
                await m.disappear()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model?.sceneEnteredBackground() }
        }
        .onDisappear {
            let m = model
            Task { await m?.disappear() }
        }
    }
}

/// `-scTextSize xxxl` (D.3) is applied by the root view, but a full-screen cover does not inherit
/// a `dynamicTypeSize` override, so the screen applies it again.
struct LargestTextForScreenshots: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on { content.dynamicTypeSize(.accessibility5) } else { content }
    }
}

struct RecordContent: View {
    let model: RecordModel
    var source: Binding<RecordSource>?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var bubbleCorner: BubbleCorner = .topTrailing
    /// Heights of the controls at the top (bar and banners) and at the bottom, measured so the
    /// bubble stays clear of them at every text size.
    @State private var chrome = ControlsChrome()

    private var regular: Bool { horizontalSizeClass == .regular }

    var body: some View {
        GeometryReader { outer in
            ZStack {
                RecordPreviewArea(
                    model: model, corner: $bubbleCorner,
                    reserved: reserved(safeArea: outer.safeAreaInsets)
                )
                .ignoresSafeArea()
                phaseContent
            }
        }
        .sensoryFeedback(trigger: model.phase) { old, new in
            switch (old, new) {
            case (.starting, .recording), (.ready, .recording): .start
            case (_, .finishing): .stop
            case (_, .failed): .error
            default: nil
            }
        }
        .onChange(of: model.phase) { old, new in
            if new == .recording, old != .paused { Announce.say("Recording.") }
            if new == .finishing { Announce.say("Saving the take.") }
        }
    }

    /// What the bubble keeps clear of, measured from the screen edges: the safe area (the preview
    /// ignores it, so its own geometry reports none) plus the controls.
    private func reserved(safeArea s: EdgeInsets) -> EdgeInsets {
        EdgeInsets(
            top: s.top + RecordControls.padding + chrome.top, leading: s.leading,
            bottom: s.bottom + RecordControls.padding + chrome.bottom,
            trailing: s.trailing + (regular ? 140 : 0))
    }

    @ViewBuilder
    private var phaseContent: some View {
        Group {
            switch model.phase {
            case .explain(let kind):
                CardScroll { PermissionExplainer(kind: kind, model: model) }
            case .denied(let kind):
                CardScroll { PermissionDenied(kind: kind, model: model, source: source) }
            case .failed(let text):
                CardScroll { FailureCard(text: text, model: model) }
            case .stopped(_, let message):
                CardScroll { StoppedCard(message: message, model: model) }
            case .checking, .done:
                EmptyView()
            default:
                RecordControls(model: model, regular: regular, chrome: $chrome, source: source)
                    .overlay {
                        if let n = model.countdown {
                            Text("\(n)")
                                .font(.system(size: 120, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white)
                                .shadow(radius: 12)
                                .contentTransition(.numericText(countsDown: true))
                                .accessibilityLabel("Recording starts in \(n)")
                                .accessibilityIdentifier("record.countdown")
                        }
                    }
                    .sensoryFeedback(.impact(weight: .light), trigger: model.countdown)
            }
        }
    }
}

// MARK: Controls

struct ControlsChrome: Equatable {
    var top: CGFloat = 60
    var bottom: CGFloat = 200
}

struct RecordControls: View {
    static let padding: CGFloat = 16

    let model: RecordModel
    let regular: Bool
    @Binding var chrome: ControlsChrome
    var source: Binding<RecordSource>?
    @State private var script = Script()

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 12) {
                RecordTopBar(model: model, script: script)
                if script.shown {
                    ScriptPanel(
                        script: script, rolling: model.phase == .recording, takeActive: model.isTakeActive)
                }
                if let source, !model.isTakeActive {
                    SourcePicker(source: source)
                }
                RecordBanners(model: model)
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                chrome.top = $0
            }
            Spacer(minLength: 0)
            bottom
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    chrome.bottom = $0
                }
        }
        .padding(Self.padding)
        .overlay {
            if model.phase == .preparing || model.phase == .finishing {
                BusyCard(text: model.phase == .finishing ? "Saving…" : "Starting the camera…")
            }
        }
    }

    @ViewBuilder
    private var bottom: some View {
        Group {
            if regular {
                HStack(alignment: .bottom) {
                    if !model.isTakeActive { ModePicker(model: model) }
                    Spacer(minLength: 0)
                    VStack(spacing: 20) {
                        PauseButton(model: model)
                        RecordButton(model: model)
                        MicrophoneControl(model: model)
                    }
                    .padding(16)
                    .background(.ultraThinMaterial, in: Capsule())
                }
            } else {
                VStack(spacing: 12) {
                    if !model.isTakeActive { ModePicker(model: model) }
                    HStack {
                        MicrophoneControl(model: model)
                        Spacer(minLength: 8)
                        RecordButton(model: model)
                        Spacer(minLength: 8)
                        PauseButton(model: model)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 32))
                }
            }
        }
    }
}

struct RecordTopBar: View {
    let model: RecordModel
    let script: Script
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility text sizes the pill takes the button's room.
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .trailing, spacing: 8) {
                bar
                ScriptButton(script: script)
            }
        } else {
            bar
        }
    }

    private var bar: some View {
        HStack(alignment: .top, spacing: 8) {
            if model.isTakeActive {
                TakeMenu(model: model)
            } else {
                Button {
                    Task { await model.close() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(.regularMaterial, in: Circle())
                }
                .foregroundStyle(.primary)
                .accessibilityShowsLargeContentViewer()
                .accessibilityLabel("Close")
                .accessibilityHint("Leaves without recording.")
                .accessibilityIdentifier("record.close")
            }
            StatusPill(model: model)
                .frame(maxWidth: .infinity)
            if !dynamicTypeSize.isAccessibilitySize { ScriptButton(script: script) }
        }
    }
}

struct StatusPill: View {
    let model: RecordModel

    private var status: String? {
        switch model.phase {
        case .recording: "Recording"
        case .paused: "Paused"
        case .starting: "Starting"
        case .finishing: "Saving"
        default: nil
        }
    }

    var body: some View {
        RowOrColumn(spacing: 8) {
            if let status {
                Image(systemName: model.isPaused ? "pause.circle.fill" : "record.circle")
                    .foregroundStyle(model.phase == .recording ? .red : .primary)
                    .accessibilityHidden(true)
                Text(status)
                    .font(.headline)
                    .accessibilityIdentifier("record.status")
            }
            Text(RecordModel.formatElapsed(model.elapsedNs))
                .font(.headline.monospacedDigit())
                .fixedSize()
                .accessibilityLabel("Elapsed time")
                .accessibilityValue(RecordModel.spokenElapsed(model.elapsedNs))
                .accessibilityIdentifier("record.elapsed")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct RecordBanners: View {
    let model: RecordModel

    var body: some View {
        VStack(spacing: 8) {
            if let warning = model.warning, model.isTakeActive {
                Banner(symbol: "thermometer.high", text: warning)
                    .accessibilityIdentifier("record.warning")
            }
            if let notice = model.notice {
                Banner(
                    symbol: "exclamationmark.circle", text: notice,
                    action: notice == RecordModel.microphoneDeniedNotice
                        ? ("Open Settings", { model.openSettings() }) : nil
                )
                .accessibilityIdentifier("record.notice")
            }
        }
        .frame(maxWidth: 560)
    }
}

struct Banner: View {
    let symbol: String
    let text: String
    var action: (String, () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(text).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: symbol)
            }
            if let action {
                Button(action.0, action: action.1)
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

struct RecordButton: View {
    let model: RecordModel

    private var active: Bool { model.isTakeActive }
    private var enabled: Bool {
        model.phase == .ready || model.phase == .recording || model.phase == .paused
    }

    private var counting: Bool { model.countdown != nil }

    var body: some View {
        Button {
            Task {
                if active { await model.stop() } else { await model.record() }
            }
        } label: {
            ZStack {
                Circle().strokeBorder(.primary, lineWidth: 4)
                    .frame(width: 76, height: 76)
                if active {
                    RoundedRectangle(cornerRadius: 8).fill(.red).frame(width: 32, height: 32)
                } else {
                    Circle().fill(.red).frame(width: 62, height: 62)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(active ? "Stop recording" : counting ? "Cancel countdown" : "Record")
        .accessibilityHint(
            active ? "Stops and saves the take, then opens it in the editor." : "Starts recording."
        )
        .accessibilityIdentifier("record.toggle")
    }
}

struct PauseButton: View {
    let model: RecordModel

    private var shown: Bool { model.phase == .recording || model.phase == .paused }

    var body: some View {
        Button {
            model.togglePause()
        } label: {
            Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                .font(.system(size: 22))
                .frame(width: 56, height: 56)
                .background(.thinMaterial, in: Circle())
        }
        .foregroundStyle(.primary)
        .accessibilityShowsLargeContentViewer()
        .opacity(shown ? 1 : 0)
        .disabled(!shown)
        .accessibilityHidden(!shown)
        .accessibilityLabel(model.isPaused ? "Resume recording" : "Pause recording")
        .accessibilityIdentifier("record.pause")
    }
}

struct MicrophoneControl: View {
    let model: RecordModel

    var body: some View {
        HStack(spacing: 8) {
            Button {
                Task { await model.setMicrophone(!model.microphoneOn) }
            } label: {
                Image(systemName: model.microphoneOn ? "mic.fill" : "mic.slash.fill")
                    .font(.system(size: 20))
                    .frame(width: 56, height: 56)
                    .background(.thinMaterial, in: Circle())
            }
            .foregroundStyle(.primary)
            .accessibilityShowsLargeContentViewer()
            .disabled(model.phase != .ready)
            .accessibilityLabel("Microphone")
            .accessibilityValue(
                model.microphoneOn ? "On, level \(LevelMeter.percent(model.level)) percent" : "Off"
            )
            .accessibilityHint(
                model.isTakeActive ? "Can be changed before recording." : "Turns sound recording on or off."
            )
            .accessibilityIdentifier("record.mic")
            if model.microphoneOn {
                LevelMeter(level: model.level)
            }
        }
    }
}

/// A vertical bar that fills with the microphone level; the fill height carries the meaning.
/// VoiceOver reads the level as part of the microphone button's value (a separate 8-point-wide
/// element would be too small to touch).
struct LevelMeter: View {
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Capsule().fill(.secondary.opacity(0.35))
                Capsule().fill(.green)
                    .frame(height: max(4, geo.size.height * level))
            }
        }
        .frame(width: 8, height: 44)
        .animation(Motion.animation(.linear(duration: 0.1), reduce: reduceMotion), value: level)
        .accessibilityHidden(true)
    }

    static func percent(_ level: Double) -> Int {
        Int((min(max(level, 0), 1) * 100).rounded())
    }
}

/// Lays its children out in a row when the row fits the offered width, otherwise in a centred
/// column. Unlike `ViewThatFits` it keeps one set of children, so a button keeps its identity
/// (and its accessibility element) when the text size changes the layout.
struct RowOrColumn: Layout {
    var spacing: CGFloat

    private func idealSizes(_ subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    /// In a column each child gets at most the offered width, so long text wraps by words.
    private func columnSizes(_ subviews: Subviews, width: CGFloat?) -> [CGSize] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
    }

    private func fitsInRow(_ sizes: [CGSize], width: CGFloat?) -> Bool {
        guard let width else { return true }
        let row = sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(sizes.count - 1, 0))
        return row <= width + 0.5
    }

    private func gaps(_ n: Int) -> CGFloat { spacing * CGFloat(max(n - 1, 0)) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = idealSizes(subviews)
        if fitsInRow(ideal, width: proposal.width) {
            return CGSize(
                width: ideal.reduce(0) { $0 + $1.width } + gaps(ideal.count),
                height: ideal.map(\.height).max() ?? 0)
        }
        let s = columnSizes(subviews, width: proposal.width)
        return CGSize(
            width: s.map(\.width).max() ?? 0, height: s.reduce(0) { $0 + $1.height } + gaps(s.count))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let ideal = idealSizes(subviews)
        if fitsInRow(ideal, width: bounds.width) {
            var x = bounds.minX
            for (v, size) in zip(subviews, ideal) {
                v.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            return
        }
        var y = bounds.minY
        for (v, size) in zip(subviews, columnSizes(subviews, width: bounds.width)) {
            v.place(at: CGPoint(x: bounds.midX, y: y), anchor: .top, proposal: ProposedViewSize(size))
            y += size.height + spacing
        }
    }
}

struct ModePicker: View {
    let model: RecordModel

    var body: some View {
        RowOrColumn(spacing: 8) { buttons }
            .padding(6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Cameras")
    }

    @ViewBuilder
    private var buttons: some View {
        ForEach(model.availableModes, id: \.self) { m in
            let selected = model.mode == m
            Button {
                Task { await model.setMode(m) }
            } label: {
                HStack(spacing: 4) {
                    if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                    Text(Self.title(m)).fontWeight(selected ? .bold : .regular)
                }
                .padding(.horizontal, 14)
                .frame(minWidth: 44, minHeight: 44)
                .background(selected ? AnyShapeStyle(.thickMaterial) : AnyShapeStyle(.clear), in: Capsule())
            }
            .foregroundStyle(.primary)
            .disabled(model.phase != .ready)
            .accessibilityLabel(Self.spoken(m))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("record.mode.\(m.rawValue)")
        }
    }

    static func title(_ m: CameraCaptureSource.Mode) -> String {
        switch m {
        case .both: "Both"
        case .back: "Back"
        case .front: "Front"
        }
    }

    static func spoken(_ m: CameraCaptureSource.Mode) -> String {
        switch m {
        case .both: "Both cameras"
        case .back: "Back camera"
        case .front: "Front camera"
        }
    }
}

// MARK: Cards

/// Centers a card and scrolls it when the text is too large to fit.
struct CardScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                content
                    .frame(maxWidth: 520)
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

struct Card<Buttons: View>: View {
    let symbol: String
    let title: String
    let text: String
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 44))
                .accessibilityHidden(true)
            Text(title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) { buttons }
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 28))
    }
}

/// Shown before iOS's own prompt. App Review (5.1.1(iv)) and the Human Interface Guidelines
/// want exactly one button here, and it must open the prompt (ADR-092).
struct PermissionExplainer: View {
    let kind: CapturePermissionKind
    let model: RecordModel

    var body: some View {
        Card(
            symbol: kind == .camera ? "video.fill" : "mic.fill",
            title: kind == .camera ? "Record with your cameras" : "Record your voice",
            text: kind == .camera
                ? "simple-capture uses the camera to record video. Next, iOS asks for your permission."
                : "simple-capture uses the microphone to record sound with your video. Next, iOS asks for your permission."
        ) {
            Button {
                Task { await model.continuePermission() }
            } label: {
                Text("Continue").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(.accentFill)
            .accessibilityIdentifier("record.explainer.continue")
        }
    }
}

struct PermissionDenied: View {
    let kind: CapturePermissionKind
    let model: RecordModel
    var source: Binding<RecordSource>?

    var body: some View {
        Card(
            symbol: "video.slash.fill",
            title: "Camera access is off",
            text: "Recording needs the camera. You can change this in Settings."
        ) {
            Button {
                model.openSettings()
            } label: {
                Text("Open Settings").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(.accentFill)
            .accessibilityIdentifier("record.denied.settings")
            if let source {
                Button {
                    source.wrappedValue = .screen
                } label: {
                    Text("Record the Screen Instead").frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("record.denied.screen")
            }
            CloseButton(model: model)
        }
    }
}

struct FailureCard: View {
    let text: String
    let model: RecordModel

    var body: some View {
        Card(symbol: "exclamationmark.triangle.fill", title: "Can’t record", text: text) {
            if model.services.backend != nil {
                Button {
                    Task { await model.retry() }
                } label: {
                    Text("Try Again").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(.accentFill)
                .accessibilityIdentifier("record.failed.retry")
            }
            CloseButton(model: model)
        }
    }
}

struct StoppedCard: View {
    let message: String
    let model: RecordModel

    var body: some View {
        Card(symbol: "checkmark.circle.fill", title: "Your take is saved", text: message) {
            Button {
                model.openStoppedTake()
            } label: {
                Text("Open Recording").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(.accentFill)
            .accessibilityIdentifier("record.stopped.open")
        }
    }
}

struct CloseButton: View {
    let model: RecordModel

    var body: some View {
        Button {
            Task { await model.close() }
        } label: {
            Text("Close").frame(maxWidth: .infinity, minHeight: 44)
        }
        .accessibilityIdentifier("record.close")
    }
}

struct BusyCard: View {
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(text)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("record.busy")
    }
}

/// Restart or Discard during a take (the Mac's recording bar), each asked first.
struct TakeMenu: View {
    let model: RecordModel
    @State private var asking: Ask?

    enum Ask: Identifiable {
        case restart, discard
        var id: Self { self }
    }

    private var enabled: Bool { model.phase == .recording || model.phase == .paused }

    var body: some View {
        Menu {
            Button("Restart Take", systemImage: "arrow.counterclockwise") { asking = .restart }
                .accessibilityIdentifier("record.restart")
            Button("Discard Take", systemImage: "trash", role: .destructive) { asking = .discard }
                .accessibilityIdentifier("record.discard")
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
        }
        .foregroundStyle(.primary)
        .disabled(!enabled)
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel("More")
        .accessibilityHint("Restart or discard this take.")
        .accessibilityIdentifier("record.more")
        .confirmationDialog(
            asking == .restart ? "Start over? This take is discarded." : "Discard this recording?",
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
            titleVisibility: .visible
        ) {
            if asking == .restart {
                Button("Restart", role: .destructive) { Task { await model.restart() } }
                    .accessibilityIdentifier("record.restart.confirm")
            } else {
                Button("Discard", role: .destructive) { Task { await model.discard() } }
                    .accessibilityIdentifier("record.discard.confirm")
            }
            Button("Keep", role: .cancel) {}
        }
    }
}
