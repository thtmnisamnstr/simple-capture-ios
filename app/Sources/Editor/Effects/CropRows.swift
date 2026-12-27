import SwiftUI

/// Crop, turn, mirror and straighten (desktop CropRows.svelte): the whole picture with the part that
/// shows on it.
struct CropRows: View {
    let crop: Crop?
    /// The whole picture, as it was before any crop.
    let picture: UIImage?
    /// Its size, when that is known without the picture.
    var px: SizePx?
    /// Whether it can be turned by some degrees here.
    var straighten = true
    let id: String
    let onChange: (_ coalesce: String?, _ crop: Crop?) -> Void
    let onEnd: () -> Void
    var onAll: (() -> Void)?

    @State private var shape = Shape.free
    /// While a finger drags, what it has made of the crop.
    @State private var draft: Crop?

    enum Shape: String, CaseIterable {
        case free = "Free"
        case wide = "16:9"
        case classic = "4:3"
        case square = "1:1"
        case portrait = "4:5"
        case tall = "9:16"

        var ratio: Double? {
            switch self {
            case .free: nil
            case .wide: 16.0 / 9
            case .classic: 4.0 / 3
            case .square: 1
            case .portrait: 4.0 / 5
            case .tall: 9.0 / 16
            }
        }
    }

    private var size: SizePx {
        px ?? picture?.cgImage.map { SizePx(w: $0.width, h: $0.height) } ?? SizePx(w: 1920, h: 1080)
    }

    private var now: Crop { draft ?? crop ?? Crop() }

    private func set(_ next: Crop, _ coalesce: String? = nil) {
        onChange(coalesce, next.changesAnything ? next : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CropStage(
                crop: now, picture: picture, size: size, ratio: shape.ratio, id: id,
                onDrag: { rect in
                    var next = crop ?? Crop()
                    next.rect_norm = rect
                    draft = next
                    set(next, "crop-drag")
                },
                onEnd: {
                    onEnd()
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        draft = nil
                    }
                })
            ChoiceGrid(
                items: Shape.allCases, minWidth: 88, label: \.rawValue, spoken: { "Shape \($0.rawValue)" },
                isOn: { $0 == shape }, id: { "\(id)-shape-\($0.rawValue)" },
                pick: { s in
                    shape = s
                    guard let r = s.ratio else { return }
                    var next = crop ?? Crop()
                    next.rect_norm = Crop.shaped(next.rect_norm, ratio: r, size: next.turned(size))
                    set(next)
                })
            if straighten {
                EditSlider(
                    title: "Straighten", value: crop?.angle_deg ?? 0, range: Crop.angles, step: 0.5,
                    format: { String(format: "%.1f°", $0) }, id: "\(id)-angle",
                    onChange: { v in
                        var next = crop ?? Crop()
                        next.angle_deg = v
                        set(next, "crop-angle")
                    }, onEnd: onEnd)
            }
            AdaptiveStack {
                PanelButton(title: "Turn", symbol: "rotate.right", id: "\(id)-turn") {
                    shape = .free
                    set((crop ?? Crop()).turnedOnce)
                }
                .accessibilityHint("Turns the picture a quarter to the right")
                PanelButton(
                    title: "Mirror",
                    symbol: "arrow.trianglehead.left.and.right.righttriangle.left.righttriangle.right",
                    id: "\(id)-mirror"
                ) { set((crop ?? Crop()).flipped) }
                .accessibilityAddTraits(crop?.flip == true ? .isSelected : [])
            }
            AdaptiveStack {
                PanelButton(title: "Reset", id: "\(id)-reset") {
                    shape = .free
                    onChange(nil, nil)
                }
                .disabled(crop?.changesAnything != true)
                if let onAll { PanelButton(title: "Use on All Clips", id: "\(id)-all", action: onAll) }
            }
        }
    }
}

/// The picture and the frame around the part that shows, which its corners and edges change.
private struct CropStage: View {
    let crop: Crop
    let picture: UIImage?
    let size: SizePx
    let ratio: Double?
    let id: String
    let onDrag: (RectNorm) -> Void
    let onEnd: () -> Void

    @State private var from: RectNorm?

