import SwiftUI

/// The text tool (docs/PLAN.md M5.1): add text at the playhead, the list of text items, and for
/// the selected item every control of the desktop text inspector
/// (engine/ui/src/components/editor/TextInspector.svelte and the Text tab of Inspector.svelte).
/// The preview overlay (`TextBlurOverlay`) moves, scales, rotates and types on the same item.
struct TextPanel: View {
    let model: EditorModel

    private var session: PreviewEditSession { .of(model) }
    private var item: TextItem? { TextEdits.selected(model.selection, in: model.doc) }

    var body: some View {
        Group {
            if let item {
                TextInspector(model: model, session: session, item: item)
                    .id(item.id)
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { session.loadFonts(model) }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                addText()
            } label: {
                Label("Add Text at Playhead", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(.accentFill)
            .disabled(model.phase != .ready)
            .accessibilityIdentifier("text-add")
            PanelNote(
                "Double-tap text in the preview to type on it. Drag it to move it; pinch or use the corner handles to resize; twist or use the round handle to rotate."
            )
            let items = TextEdits.sorted(model.doc?.text ?? [])
            if !items.isEmpty {
                PanelHeading("On the Timeline")
                ForEach(Array(items.enumerated()), id: \.element.id) { i, t in
                    Button {
                        model.selection = [.text(t.id)]
                    } label: {
                        SizeSwitch {
                            HStack {
                                Text(TextEdits.title(t)).lineLimit(1)
                                Spacer()
                                Text(TimelineMath.formatTime(t.start_tl_ns))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        } narrow: {
                            VStack(alignment: .leading) {
                                Text(TextEdits.title(t)).lineLimit(2)
                                Text(TimelineMath.formatTime(t.start_tl_ns))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(TextEdits.title(t)), at \(TimelineMath.formatTime(t.start_tl_ns))")
                    .accessibilityHint("Selects this text")
                    .accessibilityIdentifier("text-row-\(i)")
                    Divider()
                }
            }
        }
    }

    private func addText() {
        TextPanel.add(model: model, session: session)
    }

    /// Adds text at the playhead with the last style used (desktop `addText`) and selects it.
    static func add(model: EditorModel, session: PreviewEditSession) {
        guard let doc = model.doc else { return }
        let (op, item) = TextEdits.add(
            id: TextEdits.newID(), playheadNs: model.playheadNs,
            durationNs: EditorTimelineMapping.duration(doc),
            style: session.lastStyle)
        model.selection = [.text(item.id)]
        session.live.push(op)
        if model.playing { Task { await model.pause() } }
        model.seek(TextEdits.visibleAt(item), done: true)
    }
}

/// Every control for one text item.
private struct TextInspector: View {
    let model: EditorModel
    let session: PreviewEditSession
    let item: TextItem

    @State private var draft: String?
    @FocusState private var typing: Bool

    private var s: TextStyle { item.style }
    private var fonts: [FontInfo] { session.fonts }
    private var font: FontInfo? { TextStyling.font(named: s.font_family, in: fonts) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
            presets
            fontSection
            colourSection
            effectsSection
            spokenSection
            backgroundSection
            positionSection
            animationSection
            PanelSection(title: "Movement", summary: MotionRows<TextItem>.summary(item), id: "text-motion") {
                MotionRows(model: model, item: item, id: "text")
            }
            ShowsRow(span: (item.start_tl_ns, item.end_tl_ns)).padding(.top, 8)
            actions
        }
    }

    // MARK: Changes

    /// Changes the newest version of the item and sends it (with a coalescing key for drags).
    private func update(_ coalesce: String? = nil, _ f: (inout TextItem) -> Void) {
        guard var next = session.current(item, in: model) else { return }
        f(&next)
        session.change(next, coalesce: coalesce.map { "text-\($0)-\(item.id)" })
    }

    /// Where it is at the playhead.
    private var spot: ItemSpot { item.spot(at: model.playheadNs) }

    private func place(_ coalesce: String? = nil, _ f: (inout ItemSpot) -> Void) {
        update(coalesce) { $0 = $0.placed(at: model.playheadNs, f) }
    }

    private func style(_ coalesce: String? = nil, _ f: (TextStyle) -> TextStyle) {
        update(coalesce) { $0.style = f($0.style) }
    }

    private func slider(
        title: String, value: Double, range: ClosedRange<Double>, step: Double = 1,
        format: @escaping (Double) -> String = { String(Int($0.rounded())) }, id: String,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        EditSlider(
            title: title, value: value, range: range, step: step, format: format, id: id, onChange: onChange,
            onEnd: session.live.end)
    }

    // MARK: Sections

    /// Back to the list, and Add; side by side when they fit, wrapping at large text sizes.
    private var header: some View {
        EqualColumns(minWidth: 150) {
            Button {
                model.selection = []
            } label: {
                Label("All Text", systemImage: "list.bullet")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("text-all")
            Button {
                TextPanel.add(model: model, session: session)
            } label: {
                Label("Add Text", systemImage: "plus")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("text-add")
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(
                "Type something",
                text: Binding(
                    get: { draft ?? item.content },
                    set: { v in
                        draft = v
                        update("content") { $0.content = v }
                    }),
                axis: .vertical
            )
            .lineLimit(2...6)
            .textFieldStyle(.roundedBorder)
            .focused($typing)
            .onChange(of: typing) { _, on in
                if !on {
                    draft = nil
                    session.live.end()
                }
            }
            .accessibilityLabel("Text")
            .accessibilityIdentifier("text-content")
            let unresolved = model.frame?.text?.first { $0.id == item.id }?.unresolved ?? 0
            if unresolved > 0 {
                Label(
                    "^[\(unresolved) character](inflect: true) not in \(s.font_family); they don’t show. Try another font.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(.orange)
                .accessibilityIdentifier("text-unresolved")
            }
        }
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelHeading("Styles")
            EqualColumns(minWidth: 130) {
                ForEach(TextStyling.presets, id: \.name) { p in
                    Button {
                        let next = TextStyling.applyPreset(item, p)
                        update { $0 = TextStyling.applyPreset($0, p) }
                        session.remember(next.style)
                    } label: {
                        PresetLabel(preset: p)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(p.name) style")
                    .accessibilityIdentifier("text-preset-\(p.name)")
                }
            }
            let recent = session.recentStyles
            if !recent.isEmpty {
                Text("Recent").font(.subheadline).foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(recent.enumerated()), id: \.offset) { i, r in
                            Button {
                                update { $0.style = r }
                            } label: {
                                Text("A")
                                    .font(.custom(r.font_family, size: 20).weight(cssFontWeight(r.weight)))
                                    .foregroundStyle(Color(rgba: r.fill.color))
                                    .frame(width: 44, height: 44)
                                    .background(
                                        Color.gray.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                "Recent style \(i + 1), \(r.font_family) \(weightName(r.weight))"
                            )
                            .accessibilityIdentifier("text-recent-\(i)")
                        }
                    }
                }
            }
        }
    }

    private var familyChoices: [(value: String, label: String)] {
        var out = fonts.map { (value: $0.name, label: "\($0.name) — \($0.kind)") }
        if !out.contains(where: { $0.value.lowercased() == s.font_family.lowercased() }) {
            out.insert((s.font_family, s.font_family), at: 0)
        }
        return out
    }

    private var fontSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeading("Font")
            if let e = session.fontsError {
                Text(e).font(.footnote).foregroundStyle(.red)
            }
            MenuRow(
                title: "Family", selection: font?.name ?? s.font_family, choices: familyChoices,
                id: "text-family"
            ) { name in
                style { TextStyling.setFamily($0, name, fonts: fonts) }
            }
            MenuRow(
                title: "Weight", selection: s.weight,
                choices: TextStyling.weightChoices(for: font).map { ($0.weight, $0.label) }, id: "text-weight"
            ) { w in
                style {
                    var n = $0
                    n.weight = w
                    return n
                }
            }
            Toggle(
                isOn: Binding(
                    get: { s.italic },
                    set: { on in
                        style {
                            var n = $0
                            n.italic = on
                            return n
                        }
                    })
            ) { Text("Italic") }
            .disabled(font.map { !$0.italic } ?? false)
            .frame(minHeight: 44)
            .accessibilityIdentifier("text-italic")
            Toggle(
                isOn: Binding(
                    get: { s.uppercase },
                    set: { on in
                        style {
                            var n = $0
                            n.uppercase = on
                            return n
                        }
                    })
            ) { Text("All Caps") }
            .frame(minHeight: 44)
            .accessibilityIdentifier("text-caps")
            slider(
                title: "Size", value: s.size_1080, range: 20...320, id: "text-size",
                onChange: { v in style("size") { set($0, \.size_1080, v) } })
            ChoiceRow(
                title: "Align", choices: [(TextAlign.left, "Left"), (.center, "Centre"), (.right, "Right")],
                selected: s.align, id: { "text-align-\($0.rawValue)" }
            ) { a in style { set($0, \.align, a) } }
            slider(
                title: "Line Height", value: s.line_height, range: 0.8...2, step: 0.05,
                format: { String(format: "%.2f", $0) }, id: "text-line-height",
                onChange: { v in style("lh") { set($0, \.line_height, v) } })
            slider(
                title: "Letter Spacing", value: s.letter_spacing, range: -10...40, step: 0.5,
                format: { String(format: "%g", $0) }, id: "text-letter-spacing",
                onChange: { v in style("ls") { set($0, \.letter_spacing, v) } })
            slider(
                title: "Opacity", value: spot.opacity, range: 0.05...1, step: 0.01,
                format: { "\(Int(($0 * 100).rounded()))%" }, id: "text-opacity",
                onChange: { v in place("op") { $0.opacity = v } })
        }
    }

    private var colourSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeading("Text Colour")
            SwatchGrid(
                title: "Text colour", colors: TextStyling.textSwatches,
                selectedHex: TextStyling.rgbaToHex(s.fill.color), idPrefix: "text-fill"
            ) { hex in style { TextStyling.setColor($0, TextStyling.hexToRgba(hex)) } }
            ColorWell(title: "Custom Colour", color: s.fill.color, id: "text-fill-custom") { c in
                style("fill") { TextStyling.setColor($0, c) }
            }
            EffectSection(
                title: "Gradient", isOn: isGradient, id: "text-gradient",
                onToggle: { on in style { TextStyling.setGradient($0, on) } }
            ) {
                if case .linear(let lin) = s.fill {
                    ColorWell(
                        title: "Gradient End", color: lin.stops.last ?? s.fill.color, id: "text-gradient-end"
                    ) {
                        c in
                        style("g2") { TextStyling.setGradientEnd($0, c) }
                    }
                    slider(
                        title: "Angle", value: lin.angle_deg, range: 0...360, step: 15,
                        format: { "\(Int($0))°" },
                        id: "text-gradient-angle",
                        onChange: { v in style("ga") { TextStyling.setGradientAngle($0, v) } })
                }
            }
        }
    }

    private var isGradient: Bool {
        if case .linear = s.fill { return true }
        return false
    }

    private var effectsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeading("Effects")
            EffectSection(
                title: "Outline", isOn: s.outline != nil, id: "text-outline",
                onToggle: { on in style { TextStyling.setOutline($0, on) } }
            ) {
                if let o = s.outline {
                    slider(
                        title: "Outline Width", value: o.width_1080, range: 1...20, step: 0.5,
                        format: { String(format: "%g", $0) }, id: "text-outline-width",
                        onChange: { v in style("ow") { patch($0, \.outline) { $0.width_1080 = v } } })
                    ColorWell(title: "Outline Colour", color: o.color, id: "text-outline-colour") { c in
                        style("oc") { patch($0, \.outline) { $0.color = c } }
                    }
                }
            }
            EffectSection(
                title: "Shadow", isOn: s.shadow != nil, id: "text-shadow",
                onToggle: { on in style { TextStyling.setShadow($0, on) } }
            ) {
                if let sh = s.shadow {
                    slider(
                        title: "Shadow Blur", value: sh.blur_1080, range: 0...30, step: 0.5,
                        format: { String(format: "%g", $0) }, id: "text-shadow-blur",
                        onChange: { v in style("sb") { patch($0, \.shadow) { $0.blur_1080 = v } } })
                    slider(
                        title: "Shadow Offset", value: sh.offset_1080.y, range: -20...20, step: 1,
                        id: "text-shadow-offset",
                        onChange: { v in style("so") { patch($0, \.shadow) { $0.offset_1080.y = v } } })
                    ColorWell(title: "Shadow Colour", color: sh.color, id: "text-shadow-colour") { c in
                        style("sc") { TextStyling.setShadowColor($0, c) }
                    }
                }
            }
            EffectSection(
                title: "Glow", isOn: s.glow != nil, id: "text-glow",
                onToggle: { on in style { TextStyling.setGlow($0, on) } }
            ) {
                if let g = s.glow {
                    slider(
                        title: "Glow Size", value: g.radius_1080, range: 2...40, id: "text-glow-size",
                        onChange: { v in style("gr") { patch($0, \.glow) { $0.radius_1080 = v } } })
                    ColorWell(title: "Glow Colour", color: g.color, id: "text-glow-colour") { c in
                        style("gc") { patch($0, \.glow) { $0.color = c } }
                    }
                }
            }
        }
    }

