import SwiftUI

/// Chooses the part of the screen a recording keeps (Selection, as on the Mac): a rectangle over
/// a picture of the screen, moved by dragging inside it and resized by its corners. VoiceOver
/// users get actions to move and resize it.
struct SelectionEditor: View {
    @Binding var selection: CGRect
    var onDone: () -> Void

    @State private var draft: CGRect = ScreenRecordingDefaults.defaultSelection
    @State private var dragStart: CGRect?
    @Environment(\.dismiss) private var dismiss

    static let minSide: CGFloat = 0.1
    static let step: CGFloat = 0.05

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("Drag the box to choose what to record. Drag a corner to resize it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                GeometryReader { geo in
                    let screen = Self.screenRect(in: geo.size)
                    ZStack(alignment: .topLeading) {
                        HomeScreenPicture(cornerRadius: 18)
                            .frame(width: screen.width, height: screen.height)
                            .offset(x: screen.minX, y: screen.minY)
                        OutsideDimming(screen: screen, kept: boxRect(screen: screen), cornerRadius: 18)
                        selectionBox(screen: screen)
                    }
                }
                .padding(.horizontal, 8)
                HStack(spacing: 12) {
                    Button("Reset") { draft = ScreenRecordingDefaults.defaultSelection }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("selection.reset")
                }
            }
            .padding(16)
            .navigationTitle("Selection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("selection.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        selection = draft
                        onDone()
                        dismiss()
                    }
                    .accessibilityIdentifier("selection.done")
                }
            }
        }
        .onAppear { draft = selection }
    }

    /// The screen's shape (this window's), fitted into `size`.
    static func screenRect(in size: CGSize) -> CGRect {
        let window = ScreenRecordings.screenInfo().portraitSizePt
        let landscape = OrientationLock.currentInterfaceOrientation().isLandscape
        let aspect =
            landscape
            ? max(window.width, window.height) / max(min(window.width, window.height), 1)
            : min(window.width, window.height) / max(max(window.width, window.height), 1)
        var w = size.width
        var h = w / aspect
        if h > size.height {
            h = size.height
            w = h * aspect
        }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private func boxRect(screen: CGRect) -> CGRect {
        CGRect(
            x: screen.minX + draft.minX * screen.width, y: screen.minY + draft.minY * screen.height,
            width: draft.width * screen.width, height: draft.height * screen.height)
    }

    private func selectionBox(screen: CGRect) -> some View {
        let box = boxRect(screen: screen)
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .overlay(Rectangle().strokeBorder(.white, style: StrokeStyle(lineWidth: 2, dash: [8, 5])))
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
                .gesture(moveGesture(screen: screen))
                .accessibilityElement()
                .accessibilityLabel("Selection")
                .accessibilityValue(Self.spoken(draft))
                .accessibilityAdjustableAction { direction in
                    let d: CGFloat = direction == .increment ? Self.step : -Self.step
                    draft = Self.clamp(draft.insetBy(dx: -d / 2, dy: -d / 2))
                }
                .accessibilityActions {
                    Button("Move up") { draft = Self.clamp(draft.offsetBy(dx: 0, dy: -Self.step)) }
                    Button("Move down") { draft = Self.clamp(draft.offsetBy(dx: 0, dy: Self.step)) }
                    Button("Move left") { draft = Self.clamp(draft.offsetBy(dx: -Self.step, dy: 0)) }
                    Button("Move right") { draft = Self.clamp(draft.offsetBy(dx: Self.step, dy: 0)) }
                }
                .accessibilityIdentifier("selection.box")
            ForEach(Corner.allCases, id: \.self) { corner in
                let p = corner.point(in: box)
                Circle()
                    .fill(.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.4), lineWidth: 1))
                    .frame(width: 22, height: 22)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .offset(x: p.x - 22, y: p.y - 22)
                    .gesture(resizeGesture(corner: corner, screen: screen))
                    .accessibilityHidden(true)
            }
        }
    }

    private func moveGesture(screen: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                let start = dragStart ?? draft
                dragStart = start
                let moved = start.offsetBy(
                    dx: v.translation.width / max(screen.width, 1),
                    dy: v.translation.height / max(screen.height, 1))
                draft = Self.clamp(moved)
            }
            .onEnded { _ in dragStart = nil }
    }

    private func resizeGesture(corner: Corner, screen: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                let start = dragStart ?? draft
                dragStart = start
                let dx = v.translation.width / max(screen.width, 1)
                let dy = v.translation.height / max(screen.height, 1)
                draft = Self.resize(start, corner: corner, dx: dx, dy: dy)
            }
            .onEnded { _ in dragStart = nil }
    }

    enum Corner: CaseIterable {
        case topLeading, topTrailing, bottomLeading, bottomTrailing

        func point(in r: CGRect) -> CGPoint {
            switch self {
            case .topLeading: CGPoint(x: r.minX, y: r.minY)
            case .topTrailing: CGPoint(x: r.maxX, y: r.minY)
            case .bottomLeading: CGPoint(x: r.minX, y: r.maxY)
            case .bottomTrailing: CGPoint(x: r.maxX, y: r.maxY)
            }
        }
    }

    /// Moves one corner, keeping the opposite corner fixed and the box inside the screen.
    static func resize(_ r: CGRect, corner: Corner, dx: CGFloat, dy: CGFloat) -> CGRect {
        var minX = r.minX
        var minY = r.minY
        var maxX = r.maxX
        var maxY = r.maxY
        switch corner {
        case .topLeading:
            minX = min(max(0, minX + dx), maxX - minSide)
            minY = min(max(0, minY + dy), maxY - minSide)
        case .topTrailing:
            maxX = max(min(1, maxX + dx), minX + minSide)
            minY = min(max(0, minY + dy), maxY - minSide)
        case .bottomLeading:
            minX = min(max(0, minX + dx), maxX - minSide)
            maxY = max(min(1, maxY + dy), minY + minSide)
        case .bottomTrailing:
            maxX = max(min(1, maxX + dx), minX + minSide)
            maxY = max(min(1, maxY + dy), minY + minSide)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Keeps the box at least `minSide` per side and inside 0...1, moving it rather than
    /// shrinking it when it hits an edge.
    static func clamp(_ r: CGRect) -> CGRect {
        let w = min(max(r.width, minSide), 1)
        let h = min(max(r.height, minSide), 1)
        let x = min(max(r.minX, 0), 1 - w)
        let y = min(max(r.minY, 0), 1 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    static func spoken(_ r: CGRect) -> String {
        func pct(_ v: CGFloat) -> Int { Int((v * 100).rounded()) }
        return "\(pct(r.width)) percent wide, \(pct(r.height)) percent high, "
            + "\(pct(r.minX)) percent from the left, \(pct(r.minY)) percent from the top"
    }
}
