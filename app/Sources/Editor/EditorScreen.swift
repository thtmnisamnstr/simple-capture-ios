import AVFoundation
import SwiftUI

/// The editor (docs/PLAN.md D.8 Editor row, M3.1, M8.1). Compact width: top bar, preview,
/// transport, timeline, tool strip, with tools in sheets that leave the preview visible. Regular
/// width: preview top-left, an inspector column on the right holding the same tool panels, and
/// the tall timeline with every lane across the bottom.
struct EditorScreen: View {
    let app: AppModel
    let projectDir: String

    @State private var model: EditorModel
    @State private var sheetTool: EditorTool?
    @State private var inspectorTool: EditorTool = .clip
    @State private var exporting = false
    @State private var renaming = false
    @State private var recordingTake: TakeKind?
    @State private var joining = false
    @State private var speaking: SpeechRequest?
    /// The tool sheet the Speech sheet took the place of.
    @State private var toolBeforeSpeech: EditorTool?
    @State private var titleDraft = ""
    @State private var edited: ProjectEdit?
    @State private var projectID: String?
    @State private var shownFrame: SavedFrame?
    /// The editor's frame in global coordinates, and the top of an open tool sheet: at compact
    /// width the layout moves up above the sheet's small detent so the timeline stays visible.
    @State private var editorFrame: CGRect = .zero
    @State private var sheetTop: CGFloat?
    @State private var smallSheetCover: CGFloat?
    @State private var topBarHeight: CGFloat = 0
    @State private var compactFixedHeight: CGFloat = 0
    /// `-scStoreShots 1`: the screenshot may be taken (set once the preview has drawn).
    @State private var storeShotMarked = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    init(app: AppModel, projectDir: String) {
        self.app = app
        self.projectDir = projectDir
        _model = State(initialValue: EditorModel(app: app, projectDir: projectDir))
    }

    private var regular: Bool { sizeClass == .regular }

    private var occupied: Bool { exporting || joining || speaking != nil || recordingTake != nil }

    /// The open project for Handoff (ADR-064).
    private var handoffInfo: Handoff.Info? {
        guard model.phase == .ready, let link = app.link, let id = projectID else { return nil }
        let me = link.ownIdentity
        return Handoff.Info(
            projectID: id, folder: (projectDir as NSString).lastPathComponent, title: model.title,
            deviceID: me.deviceID, deviceName: me.deviceName, edited: edited)
    }

    /// Read once a change has been saved, so another device can tell which copy is later.
    private func readEdited() async {
        guard model.phase == .ready, app.link != nil else { return }
        if projectID == nil { projectID = LibraryProjectProvider.projectID(URL(fileURLWithPath: projectDir)) }
        if edited != nil { try? await Task.sleep(for: .seconds(1.5)) }
        guard !Task.isCancelled else { return }
        edited = try? await app.libraryBackend.edit(name: (projectDir as NSString).lastPathComponent)
    }

    /// A phone in landscape: everything must fit in about 400 points of height.
    private var shortWindow: Bool { verticalSizeClass == .compact }

