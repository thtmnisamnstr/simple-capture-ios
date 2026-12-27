import SwiftUI

/// While a zoom is selected and showing: dragging the picture moves it like a map, and a pinch
/// changes the size (desktop: a drag on the preview).
struct ZoomPanLayer: View {
    let session: PreviewEditSession
    let zoom: Zoom
    let geo: PreviewGeometry

    @State private var start: Zoom?
    @State private var pinchStart: Zoom?

    var body: some View {
        if let screen = geo.screen, let shown = geo.onCanvas(screen) {
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: 2))
                .frame(width: shown.width, height: shown.height)
                .contentShape(Rectangle())
                .gesture(drag)
                .simultaneousGesture(pinch)
                .position(x: shown.midX, y: shown.midY)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ZoomEdits.label(zoom))
                .accessibilityHint("Use actions to choose what it shows")
                .accessibilityActions {
                    Button("Show More of the Left") { nudge(0.1, 0) }
                    Button("Show More of the Right") { nudge(-0.1, 0) }
                    Button("Show More of the Top") { nudge(0, 0.1) }
                    Button("Show More of the Bottom") { nudge(0, -0.1) }
                }
                .accessibilityIdentifier("preview-zoom")
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(TextBlurOverlay.space))
            .onChanged { v in
                let s = start ?? zoom
                start = s
                guard pinchStart == nil else { return }
                let by = geo.across(v.translation)
                let next = ZoomEdits.pan(s, dx: by.x, dy: by.y)
                session.live.push(ZoomEdits.upsert(next), coalesce: "zoom-focus-\(s.id)")
            }
            .onEnded { _ in
                start = nil
                session.live.end()
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                let s = pinchStart ?? zoom
                pinchStart = s
                var next = s
                next.scale = min(
                    max(s.scale * v.magnification, ZoomEdits.scales.lowerBound), ZoomEdits.scales.upperBound)
                session.live.push(ZoomEdits.upsert(next), coalesce: "zoom-pinch-\(s.id)")
            }
            .onEnded { _ in
                pinchStart = nil
                start = nil
                session.live.end()
            }
    }

    private func nudge(_ dx: Double, _ dy: Double) {
        let by = geo.step(dx, dy)
        session.live.push(ZoomEdits.upsert(ZoomEdits.pan(zoom, dx: by.x, dy: by.y)))
    }
}
