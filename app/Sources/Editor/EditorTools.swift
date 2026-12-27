import SwiftUI

/// The editor's tool panels (docs/PLAN.md D.8). Compact width shows a panel in a sheet with a
/// small detent; regular width shows it in the inspector column. Each panel is its own view in
/// `Editor/Panels/`, built from an `EditorModel` alone; that one view is the extension point a
/// later stream replaces.
enum EditorTool: String, CaseIterable, Identifiable, Hashable {
    case clip
    case crop
    case look
    case cutout
    case text
    case picture
    case draw
    case zoom
    case blur
    case camera
    case frame
    case transitions
    case audio
    case silences
    case captions
    case markers
    case versions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clip: "Clip"
        case .crop: "Crop and Turn"
        case .look: "Filters and Colour"
        case .cutout: "Green Screen"
        case .text: "Text"
        case .picture: "Pictures, Videos and Stickers"
        case .draw: "Draw"
        case .zoom: "Zoom"
        case .blur: "Blur"
        case .camera: "Camera"
        case .frame: "Frame"
        case .transitions: "Transitions and Fades"
        case .audio: "Audio"
        case .silences: "Remove Silences"
        case .captions: "Captions"
        case .markers: "Markers and Chapters"
        case .versions: "Earlier Versions"
        }
    }

    /// The short name on the tool strip.
    var stripTitle: String {
        switch self {
        case .crop: "Crop"
        case .look: "Filters"
        case .picture: "Overlays"
        case .transitions: "Transitions"
        case .silences: "Silences"
        case .markers: "Markers"
        case .versions: "Versions"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .clip: "gauge.with.dots.needle.67percent"
        case .crop: "crop.rotate"
        case .look: "camera.filters"
        case .cutout: "person.and.background.dotted"
        case .text: "textformat"
        case .picture: "photo.badge.plus"
        case .draw: "arrow.up.right"
        case .zoom: "plus.magnifyingglass"
        case .blur: "mosaic"
        case .camera: "person.crop.square"
        case .frame: "aspectratio"
        case .transitions: "square.on.square.intersection.dashed"
        case .audio: "speaker.wave.2"
        case .silences: "waveform.badge.minus"
        case .captions: "captions.bubble"
        case .markers: "bookmark"
        case .versions: "clock.arrow.circlepath"
        }
    }

    /// The tools on the strip after the clip edits; Clip opens from Speed.
    static let panels: [EditorTool] = [
        .text, .picture, .look, .crop, .cutout, .draw, .zoom, .blur, .camera, .frame, .transitions,
        .audio, .silences, .captions, .markers, .versions,
    ]

    /// The extra lane the compact timeline shows while the tool is open.
    var focusLane: TimelineLaneKind? {
        switch self {
        case .text: .text
        case .picture: .picture
        case .draw: .draw
        case .zoom: .zoom
        case .blur: .blur
        case .camera: .camera
        case .audio: .voice
        default: nil
        }
    }

    /// Crop shows its own picture, and in a small sheet a swipe meant to scroll would move the crop.
    var detents: Set<PresentationDetent> {
        self == .crop ? [.large] : [.height(300), .medium, .large]
    }
}

/// The panel for a tool. Every case is one view in Editor/Panels/.
struct EditorPanel: View {
    let tool: EditorTool
    let model: EditorModel

    var body: some View {
        switch tool {
        case .clip: ClipPanel(model: model)
        case .crop: CropPanel(model: model)
        case .look: FiltersPanel(model: model)
        case .cutout: GreenScreenPanel(model: model)
        case .text: TextPanel(model: model)
        case .picture: PicturePanel(model: model)
        case .draw: DrawPanel(model: model)
        case .zoom: ZoomPanel(model: model)
        case .blur: BlurPanel(model: model)
        case .camera: CameraPanel(model: model)
        case .frame: FramePanel(model: model)
        case .transitions: TransitionsPanel(model: model)
        case .audio: AudioPanel(model: model)
        case .silences: SilencesPanel(model: model)
        case .captions: CaptionsPanel(model: model)
        case .markers: MarkersPanel(model: model)
        case .versions: VersionsPanel(model: model)
        }
    }
}

/// A panel in a compact-width sheet: a title row with Done, then the panel. At full height the
/// sheet covers the editor's own Undo, so the row has one.
struct EditorPanelSheet: View {
    let tool: EditorTool
    let model: EditorModel
    var onDone: () -> Void
    @State private var coversUndo = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tool.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if coversUndo {
                    Button {
                        Task { await model.undo() }
                    } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(!model.canUndo)
                    .padding(.trailing, 8)
                    .accessibilityIdentifier("panel-undo")
                }
                Button(action: onDone) {
                    Text("Done").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("panel-done")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            ScrollView {
                EditorPanel(tool: tool, model: model)
                    .padding(16)
            }
        }
        .onGeometryChange(for: Bool.self) {
            $0.frame(in: .global).minY < 200
        } action: {
            coversUndo = $0
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("panel-\(tool.rawValue)")
    }
}