    var body: some View {
        VStack(spacing: 0) {
            EditorTopBar(
                model: model, onBack: back, onRename: startRename,
                onExport: { Task { await openExport() } }
            )
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                topBarHeight = $0
            }
            if let kept = model.kept, recordingTake == nil { KeptTakeBar(model: model, take: kept) }
            if let offer = app.handoffOffer, offer.dir == projectDir {
                HandoffOfferBar(app: app, offer: offer)
            }
            switch model.phase {
            case .failed(let message):
                failed(message)
            default:
                if regular { regularLayout } else { compactLayout }
            }
        }
        // The room there is, also while a new lane makes the editor need more of it.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: {
            editorFrame = $0
        }
        .background(Color(.systemBackground))
        .focusedSceneValue(\.editorKeys, keyTarget)
        .background { EditorAlternateKeys() }
        .background { KeyPressWatcher() }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task { await model.open() }
        .task(id: [model.phase == .ready ? 1 : 0, model.revision]) { await readEdited() }
        .userActivity(Handoff.activityType, isActive: handoffInfo != nil) { activity in
            guard let info = handoffInfo else { return }
            activity.title = info.title
            activity.userInfo = info.userInfo
            activity.isEligibleForHandoff = true
            activity.isEligibleForSearch = false
            activity.isEligibleForPublicIndexing = false
        }
        .onChange(of: occupied) { _, now in app.router.occupied = now }
        .onDisappear {
            app.router.occupied = false
            app.editorClosed(projectDir)
            Task { await model.close() }
        }
        .onChange(of: model.takeRequested) { _, asked in
            guard let asked else { return }
            afterToolSheet { recordingTake = asked }
        }
        .onChange(of: model.joinRequested) { _, asked in
            if asked { afterToolSheet { joining = true } }
        }
        .sheet(isPresented: $joining, onDismiss: { model.joinRequested = false }) {
            JoinSheet(model: model).launchStyle(app.launch)
        }
        .onChange(of: model.speechRequested) { _, asked in
            guard let asked else { return }
            toolBeforeSpeech = sheetTool
            afterToolSheet { speaking = asked }
        }
        .sheet(item: $speaking, onDismiss: speechClosed) { request in
            SpeechSheet(editor: model, request: request).launchStyle(app.launch)
        }
        .onChange(of: model.savedFrame) { _, frame in
            guard let frame else { return }
            afterToolSheet { shownFrame = frame }
        }
        .sheet(item: $recordingTake, onDismiss: { model.takeRequested = nil }) { kind in
            TakeSheet(model: TakeModel(editor: model, kind: kind))
                .launchStyle(app.launch)
        }
        .onChange(of: model.selection) { _, selection in openToolForSelection(selection) }
        .onChange(of: app.autoCaptions?.outcome) { _, o in
            guard let o, o.dir == model.projectDir else { return }
            if o.failed { model.errorMessage = o.text } else { model.show(notice: o.text) }
        }
        .onChange(of: model.phase) { _, phase in
            if phase == .ready, let tool = app.launch.tool.flatMap(EditorTool.init(rawValue:)) {
                openTool(tool)
            }
            #if DEBUG
                if phase == .ready { applyLaunchState() }
            #endif
        }
        #if DEBUG
            .onChange(of: model.frame) { _, _ in noteStoreShot() }
            .onChange(of: model.media) { _, _ in noteStoreShot() }
        #endif
        .sheet(item: $sheetTool, onDismiss: sheetClosed) { tool in
            EditorPanelSheet(tool: tool, model: model) { sheetTool = nil }
                .onGeometryChange(for: CGFloat.self) {
                    $0.frame(in: .global).minY
                } action: {
                    sheetMoved($0)
                }
                .presentationDetents(tool.detents)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationContentInteraction(.scrolls)
                // Opaque, so panel text keeps its contrast over the editor behind the sheet.
                .presentationBackground(Color(.systemBackground))
                .launchStyle(app.launch)
        }
        .sheet(isPresented: $exporting) {
            ExportSheet(
                app: app, projectDir: projectDir, editor: model,
                range: model.range.flatMap(EditorEdits.span)
            ) { exporting = false }
            .launchStyle(app.launch)
        }
        .sheet(item: $shownFrame, onDismiss: { model.savedFrame = nil }) { frame in
            SavedFrameSheet(frame: frame).launchStyle(app.launch)
        }
        .alert("Rename Project", isPresented: $renaming) {
            TextField("Name", text: $titleDraft)
                .accessibilityIdentifier("editor-rename-field")
            Button("Cancel", role: .cancel) {}
            Button("Rename") { Task { await model.rename(titleDraft) } }
                .accessibilityIdentifier("editor-rename-confirm")
        }
    }

    // MARK: Layouts

    private var compactLayout: some View {
        VStack(spacing: 0) {
            EditorPreviewArea(model: model)
                .overlay { TextBlurOverlay(model: model) }
                .frame(
                    maxWidth: .infinity, minHeight: shortWindow ? 60 : EditorLayout.minPreviewHeight,
                    maxHeight: .infinity
                )
                .overlay { CameraBubbleOverlay(model: model) }
                .layoutPriority(-1)
            VStack(spacing: 0) {
                EditorTransport(model: model)
                Divider()
                EditorTimelineArea(model: model, style: .compact, showsControls: !shortWindow)
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                compactFixedHeight = $0
            }
            // An open sheet covers the strip; the layout rises above the sheet without it.
            if sheetInset == 0 {
                EditorToolStrip(model: model, activeTool: sheetTool, onTool: openTool)
            }
        }
        .padding(.bottom, sheetInset)
    }

    /// How far the compact layout moves up for an open tool sheet: up to the sheet's small
    /// detent (dragged higher, the sheet covers the timeline rather than squashing the preview),
    /// less the tool strip and home indicator the sheet covers anyway. None in a short window
    /// (iPhone landscape), where the sheet would leave no room.
    private var sheetInset: CGFloat {
        guard sheetTool != nil, verticalSizeClass != .compact, let top = sheetTop else { return 0 }
        return EditorLayout.sheetInset(
            editorMaxY: editorFrame.maxY, sheetTop: top, smallCover: smallSheetCover,
            room: editorFrame.height - topBarHeight - compactFixedHeight - EditorLayout.minPreviewHeight)
    }

    private func sheetMoved(_ top: CGFloat) {
        sheetTop = top
        let cover = editorFrame.maxY - top
        if cover > 0, smallSheetCover.map({ cover < $0 }) ?? true { smallSheetCover = cover }
    }

    private func speechClosed() {
        model.speechClosed()
        if let toolBeforeSpeech, sheetTool == nil { openTool(toolBeforeSpeech) }
        toolBeforeSpeech = nil
    }

    private func sheetClosed() {
        model.focusLane = nil
        sheetTop = nil
        smallSheetCover = nil
    }

    private var regularLayout: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    EditorPreviewArea(model: model)
                        .overlay { TextBlurOverlay(model: model) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay { CameraBubbleOverlay(model: model) }
                    EditorTransport(model: model)
                }
                Divider()
                EditorInspector(model: model, tool: $inspectorTool)
                    .frame(
                        width: EditorLayout.inspectorWidth(
                            editorWidth: editorFrame.width, largeText: typeSize.isAccessibilitySize))
            }
            // A short window (an iPhone Pro Max in landscape is regular width) keeps less of the
            // preview so the top bar, strip and timeline all fit.
            .frame(minHeight: shortWindow ? 112 : 200, maxHeight: .infinity)
            .layoutPriority(-1)
            Divider()
            EditorToolStrip(model: model, activeTool: inspectorTool, onTool: openTool)
            EditorTimelineArea(model: model, style: regularTimelineStyle, showsControls: !shortWindow)
        }
        .onChange(of: inspectorTool) { _, tool in model.focusLane = tool.focusLane }
    }

    /// Every lane at once, unless the window is too short for them (a short iPad window or the
    /// largest text sizes); then the lanes of the selection and tool, as at compact width.
    private var regularTimelineStyle: TimelineLayoutStyle {
        let scale = min(
            UIFontMetrics(forTextStyle: .caption1).scaledValue(
                for: 1,
                compatibleWith: UITraitCollection(
                    preferredContentSizeCategory: UIContentSizeCategory(typeSize))),
            3)
        let tall = TimelineGeometry(
            model: model.timelineBase, metrics: TimelineMetrics(scale: scale, style: .tall))
        return EditorLayout.regularTimelineStyle(
            tallHeight: tall.totalHeight, editorHeight: editorFrame.height)
    }

    private func failed(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Couldn’t Open the Project", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again") { Task { await model.open() } }
                .buttonStyle(.borderedProminent).tint(.accentFill)
            Button("Back to Library", action: back)
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: Actions

    /// The keyboard commands' editor, while nothing is presented over it.
    private var keyTarget: EditorKeyTarget? {
        guard !occupied, !renaming, model.savedFrame == nil, model.phase == .ready else { return nil }
        return EditorKeyTarget(model: model, openTool: openTool, export: { Task { await openExport() } })
    }

    /// One sheet at a time: lets the tool sheet go first.
    private func afterToolSheet(_ show: @escaping () -> Void) {
        let hadSheet = sheetTool != nil
        sheetTool = nil
        Task {
            if hadSheet { try? await Task.sleep(for: .milliseconds(450)) }
            show()
        }
    }

    private func openTool(_ tool: EditorTool) {
        model.focusLane = tool.focusLane
        if regular {
            inspectorTool = tool
        } else {
            sheetTool = tool
        }
    }

    /// As on the desktop, selecting anything but a clip (on the timeline or the preview) switches to
    /// its tool.
    private func openToolForSelection(_ selection: Set<TimelineItemRef>) {
        guard selection.count == 1, let item = selection.first else { return }
        let tool: EditorTool
        switch item.kind {
        case .text: tool = .text
        case .blur: tool = .blur
        case .zoom: tool = .zoom
        case .draw: tool = .draw
        case .picture: tool = .picture
        case .voice, .music: tool = .audio
        case .clip, .cameraClip: return
        }
        let current = regular ? inspectorTool : sheetTool
        if current != tool { openTool(tool) }
    }

    #if DEBUG
        /// `-scStoreShots 1`: ready once the preview shows the seek time and every timeline
        /// thumbnail is drawn.
        private func noteStoreShot() {
            guard app.launch.storeShots, !storeShotMarked, let frame = model.frame else { return }
            guard (app.launch.seekNs ?? 0) == 0 || frame.rec_ns > 0 else { return }
            func full(_ t: TimelineThumbs?) -> Bool { t.map { $0.ready.count >= $0.count } ?? false }
            guard full(model.media.thumbs), frame.camera == nil || full(model.media.cameraThumbs) else {
                return
            }
            storeShotMarked = true
            StoreShotReady.mark(after: .seconds(2))
        }

        /// `-scSeek` and `-scSelect` (store screenshots): the playhead and selection to open with.
        private func applyLaunchState() {
            if let at = app.launch.seekNs { model.seek(at, done: true) }
            if let pick = app.launch.select?.split(separator: ":", maxSplits: 1), pick.count == 2,
                let kind = TimelineItemKind(rawValue: String(pick[0]))
            {
                model.selection = [TimelineItemRef(kind: kind, id: String(pick[1]))]
            }
            if !app.launch.add.isEmpty { Task { await addSamples(app.launch.add) } }
            if app.launch.tool == "join" { model.joinRequested = true }
        }

        private func addSamples(_ what: Set<String>) async {
            if what.contains("picture") {
                await model.addPicture {
                    let size = CGSize(width: 400, height: 200)
                    return UIGraphicsImageRenderer(size: size).pngData { c in
                        UIColor.systemPink.setFill()
                        c.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
                    }
                }
            }
            if what.contains("video") {
                await model.addVideo { [dir = URL(fileURLWithPath: projectDir)] in
                    let tracks = dir.appendingPathComponent("tracks")
                    let files = try FileManager.default.contentsOfDirectory(
                        at: tracks, includingPropertiesForKeys: nil)
                    guard
                        let screen = files.first(where: {
                            $0.lastPathComponent.hasPrefix("screen")
                                && ["mov", "mp4"].contains($0.pathExtension)
                        })
                    else { throw CocoaError(.fileNoSuchFile) }
                    return try PickedMovie(copying: screen)
                }
            }
            if what.contains("music") {
                let url = app.paths.tmp.appendingPathComponent("Tone.wav")
                defer { try? FileManager.default.removeItem(at: url) }
                do {
                    try Self.tone(at: url)
                } catch {
                    model.errorMessage = EngineErrorText.of(error)
                    return
                }
                await model.addMusic(url)
            }
        }

        /// Two seconds of a tone.
        private static func tone(at url: URL) throws {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96_000)!
            buffer.frameLength = 96_000
            for channel in 0..<2 {
                for i in 0..<96_000 {
                    buffer.floatChannelData![channel][i] = 0.2 * sinf(Float(i) * 2 * .pi * 440 / 48_000)
                }
            }
            try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        }
    #endif

    private func startRename() {
        titleDraft = model.title
        renaming = true
    }

    private func openExport() async {
        await model.pause()
        exporting = true
    }

    private func back() {
        Task {
            await model.close()
            dismiss()
        }
    }
}

