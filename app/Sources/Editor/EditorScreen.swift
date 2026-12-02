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
    @State private var titleDraft = ""
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dismiss) private var dismiss

    init(app: AppModel, projectDir: String) {
        self.app = app
        self.projectDir = projectDir
        _model = State(initialValue: EditorModel(app: app, projectDir: projectDir))
    }

    private var regular: Bool { sizeClass == .regular }

    var body: some View {
        VStack(spacing: 0) {
            EditorTopBar(
                model: model, onBack: back, onRename: startRename,
                onExport: { Task { await openExport() } })
            switch model.phase {
            case .failed(let message):
                failed(message)
            default:
                if regular { regularLayout } else { compactLayout }
            }
        }
        .background(Color(.systemBackground))
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task { await model.open() }
        .onDisappear { Task { await model.close() } }
        .onChange(of: model.selection) { _, selection in openToolForSelection(selection) }
        .sheet(item: $sheetTool, onDismiss: { model.focusLane = nil }) { tool in
            EditorPanelSheet(tool: tool, model: model) { sheetTool = nil }
                .presentationDetents(tool.detents)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationContentInteraction(.scrolls)
                .launchStyle(app.launch)
        }
        .sheet(isPresented: $exporting) {
            ExportSheet(app: app, projectDir: projectDir) { exporting = false }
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
                .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                .overlay { CameraBubbleOverlay(model: model) }
                .layoutPriority(-1)
            EditorTransport(model: model)
            Divider()
            EditorTimelineArea(model: model, style: .compact)
            EditorToolStrip(model: model, activeTool: sheetTool, onTool: openTool)
        }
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
                    .frame(width: 340)
            }
            .frame(minHeight: 200, maxHeight: .infinity)
            .layoutPriority(-1)
            Divider()
            EditorToolStrip(model: model, activeTool: inspectorTool, onTool: openTool)
            EditorTimelineArea(model: model, style: .tall)
        }
    }

    private func failed(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Couldn’t Open the Project", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again") { Task { await model.open() } }
                .buttonStyle(.borderedProminent)
            Button("Back to Library", action: back)
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: Actions

    private func openTool(_ tool: EditorTool) {
        model.focusLane = tool.focusLane
        if regular {
            inspectorTool = tool
        } else {
            sheetTool = tool
        }
    }

    /// As on the desktop, selecting a text item or a blur box (on the timeline or the preview)
    /// switches to its tool.
    private func openToolForSelection(_ selection: Set<TimelineItemRef>) {
        guard selection.count == 1, let item = selection.first else { return }
        let tool: EditorTool
        switch item.kind {
        case .text: tool = .text
        case .blur: tool = .blur
        default: return
        }
        let current = regular ? inspectorTool : sheetTool
        if current != tool { openTool(tool) }
    }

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
