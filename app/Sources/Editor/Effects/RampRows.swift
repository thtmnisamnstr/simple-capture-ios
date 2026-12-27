import SwiftUI

/// A speed that changes along the clip (desktop RampRows.svelte): a ready-made curve, or one of
/// your own whose points are dragged.
struct RampRows: View {
    let ramp: Ramp?
    /// The clip's average speed, which a new curve starts from.
    let speed: Double
    /// Where the playhead is in the clip, 0 to 1.
    let at: Double?
    let presets: [RampPreset]
    let id: String
    let onChange: (_ coalesce: String?, _ ramp: Ramp?) -> Void
    let onEnd: () -> Void

    @State private var picked: Int?

    private static let own = "own"

    static func name(_ ramp: Ramp?, in presets: [RampPreset]) -> String {
        guard let ramp else { return "" }
        return presets.first { $0.ramp.isLike(ramp) }?.name ?? "Your Own"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MenuRow(
                title: "Curve",
                selection: ramp.map { r in presets.first { $0.ramp.isLike(r) }?.id ?? Self.own } ?? "none",
                choices: [("none", "None")] + presets.map { ($0.id, $0.name) } + [(Self.own, "Your Own")],
                id: "\(id)-curve", onPick: choose)
            if let ramp {
                RampGraph(ramp: ramp, now: at, picked: $picked, id: id) { next in
                    onChange("ramp-drag", next)
                } onEnd: {
                    onEnd()
                }
                Text(caption(ramp))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("\(id)-caption")
                AdaptiveStack {
                    PanelButton(title: "Add Point", symbol: "plus", id: "\(id)-add") {
                        guard let made = ramp.addingPoint() else { return }
                        picked = made.index
                        onChange(nil, made.ramp)
                    }
                    .disabled(ramp.addingPoint() == nil)
                    PanelButton(title: "Delete Point", symbol: "minus", id: "\(id)-delete") {
                        guard let i = picked else { return }
                        picked = nil
                        onChange(nil, ramp.removing(i))
                    }
                    .disabled(picked.map { $0 <= 0 || $0 >= ramp.points.count - 1 } ?? true)
                }
                PanelNote("Drag the points up to go faster and down to go slower. Voices keep their pitch.")
            }
        }
    }

    private func caption(_ ramp: Ramp) -> String {
        if let i = picked, ramp.points.indices.contains(i) {
            return String(format: "%.2f× here", ramp.points[i].speed)
        }
        return String(format: "%.2f× on average", speed)
    }

    private func choose(_ curve: String) {
        picked = nil
        switch curve {
        case "none": onChange(nil, nil)
        case Self.own:
            let top = min(speed * 2, Ramp.speeds.upperBound)
            onChange(
                nil,
                Ramp(points: [
                    RampPoint(at: 0, speed: speed), RampPoint(at: 0.5, speed: top),
                    RampPoint(at: 1, speed: speed),
                ]))
        default:
            if let p = presets.first(where: { $0.id == curve }) { onChange(nil, p.ramp) }
        }
    }
}

private struct RampGraph: View {
    let ramp: Ramp
    let now: Double?
    @Binding var picked: Int?
    let id: String
    let onChange: (Ramp) -> Void
    let onEnd: () -> Void

    @State private var from: Ramp?
    @State private var draft: Ramp?

    private static let pad = 16.0
    private static let lines = [0.25, 0.5, 1, 2, 4, 8]
    private static let span = log(Ramp.speeds.upperBound / Ramp.speeds.lowerBound)

    var body: some View {
        GeometryReader { g in
            let shown = draft ?? ramp
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in draw(ctx, size, shown) }
                    .accessibilityHidden(true)
                ForEach(shown.points.indices, id: \.self) { i in
                    let p = shown.points[i]
                    Circle()
                        .fill(picked == i ? Color.accentColor : .white)
                        .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
                        .frame(width: 16, height: 16)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .gesture(drag(i, g.size))
                        .position(x: x(p.at, g.size), y: y(p.speed, g.size))
                        .accessibilityElement()
                        .accessibilityLabel("Point \(i + 1)")
                        .accessibilityValue(
                            String(
                                format: "%.2f times the speed at %.0f percent of the clip", p.speed,
                                p.at * 100)
                        )
                        .accessibilityAdjustableAction { way in
                            picked = i
                            let k = way == .increment ? 1.1 : 1 / 1.1
                            onChange(ramp.moving(i, at: p.at, speed: p.speed * k))
                            onEnd()
                        }
                        .accessibilityIdentifier("\(id)-point-\(i)")
                }
            }
        }
        .frame(height: 150)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }

    private func x(_ u: Double, _ s: CGSize) -> Double { Self.pad + u * (s.width - Self.pad * 2) }

    private func y(_ v: Double, _ s: CGSize) -> Double {
        Self.pad + (1 - log(v / Ramp.speeds.lowerBound) / Self.span) * (s.height - Self.pad * 2)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ ramp: Ramp) {
        for l in Self.lines {
            var line = Path()
            line.move(to: CGPoint(x: Self.pad, y: y(l, size)))
            line.addLine(to: CGPoint(x: size.width - Self.pad, y: y(l, size)))
            ctx.stroke(
                line, with: .color(.secondary.opacity(l == 1 ? 0.6 : 0.25)), lineWidth: l == 1 ? 1 : 0.5)
            ctx.draw(
                Text("\(l.formatted())×").font(.system(size: 9)).foregroundStyle(.secondary),
                at: CGPoint(x: size.width - 2, y: y(l, size)), anchor: .trailing)
        }
        if let now, (0...1).contains(now) {
            var line = Path()
            line.move(to: CGPoint(x: x(now, size), y: 0))
            line.addLine(to: CGPoint(x: x(now, size), y: size.height))
            ctx.stroke(line, with: .color(.red), lineWidth: 1)
        }
        var curve = Path()
        for i in 0...96 {
            let u = Double(i) / 96
            let p = CGPoint(x: x(u, size), y: y(ramp.speed(at: u), size))
            if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
        }
        ctx.stroke(curve, with: .color(.accentColor), lineWidth: 2.5)
    }

    private func drag(_ i: Int, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { v in
                let start = from ?? ramp
                from = start
                picked = i
                guard start.points.indices.contains(i), v.translation != .zero else { return }
                let p = start.points[i]
                let at = p.at + v.translation.width / max(size.width - Self.pad * 2, 1)
                let up = -v.translation.height / max(size.height - Self.pad * 2, 1)
                let next = start.moving(i, at: at, speed: p.speed * exp(up * Self.span))
                draft = next
                onChange(next)
            }
            .onEnded { _ in
                from = nil
                onEnd()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    draft = nil
                }
            }
    }
}
