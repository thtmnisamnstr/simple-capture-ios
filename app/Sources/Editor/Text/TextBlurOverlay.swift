import SwiftUI

/// Text and blur boxes on the preview (docs/PLAN.md M5.1, M5.2), the touch version of the
/// desktop preview's text box, blur boxes and guides (engine/ui/src/routes/Editor.svelte):
/// tap text or a box to select it; drag to move; corner handles (or a pinch) resize; the round
/// handle (or a twist) rotates text; double-tap text to type on it. While the Blur tool's Draw
/// is on, a drag draws a new box. Everything hides while playing, as on the desktop.
///
/// Mounted over the preview by `EditorScreen` (`.overlay { TextBlurOverlay(model: model) }`).
/// Only the boxes take touches; the rest of the preview passes them through.
struct TextBlurOverlay: View {
    let model: EditorModel

    private var session: PreviewEditSession { .of(model) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if model.phase == .ready, !model.playing, let frame = model.frame, let doc = model.doc {
                let geo = PreviewGeometry(frame: frame, scale: model.previewScale)
                content(geo: geo, frame: frame, doc: doc)
            }
            #if DEBUG
                debugState
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
        .onChange(of: model.selection) { _, sel in seekIntoSelection(sel) }
        .onChange(of: model.playing) { _, on in if on { session.editingTextID = nil } }
    }

    static let space = "sc.preview"