/// The regular-width inspector: the open tool's name with a menu of every tool, then the chosen
/// panel, scrolling when it is taller than the column (docs/PLAN.md M8.1). There is no Done
/// button: the inspector stays, and choosing another tool (here or on the strip) replaces it.
struct EditorInspector: View {
    let model: EditorModel
    @Binding var tool: EditorTool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                EditorPanel(tool: tool, model: model)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("panel-\(tool.rawValue)")
        }
        .background(Color(.secondarySystemBackground))
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 8)
                picker
            }
            VStack(alignment: .leading, spacing: 4) {
                title
                picker
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inspector-header")
    }

    private var title: some View {
        Label(tool.title, systemImage: tool.symbol)
            .font(.headline)
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("inspector-title")
    }

    private var picker: some View {
        Menu {
            Picker("Tool", selection: $tool) {
                ForEach(EditorTool.allCases) { t in
                    Label(t.title, systemImage: t.symbol).tag(t)
                }
            }
        } label: {
            Label("Tools", systemImage: "chevron.up.chevron.down")
                .labelStyle(.titleAndIcon)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .hoverEffect()
        .accessibilityLabel("Tool")
        .accessibilityValue(tool.title)
        .accessibilityHint("Chooses the tool shown in the inspector")
        .accessibilityIdentifier("inspector-tool")
    }
}

/// The strip of edit buttons and tools under the timeline. Clip edits appear when there is
/// something to act on; the panel tools are always there.
struct EditorToolStrip: View {
    let model: EditorModel
    var activeTool: EditorTool?
    var onTool: (EditorTool) -> Void

    private var hasClip: Bool { !model.selectedClipIDs.isEmpty }
    private var hasRange: Bool { model.range.map { $0.endNs != $0.startNs } ?? false }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                item("Split", "scissors", id: "split") { Task { await model.split() } }
                item("Hold", "pause.rectangle", id: "hold") { Task { await model.hold() } }
                if hasClip || hasRange || model.selectedSound != nil
                    || model.selection.contains(where: { $0.kind == .picture })
                {
                    item("Delete", "trash", id: "delete", role: .destructive) {
                        Task { await model.deleteKey() }
                    }
                }
                if hasClip {
                    item("Duplicate", "plus.square.on.square", id: "duplicate") {
                        Task { await model.duplicate() }
                    }
                    item(
                        EditorTool.clip.stripTitle, EditorTool.clip.symbol, id: "speed",
                        selected: activeTool == .clip
                    ) { onTool(.clip) }
                    let muted = !model.selectedClips.isEmpty && model.selectedClips.allSatisfy(\.muted)
                    item(muted ? "Unmute" : "Mute", muted ? "speaker.wave.2" : "speaker.slash", id: "mute") {
                        Task { await model.toggleMute() }
                    }
                }
                if hasClip || hasRange {
                    item("Cut", "scissors.badge.ellipsis", id: "cut") { Task { await model.cut() } }
                    item("Copy", "doc.on.doc", id: "copy") { Task { await model.copy() } }
                }
                if model.clipboardNs > 0 {
                    item("Paste", "doc.on.clipboard", id: "paste") { Task { await model.paste() } }
                }
                item("Mark In", "arrow.right.to.line", id: "mark-in") { model.markIn() }
                item("Mark Out", "arrow.left.to.line", id: "mark-out") { model.markOut() }
                if model.range != nil {
                    item("Clear Range", "xmark.circle", id: "clear-range") { model.clearRange() }
                }
                item("Save Frame", "photo", id: "save-frame") { Task { await model.saveFrame() } }
                    .accessibilityHint("Saves the picture at the playhead")
                Divider().frame(height: 36).padding(.horizontal, 4)
                ForEach(EditorTool.panels) { tool in
                    item(tool.stripTitle, tool.symbol, id: tool.rawValue, selected: activeTool == tool) {
                        onTool(tool)
                    }
                }
                item("Join", "rectangle.stack.badge.plus", id: "join") { model.joinRequested = true }
                    .disabled(model.adding != nil)
                    .accessibilityHint("Adds another recording to this video")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .disabled(model.phase != .ready)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer()
        // Opaque: the red labels on a translucent bar fell under 4.5:1 in the contrast audit.
        .background(Color(.secondarySystemBackground))
        .accessibilityIdentifier("editor-tools")
    }

    private func item(
        _ title: String, _ symbol: String, id: String, role: ButtonRole? = nil, selected: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.title3)
                    .frame(height: 26)
                // Primary text with the accent on the symbol: small red text on the strip fell
                // under 4.5:1 in the contrast audit.
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(
                        role == .destructive
                            ? AnyShapeStyle(Color.destructiveLabel) : AnyShapeStyle(Color.primary)
                    )
                    .lineLimit(1)
            }
            .frame(minWidth: 60, minHeight: 48)
            .padding(.horizontal, 2)
            .background(
                selected ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.clear),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .foregroundStyle(role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("tool-\(id)")
    }
}
