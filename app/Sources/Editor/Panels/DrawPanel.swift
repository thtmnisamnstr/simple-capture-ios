import SwiftUI

/// Arrows, boxes and highlights (desktop ADR-100): choose a shape, then drag on the preview. The
/// preview moves and reshapes the selected one (`DrawingView`); its timing is on the Draw lane.
struct DrawPanel: View {
    let model: EditorModel

    @Environment(\.dynamicTypeSize) private var typeSize
    private var session: PreviewEditSession { .of(model) }
    private var item: Annotation? { DrawEdits.selected(model.selection, in: model.doc) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveStack { shapes }
            if let kind = session.drawing {
                Label(
                    kind == .arrow
                        ? "Drag on the preview from the arrow’s tail to what it points at."
                        : "Drag across the preview over what to mark.", systemImage: "hand.draw"
                )
                .font(.callout)
                .foregroundStyle(.tint)
                .accessibilityIdentifier("draw-hint")
            }
            if let item {
                selected(item)
            } else {
                PanelNote(
                    "Point at something, box it or highlight it. Drawings stay on what they mark through cuts and zooms."
                )
                RecordingSpanList(
                    model: model, items: model.doc?.annotations ?? [], kind: .draw,
                    label: { DrawEdits.label($0.kind) }, symbol: { DrawEdits.symbol($0.kind) })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { session.drawing = nil }
    }

    @ViewBuilder private var shapes: some View {
        ForEach(AnnotationKind.known, id: \.self) { kind in
            let on = session.drawing == kind
            Button {
                session.toggleDrawing(kind, model: model)
            } label: {
                Group {
                    if typeSize.isAccessibilitySize {
                        Label(DrawEdits.label(kind), systemImage: DrawEdits.symbol(kind))
                    } else {
                        VStack(spacing: 4) {
                            Image(systemName: DrawEdits.symbol(kind)).accessibilityHidden(true)
                            Text(DrawEdits.label(kind)).font(.callout).lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(on ? AnyButtonStyle(.borderedProminent) : AnyButtonStyle(.bordered))
            .tint(on ? Color.accentFill : Color.accentColor)
            .disabled(model.phase != .ready || (model.frame?.screen == nil && !on))
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier("draw-\(kind.name)")
        }
    }

    static func add(
        model: EditorModel, session: PreviewEditSession, kind: AnnotationKind, from: PointF, to: PointF
    ) {
        guard let doc = model.doc,
            let item = DrawEdits.add(
                id: TextEdits.newID(), doc: doc, playheadNs: model.playheadNs, kind: kind, from: from, to: to,
                look: session.drawLooks[kind] ?? DrawEdits.defaultLook(kind))
        else { return }
        session.drawing = nil
        model.selection = [.draw(item.id)]
        session.live.push(.upsertAnnotation(item: item))
    }

    private func selected(_ item: Annotation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                model.selection = []
            } label: {
                Label("All Drawings", systemImage: "list.bullet").frame(minHeight: 44)
            }
            .accessibilityIdentifier("draw-all")
            PanelHeading(DrawEdits.label(item.kind))
            Text("Color").accessibilityHidden(true)
            SwatchGrid(
                title: "Color", colors: DrawEdits.colors.map(\.hex),
                selectedHex: TextStyling.rgbaToHex(item.color), idPrefix: "draw-color"
            ) { hex in
                change(item.id) { $0.color = TextStyling.hexToRgba(hex) }
            }
            ColorWell(title: "Other color", color: item.color, id: "draw-color-other") { c in
                change(item.id, "color") { $0.color = c }
            }
            if item.kind != .highlight {
                EditSlider(
                    title: "Thickness", value: item.width_1080, range: DrawEdits.widths, step: 1,
                    format: { "\(Int($0.rounded()))" }, id: "draw-thickness",
                    onChange: { v in change(item.id, "width") { $0.width_1080 = v } }, onEnd: session.live.end
                )
            }
            if let span = model.doc.flatMap({ RecordingSpans.first(item, doc: $0) }) { ShowsRow(span: span) }
            PanelNote(
                "Drag it on the preview to move it, or its handles to reshape it. Drag its ends on the Draw lane to change when it shows."
            )
            Button(role: .destructive) {
                model.selection = []
                session.live.push(.deleteAnnotations(ids: [item.id]))
            } label: {
                Label("Delete Drawing", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(Color.destructiveLabel)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("draw-delete")
        }
    }

    private func change(_ id: String, _ control: String? = nil, _ f: (inout Annotation) -> Void) {
        guard var a = model.doc?.annotations.first(where: { $0.id == id }) else { return }
        f(&a)
        session.drawLooks[a.kind] = DrawEdits.Look(color: a.color, width: a.width_1080)
        session.live.push(.upsertAnnotation(item: a), coalesce: control.map { "draw-\($0)-\(id)" })
    }
}
