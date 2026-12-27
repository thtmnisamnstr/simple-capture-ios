import SwiftUI
import UIKit

/// Back, title (tap to rename), Undo, Redo, Export (docs/PLAN.md D.8).
struct EditorTopBar: View {
    let model: EditorModel
    var onBack: () -> Void
    var onRename: () -> Void
    var onExport: () -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onBack) {
                Label("Library", systemImage: "chevron.backward")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Back to Library")
            .hoverEffect()
            .accessibilityIdentifier("editor-back")

            Button(action: onRename) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.title.isEmpty ? "Editor" : model.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(TimelineMath.formatTime(model.durationNs))
                        .font(.caption.monospacedDigit())
                        // Not `.secondary`: on the bar that is under 4.5:1 (contrast audit).
                        .foregroundStyle(Color.primary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.phase != .ready)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Title, \(model.title)")
            .accessibilityValue(TimelineMath.formatTime(model.durationNs))
            .accessibilityHint("Renames the project")
            .hoverEffect()
            .accessibilityIdentifier("editor-title")

            Button {
                Task { await model.undo() }
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .disabled(!model.canUndo)
            .hoverEffect()
            .accessibilityIdentifier("editor-undo")

            Button {
                Task { await model.redo() }
            } label: {
                Label("Redo", systemImage: "arrow.uturn.forward")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .disabled(!model.canRedo)
            .hoverEffect()
            .accessibilityIdentifier("editor-redo")

            // The Mac's green "Export…" button; icon only where the bar is narrow or the text large.
            Button(action: onExport) {
                if sizeClass == .regular && !typeSize.isAccessibilitySize {
                    Label("Export\u{2026}", systemImage: "square.and.arrow.up")
                        .frame(minHeight: 30)
                } else {
                    Label("Export\u{2026}", systemImage: "square.and.arrow.up")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 30, minHeight: 30)
                }
            }
            .buttonStyle(.borderedProminent).tint(.accentFill)
            .buttonBorderShape(.capsule)
            .disabled(model.phase != .ready)
            .padding(.leading, 4)
            .frame(minHeight: 44)
            .hoverEffect()
            .accessibilityLabel("Export")
            .accessibilityIdentifier("editor-export")
        }
        .padding(.horizontal, 8)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityShowsLargeContentViewer()
        // Opaque, like the tool strip: text on the translucent bar failed the contrast audit.
        .background(Color(.secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor-top-bar")
    }
}

/// The engine's picture of the project, with the opening state on top.
struct EditorPreviewArea: View {
    let model: EditorModel

    var body: some View {
        ZStack {
            MetalPreview(
                onAttach: { _, w, h in model.attachLayer(widthPx: w, heightPx: h) },
                onResize: { w, h in model.resizeLayer(widthPx: w, heightPx: h) },
                onDetach: { model.detachLayer() },
                onMake: { view in
                    view.accessibilityIdentifier = "editor-preview"
                    model.previewMade(view)
                })
            if model.phase == .opening {
                ProgressView("Opening…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("editor-opening")
            }
        }
        .background(Color.black)
        .clipped()
    }
}

/// Play/pause, the time and a scrubber.
struct EditorTransport: View {
    let model: EditorModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 4) {
                    HStack {
                        buttons
                        // At the largest sizes the time shrinks to the width it has instead of
                        // widening the screen.
                        time(fixed: false)
                        Spacer(minLength: 0)
                    }
                    scrubber
                }
            } else {
                HStack(spacing: 8) {
                    buttons
                    time(fixed: true)
                    scrubber
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            Button {
                model.seek(0, done: true)
            } label: {
                Label("Go to Start", systemImage: "backward.end.fill")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .hoverEffect()
            .accessibilityIdentifier("editor-start")
            Button {
                Task { await model.togglePlay() }
            } label: {
                Label(
                    model.playing ? "Pause" : "Play", systemImage: model.playing ? "pause.fill" : "play.fill"
                )
                .labelStyle(.iconOnly)
                .font(.title2)
                .frame(minWidth: 44, minHeight: 44)
                .contentTransition(Motion.symbolTransition(reduce: reduceMotion))
            }
            .hoverEffect()
            .accessibilityIdentifier("editor-play")
        }
        .disabled(model.phase != .ready)
    }

    private func time(fixed: Bool) -> some View {
        Text("\(TimelineMath.formatTime(model.playheadNs)) / \(TimelineMath.formatTime(model.durationNs))")
            .font(.subheadline.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(fixed ? 1 : 0.4)
            .fixedSize(horizontal: fixed, vertical: false)
            .accessibilityLabel("Time")
            .accessibilityValue(
                "\(TimelineMath.formatTime(model.playheadNs)) of \(TimelineMath.formatTime(model.durationNs))"
            )
            .accessibilityIdentifier("editor-time")
    }

    private var scrubber: some View {
        Slider(
            value: Binding(
                get: { Double(model.playheadNs) },
                // Only a drag during playback is a scrub that holds off playhead events.
                set: { model.seek(Int64($0), done: !model.playing) }),
            in: 0...Double(max(model.durationNs, 1)),
            onEditingChanged: { editing in
                if !editing { model.seek(model.playheadNs, done: true) }
            }
        ) {
            Text("Playhead")
        }
        .disabled(model.phase != .ready || model.durationNs <= 0)
        .frame(minHeight: 44)
        .accessibilityValue(TimelineMath.formatTime(model.playheadNs))
        .accessibilityIdentifier("editor-scrubber")
    }
}

/// The timeline with its zoom and snap controls above it and the status line below.
struct EditorTimelineArea: View {
    let model: EditorModel
    let style: TimelineLayoutStyle
    /// False in a short window (a phone in landscape), where the zoom and snap row would push
    /// the top bar off the screen; pinch zooms, and ⌘= / ⌘- / N do the rest from a keyboard.
    var showsControls = true
    @State private var width: Double = 0
    @State private var showingNewer = false

    private var trackWidth: Double { width - TimelineMetrics(style: style).headerWidth }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsControls { controls }
            EditorTimeline(
                model: model.timeline, layoutStyle: style,
                thumbnail: thumbnailSource,
                actions: model.timelineActions
            )
            .onGeometryChange(for: Double.self) {
                Double($0.size.width)
            } action: { w in
                width = w
                model.fitZoomIfNeeded(trackWidth: trackWidth)
            }
            .onChange(of: model.durationNs > 0) { model.fitZoomIfNeeded(trackWidth: trackWidth) }
            status
        }
        .padding(.top, 4)
    }

    /// Read here so the timeline is asked again once more thumbnails are decoded.
    private var thumbnailSource: (TimelineItemKind, String?, Int) -> UIImage? {
        _ = model.thumbGeneration
        return { [model] kind, take, index in model.thumbnail(kind, take: take, index) }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            summary
            Spacer(minLength: 4)
            Button {
                model.zoom(by: 1 / 1.4)
            } label: {
                Label("Zoom Out", systemImage: "minus.magnifyingglass")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .hoverEffect()
            .accessibilityIdentifier("editor-zoom-out")
            Button {
                model.zoomFitted = false
                model.fitZoomIfNeeded(trackWidth: trackWidth)
            } label: {
                Label("Fit Timeline", systemImage: "arrow.left.and.right.square")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .hoverEffect()
            .accessibilityIdentifier("editor-zoom-fit")
            Button {
                model.zoom(by: 1.4)
            } label: {
                Label("Zoom In", systemImage: "plus.magnifyingglass")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .hoverEffect()
            .accessibilityIdentifier("editor-zoom-in")
            Button {
                model.snapping.toggle()
            } label: {
                Label("Snap", systemImage: model.snapping ? "checkmark" : "xmark")
                    .labelStyle(.titleAndIcon)
                    .font(.footnote)
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 32)
                    .background(
                        model.snapping ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.clear),
                        in: Capsule()
                    )
                    .overlay(Capsule().strokeBorder(.tint.opacity(model.snapping ? 0 : 0.5)))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Snapping")
            .accessibilityValue(model.snapping ? "On" : "Off")
            .accessibilityAddTraits(model.snapping ? .isSelected : [])
            .hoverEffect()
            .accessibilityIdentifier("editor-snap")
        }
        .padding(.horizontal, 12)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityShowsLargeContentViewer()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor-timeline-controls")
    }

    private var summary: some View {
        let clips = model.doc?.edl.clips.filter { !$0.hidden }.count ?? 0
        return Text("^[\(clips) clip](inflect: true) · \(TimelineMath.formatTime(model.durationNs))")
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Color.primary.opacity(0.7))
            .lineLimit(1)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Project")
            .accessibilityValue(summaryValue(clips: clips))
            .accessibilityIdentifier("editor-summary")
    }

    /// Spoken summary; debug builds add the exact numbers UI tests read.
    private func summaryValue(clips: Int) -> String {
        let human = "\(clips) clips, \(TimelineMath.formatTime(model.durationNs)) long"
        #if DEBUG
            return human + "; " + EditorDebugState(model: model).text
        #else
            return human
        #endif
    }

    @ViewBuilder private var status: some View {
        let line = statusLine
        let newer = line.text == nil ? model.state?.newer : nil
        if line.text != nil || line.chip != nil || newer != nil {
            HStack(spacing: 8) {
                if let newer {
                    Button {
                        showingNewer = true
                    } label: {
                        Label("Made with a newer version", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityHint("Says what this version can't show.")
                    .accessibilityIdentifier("editor-newer")
                    .alert("Made with a Newer Version", isPresented: $showingNewer) {
                        Button("OK") {}
                    } message: {
                        Text(newer)
                    }
                }
                if let text = line.text {
                    Label(text, systemImage: line.symbol)
                        .font(.footnote)
                        .foregroundStyle(line.isError ? Color.red : Color.secondary)
                        .accessibilityIdentifier(line.isError ? "editor-error" : "editor-notice")
                }
                if model.adding == .speech {
                    Button("Stop", action: model.cancelAdding)
                        .font(.footnote)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("Stop Making the Speech")
                        .accessibilityIdentifier("speech-adding-stop")
                }
                Spacer(minLength: 0)
                if let chip = line.chip {
                    Text(chip)
                        .font(.footnote.monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(.fill.tertiary, in: Capsule())
                        .accessibilityIdentifier("editor-selection-badge")
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
    }

    private var statusLine: (text: String?, isError: Bool, symbol: String, chip: String?) {
        var chip: String?
        if let r = model.range, r.endNs != r.startNs {
            chip = "Range \(TimelineMath.formatTime(abs(r.endNs - r.startNs)))"
        } else if !model.selectedClipIDs.isEmpty {
            chip = "\(model.selectedClipIDs.count) selected"
        }
        if let e = model.errorMessage { return (e, true, "exclamationmark.triangle.fill", chip) }
        if let notice = model.notice { return (notice, false, "checkmark.circle", chip) }
        let making = model.app.autoCaptions?.makingDir == model.projectDir
        if making { return ("Making captions…", false, "captions.bubble", chip) }
        if let adding = model.addingStatus { return (adding, false, "plus.circle", chip) }
        return (nil, false, "", chip)
    }
}

#if DEBUG
    /// The editor's state as `key=value` pairs, for UI tests reading the summary's value.
    struct EditorDebugState {
        let model: EditorModel

        var text: String {
            let doc = model.doc
            let clips = doc?.edl.clips ?? []
            let selected = model.selectedClips
            var parts: [String] = [
                "clips=\(clips.count)",
                "duration_ns=\(model.durationNs)",
                "playhead_ns=\(model.playheadNs)",
                "playing=\(model.playing ? 1 : 0)",
                "undo=\(model.canUndo ? 1 : 0)",
                "redo=\(model.canRedo ? 1 : 0)",
                "revision=\(model.revision)",
                "clipboard_ns=\(model.clipboardNs)",
                "selected=\(model.selectedClipIDs.count)",
                "muted=\(clips.filter(\.muted).count)",
                "fast=\(clips.filter { $0.speed.num > $0.speed.den }.count)",
                "order=\(clips.map { "\($0.src_in_rec_ns / 1_000_000)" }.joined(separator: ","))",
                "range=\(model.range.map { "\($0.startNs)-\($0.endNs)" } ?? "none")",
                "phase=\(model.phase == .ready ? "ready" : "other")",
                "frame=\(model.frame == nil ? 0 : 1)",
                "text=\(doc?.text.count ?? 0)",
                "boxes=\(doc?.redactions.count ?? 0)",
                "zooms=\(doc?.zooms.count ?? 0)",
                "markers=\(model.markers.count)",
                "chapters=\(model.chapters.text.isEmpty ? 0 : 1)",
                "stacked=\(doc.map { FrameEdits.isStacked($0.output.canvas) } == true ? 1 : 0)",
                "drawing=\(PreviewEditSession.of(model).drawing == nil ? 0 : 1)",
                "held=\(clips.filter { EditorTimelineMapping.clip($0).isHold }.count)",
                "voices=\(model.timelineBase.voices.count)",
                "fix=\(doc?.sound_fix.even_loudness == true ? 1 : 0)\(doc?.sound_fix.less_noise == true ? 1 : 0)",
                "captions=\(doc?.text.filter { $0.caption != nil }.count ?? 0)",
                "text_selected=\(model.selection.filter { $0.kind == .text }.count)",
                "shuttle=\(model.shuttleRate)",
                "item_clipboard=\(model.itemClipboard == nil ? 0 : 1)",
                "pictures=\(doc?.pictures.count ?? 0)",
                "music=\(model.timelineBase.music.count)",
                "transitions=\(model.timelineBase.clips.filter { $0.transition != nil }.count)",
                "fade_ms=\((doc?.fades.in_ns ?? 0) / 1_000_000)-\((doc?.fades.out_ns ?? 0) / 1_000_000)",
                "joined=\(model.state?.joined?.count ?? 0)",
                "snapping=\(model.snapping ? 1 : 0)",
                "keys_seen=\(EditorKeyRouting.presses.seen)",
                "px_per_sec=\(Int(model.pxPerSec.rounded()))",
            ]
            if let first = selected.first {
                parts.append("sel_in_ms=\(first.src_in_rec_ns / 1_000_000)")
                parts.append("sel_out_ms=\(first.src_out_rec_ns / 1_000_000)")
            }
            // Last, because a title may hold spaces.
            parts.append("title=\(model.title)")
            return parts.joined(separator: " ")
        }
    }
#endif
