import AVFoundation
import SwiftUI
import UIKit

/// The project's first frame as the editor and exports frame it (screen and background, no
/// camera yet), rendered by the engine's `compose_still` (ADR-084). Add Yourself shows it to
/// place the camera bubble before recording, and frames the playing clip with it while
/// recording.
nonisolated struct ComposeStill: Equatable, Sendable {
    /// The rendered picture's size: the canvas, scaled.
    var canvasPx: SizePx
    /// Where the screen landed on it, in the same pixels; nil when only the background shows.
    var screenPx: RectPx?

    nonisolated struct Reply: Decodable, Sendable {
        var path: String
        var canvas_px: SizePx
        var screen: RectPx?
    }
}

/// The placement maths of the composing step (ADR-084): the canvas drawn aspect-fit like the
/// editor's preview (`stage::fit`), and the editor's bubble geometry on it, so the bubble the
/// user places is the bubble the editor and exports draw.
nonisolated enum AddYourselfPlacement {
    /// Where a canvas of `canvasPx` is drawn, aspect-fit and centred in `bounds` (points).
    static func canvasRect(canvasPx: SizePx, in bounds: CGSize) -> CGRect {
        let cw = Double(max(canvasPx.w, 1))
        let ch = Double(max(canvasPx.h, 1))
        let s = min(Double(bounds.width) / cw, Double(bounds.height) / ch)
        guard s.isFinite, s > 0 else { return .zero }
        let w = cw * s
        let h = ch * s
        return CGRect(
            x: (Double(bounds.width) - w) / 2, y: (Double(bounds.height) - h) / 2, width: w, height: h)
    }

    /// The editor's preview mapping for a canvas drawn at `rect`: canvas pixels per point.
    static func mapping(canvasPx: SizePx, rect: CGRect) -> PreviewMapping {
        let scale = Double(max(canvasPx.w, 1)) / max(Double(rect.width), 0.01)
        return PreviewMapping(
            canvasPx: GeoSize(w: Double(canvasPx.w), h: Double(canvasPx.h)),
            originPx: PointF(x: Double(rect.minX) * scale, y: Double(rect.minY) * scale), scale: scale)
    }

    /// The bubble for `key`, in points.
    static func bubbleRect(_ key: CameraKey, mapping m: PreviewMapping) -> CGRect {
        m.rect(fromCanvasPx: CameraBubbleGeometry.dst(key, canvasPx: m.canvasPx))
    }

    /// The screen on the canvas, in points.
    static func screenRect(_ r: RectPx, mapping m: PreviewMapping) -> CGRect {
        m.rect(fromCanvasPx: RectF(x: Double(r.x), y: Double(r.y), w: Double(r.w), h: Double(r.h)))
    }

    /// `add_tracks`' placement for the key the user left.
    static func placement(_ key: CameraKey) -> AddTracksPlacement {
        AddTracksPlacement(centerNorm: key.center_norm, sizeNorm: key.size_norm)
    }

    /// One VoiceOver adjust step of the size (the editor's bubble uses the same).
    static let sizeStep = 0.02
}

/// The canvas with the camera bubble on it (ADR-084). While composing, the bubble is dragged,
/// resized by a corner or pinched, with the editor's limits and snapping, and VoiceOver adjusts
/// its size and moves it to a corner. While recording, the clip plays where the screen sits on
/// the canvas and the bubble shows where it was placed.
struct AddYourselfComposer: View {
    let model: AddYourselfModel
    let still: ComposeStill
    let image: UIImage?
    var interactive = true
    /// While recording: the clip's player.
    var player: AVPlayer?

    @State private var drag: (start: CameraKey, hit: CameraBubbleGeometry.Hit)?
    @State private var pinchStart: CameraKey?

    private static let space = "add-yourself-compose"

