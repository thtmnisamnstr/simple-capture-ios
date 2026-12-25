import Foundation

/// The Frame panel's edits as pure functions (docs/PLAN.md M4.2), each returning the `EditOp` the
/// desktop inspector's Frame tab sends (engine/ui/src/components/editor/Inspector.svelte
/// `setCanvas`/`setFraming`, lib/backgrounds.ts).
nonisolated enum FrameEdits {
    /// The frame shapes in the desktop's order.
    static let aspects: [Aspect] = [.original, .r16x9, .r4x3, .r1x1, .r4x5, .r9x16]

    static func label(_ a: Aspect) -> String { a == .original ? "Original" : a.rawValue }

    static func spoken(_ a: Aspect) -> String {
        switch a {
        case .original: "Original"
        case .r16x9: "16 by 9, wide"
        case .r4x3: "4 by 3"
        case .r1x1: "1 by 1, square"
        case .r4x5: "4 by 5, portrait"
        case .r9x16: "9 by 16, tall"
        }
    }

    static func setAspect(_ canvas: ProjectCanvas, _ aspect: Aspect) -> EditOp {
        var c = canvas
        c.aspect = aspect
        return .setCanvas(canvas: c)
    }

    static func setFit(_ canvas: ProjectCanvas, _ fit: Fit) -> EditOp {
        var c = canvas
        c.fit = fit
        return .setCanvas(canvas: c)
    }

    static func setBackground(_ canvas: ProjectCanvas, _ background: Background) -> EditOp {
        var c = canvas
        c.background = background
        return .setCanvas(canvas: c)
    }

    // MARK: The screen above the camera (desktop ADR-110)

    static let screenAbove = 0.25...0.75
    static let screenAboveStart = 0.5

    static func isTall(_ canvas: ProjectCanvas) -> Bool {
        switch canvas.aspect {
        case .original: canvas.ratio.den > canvas.ratio.num
        case .r16x9, .r4x3, .r1x1: false
        case .r4x5, .r9x16: true
        }
    }

    static func isStacked(_ canvas: ProjectCanvas) -> Bool { canvas.screen_above != nil && isTall(canvas) }

    static func setScreenAbove(_ canvas: ProjectCanvas, _ share: Double?) -> EditOp {
        var c = canvas
        c.screen_above = share
        return .setCanvas(canvas: c)
    }

    static let maxPadding = 270.0
    static let maxRadius = 120.0

    /// One value of the space, corners and shadow around the picture; nothing left clears it.
    static func setFrame(_ canvas: ProjectCanvas, _ key: WritableKeyPath<FrameStyle, Double>, _ v: Double)
        -> EditOp
    {
        var c = canvas
        var f = canvas.frame ?? FrameStyle()
        f[keyPath: key] = v
        c.frame = f.padding_1080 > 0 || f.radius_1080 > 0 || f.shadow > 0 ? f : nil
        return .setCanvas(canvas: c)
    }

    /// The caption under the frame shapes.
    static func fitCaption(_ fit: Fit) -> String {
        fit == .cover
            ? "The recording fills the frame; its edges are cropped."
            : "The recording fits inside; the rest shows the background."
    }

    // MARK: Sections

    /// How one section fits: the frame's setting, or its own.
    enum SectionFit: String, CaseIterable, Sendable {
        case standard = "default"
        case contain
        case cover

        var label: String {
            switch self {
            case .standard: "Default"
            case .contain: "Fit"
            case .cover: "Fill"
            }
        }
    }

    static func ownFraming(_ doc: Doc, segment: String?) -> SegmentFraming? {
        guard let segment else { return nil }
        return doc.output.segment_framing?[segment]
    }

    static func sectionFit(_ framing: SegmentFraming?) -> SectionFit {
        switch framing?.fit {
        case nil: .standard
        case .contain?: .contain
        case .cover?: .cover
        }
    }

    /// The section's framing; Default removes its own (desktop `setFraming`). The crop position
    /// is kept from its own framing, else the middle.
    static func setFraming(
        segment: String, _ fit: SectionFit, focus: PointF? = nil, own: SegmentFraming? = nil
    ) -> EditOp {
        let f = focus ?? own?.focus_norm ?? PointF(x: 0.5, y: 0.5)
        switch fit {
        case .standard: return .setSegmentFraming(segment_id: segment, framing: nil)
        case .contain:
            return .setSegmentFraming(
                segment_id: segment, framing: SegmentFraming(fit: .contain, focus_norm: f))
        case .cover:
            return .setSegmentFraming(
                segment_id: segment, framing: SegmentFraming(fit: .cover, focus_norm: f))
        }
    }

    // MARK: Backgrounds (lib/backgrounds.ts)

    /// The desktop's solid colours, with names to say and show.
    static let solids: [(hex: String, name: String)] = [
        ("#121214", "Black"), ("#ffffff", "White"), ("#1f2937", "Slate"), ("#2563eb", "Blue"),
        ("#7c3aed", "Violet"), ("#db2777", "Pink"), ("#ea580c", "Orange"), ("#16a34a", "Green"),
        ("#f5f0e6", "Cream"),
    ]

    static let gradients: [(name: String, from: String, to: String)] = [
        ("Dusk", "#3b2667", "#bc78ec"), ("Ocean", "#0f2027", "#2c5364"), ("Sunset", "#ff512f", "#f09819"),
        ("Mint", "#11998e", "#38ef7d"), ("Slate", "#232526", "#414345"), ("Peach", "#ffecd2", "#fcb69f"),
    ]

    static func hexToRgba(_ hex: String) -> Rgba {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let n = Int(s, radix: 16) else { return Rgba(0, 0, 0, 1) }
        return Rgba(Double((n >> 16) & 255) / 255, Double((n >> 8) & 255) / 255, Double(n & 255) / 255, 1)
    }

    static func rgbaToHex(_ c: Rgba) -> String {
        func h(_ v: Double) -> String {
            String(format: "%02x", Int((min(max(v, 0), 1) * 255).rounded()))
        }
        return "#\(h(c.r))\(h(c.g))\(h(c.b))"
    }

    static func solid(_ hex: String) -> Background { .solid(color: hexToRgba(hex)) }

    /// A two-stop linear gradient (desktop `linear`, 135 degrees by default).
    static func linear(_ from: String, _ to: String, angle: Double = 135) -> Background {
        .linear(
            stops: [GradientStop(at: 0, color: hexToRgba(from)), GradientStop(at: 1, color: hexToRgba(to))],
            angle_deg: angle)
    }

    static func isSolid(_ bg: Background, _ hex: String) -> Bool {
        if case .solid(let c) = bg { return rgbaToHex(c) == hex.lowercased() }
        return false
    }

    static func isGradient(_ bg: Background, from: String, to: String) -> Bool {
        guard case .linear(let stops, _) = bg, stops.count == 2 else { return false }
        return rgbaToHex(stops[0].color) == from.lowercased() && rgbaToHex(stops[1].color) == to.lowercased()
    }

    /// The background in words (desktop `backgroundSummary`, with the preset names).
    static func summary(_ bg: Background) -> String {
        switch bg {
        case .solid(let c):
            let hex = rgbaToHex(c)
            return solids.first { $0.hex == hex }?.name ?? "Colour \(hex)"
        case .linear(_, let angle):
            if let g = gradients.first(where: { isGradient(bg, from: $0.from, to: $0.to) }) {
                return "\(g.name) gradient"
            }
            return "Linear gradient, \(Int(angle.rounded()))°"
        case .radial: return "Radial gradient"
        case .image: return "Image"
        }
    }
}