    /// How a caption shows the word being said (desktop ADR-132).
    private var spokenSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeading("Word Being Said")
            MenuRow(
                title: "How it stands out", selection: s.spoken?.kind ?? "",
                choices: [("", "Not at All")] + SpokenWord.kinds, id: "text-spoken"
            ) { kind in
                style {
                    var next = $0
                    next.spoken = kind.isEmpty ? nil : SpokenWord.choosing(kind, from: next.spoken)
                    return next
                }
            }
            if let w = s.spoken, w.kind != "alone" {
                ColorWell(
                    title: w.kind == "box" ? "Colour of the Box" : "Colour of the Word", color: w.color,
                    id: "text-spoken-colour"
                ) { c in style("spoken") { patch($0, \.spoken) { $0.color = c } } }
                if w.kind == "box" {
                    ColorWell(
                        title: "Colour of the Word in the Box", color: w.ink ?? s.fill.color,
                        id: "text-spoken-ink"
                    ) { c in style("spoken-ink") { patch($0, \.spoken) { $0.ink = c } } }
                }
            }
            if item.caption == nil, s.spoken != nil {
                PanelNote("Captions follow the voice. In other text the words take turns.")
            }
        }
    }

    private var backgroundSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeading("Background")
            ChoiceRow(
                title: "Box", choices: TextStyling.BoxChoice.allCases.map { ($0, $0.label) },
                selected: TextStyling.boxChoice(s), id: { "text-box-\($0.rawValue)" }
            ) { k in style { TextStyling.setBox($0, k) } }
            if let b = s.background {
                SwatchGrid(
                    title: "Background", colors: TextStyling.backgroundSwatches,
                    selectedHex: TextStyling.rgbaToHex(b.color), idPrefix: "text-box-colour"
                ) { hex in style { TextStyling.setBoxColor($0, TextStyling.hexToRgba(hex)) } }
                ColorWell(title: "Custom Background", color: b.color, id: "text-box-custom") { c in
                    style("bc") { TextStyling.setBoxColor($0, c) }
                }
                slider(
                    title: "Background Opacity", value: b.color.a, range: 0.1...1, step: 0.05,
                    format: { "\(Int(($0 * 100).rounded()))%" }, id: "text-box-opacity",
                    onChange: { v in style("ba") { TextStyling.setBoxOpacity($0, v) } })
                slider(
                    title: "Corners", value: b.radius_1080, range: 0...40, id: "text-box-corners",
                    onChange: { v in style("br") { patch($0, \.background) { $0.radius_1080 = v } } })
            }
        }
    }

    private var positionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeading("Position")
            ChoiceRow(
                title: "Place", choices: TextStyling.places.map { ($0.label, $0.label) }, selected: nil,
                id: { "text-place-\($0.lowercased())" }
            ) { label in
                guard let y = TextStyling.places.first(where: { $0.label == label })?.y else { return }
                place { $0.center = PointF(x: 0.5, y: y) }
            }
            slider(
                title: "Scale", value: spot.size, range: 0.2...4, step: 0.01,
                format: { String(format: "%.2f×", $0) }, id: "text-scale",
                onChange: { v in place("scale") { $0.size = v } })
            slider(
                title: "Rotation", value: spot.rotationDeg, range: -180...180, step: 1,
                format: { "\(Int($0.rounded()))°" }, id: "text-rotation",
                onChange: { v in place("rot") { $0.rotationDeg = v } })
        }
    }

    private var animationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeading("Animation")
            ForEach([TextStyling.AnimSlot.in, .out], id: \.self) { slot in
                animRow(slot)
            }
            if let shared = TextStyling.sharedAnim(item) {
                PanelNote(
                    "In and out overlap on this \(String(format: "%.1f", TextStyling.lengthS(item))) s clip, so they share it: in \(String(format: "%.2f", shared.in)) s, then out \(String(format: "%.2f", shared.out)) s."
                )
                .accessibilityIdentifier("text-anim-shared")
            }
            MenuRow(
                title: "Loop", selection: item.anim.emphasis?.kind.rawValue ?? "",
                choices: [("", "None")] + TextStyling.emphases.map { ($0.kind.rawValue, $0.label) },
                id: "text-loop"
            ) { k in
                update { $0 = TextStyling.setEmphasis($0, EmphasisKind(rawValue: k)) }
            }
            if let em = item.anim.emphasis {
                slider(
                    title: "Every", value: em.period_s, range: 0.3...4, step: 0.1,
                    format: { String(format: "%.1f s", $0) }, id: "text-loop-period",
                    onChange: { v in update("em") { $0.anim.emphasis?.period_s = v } })
            }
        }
    }

    @ViewBuilder private func animRow(_ slot: TextStyling.AnimSlot) -> some View {
        let a = TextStyling.anim(item.anim, slot)
        let len = TextStyling.lengthS(item)
        MenuRow(
            title: slot.label, selection: a?.kind ?? "",
            choices: [("", "None")] + slot.choices.map { ($0.kind, $0.label) },
            id: "text-anim-\(slot.rawValue)"
        ) { k in
            update { $0 = TextStyling.setAnim($0, slot, kind: k.isEmpty ? nil : k) }
        }
        if let a {
            VStack(alignment: .leading, spacing: 4) {
                slider(
                    title: "\(slot.label) Duration", value: min(a.duration_s, len),
                    range: 0.1...max(0.1, len),
                    step: 0.05, format: { String(format: "%.2f s", $0) },
                    id: "text-anim-\(slot.rawValue)-duration",
                    onChange: { v in
                        update("\(slot.rawValue)-d") { $0 = TextStyling.patchAnim($0, slot, duration: v) }
                    })
                MenuRow(
                    title: "\(slot.label) Easing", selection: a.easing,
                    choices: TextStyling.easings.map { ($0.kind, $0.label) },
                    id: "text-anim-\(slot.rawValue)-easing"
                ) { e in
                    update { $0 = TextStyling.patchAnim($0, slot, easing: e) }
                }
            }
            .padding(.leading, 12)
        }
    }

    private var actions: some View {
        let others = (model.doc?.text.count ?? 0) > 1
        return EqualColumns(minWidth: 150) {
            if item.caption != nil, (model.doc?.text ?? []).count(where: { $0.caption != nil }) > 1 {
                Button {
                    session.live.push(.setCaptionLook(like: item.id))
                } label: {
                    Label("Use for All Captions", systemImage: "captions.bubble")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Every caption gets this font, colour, size and place")
                .accessibilityIdentifier("text-all-captions")
            }
            Button {
                let (op, copy) = TextEdits.duplicate(item, id: TextEdits.newID())
                model.selection = [.text(copy.id)]
                session.live.push(op)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square").frame(
                    maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("text-duplicate")
            if others {
                Button {
                    order(1)
                } label: {
                    Label("Bring to Front", systemImage: "square.3.layers.3d.top.filled")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Draws this text above the other text")
                .accessibilityIdentifier("text-front")
                Button {
                    order(-1)
                } label: {
                    Label("Send to Back", systemImage: "square.3.layers.3d.bottom.filled")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Draws this text below the other text")
                .accessibilityIdentifier("text-back")
            }
            Button(role: .destructive) {
                model.selection = []
                session.live.push(TextEdits.delete(item.id))
            } label: {
                Label("Delete", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(Color.destructiveLabel)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("text-delete")
        }
        .padding(.top, 8)
    }

    private func order(_ dir: Int) {
        guard let doc = model.doc, let cur = session.current(item, in: model),
            let op = TextEdits.order(cur, dir: dir, in: doc), case .upsertText(let next) = op
        else { return }
        session.change(next)
    }

    // MARK: Helpers

    private func set<V>(_ s: TextStyle, _ k: WritableKeyPath<TextStyle, V>, _ v: V) -> TextStyle {
        var n = s
        n[keyPath: k] = v
        return n
    }

    private func patch<V>(_ s: TextStyle, _ k: WritableKeyPath<TextStyle, V?>, _ f: (inout V) -> Void)
        -> TextStyle
    {
        guard var v = s[keyPath: k] else { return s }
        f(&v)
        var n = s
        n[keyPath: k] = v
        return n
    }

    private func weightName(_ w: Int) -> String {
        TextStyling.weights.first { $0.weight == w }?.label ?? "\(w)"
    }
}

/// A preset's name drawn the way the preset looks.
private struct PresetLabel: View {
    let preset: TextStyling.Preset

    var body: some View {
        let sw = preset.swatch
        Text(preset.name)
            .font(.custom(sw.family, size: 17, relativeTo: .body).weight(cssFontWeight(sw.weight)))
            .italic(sw.italic)
            .foregroundStyle(Color(rgba: TextStyling.hexToRgba(sw.color)))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background {
                if let bg = sw.background {
                    RoundedRectangle(cornerRadius: 4).fill(Color(rgba: TextStyling.hexToRgba(bg)))
                }
            }
            .shadow(color: sw.glow.map { Color(rgba: TextStyling.hexToRgba($0)) } ?? .clear, radius: 4)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.12)))
            .contentShape(Rectangle())
    }
}

/// The SwiftUI weight nearest a CSS weight.
func cssFontWeight(_ w: Int) -> Font.Weight {
    switch w {
    case ..<150: .ultraLight
    case ..<250: .thin
    case ..<350: .light
    case ..<450: .regular
    case ..<550: .medium
    case ..<650: .semibold
    case ..<750: .bold
    case ..<850: .heavy
    default: .black
    }
}