    var body: some View {
        GeometryReader { geo in
            let rect = AddYourselfPlacement.canvasRect(canvasPx: still.canvasPx, in: geo.size)
            let m = AddYourselfPlacement.mapping(canvasPx: still.canvasPx, rect: rect)
            ZStack(alignment: .topLeading) {
                canvas(rect, m)
                    .frame(width: rect.width, height: rect.height)
                    .clipped()
                    .offset(x: rect.minX, y: rect.minY)
                if let key = model.placementKey {
                    let r = AddYourselfPlacement.bubbleRect(key, mapping: m)
                    bubble(key, r)
                    if interactive { handles(key, r, m) }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .coordinateSpace(.named(Self.space))
        }
    }

    // MARK: Drawing

    @ViewBuilder private func canvas(_ rect: CGRect, _ m: PreviewMapping) -> some View {
        ZStack(alignment: .topLeading) {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: rect.width, height: rect.height)
            } else {
                Rectangle().fill(.black)
            }
            if let player {
                let s = still.screenPx.map { AddYourselfPlacement.screenRect($0, mapping: m) } ?? rect
                ClipPlayerView(player: player)
                    .frame(width: s.width, height: s.height)
                    .offset(x: s.minX - rect.minX, y: s.minY - rect.minY)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(player == nil ? "The recording's first frame" : "The recording")
        .accessibilityIdentifier("add-yourself-canvas")
    }

    private func shape(_ k: CameraKey, _ r: CGRect) -> AnyShape {
        switch k.shape {
        case .circle: AnyShape(Ellipse())
        case .rounded:
            AnyShape(
                RoundedRectangle(cornerRadius: Geo.clamp(k.corner_radius, 0, 1) * min(r.width, r.height) / 2))
        default: AnyShape(Rectangle())
        }
    }

    private func bubble(_ k: CameraKey, _ r: CGRect) -> some View {
        Group {
            if let session = model.previewSession {
                CameraBubbleView(session: session)
            } else {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    Image(systemName: "person.fill")
                        .font(.system(size: max(min(r.width, r.height) * 0.4, 8)))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: r.width, height: r.height)
        .clipShape(shape(k, r))
        .overlay(shape(k, r).stroke(.white.opacity(0.85), lineWidth: 2))
        .offset(x: r.minX, y: r.minY)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("Camera")
        .accessibilityHidden(interactive)
    }

    // MARK: Moving and resizing

    private func handles(_ k: CameraKey, _ r: CGRect, _ m: PreviewMapping) -> some View {
        let area = CameraBubbleGeometry.touchArea(r, minSide: 120)
        return ZStack(alignment: .topLeading) {
            ForEach(0..<CameraBubbleGeometry.corners.count, id: \.self) { i in
                let c = CameraBubbleGeometry.corners[i]
                let p = CameraBubbleGeometry.corner(of: r, sx: c.sx, sy: c.sy)
                Circle()
                    .fill(.white)
                    .overlay(Circle().stroke(.black.opacity(0.6), lineWidth: 1))
                    .frame(width: 12, height: 12)
                    .offset(x: p.x - 6, y: p.y - 6)
                    .accessibilityHidden(true)
            }
            Color.clear
                .contentShape(Rectangle())
                .frame(width: area.width, height: area.height)
                .offset(x: area.minX, y: area.minY)
                .highPriorityGesture(dragGesture(r, m))
                .simultaneousGesture(pinchGesture(m))
                .accessibilityElement()
                .accessibilityLabel("Camera bubble")
                .accessibilityValue("\(CameraEdits.placeName(k)), size \(CameraPanel.percent(k.size_norm))")
                .accessibilityHint("Drag to move, pinch to resize.")
                .accessibilityAdjustableAction { dir in
                    let step =
                        dir == .increment ? AddYourselfPlacement.sizeStep : -AddYourselfPlacement.sizeStep
                    model.placementKey = CameraBubbleGeometry.withSize(k, k.size_norm + step, mapping: m)
                }
                .accessibilityActions {
                    ForEach(GeoCorner.allCases, id: \.self) { c in
                        Button("Move to \(c.rawValue.replacingOccurrences(of: "_", with: " "))") {
                            model.placementKey = CameraEdits.corner(k, canvasPx: m.canvasPx, c)
                        }
                    }
                }
                .accessibilityIdentifier("add-yourself-bubble")
        }
    }

    private func dragGesture(_ r: CGRect, _ m: PreviewMapping) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { v in
                guard pinchStart == nil, let key = model.placementKey else { return }
                if drag == nil {
                    guard let hit = CameraBubbleGeometry.hit(v.startLocation, rect: r, minSide: 120) else {
                        return
                    }
                    drag = (key, hit)
                }
                guard let d = drag else { return }
                model.placementKey =
                    switch d.hit {
                    case .body: CameraBubbleGeometry.moved(d.start, by: v.translation, mapping: m)
                    case .corner(let sx, let sy):
                        CameraBubbleGeometry.resized(d.start, sx: sx, sy: sy, by: v.translation, mapping: m)
                    }
            }
            .onEnded { _ in drag = nil }
    }

    private func pinchGesture(_ m: PreviewMapping) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                guard let key = model.placementKey else { return }
                if pinchStart == nil {
                    pinchStart = key
                    drag = nil
                }
                guard let start = pinchStart else { return }
                model.placementKey = CameraBubbleGeometry.pinched(start, scale: v.magnification, mapping: m)
            }
            .onEnded { _ in pinchStart = nil }
    }
}