    private static let parts: [(x: Int, y: Int)] = [
        (0, -1), (-1, 0), (1, 0), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1),
    ]

    var body: some View {
        GeometryReader { g in
            let turned = crop.turned(size)
            let k = min(
                (g.size.width - 24) / Double(max(turned.w, 1)),
                (g.size.height - 24) / Double(max(turned.h, 1)))
            let box = CGSize(width: Double(turned.w) * k, height: Double(turned.h) * k)
            let r = crop.fitted(size)
            let shown = CGRect(
                x: r.x * box.width, y: r.y * box.height, width: r.w * box.width, height: r.h * box.height)
            ZStack(alignment: .topLeading) {
                Color(.tertiarySystemFill)
                if let picture {
                    Image(uiImage: picture).resizable()
                        .frame(width: Double(size.w) * k, height: Double(size.h) * k)
                        .rotationEffect(.degrees(Double(crop.quarter_turns) * 90))
                        .scaleEffect(x: crop.flip ? -1 : 1)
                        .rotationEffect(.degrees(crop.angle_deg))
                        .position(x: box.width / 2, y: box.height / 2)
                        .accessibilityHidden(true)
                }
                Path { p in
                    p.addRect(CGRect(origin: .zero, size: box))
                    p.addRect(shown)
                }
                .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
            }
            .frame(width: box.width, height: box.height)
            .clipped()
            .overlay(alignment: .topLeading) { frame(shown, box) }
            .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .frame(height: 250)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func frame(_ r: CGRect, _ box: CGSize) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.001))
            .overlay { Thirds().stroke(.white.opacity(0.4), lineWidth: 0.5) }
            .overlay { Rectangle().strokeBorder(.white, lineWidth: 1.5) }
            .frame(width: r.width, height: r.height)
            .contentShape(Rectangle())
            // One that shows everything can't move, so a swipe there scrolls the panel.
            .gesture(drag(nil, box), isEnabled: r.width < box.width - 0.5 || r.height < box.height - 0.5)
            .position(x: r.midX, y: r.midY)
            .accessibilityElement()
            .accessibilityLabel("What shows")
            .accessibilityValue(
                "\(Int((crop.fitted(size).w * 100).rounded())) percent wide, \(Int((crop.fitted(size).h * 100).rounded())) percent high"
            )
            .accessibilityActions {
                Button("Move Left") { step(-0.05, 0, nil) }
                Button("Move Right") { step(0.05, 0, nil) }
                Button("Move Up") { step(0, -0.05, nil) }
                Button("Move Down") { step(0, 0.05, nil) }
                Button("Narrower") { step(-0.05, 0, (1, 0)) }
                Button("Wider") { step(0.05, 0, (1, 0)) }
                Button("Shorter") { step(0, -0.05, (0, 1)) }
                Button("Taller") { step(0, 0.05, (0, 1)) }
            }
            .accessibilityIdentifier("\(id)-frame")
        ForEach(Self.parts.indices, id: \.self) { i in
            let p = Self.parts[i]
            handle(p)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .gesture(drag(p, box))
                .position(
                    x: r.minX + Double(p.x + 1) / 2 * r.width, y: r.minY + Double(p.y + 1) / 2 * r.height
                )
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func handle(_ p: (x: Int, y: Int)) -> some View {
        if p.x != 0, p.y != 0 {
            Circle().fill(.white).frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 1))
        } else {
            Capsule().fill(.white).frame(width: p.x == 0 ? 24 : 5, height: p.x == 0 ? 5 : 24)
                .overlay(Capsule().strokeBorder(.black.opacity(0.4), lineWidth: 0.5))
        }
    }

    private func step(_ dx: Double, _ dy: Double, _ part: (x: Int, y: Int)?) {
        onDrag(
            Crop.dragged(
                crop.fitted(size), dx: dx, dy: dy, part: part, ratio: part == nil ? nil : ratio,
                size: crop.turned(size)))
        onEnd()
    }

    private func drag(_ part: (x: Int, y: Int)?, _ box: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { v in
                let start = from ?? crop.fitted(size)
                from = start
                onDrag(
                    Crop.dragged(
                        start, dx: v.translation.width / max(box.width, 1),
                        dy: v.translation.height / max(box.height, 1), part: part, ratio: ratio,
                        size: crop.turned(size)))
            }
            .onEnded { _ in
                from = nil
                onEnd()
            }
    }
}

nonisolated private struct Thirds: SwiftUI.Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 1...2 {
            let (x, y) = (r.minX + r.width * Double(i) / 3, r.minY + r.height * Double(i) / 3)
            p.move(to: CGPoint(x: x, y: r.minY))
            p.addLine(to: CGPoint(x: x, y: r.maxY))
            p.move(to: CGPoint(x: r.minX, y: y))
            p.addLine(to: CGPoint(x: r.maxX, y: y))
        }
        return p
    }
}