/// Size rules of the editor layout (docs/PLAN.md M8.1, M8.3), unit-tested.
nonisolated enum EditorLayout {
    /// The inspector column: about a third of the editor, wider at accessibility text sizes.
    static func inspectorWidth(editorWidth: CGFloat, largeText: Bool) -> CGFloat {
        let share: CGFloat = largeText ? 0.45 : 0.34
        let lo: CGFloat = largeText ? 360 : 320
        let hi: CGFloat = largeText ? 560 : 440
        guard editorWidth > 0 else { return lo }
        return min(max(editorWidth * share, lo), hi)
    }

    /// The tall timeline when it takes at most 45% of the editor's height.
    static func regularTimelineStyle(tallHeight: Double, editorHeight: Double) -> TimelineLayoutStyle {
        editorHeight <= 0 || tallHeight <= editorHeight * 0.45 ? .tall : .compact
    }

    /// The smallest preview the compact layout keeps.
    static let minPreviewHeight: CGFloat = 120

    /// How far the compact layout rises above a tool sheet whose top is at `sheetTop`: the part
    /// of the editor the sheet covers, never more than at its smallest detent, and never more
    /// than the `room` the preview can give up (at the largest text sizes the sheet then covers
    /// the lower lanes rather than pushing the top bar off the screen).
    static func sheetInset(editorMaxY: CGFloat, sheetTop: CGFloat, smallCover: CGFloat?, room: CGFloat)
        -> CGFloat
    {
        let cover = max(0, editorMaxY - sheetTop)
        return max(0, min(cover, smallCover ?? cover, room))
    }
}
