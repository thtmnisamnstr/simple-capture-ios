import SwiftUI
import UIKit

/// The export sheet (docs/PLAN.md D.8 "Export", M6.3, M6.4): format, codec, size, frame rate and
/// quality with the engine's estimate, the destination (Photos or Files), then progress with
/// Cancel and a clear result. Compact width presents it as a sheet with detents; regular width
/// as a form-sized sheet with the same content.
struct ExportSheet: View {
    let app: AppModel
    let projectDir: String
    /// The open editor, which can change the project's frame shape and its cover; nil when the
    /// sheet was opened from the Library.
    var editor: EditorModel? = nil
    /// The part of the timeline marked in the editor.
    var range: TimeSpanNs? = nil
    var onDone: () -> Void

    @State private var model: ExportSheetModel?
    @State private var detent: PresentationDetent = .large

    var body: some View {
        Group {
            if let model {
                ExportSheetContent(model: model, editor: editor, onDone: onDone)
            } else if let error = app.startupError {
                ExportMessageView(
                    symbol: "exclamationmark.triangle.fill", title: "Export isn't available",
                    message: error, identifier: "export-failure"
                ) {
                    Button("Done", action: onDone)
                        .buttonStyle(.borderedProminent).tint(.accentFill)
                        .accessibilityIdentifier("export-done")
                }
            } else {
                ProgressView("Getting ready…")
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationSizing(.form)
        .task {
            guard model == nil, let client = app.client else { return }
            let m = ExportSheetModel(
                backend: EngineExportBackend(client: client, projectDir: projectDir),
                services: ExportSheetModel.Services(
                    exportsDir: app.paths.tmp.appendingPathComponent("exports", isDirectory: true),
                    keptExportsDir: ExportsFolder(projects: app.paths.projects).url,
                    setIdleTimerDisabled: { ScreenAwake.shared.set("export", $0) }),
                destination: ExportLaunchOptions.current.destination(paths: app.paths) ?? .photos,
                range: range)
            model = m
            #if DEBUG
                if let phase = ExportLaunchOptions.current.previewPhase {
                    await m.debugPreview(phase)
                    return
                }
            #endif
            await m.load()
            #if DEBUG
                if let id = ExportLaunchOptions.current.madeFor,
                    let place = m.places.first(where: { $0.id == id })
                {
                    m.use(place)
                }
            #endif
        }
    }
}

/// The sheet once its model exists.
struct ExportSheetContent: View {
    @Bindable var model: ExportSheetModel
    var editor: EditorModel? = nil
    var onDone: () -> Void

    private var exportOutcome: OutcomeFeedback.Outcome? {
        switch model.phase {
        case .finished(let text): .success(text)
        case .failed(let text): .failure(text)
        default: nil
        }
    }

    @State private var showFilesPicker = false
    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Export")
                .navigationBarTitleDisplayMode(.inline)
                .outcomeFeedback(exportOutcome)
                .toolbar { toolbar }
        }
        .interactiveDismissDisabled(model.isExporting)
        // D.6, trap 16: UIKit posts these synchronously; a `scenePhase` change arrives later.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) {
            _ in
            model.sceneActiveChanged(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) {
            _ in
            model.sceneActiveChanged(true)
        }
        .onChange(of: model.phase) { _, phase in
            if case .awaitingFiles = phase, model.target == .files { showFilesPicker = true }
        }
        .sheet(isPresented: $showFilesPicker) {
            if case .awaitingFiles = model.phase {
                FilesExportPicker(fileURLs: model.made) { outcome in
                    showFilesPicker = false
                    model.filesFinished(outcome)
                }
                .ignoresSafeArea()
            }
        }
        .onDisappear {
            Task { await model.close() }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView("Reading export options…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .choosing:
            ExportForm(model: model, editor: editor)
                .safeAreaInset(edge: .bottom) { startBar }
        case .exporting:
            ExportProgressView(model: model)
        case .saving:
            ProgressView("Saving to Photos…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("export-saving")
        case .awaitingFiles:
            ExportMessageView(
                symbol: "doc.badge.arrow.up", title: "Your export is ready",
                message: model.notice
                    ?? (model.separate
                        ? "Choose where in Files to save the folder." : "Choose where in Files to save it."),
                identifier: "export-ready"
            ) {
                Button("Save to Files…") { showFilesPicker = true }
                    .buttonStyle(.borderedProminent).tint(.accentFill)
                    .accessibilityIdentifier("export-save-files")
                Button("Discard", role: .destructive) { finish() }
                    .accessibilityIdentifier("export-discard")
            }
        case .finished(let message):
            ExportMessageView(
                symbol: "checkmark.circle.fill", title: message, message: nil, identifier: "export-success"
            ) {
                if !model.shareURLs.isEmpty {
                    ShareLink(items: model.shareURLs) {
                        Label("Share…", systemImage: "square.and.arrow.up.on.square")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("AirDrop, Messages, or another app.")
                    .accessibilityIdentifier("export-share")
                }
                if let kept = model.keptURL {
                    Button {
                        ExportClipboard.copy(kept)
                        copied = true
                        Announce.say("Copied.")
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("Puts the file on the clipboard to paste in another app.")
                    .accessibilityIdentifier("export-copy")
                }
                Button("Done") { finish() }
                    .buttonStyle(.borderedProminent).tint(.accentFill)
                    .accessibilityIdentifier("export-done")
            }
        case .failed(let message):
            ExportMessageView(
                symbol: "exclamationmark.triangle.fill", title: "The export didn't finish", message: message,
                identifier: "export-failure"
            ) {
                Button("Try Again") { model.tryAgain() }
                    .buttonStyle(.borderedProminent).tint(.accentFill)
                    .accessibilityIdentifier("export-try-again")
                Button("Done") { finish() }
                    .accessibilityIdentifier("export-done")
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if !model.isExporting {
                Button {
                    finish()
                } label: {
                    Label(isResult ? "Close" : "Cancel", systemImage: "xmark")
                }
                .accessibilityLabel(isResult ? "Close" : "Cancel")
                .accessibilityIdentifier("export-close")
            }
        }
        if model.phase == .choosing {
            ToolbarItem(placement: .primaryAction) {
                ExportPresetsMenu(model: model)
            }
        }
    }

    private var isResult: Bool {
        switch model.phase {
        case .finished, .failed, .awaitingFiles: true
        default: false
        }
    }

    private var startBar: some View {
        VStack(spacing: 8) {
            if !typeSize.isAccessibilitySize {
                ExportEstimateSummary(model: model)
            }
            if let notice = model.notice {
                Label(notice, systemImage: "info.circle")
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("export-notice")
            }
            Button {
                Task { await model.start() }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(.accentFill)
            .controlSize(.large)
            .disabled(!model.canStart)
            .accessibilityHint(model.canStart ? "" : model.blocker ?? "Waiting for the estimate.")
            .accessibilityIdentifier("export-start")
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        // Opaque, like the editor's bars: form text scrolled under a translucent bar mixed with
        // the green Export button and failed the contrast audit.
        .background(Color(.systemGroupedBackground))
        .overlay(alignment: .top) { Divider() }
    }

    private func finish() {
        Task {
            await model.close()
            onDone()
        }
    }
}

/// The choices.
private struct ExportForm: View {
    @Bindable var model: ExportSheetModel
    var editor: EditorModel?
    @State private var reshaping = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Form {
            if let range = model.range {
                Section {
                    howMuch(
                        "\(TimelineMath.formatTime(range.start_ns)) to \(TimelineMath.formatTime(range.end_ns))"
                    )
                }
            }
            Section {
                ExportMenuRow(
                    title: "Made for", value: model.place?.name ?? "Custom", selection: placeBinding
                ) {
                    Text("Custom").tag("custom")
                    ForEach(model.places) { Text($0.name).tag($0.id) }
                }
                .accessibilityIdentifier("export-made-for")
            } footer: {
                if let place = model.place { Text(place.hint) }
            }
            if let newer = model.newer {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                        Text(newer)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("export-newer")
                    }
                }
            }
            if let own = model.ownFrame {
                Section {
                    Text(
                        "This export is \(shape(own)). Your project stays "
                            + "\(shape(model.frameAspect ?? .original))."
                    )
                    .accessibilityIdentifier("export-frame-note")
                    if let editor {
                        Button("Change the Project Too") {
                            reshaping = true
                            Task {
                                if let canvas = editor.doc?.output.canvas {
                                    _ = await editor.send(FrameEdits.setAspect(canvas, own))
                                }
                                await model.reloadOptions()
                                reshaping = false
                            }
                        }
                        .disabled(reshaping)
                        .accessibilityHint("To arrange the screen, camera and text for it")
                        .accessibilityIdentifier("export-switch-frame")
                    }
                }
            }

            Section("Format") {
                formatPicker
                if !model.isGif {
                    ExportMenuRow(
                        title: "Video", value: ExportChoices.codecLabel(model.settings.video),
                        selection: $model.settings.video
                    ) {
                        ForEach(ExportChoices.videoCodecs, id: \.self) { v in
                            Text(ExportChoices.codecLabel(v)).tag(v)
                        }
                    }
                    .accessibilityLabel("Video codec")
                    .accessibilityIdentifier("export-codec")
                    qualityRows
                } else {
                    loopRows
                }
            }

            Section("Picture") {
                ExportMenuRow(
                    title: "Frame rate", value: "\(model.settings.fps) fps", selection: $model.settings.fps
                ) {
                    ForEach(model.fpsChoices, id: \.self) { f in
                        Text("\(f) fps").tag(f)
                    }
                }
                .accessibilityIdentifier("export-fps")
                ExportMenuRow(
                    title: "Size", value: model.sizeOptions.first { $0.key == model.sizeKey }?.label ?? "",
                    selection: sizeBinding
                ) {
                    ForEach(model.sizeOptions) { o in
                        Text(o.label).tag(o.key)
                    }
                }
                .accessibilityIdentifier("export-size")
                if model.sizeKey == "custom" {
                    customSizeRows
                }
                if model.settings.format != .gif {
                    Toggle(
                        "Include Sound",
                        isOn: Binding(
                            get: { model.settings.audio != .none },
                            set: { model.settings.audio = $0 ? .aac : .none })
                    )
                    .accessibilityIdentifier("export-sound")
                }
            }

            if !model.isGif {
                Section {
                    filesPicker
                } header: {
                    Text("Files")
                } footer: {
                    if model.separate {
                        VStack(alignment: .leading, spacing: 4) {
                            if let files = model.estimate?.files, !files.isEmpty {
                                Text(files.joined(separator: " · "))
                                    .accessibilityLabel(files.joined(separator: ", "))
                                    .accessibilityIdentifier("export-separate-files")
                            }
                            Text(
                                "All start together and have the same length. Text, pictures, transitions and "
                                    + "fades are only in the one video.")
                        }
                    }
                }
            }

            Section {
                ExportMenuRow(
                    title: "Save to", value: destinationBinding.wrappedValue.rawValue,
                    selection: destinationBinding
                ) {
                    if !model.separate { destination(.photos, "photo.on.rectangle") }
                    destination(.files, "folder")
                    if model.keptExportsDir != nil, !model.separate { destination(.mac, "tray.full") }
                    if case .folder = model.destination { destination(.folder, "hammer") }
                }
                .accessibilityIdentifier("export-destination")
                if model.target == .files {
                    TextField(model.separate ? "Folder name" : "File name", text: $model.settings.name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel(model.separate ? "Folder name" : "File name")
                        .accessibilityIdentifier("export-file-name")
                }
            } header: {
                Text("Destination")
            } footer: {
                if model.target == .files {
                    Text("Name tokens: {title} {date} {time} {size} {fps} {format}")
                } else if case .mac = model.target {
                    Text(
                        "Kept in Exports on this device, ready to AirDrop, share or send to your other devices. "
                            + "Your Mac and other devices can also copy it from here when Your Devices is on."
                    )
                }
            }

            if !model.isGif, !model.separate { ExportCoverSection(model: model, editor: editor) }

            if typeSize.isAccessibilitySize {
                // At the largest sizes the bar above Export would cover most of the form.
                Section("Estimate") {
                    ExportEstimateSummary(model: model)
                }
            }

            Section {
                TextField("Preset name", text: $model.presetName)
                    .accessibilityLabel("Preset name")
                    .accessibilityIdentifier("export-preset-name")
                Button("Save Preset") {
                    Task { await model.savePreset() }
                }
                .frame(minHeight: 44)
                .disabled(model.presetName.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("export-preset-save")
            } header: {
                Text("Presets")
            } footer: {
                Text("Saves these settings under a name. Your last settings for each format are remembered.")
            }
        }
        .onChange(of: model.settings) { _, _ in
            model.settingsChanged()
        }
    }

    /// The whole video, or the part marked in the editor (desktop ADR-112).
    @ViewBuilder private func howMuch(_ part: String) -> some View {
        let picker = Picker("Export", selection: $model.onlyRange) {
            Text("Whole Video").tag(false)
            Text(part).tag(true)
        }
        .accessibilityIdentifier("export-range")
        if typeSize.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    @ViewBuilder private var formatPicker: some View {
        let picker = Picker("Format", selection: formatBinding) {
            ForEach(ExportChoices.formats, id: \.self) { f in
                Text(ExportChoices.formatLabel(f)).tag(f)
            }
        }
        .accessibilityIdentifier("export-format")
        if typeSize.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    /// One video, or a folder with the screen, the camera and each sound for another editor.
    @ViewBuilder private var filesPicker: some View {
        let picker = Picker("Files", selection: $model.settings.separate) {
            Text("One Video").tag(false)
            Text("Separate Files").tag(true)
        }
        .accessibilityIdentifier("export-separate")
        if typeSize.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    @ViewBuilder private var qualityRows: some View {
        ExportMenuRow(
            title: "Quality", value: ExportChoices.tier(of: model.settings.quality).label,
            selection: qualityBinding
        ) {
            ForEach(ExportChoices.qualityTiers(format: model.settings.format)) { t in
                Text(t.label).tag(t)
            }
        }
        .accessibilityIdentifier("export-quality")
        switch model.settings.quality {
        case .targetSize(let mb):
            NumberRow(
                label: "Largest file", unit: "MB", value: Int(mb.rounded()), range: 1...100_000,
                identifier: "export-target-mb"
            ) { model.settings.quality = .targetSize(mb: Double($0)) }
        case .custom(_, let kbps):
            NumberRow(
                label: "Bitrate", unit: "kbps", value: kbps ?? 8000, range: 200...200_000,
                identifier: "export-kbps"
            ) { model.settings.quality = .custom(crf: nil, kbps: $0) }
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var loopRows: some View {
        ExportMenuRow(title: "Loop", value: loopBinding.wrappedValue.rawValue, selection: loopBinding) {
            ForEach(LoopChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .accessibilityIdentifier("export-loop")
        if case .times(let n) = model.settings.gif.repeat_ {
            Stepper(value: timesBinding(n), in: 2...100) {
                Text("Plays \(n) times")
            }
            .accessibilityIdentifier("export-loop-times")
        }
    }

    @ViewBuilder private var customSizeRows: some View {
        NumberRow(
            label: "Width", unit: "px", value: model.customWidth, range: 16...8192, identifier: "export-width"
        ) { model.setCustomWidth($0) }
        NumberRow(
            label: "Height", unit: "px", value: model.customHeight, range: 16...8192,
            identifier: "export-height"
        ) { model.setCustomHeight($0) }
        Toggle("Allow upscaling", isOn: $model.settings.upscale)
            .accessibilityIdentifier("export-upscale")
    }

    // MARK: Bindings

    private var formatBinding: Binding<ExportFormat> {
        Binding(get: { model.settings.format }, set: { model.setFormat($0) })
    }

    private var sizeBinding: Binding<String> {
        Binding(get: { model.sizeKey }, set: { model.setSizeKey($0) })
    }

    private var qualityBinding: Binding<ExportChoices.QualityTier> {
        Binding(get: { ExportChoices.tier(of: model.settings.quality) }, set: { model.setQualityTier($0) })
    }

    private func shape(_ a: Aspect) -> String { a == .original ? "the original shape" : a.rawValue }

    private var placeBinding: Binding<String> {
        Binding(
            get: { model.place?.id ?? "custom" },
            set: { id in model.use(model.places.first { $0.id == id }) })
    }

    private enum DestinationChoice: String {
        case photos = "Photos"
        case files = "Files"
        case mac = "Exports (for your devices)"
        case folder = "Test folder"
    }

    private func destination(_ choice: DestinationChoice, _ symbol: String) -> some View {
        Label(choice.rawValue, systemImage: symbol).tag(choice)
    }

    private var destinationBinding: Binding<DestinationChoice> {
        Binding(
            get: {
                switch model.target {
                case .photos: .photos
                case .files: .files
                case .mac: .mac
                case .folder: .folder
                }
            },
            set: { choice in
                switch choice {
                case .photos: model.destination = .photos
                case .files: model.destination = .files
                case .mac:
                    if let dir = model.keptExportsDir { model.destination = .mac(dir) }
                case .folder: break
                }
            })
    }

    private enum LoopChoice: String, CaseIterable {
        case forever = "Forever"
        case once = "Play once"
        case times = "Several times"
    }

    private var loopBinding: Binding<LoopChoice> {
        Binding(
            get: {
                switch model.settings.gif.repeat_ {
                case .forever: .forever
                case .once: .once
                case .times: .times
                }
            },
            set: { choice in
                switch choice {
                case .forever: model.settings.gif.repeat_ = .forever
                case .once: model.settings.gif.repeat_ = .once
                case .times: model.settings.gif.repeat_ = .times(3)
                }
            })
    }

    private func timesBinding(_ n: Int) -> Binding<Int> {
        Binding(get: { n }, set: { model.settings.gif.repeat_ = .times($0) })
    }
}

/// The size and time estimate, its warnings and blockers: above the Export button so it stays in
/// view while the choices scroll, or in the form at accessibility text sizes.
private struct ExportEstimateSummary: View {
    let model: ExportSheetModel

    var body: some View {
        if let e = model.estimate {
            Text(ExportChoices.estimateLine(e))
                .font(.subheadline)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(ExportChoices.estimateSpoken(e))
                .accessibilityIdentifier("export-estimate")
            ForEach(e.notes ?? [], id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("export-place-note")
            }
            if let warn = e.less_compatible {
                Label(warn, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
            }
        } else if model.estimateError == nil {
            HStack {
                ProgressView()
                Text("Estimating…")
            }
            .accessibilityElement(children: .combine)
        }
        if let blocker = model.blocker {
            Label(blocker, systemImage: "exclamationmark.octagon")
                .font(.footnote)
                .accessibilityIdentifier("export-blocker")
        }
        if let error = model.estimateError {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .accessibilityIdentifier("export-estimate-error")
        }
    }
}

/// A menu picker's row whose value wraps: the system's cuts it at the largest text sizes.
private struct ExportMenuRow<Value: Hashable, Choices: View>: View {
    let title: String
    let value: String
    @Binding var selection: Value
    @ViewBuilder let choices: Choices

    var body: some View {
        Menu {
            Picker(title, selection: $selection) { choices }.pickerStyle(.inline).labelsHidden()
        } label: {
            SizeSwitch {
                HStack {
                    Text(title).foregroundStyle(Color.primary)
                    Spacer(minLength: 8)
                    shown.multilineTextAlignment(.trailing)
                }
            } narrow: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).foregroundStyle(Color.primary)
                    shown
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private var shown: some View {
        HStack(spacing: 4) {
            Text(value).fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.up.chevron.down").font(.footnote).accessibilityHidden(true)
        }
        .foregroundStyle(Color.secondary)
    }
}

/// A labelled whole-number field that commits when editing ends.
private struct NumberRow: View {
    let label: String
    let unit: String
    let value: Int
    let range: ClosedRange<Int>
    let identifier: String
    let commit: (Int) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent {
            HStack {
                TextField(label, text: $text)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .focused($focused)
                    .frame(minWidth: 60, minHeight: 44)
                    .accessibilityLabel("\(label) in \(unit)")
                    .accessibilityIdentifier(identifier)
                    .onSubmit(apply)
                Text(unit)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        } label: {
            Text(label)
        }
        .onAppear { text = String(value) }
        .onChange(of: value) { _, v in
            if !focused { text = String(v) }
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { apply() }
        }
    }

    private func apply() {
        guard let v = Int(text.filter(\.isNumber)) else {
            text = String(value)
            return
        }
        let clamped = min(range.upperBound, max(range.lowerBound, v))
        text = String(clamped)
        if clamped != value { commit(clamped) }
    }
}

/// The toolbar's presets menu: apply or delete a named preset.
private struct ExportPresetsMenu: View {
    @Bindable var model: ExportSheetModel

    var body: some View {
        Menu {
            if model.presets.isEmpty {
                Text("No presets yet")
            } else {
                Section("Use a Preset") {
                    ForEach(model.presets, id: \.name) { p in
                        Button(p.name) { model.applyPreset(named: p.name) }
                    }
                }
                Menu("Delete a Preset") {
                    ForEach(model.presets, id: \.name) { p in
                        Button(p.name, role: .destructive) {
                            Task { await model.deletePreset(named: p.name) }
                        }
                    }
                }
            }
        } label: {
            Label("Presets", systemImage: "slider.horizontal.3")
        }
        .accessibilityLabel("Presets")
        .accessibilityIdentifier("export-presets")
    }
}

/// Progress with Cancel; the screen stays awake meanwhile.
private struct ExportProgressView: View {
    @Bindable var model: ExportSheetModel

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "square.and.arrow.up.circle")
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                ProgressView(value: model.fraction)
                    .accessibilityLabel("Export progress")
                    .accessibilityValue(model.progressLine)
                    .accessibilityIdentifier("export-progress")
                Text(model.progressLine)
                    .font(.headline)
                    .monospacedDigit()
                    .accessibilityHidden(true)
                Text("Keep simple-capture open until the export finishes. The screen stays on meanwhile.")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                if model.restarts > 0 {
                    Label(
                        "The export started again from the beginning after the app was in the background.",
                        systemImage: "arrow.counterclockwise"
                    )
                    .font(.footnote)
                }
                Button(role: .cancel) {
                    model.cancel()
                } label: {
                    Text("Cancel Export")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("export-cancel")
            }
            .padding()
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }
}

/// A result or problem, with its buttons.
struct ExportMessageView<Buttons: View>: View {
    let symbol: String
    let title: String
    let message: String?
    let identifier: String
    @ViewBuilder var buttons: Buttons

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier(identifier)
                if let message {
                    Text(message)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("\(identifier)-detail")
                }
                VStack(spacing: 12) {
                    buttons
                }
                .controlSize(.large)
                .frame(minHeight: 44)
            }
            .padding()
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }
}
