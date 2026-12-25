import SwiftUI

/// Blur and black boxes (docs/PLAN.md M5.2), as the desktop editor makes them: a box over part
/// of the screen picture for a stretch of the recording. Add puts one in the middle from the
/// playhead (desktop B key); Draw lets a finger drag one out on the preview. The preview overlay
/// (`TextBlurOverlay`) moves and resizes the box; its timing is on the Blur lane.
struct BlurPanel: View {
    let model: EditorModel
    @State private var finding = false

    private var session: PreviewEditSession { .of(model) }
    private var box: Redaction? { BlurEdits.selected(model.selection, in: model.doc) }

    var body: some View {
        if finding {
            SensitivePanel(model: model) { finding = false }
        } else {
            boxes
        }
    }

    private var boxes: some View {
        VStack(alignment: .leading, spacing: 12) {
            addButtons
            if session.drawingBlur {
                Label("Drag across the preview over what to hide.", systemImage: "hand.draw")
                    .font(.callout)
                    .foregroundStyle(.tint)
                    .accessibilityIdentifier("blur-drawing")
            }
            if let box {
                selected(box)
            } else {
                PanelNote(
                    "A box hides part of the screen with a mosaic or black. Drag it on the preview to move it, and its corners to resize it."
                )
                if model.findsText {
                    Button {
                        finding = true
                    } label: {
                        Label("Find Text to Hide…", systemImage: "text.magnifyingglass")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.phase != .ready)
                    .accessibilityHint("Looks for email addresses, card numbers, access keys and passwords")
                    .accessibilityIdentifier("blur-find")
                }
                RecordingSpanList(
                    model: model, items: model.doc?.redactions ?? [], kind: .blur,
                    label: { BlurEdits.label($0.style) },
                    symbol: { $0.style == .black ? "rectangle.fill" : "mosaic" })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { session.drawingBlur = false }
    }

    private var addButtons: some View {
        AdaptiveStack { addButtonContent }
    }

    @ViewBuilder private var addButtonContent: some View {
        Button {
            BlurPanel.add(model: model, session: session, rect: BlurEdits.defaultRect)
        } label: {
            Label("Add Box", systemImage: "plus")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent).tint(.accentFill)
        .disabled(model.phase != .ready)
        .accessibilityHint("Adds a blur box in the middle of the screen from the playhead")
        .accessibilityIdentifier("blur-add")
        Button {
            session.drawingBlur.toggle()
            if session.drawingBlur, model.playing { Task { await model.pause() } }
        } label: {
            Label(session.drawingBlur ? "Cancel Drawing" : "Draw Box", systemImage: "hand.draw")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(model.phase != .ready || model.frame?.screen == nil)
        .accessibilityAddTraits(session.drawingBlur ? .isSelected : [])
        .accessibilityIdentifier("blur-draw")
    }

    /// Adds a box from the playhead covering `rect` and selects it (desktop `addBlur`).
    static func add(model: EditorModel, session: PreviewEditSession, rect: RectNorm) {
        guard let doc = model.doc,
            let box = BlurEdits.add(id: TextEdits.newID(), doc: doc, playheadNs: model.playheadNs, rect: rect)
        else { return }
        if model.playing { Task { await model.pause() } }
        model.selection = [.blur(box.id)]
        session.live.push(BlurEdits.upsert(box))
    }

    private func selected(_ box: Redaction) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                model.selection = []
            } label: {
                Label("All Boxes", systemImage: "list.bullet").frame(minHeight: 44)
            }
            .accessibilityIdentifier("blur-all")
            PanelHeading(BlurEdits.label(box.style))
            ChoiceRow(
                title: "Look", choices: [(RedactStyle.pixelate, "Blur"), (.black, "Black")],
                selected: box.style,
                id: { "blur-style-\($0.rawValue)" }
            ) { style in
                if let op = BlurEdits.setStyle(box, style) { session.live.push(op) }
            }
            if let span = model.doc.flatMap({ BlurEdits.firstSpan(box, doc: $0) }) { ShowsRow(span: span) }
            PanelNote("Drag the box’s ends on the Blur lane to change when it shows.")
            Button(role: .destructive) {
                model.selection = []
                session.live.push(BlurEdits.delete(box.id))
            } label: {
                Label("Delete Box", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(Color.destructiveLabel)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("blur-delete")
        }
    }
}
