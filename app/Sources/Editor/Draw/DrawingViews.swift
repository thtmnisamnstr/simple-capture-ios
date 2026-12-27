import SwiftUI

/// One arrow, box or highlight showing at the playhead: the engine draws it, this takes its
/// touches and shows its handles when it is selected.
struct DrawingView: View {
    let model: EditorModel
    let session: PreviewEditSession
    let item: Annotation
    let geo: PreviewGeometry

    @State private var draft: Annotation?
    @State private var start: Annotation?

    private var selected: Bool { model.selection == [.draw(item.id)] }

    var body: some View {
        let a = draft ?? item
        if let (f, t) = geo.ends(a.from_norm, a.to_norm, upright: item.kind != .arrow),
            let hit = hitRect(f, t)
        {
            ZStack(alignment: .topLeading) {
                Color.white.opacity(0.001)
                    .frame(width: hit.width, height: hit.height)
                    .contentShape(
                        HitShape(
                            from: CGPoint(x: f.x - hit.minX, y: f.y - hit.minY),
                            to: CGPoint(x: t.x - hit.minX, y: t.y - hit.minY), line: item.kind == .arrow)
                    )
                    .gesture(drag(.all))
                    .onTapGesture { select() }
                    .position(x: hit.midX, y: hit.midY)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(DrawEdits.label(item.kind))
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityHint(selected ? "Use actions to move or delete it" : "Selects this drawing")
                    .accessibilityAction { select() }
                    .accessibilityActions { accessibilityEdits }
                    .accessibilityIdentifier("preview-draw-\(item.id)")
                if selected, session.drawing == nil {
                    if item.kind != .arrow {
                        Path(
                            CGRect(
                                x: min(f.x, t.x), y: min(f.y, t.y), width: abs(f.x - t.x),
                                height: abs(f.y - t.y))
                        )
                        .stroke(Color.accentColor, lineWidth: 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    ForEach(DrawEdits.parts(item.kind), id: \.self) { part in
                        let p = place(part, a, f, t)
                        if geo.canvas.insetBy(dx: -1, dy: -1).contains(p) {
                            HandleView(color: .white)
                                .position(p)
                                .gesture(drag(part))
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }

    private func place(_ part: DrawEdits.Part, _ a: Annotation, _ f: CGPoint, _ t: CGPoint) -> CGPoint {
        guard case .ends(let x, let y) = part else { return f }
        if x == y { return x == .from ? f : t }
        let corner = PointF(
            x: x == .from ? a.from_norm.x : a.to_norm.x, y: y == .from ? a.from_norm.y : a.to_norm.y)
        let other = PointF(
            x: x == .from ? a.to_norm.x : a.from_norm.x, y: y == .from ? a.to_norm.y : a.from_norm.y)
        return geo.ends(corner, other, upright: true)?.from ?? f
    }

    private func hitRect(_ f: CGPoint, _ t: CGPoint) -> CGRect? {
        let r = CGRect(x: min(f.x, t.x), y: min(f.y, t.y), width: abs(f.x - t.x), height: abs(f.y - t.y))
        return geo.onCanvas(r.insetBy(dx: min(0, (r.width - 44) / 2), dy: min(0, (r.height - 44) / 2)))
    }

    private func select() {
        if !selected { model.selection = [.draw(item.id)] }
    }

    private func drag(_ part: DrawEdits.Part) -> some Gesture {
        DragGesture(minimumDistance: part == .all ? 4 : 0, coordinateSpace: .named(TextBlurOverlay.space))
            .onChanged { v in
                if start == nil {
                    select()
                    start = model.doc?.annotations.first { $0.id == item.id } ?? item
                }
                guard let s = start else { return }
                let by = geo.across(v.translation)
                let next = DrawEdits.reshape(s, dx: by.x, dy: by.y, part: part)
                draft = next
                session.live.push(.upsertAnnotation(item: next), coalesce: "draw-\(item.id)")
            }
            .onEnded { _ in
                start = nil
                session.live.end()
                Task { @MainActor in
                    // Keep the dragged shape until the document has it.
                    try? await Task.sleep(for: .milliseconds(300))
                    draft = nil
                }
            }
    }

    @ViewBuilder private var accessibilityEdits: some View {
        Button("Move Up") { nudge(0, -0.05, .all) }
        Button("Move Down") { nudge(0, 0.05, .all) }
        Button("Move Left") { nudge(-0.05, 0, .all) }
        Button("Move Right") { nudge(0.05, 0, .all) }
        Button(item.kind == .arrow ? "Move Tip Up" : "Shorter") { nudge(0, -0.05, .ends(x: .to, y: .to)) }
        Button(item.kind == .arrow ? "Move Tip Down" : "Taller") { nudge(0, 0.05, .ends(x: .to, y: .to)) }
        Button(item.kind == .arrow ? "Move Tip Left" : "Narrower") { nudge(-0.05, 0, .ends(x: .to, y: .to)) }
        Button(item.kind == .arrow ? "Move Tip Right" : "Wider") { nudge(0.05, 0, .ends(x: .to, y: .to)) }
        Button("Delete") {
            model.selection = []
            session.live.push(.deleteAnnotations(ids: [item.id]))
        }
    }

    private func nudge(_ dx: Double, _ dy: Double, _ part: DrawEdits.Part) {
        select()
        var by = geo.step(dx, dy)
        if part != .all, item.kind != .arrow {
            // Wider and taller, whichever corner of the box is its end.
            func grow(_ v: Double, _ from: Double, _ to: Double) -> Double {
                abs(v) * (dx + dy < 0 ? -1 : 1) * (to < from ? -1 : 1)
            }
            by.x = grow(by.x, item.from_norm.x, item.to_norm.x)
            by.y = grow(by.y, item.from_norm.y, item.to_norm.y)
        }
        session.live.push(.upsertAnnotation(item: DrawEdits.reshape(item, dx: by.x, dy: by.y, part: part)))
    }
}

/// The line of an arrow, wide enough for a finger, or the whole of a box.
nonisolated private struct HitShape: Shape {
    let from: CGPoint
    let to: CGPoint
    let line: Bool

    func path(in rect: CGRect) -> Path {
        guard line else { return Path(rect) }
        var p = Path()
        p.move(to: from)
        p.addLine(to: to)
        return p.strokedPath(StrokeStyle(lineWidth: 44, lineCap: .round))
    }
}

/// While the Draw or Blur tool is on: a drag over the screen picture draws something.
struct DrawLayer: View {
    let geo: PreviewGeometry
    var arrow = false
    let hint: String
    let id: String
    let onDraw: (PointF, PointF) -> Void
    /// Adds one in the middle (VoiceOver's double-tap).
    let onAdd: () -> Void

    @State private var from: CGPoint?
    @State private var to: CGPoint?

    var body: some View {
        if let shape = geo.outline(RectNorm(x: 0, y: 0, w: 1, h: 1)) {
            let area = shape.boundingRect
            ZStack(alignment: .topLeading) {
                shape.offsetBy(dx: -area.minX, dy: -area.minY)
                    .fill(Color.black.opacity(0.15))
                    .frame(width: area.width, height: area.height)
                    .position(x: area.midX, y: area.midY)
                    .gesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .named(TextBlurOverlay.space))
                            .onChanged { v in
                                from = v.startLocation
                                to = v.location
                            }
                            .onEnded { v in
                                from = nil
                                to = nil
                                if let a = geo.normalized(v.startLocation), let b = geo.normalized(v.location)
                                {
                                    onDraw(a, b)
                                }
                            }
                    )
                    .accessibilityElement()
                    .accessibilityLabel("Drawing area")
                    .accessibilityHint(hint)
                    .accessibilityAction { onAdd() }
                    .accessibilityIdentifier(id)
                if let a = from, let b = to {
                    let path = outline(a, b)
                    path.fill(Color.accentColor.opacity(arrow ? 0 : 0.15))
                        .overlay {
                            path.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func outline(_ a: CGPoint, _ b: CGPoint) -> Path {
        guard arrow else {
            return Path(
                CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)))
        }
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }
}