    @ViewBuilder
    private func content(geo: PreviewGeometry, frame: EditorFrame, doc: Doc) -> some View {
        let rec = frame.rec_ns
        if geo.screen != nil {
            if let zoom = ZoomEdits.selected(model.selection, in: doc),
                ZoomEdits.current([zoom], at: rec) != nil
            {
                ZoomPanLayer(session: session, zoom: zoom, geo: geo)
            }
            ForEach(BlurEdits.shown(doc.redactions, at: rec), id: \.id) { box in
                BlurBoxView(model: model, session: session, box: box, geo: geo)
            }
            ForEach(RecordingSpans.shown(doc.annotations, at: rec), id: \.id) { a in
                DrawingView(model: model, session: session, item: a, geo: geo)
            }
            if let p = session.looked, p.start_rec_ns <= rec, rec < p.end_rec_ns,
                let r = geo.rect(p.rect_norm)
            {
                Rectangle()
                    .strokeBorder(.yellow, lineWidth: 3)
                    .overlay(Rectangle().strokeBorder(.black.opacity(0.6), lineWidth: 1).padding(-1))
                    .frame(width: r.width, height: r.height)
                    .position(x: r.midX, y: r.midY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        let quads = frame.text ?? []
        ForEach(quads.sorted { layer(of: $0.id, doc) < layer(of: $1.id, doc) }) { q in
            if let item = doc.text.first(where: { $0.id == q.id }), let box = geo.box(q.quad) {
                TextBoxView(model: model, session: session, item: item, box: box, geo: geo)
            }
        }
        guides(geo)
        if session.drawingBlur, geo.screen != nil {
            BlurDrawLayer(model: model, session: session, geo: geo)
        }
        if let kind = session.drawing, geo.screen != nil {
            ShapeDrawLayer(model: model, session: session, kind: kind, geo: geo)
        }
    }

    private func layer(of id: String, _ doc: Doc) -> Int { doc.text.first { $0.id == id }?.layer ?? 0 }

    @ViewBuilder private func guides(_ geo: PreviewGeometry) -> some View {
        if let gx = session.guideX {
            Rectangle()
                .fill(Color(red: 1, green: 0.18, blue: 0.57))
                .frame(width: 1, height: geo.canvas.height)
                .position(x: geo.canvas.minX + gx * geo.canvas.width, y: geo.canvas.midY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        if let gy = session.guideY {
            Rectangle()
                .fill(Color(red: 1, green: 0.18, blue: 0.57))
                .frame(width: geo.canvas.width, height: 1)
                .position(x: geo.canvas.midX, y: geo.canvas.minY + gy * geo.canvas.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Picking an item whose time the playhead is not in moves the playhead into it (desktop
    /// `selectText`, `selectBlur`), so the preview shows what is selected.
    private func seekIntoSelection(_ sel: Set<TimelineItemRef>) {
        guard let doc = model.doc, !model.playing else { return }
        if let t = TextEdits.selected(sel, in: doc) {
            if let to = TextEdits.seekInto(
                start: t.start_tl_ns, end: t.end_tl_ns, playheadNs: model.playheadNs)
            {
                model.seek(to, done: true)
            }
        } else if let b = BlurEdits.selected(sel, in: doc) {
            seek(into: b, doc: doc)
        } else if let z = ZoomEdits.selected(sel, in: doc) {
            seek(into: z, doc: doc)
        } else if let a = DrawEdits.selected(sel, in: doc) {
            seek(into: a, doc: doc)
        }
        if session.editingTextID != nil, TextEdits.selected(sel, in: doc)?.id != session.editingTextID {
            session.editingTextID = nil
        }
    }

    private func seek(into item: some RecordingSpan, doc: Doc) {
        guard let span = RecordingSpans.first(item, doc: doc) else { return }
        let rec = model.frame?.rec_ns ?? BlurEdits.recNs(doc: doc, playheadNs: model.playheadNs) ?? -1
        if rec < item.start_rec_ns || rec >= item.end_rec_ns,
            let to = TextEdits.seekInto(start: span.0, end: span.1, playheadNs: -1)
        {
            model.seek(to, done: true)
        }
    }

    #if DEBUG
        /// The text and blur state as `key=value` pairs, for UI tests (like `editor-summary`).
        private var debugState: some View {
            let doc = model.doc
            let t = TextEdits.selected(model.selection, in: doc)
            let b = BlurEdits.selected(model.selection, in: doc)
            var parts = [
                "texts=\(doc?.text.count ?? 0)",
                "blurs=\(doc?.redactions.count ?? 0)",
                "black=\(doc?.redactions.filter { $0.style == .black }.count ?? 0)",
                "marks=\(model.marks.count)",
                "text_sel=\(t == nil ? 0 : 1)",
                "blur_sel=\(b == nil ? 0 : 1)",
                "editing=\(session.editingTextID == nil ? 0 : 1)",
                "drawing=\(session.drawingBlur ? 1 : 0)",
                "fonts=\(session.fonts.count)",
                "zooms=\(doc?.zooms.count ?? 0)",
                "drawings=\(doc?.annotations.count ?? 0)",
                "shape=\(session.drawing?.name ?? "none")",
                "quads=\(model.frame?.text?.count ?? 0)",
            ]
            if let t {
                parts += [
                    "text_size=\(Int(t.style.size_1080.rounded()))",
                    "text_weight=\(t.style.weight)",
                    "text_font=\(t.style.font_family.replacingOccurrences(of: " ", with: "_"))",
                    "text_fill=\(TextStyling.rgbaToHex(t.style.fill.color))",
                    "text_box=\(TextStyling.boxChoice(t.style).rawValue)",
                    "text_x=\(String(format: "%.3f", t.transform.center_norm.x))",
                    "text_layer=\(t.layer)",
                    "text_content=\(t.content.replacingOccurrences(of: " ", with: "_"))",
                ]
            }
            if let b {
                parts += [
                    "blur_style=\(b.style.rawValue)",
                    "blur_x=\(String(format: "%.3f", b.rect_norm.x))",
                    "blur_w=\(String(format: "%.3f", b.rect_norm.w))",
                ]
            }
            if let z = ZoomEdits.selected(model.selection, in: doc) {
                parts += [
                    "zoom_scale=\(ZoomEdits.size(z.scale))",
                    "zoom_x=\(String(format: "%.3f", z.focus_norm.x))",
                ]
            }
            if let a = DrawEdits.selected(model.selection, in: doc) {
                parts += [
                    "draw_kind=\(a.kind.name)", "draw_color=\(FrameEdits.rgbaToHex(a.color))",
                    "draw_x=\(String(format: "%.3f", a.from_norm.x))",
                    "draw_to_x=\(String(format: "%.3f", a.to_norm.x))",
                ]
            }
            return Color.clear
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel("Text and blur state")
                .accessibilityValue(parts.joined(separator: " "))
                .accessibilityIdentifier("m5-state")
        }
    #endif
}

// MARK: - Text

/// One drawn text item: a tap target over its quad; when selected, the yellow box with corner
/// handles and the rotate handle, or the inline text field.
private struct TextBoxView: View {
    let model: EditorModel
    let session: PreviewEditSession
    let item: TextItem
    let box: TextBox
    let geo: PreviewGeometry

    @State private var start: TextItem?
    @State private var pinchStart: TextItem?
    @State private var twistStart: TextItem?

    private var selected: Bool { model.selection == [.text(item.id)] }
    private var editing: Bool { session.editingTextID == item.id }
    private static let yellow = Color(red: 1, green: 0.84, blue: 0.04)

    var body: some View {
        let w = max(box.w + 12, 44)
        let h = max(box.h + 12, 44)
        ZStack {
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .overlay {
                    if selected {
                        Rectangle().strokeBorder(Self.yellow, lineWidth: 1.5)
                            .frame(width: box.w + 12, height: box.h + 12)
                    }
                }
            if selected && editing {
                InlineTextField(model: model, session: session, item: item, geo: geo)
                    .frame(width: max(box.w + 12, 120), height: box.h + 12)
            }
        }
        .frame(width: w, height: h)
        .contentShape(Rectangle())
        .gesture(moveGesture)
        .simultaneousGesture(pinchGesture, including: selected ? .all : .subviews)
        .simultaneousGesture(twistGesture, including: selected ? .all : .subviews)
        .onTapGesture(count: 2) {
            select()
            session.editingTextID = item.id
        }
        .onTapGesture { select() }
        .overlay {
            if selected && !editing {
                handles(w: w, h: h)
            } else if selected && editing {
                Button {
                    session.editingTextID = nil
                } label: {
                    Text("Done")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(.regularMaterial, in: Capsule())
                        .contentShape(Capsule())
                }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .fixedSize()
                .position(x: w / 2, y: h / 2 - (box.h + 12) / 2 - 32)
                .accessibilityIdentifier("text-inline-done")
            }
        }
        .rotationEffect(.radians(box.angle))
        .position(x: box.cx, y: box.cy)
        .accessibilityElement(children: editing ? .contain : .ignore)
        .accessibilityLabel("Text, \(TextEdits.title(item))")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(selected ? "Use actions to type, move, resize or rotate" : "Selects this text")
        .accessibilityAction { select() }
        .accessibilityActions { accessibilityEdits }
        .accessibilityIdentifier("preview-text-\(item.id)")
    }

    private func select() {
        if !selected { model.selection = [.text(item.id)] }
    }

    // MARK: Gestures

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(TextBlurOverlay.space))
            .onChanged { v in
                if start == nil {
                    select()
                    start = session.current(item.id, in: model) ?? item
                }
                guard let s = start else { return }
                let r = TextDrag.move(s, delta: v.translation, canvas: geo.canvas.size)
                session.guideX = r.gx
                session.guideY = r.gy
                session.change(r.item, coalesce: "text-move")
            }
            .onEnded { _ in finish() }
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                if pinchStart == nil { pinchStart = session.current(item.id, in: model) ?? item }
                guard let s = pinchStart else { return }
                session.change(TextDrag.scale(s, by: v.magnification), coalesce: "text-scale")
            }
            .onEnded { _ in
                pinchStart = nil
                finish()
            }
    }

    private var twistGesture: some Gesture {
        RotateGesture()
            .onChanged { v in
                if twistStart == nil { twistStart = session.current(item.id, in: model) ?? item }
                guard let s = twistStart else { return }
                session.change(TextDrag.rotate(s, by: v.rotation.degrees), coalesce: "text-rot")
            }
            .onEnded { _ in
                twistStart = nil
                finish()
            }
    }

    private func finish() {
        start = nil
        session.guideX = nil
        session.guideY = nil
        if let cur = session.current(item.id, in: model) { RecentTextStyles.remember(cur.style) }
        session.live.end()
    }

    @ViewBuilder private func handles(w: Double, h: Double) -> some View {
        ForEach(0..<4) { i in
            let sx: Double = i % 2 == 0 ? -1 : 1
            let sy: Double = i < 2 ? -1 : 1
            HandleView(color: .white)
                .position(x: w / 2 + sx * (box.w + 12) / 2, y: h / 2 + sy * (box.h + 12) / 2)
                .gesture(handleGesture(scale: true))
                .accessibilityHidden(true)
        }
        ZStack {
            Rectangle().fill(Self.yellow).frame(width: 1.5, height: 14).offset(y: 13)
            HandleView(color: Self.yellow)
        }
        .position(x: w / 2, y: h / 2 - (box.h + 12) / 2 - 26)
        .gesture(handleGesture(scale: false))
        .accessibilityHidden(true)
    }

    /// A corner handle (scale) or the rotate handle, measured around the box's centre in the
    /// preview's coordinates (the handles rotate with the box).
    private func handleGesture(scale: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(TextBlurOverlay.space))
            .onChanged { v in
                if start == nil { start = session.current(item.id, in: model) ?? item }
                guard let s = start else { return }
                let c = box.center
                if scale {
                    let f = TextDrag.handleFactor(center: c, from: v.startLocation, to: v.location)
                    session.change(TextDrag.scale(s, by: f), coalesce: "text-scale")
                } else {
                    let d = TextDrag.handleDegrees(center: c, from: v.startLocation, to: v.location)
                    session.change(TextDrag.rotate(s, by: d), coalesce: "text-rot")
                }
            }
            .onEnded { _ in finish() }
    }

    // MARK: VoiceOver

    @ViewBuilder private var accessibilityEdits: some View {
        Button("Type Text") {
            select()
            session.editingTextID = item.id
        }
        Button("Move Up") { nudge(dx: 0, dy: -0.05) }
        Button("Move Down") { nudge(dx: 0, dy: 0.05) }
        Button("Move Left") { nudge(dx: -0.05, dy: 0) }
        Button("Move Right") { nudge(dx: 0.05, dy: 0) }
        Button("Larger") { step { TextDrag.scale($0, by: 1.1) } }
        Button("Smaller") { step { TextDrag.scale($0, by: 1 / 1.1) } }
        Button("Rotate Left") { step { TextDrag.rotate($0, by: -15) } }
        Button("Rotate Right") { step { TextDrag.rotate($0, by: 15) } }
    }

    private func nudge(dx: Double, dy: Double) {
        step {
            var n = $0
            n.transform.center_norm.x = min(max(n.transform.center_norm.x + dx, 0), 1)
            n.transform.center_norm.y = min(max(n.transform.center_norm.y + dy, 0), 1)
            return n
        }
    }

    private func step(_ f: (TextItem) -> TextItem) {
        select()
        guard let cur = session.current(item.id, in: model) else { return }
        session.change(f(cur))
    }
}

/// Typing on the text in the preview: the engine draws the text as it changes, so the field's
/// own letters are clear and only its caret shows (desktop `.inline` textarea).
private struct InlineTextField: View {
    let model: EditorModel
    let session: PreviewEditSession
    let item: TextItem
    let geo: PreviewGeometry

    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        let s = item.style
        TextField("", text: $draft, axis: .vertical)
            .font(
                .custom(s.font_family, fixedSize: max(geo.fontSize(s, scale: item.transform.scale), 8))
                    .weight(cssFontWeight(s.weight))
            )
            .italic(s.italic)
            .multilineTextAlignment(s.align == .left ? .leading : s.align == .right ? .trailing : .center)
            .foregroundStyle(Color.white.opacity(0.02))
            .tint(.white)
            .focused($focused)
            .onAppear {
                draft = item.content
                focused = true
            }
            .onChange(of: draft) { _, v in
                guard v != (session.current(item.id, in: model)?.content ?? item.content),
                    var next = session.current(item.id, in: model)
                else { return }
                next.content = v
                session.change(next, coalesce: "text-\(item.id)")
            }
            .onChange(of: focused) { _, on in
                if !on { done() }
            }
            .onChange(of: session.editingTextID) { _, id in
                if id != item.id { done() }
            }
            .accessibilityLabel("Text")
            .accessibilityIdentifier("text-inline")
    }

    private func done() {
        focused = false
        if session.editingTextID == item.id { session.editingTextID = nil }
        session.live.end()
    }
}

/// A round handle with a 44-point touch target.
struct HandleView: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 1))
            .frame(width: 14, height: 14)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

// MARK: - Blur boxes

/// One blur or black box showing at the playhead: dashed outline; when selected, an accent
/// outline, corner handles and a small bar with Blur, Black and Delete.
private struct BlurBoxView: View {
    let model: EditorModel
    let session: PreviewEditSession
    let box: Redaction
    let geo: PreviewGeometry

    @State private var draft: RectNorm?
    @State private var start: Redaction?

    private var selected: Bool { model.selection == [.blur(box.id)] }

    var body: some View {
        if let r = geo.rect(draft ?? box.rect_norm), let shown = geo.onCanvas(r), let sc = geo.screen {
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.white.opacity(0.001))
                    .overlay {
                        if selected {
                            Rectangle().strokeBorder(Color.accentColor, lineWidth: 2)
                        } else {
                            Rectangle()
                                .strokeBorder(
                                    .white.opacity(0.75), style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                                )
                                .overlay(
                                    Rectangle().strokeBorder(.black.opacity(0.35), lineWidth: 1).padding(-1))
                        }
                    }
                    .frame(width: shown.width, height: shown.height)
                    .contentShape(Rectangle())
                    .gesture(dragGesture(corner: nil, screen: sc))
                    .onTapGesture { select() }
                    .position(x: shown.midX, y: shown.midY)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(BlurEdits.label(box.style))
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityHint(
                        selected ? "Use actions to move, resize or change it" : "Selects this box"
                    )
                    .accessibilityAction { select() }
                    .accessibilityActions { accessibilityEdits }
                    .accessibilityIdentifier("preview-blur-\(box.id)")
                if selected {
                    ForEach(0..<4) { i in
                        let cx = i % 2 == 0 ? -1 : 1
                        let cy = i < 2 ? -1 : 1
                        HandleView(color: .white)
                            .position(x: cx < 0 ? r.minX : r.maxX, y: cy < 0 ? r.minY : r.maxY)
                            .gesture(dragGesture(corner: (cx, cy), screen: sc))
                            .accessibilityHidden(true)
                    }
                    bar
                        .position(
                            x: shown.midX,
                            y: shown.minY - 34 > geo.canvas.minY
                                ? shown.minY - 34 : min(shown.maxY + 34, geo.canvas.maxY - 26))
                }
            }
        }
    }

    private func select() {
        if !selected { model.selection = [.blur(box.id)] }
    }

    private func dragGesture(corner: (Int, Int)?, screen sc: CGRect) -> some Gesture {
        DragGesture(minimumDistance: corner == nil ? 4 : 0, coordinateSpace: .named(TextBlurOverlay.space))
            .onChanged { v in
                if start == nil {
                    select()
                    start = model.doc?.redactions.first { $0.id == box.id } ?? box
                }
                guard let s = start, sc.width > 0, sc.height > 0 else { return }
                let rect = BlurEdits.dragRect(
                    s.rect_norm, dx: v.translation.width / sc.width, dy: v.translation.height / sc.height,
                    corner: corner)
                draft = rect
                var next = s
                next.rect_norm = rect
                session.live.send(BlurEdits.upsert(next), coalesce: "blur-\(box.id)")
            }
            .onEnded { _ in
                start = nil
                session.live.end()
                Task { @MainActor in
                    // Keep the dragged rectangle until the document has it.
                    try? await Task.sleep(for: .milliseconds(300))
                    draft = nil
                }
            }
    }

    private var bar: some View {
        HStack(spacing: 2) {
            ForEach([RedactStyle.pixelate, .black], id: \.self) { st in
                let on = box.style == st
                Button {
                    if let op = BlurEdits.setStyle(box, st) { session.live.send(op) }
                } label: {
                    // The chosen look is filled with the accent, its label in the background colour
                    // (over 4.5:1 in light and dark); the other is accent text on the bar.
                    Text(st == .black ? "Black" : "Blur")
                        .font(.footnote.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? AnyShapeStyle(Color(.systemBackground)) : AnyShapeStyle(.tint))
                        .padding(.horizontal, 8)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: Capsule())
                        .contentShape(Capsule())
                }
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("preview-blur-style-\(st.rawValue)")
            }
            Button {
                model.selection = []
                session.live.send(BlurEdits.delete(box.id))
            } label: {
                Image(systemName: "trash").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Delete Box")
            .accessibilityIdentifier("preview-blur-delete")
        }
        .padding(4)
        // Opaque, so the labels keep their contrast over any picture.
        .background(Color(.systemBackground), in: Capsule())
        .shadow(color: .black.opacity(0.3), radius: 4)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("preview-blur-bar")
    }

    @ViewBuilder private var accessibilityEdits: some View {
        Button(box.style == .black ? "Use Blur" : "Use Black") {
            if let op = BlurEdits.setStyle(box, box.style == .black ? .pixelate : .black) {
                session.live.send(op)
            }
        }
        Button("Move Up") { nudge(dx: 0, dy: -0.05, corner: nil) }
        Button("Move Down") { nudge(dx: 0, dy: 0.05, corner: nil) }
        Button("Move Left") { nudge(dx: -0.05, dy: 0, corner: nil) }
        Button("Move Right") { nudge(dx: 0.05, dy: 0, corner: nil) }
        Button("Larger") { nudge(dx: 0.05, dy: 0.05, corner: (1, 1)) }
        Button("Smaller") { nudge(dx: -0.05, dy: -0.05, corner: (1, 1)) }
        Button("Delete Box") {
            model.selection = []
            session.live.send(BlurEdits.delete(box.id))
        }
    }

    private func nudge(dx: Double, dy: Double, corner: (Int, Int)?) {
        select()
        var next = box
        next.rect_norm = BlurEdits.dragRect(box.rect_norm, dx: dx, dy: dy, corner: corner)
        session.live.send(BlurEdits.upsert(next))
    }
}

/// While Draw is on: a drag over the screen picture draws a new box from the playhead.
private struct BlurDrawLayer: View {
    let model: EditorModel
    let session: PreviewEditSession
    let geo: PreviewGeometry

    @State private var from: CGPoint?
    @State private var to: CGPoint?

    var body: some View {
        if let sc = geo.screen.flatMap(geo.onCanvas) {
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.black.opacity(0.15))
                    .frame(width: sc.width, height: sc.height)
                    .position(x: sc.midX, y: sc.midY)
                    .gesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .named(TextBlurOverlay.space))
                            .onChanged { v in
                                from = v.startLocation
                                to = v.location
                            }
                            .onEnded { v in
                                commit(v.startLocation, v.location)
                            }
                    )
                    .accessibilityElement()
                    .accessibilityLabel("Drawing area")
                    .accessibilityHint("Drag across what to hide. Or double-tap to add a box in the middle.")
                    .accessibilityAction {
                        session.drawingBlur = false
                        BlurPanel.add(model: model, session: session, rect: BlurEdits.defaultRect)
                    }
                    .accessibilityIdentifier("blur-draw-area")
                if let a = from, let b = to {
                    let r = CGRect(
                        x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                    Rectangle()
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
                        .background(Color.accentColor.opacity(0.15))
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX, y: r.midY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func commit(_ a: CGPoint, _ b: CGPoint) {
        from = nil
        to = nil
        guard let na = geo.normalized(a), let nb = geo.normalized(b),
            let rect = BlurEdits.drawnRect(from: na, to: nb)
        else { return }
        session.drawingBlur = false
        BlurPanel.add(model: model, session: session, rect: rect)
    }
}
