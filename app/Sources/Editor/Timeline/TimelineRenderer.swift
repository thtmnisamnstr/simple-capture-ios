import UIKit

/// Draws a laid-out timeline with Core Graphics. Only the items it is given (the visible ones)
/// are drawn. Colours are system colours, so light and dark both work, and selection never
/// relies on colour alone: selected items get a thick border, edge handles and a check badge.
struct TimelineRenderer {
    let view: UIView
    let scene: TimelineScene
    let items: [TimelinePlacedItem]
    let hoverKey: String?
    let draggedKey: String?
    let dropBoundary: (kind: TimelineItemKind, index: Int)?
    let playhead: Int64
    let thumbnail: ((TimelineItemKind, String?, Int) -> UIImage?)?

    private var geometry: TimelineGeometry { scene.geometry }
    private var viewport: TimelineViewport { scene.viewport }
    private var traits: UITraitCollection { view.traitCollection }

    private func font(_ style: UIFont.TextStyle, weight: UIFont.Weight = .regular, maxSize: CGFloat? = nil)
        -> UIFont
    {
        let base = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
        var f = weight == .regular ? base : UIFont.systemFont(ofSize: base.pointSize, weight: weight)
        if let maxSize, f.pointSize > maxSize { f = f.withSize(maxSize) }
        return f
    }

    func draw(in ctx: CGContext, bounds: CGRect) {
        let track = CGRect(
            x: viewport.trackX, y: 0, width: viewport.trackWidth, height: Double(bounds.height))
        drawLaneBackgrounds(ctx, track: track)
        ctx.saveGState()
        ctx.clip(to: track)
        drawRuler(ctx, track: track)
        drawMarks(ctx, bounds: bounds)
        for it in items { drawItem(ctx, it, track: track) }
        for it in items { drawTransition(it) }
        drawKeyMarks(ctx)
        drawDrop(ctx)
        drawPlayhead(ctx, bounds: bounds)
        ctx.restoreGState()
        drawHeaders(ctx, bounds: bounds)
    }

    // MARK: Lanes and headers

    private func drawLaneBackgrounds(_ ctx: CGContext, track: CGRect) {
        for lane in geometry.lanes {
            let r = CGRect(x: track.minX, y: lane.y, width: track.width, height: lane.height)
            switch lane.kind {
            case .text, .picture, .blur, .zoom, .draw, .voice, .music:
                UIColor.tertiarySystemFill.setFill()
                UIBezierPath(roundedRect: r, cornerRadius: 6).fill()
            case .audio:
                UIColor.quaternarySystemFill.setFill()
                UIBezierPath(roundedRect: r, cornerRadius: 6).fill()
            case .video, .camera:
                break
            }
        }
    }

    private func drawHeaders(_ ctx: CGContext, bounds: CGRect) {
        let width = geometry.headerWidth
        if width > 0 {
            UIColor.separator.setFill()
            ctx.fill(
                CGRect(x: width - 1, y: 0, width: 1 / max(view.contentScaleFactor, 1), height: bounds.height))
            for lane in geometry.lanes {
                let title = NSAttributedString(
                    string: lane.title,
                    attributes: [
                        .font: font(.caption1, weight: .semibold, maxSize: 22),
                        .foregroundColor: UIColor.label,
                    ])
                let sub = lane.subtitle.map {
                    NSAttributedString(
                        string: $0,
                        attributes: [
                            .font: font(.caption2, maxSize: 18), .foregroundColor: UIColor.secondaryLabel,
                        ])
                }
                let h = title.size().height + (sub?.size().height ?? 0)
                var y = lane.y + max(0, (lane.height - h) / 2)
                let w = width - 18
                draw(title, in: CGRect(x: 12, y: y, width: w, height: title.size().height))
                y += title.size().height
                if let sub { draw(sub, in: CGRect(x: 12, y: y, width: w, height: sub.size().height)) }
            }
        } else {
            // Compact: sound lanes carry a small name at their left edge.
            for lane in geometry.lanes {
                guard case .audio = lane.kind else { continue }
                let text = [lane.title, lane.subtitle].compactMap { $0 }.joined(separator: " · ")
                let s = NSAttributedString(
                    string: text,
                    attributes: [
                        .font: font(.caption2, maxSize: 15), .foregroundColor: UIColor.secondaryLabel,
                    ])
                draw(s, in: CGRect(x: 6, y: lane.y + 2, width: 160, height: s.size().height))
            }
        }
    }

    private func draw(_ s: NSAttributedString, in rect: CGRect) {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        let m = NSMutableAttributedString(attributedString: s)
        m.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: m.length))
        m.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
    }

    // MARK: Ruler

    private func drawRuler(_ ctx: CGContext, track: CGRect) {
        let h = geometry.rulerHeight
        UIColor.separator.setFill()
        ctx.fill(CGRect(x: track.minX, y: h - 1, width: track.width, height: 1))
        let labelFont = font(.caption2).withSize(min(font(.caption2).pointSize, h - 8))
        for tick in scene.ticks() {
            let x = viewport.viewX(tick.t)
            UIColor.tertiaryLabel.setFill()
            ctx.fill(CGRect(x: x, y: h - 7, width: 1, height: 7))
            let s = NSAttributedString(
                string: tick.label,
                attributes: [
                    .font: labelFont.monospacedDigitFont, .foregroundColor: UIColor.secondaryLabel,
                ])
            s.draw(at: CGPoint(x: x + 4, y: max(0, h - 6 - s.size().height)))
        }
        drawMarkerFlags(ctx, height: h)
    }

    /// Recording markers as small flags standing on the ruler's baseline (desktop Timeline.svelte).
    private func drawMarkerFlags(_ ctx: CGContext, height h: Double) {
        for m in scene.model.markers {
            let x = viewport.viewX(m.tlNs)
            guard x > viewport.trackX - 10, x < viewport.trackX + viewport.trackWidth + 10 else { continue }
            // Orange as on the Mac, so a flag never reads as the yellow selection.
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: x - 0.75, y: 2, width: 1.5, height: h - 3))
            let flag = UIBezierPath()
            flag.move(to: CGPoint(x: x, y: 2))
            flag.addLine(to: CGPoint(x: x + 8, y: 5))
            flag.addLine(to: CGPoint(x: x, y: 8))
            flag.close()
            flag.fill()
            UIColor.black.withAlphaComponent(0.35).setStroke()
            flag.lineWidth = 0.5
            flag.stroke()
        }
    }

    // MARK: Items

    private func drawItem(_ ctx: CGContext, _ it: TimelinePlacedItem, track: CGRect) {
        let r = it.frame
        let path = UIBezierPath(roundedRect: r.insetBy(dx: 1, dy: 0), cornerRadius: 6)
        ctx.saveGState()
        if it.key == draggedKey { ctx.setAlpha(0.6) }
        switch it.look {
        case .clip:
            drawClip(ctx, it, path: path, track: track)
        case .gap:
            drawGap(ctx, it, path: path)
        case .span(let style):
            drawSpan(ctx, it, style: style, path: path)
        case .audio(let laneID):
            drawWave(ctx, it, laneID: laneID, path: path, track: track)
        }
        if it.key == hoverKey && !it.selected {
            UIColor.white.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.10 : 0.18).setFill()
            path.fill()
            view.tintColor.setStroke()
            path.lineWidth = 2
            path.stroke()
        }
        if it.selected { drawSelection(ctx, it, path: path) }
        ctx.restoreGState()
    }

    private func drawClip(_ ctx: CGContext, _ it: TimelinePlacedItem, path: UIBezierPath, track: CGRect) {
        let camera = it.ref.kind == .cameraClip
        let clips = scene.model.clips(for: it.ref.kind)
        let takeID = it.index < clips.count ? clips[it.index].take : nil
        let take = scene.model.takeLabel(takeID)
        ctx.saveGState()
        path.addClip()
        if let takeID {
            Self.takeColor(scene.model.takeIndex(takeID)).setFill()
        } else {
            (camera ? UIColor.systemTeal.withAlphaComponent(0.32) : UIColor.systemGray3).setFill()
        }
        ctx.fill(it.frame)
        drawThumbs(ctx, it, track: track)
        ctx.restoreGState()
        UIColor.separator.setStroke()
        path.lineWidth = 1
        path.stroke()

        guard it.index < clips.count else { return }
        let c = clips[it.index]
        var x = Double(it.frame.minX) + 6
        let y = Double(it.frame.minY) + 4
        if let take { x += chip(take, symbol: "person.crop.square", at: x, y: y, max: it.frame.maxX) + 4 }
        if c.isHold {
            _ = chip("Held", symbol: "pause.fill", at: x, y: y, max: it.frame.maxX)
            return
        }
        if !TimelineMath.sameSpeed(c.speed, .normal) {
            x +=
                chip(
                    TimelineMath.speedLabel(c.speed), symbol: "gauge.with.dots.needle.67percent", at: x, y: y,
                    max: it.frame.maxX) + 4
        }
        if c.muted { _ = chip("Muted", symbol: "speaker.slash.fill", at: x, y: y, max: it.frame.maxX) }
    }

    /// The mark on the cut a clip comes in over with a transition, like the desktop timeline's.
    private func drawTransition(_ it: TimelinePlacedItem) {
        guard it.look == .clip, ghosted(it) == false else { return }
        let clips = scene.model.clips(for: it.ref.kind)
        guard clips.indices.contains(it.index), clips[it.index].transition != nil else { return }
        let side = min(20, Double(it.frame.height) - 8)
        let r = CGRect(
            x: Double(it.frame.minX) - side / 2, y: Double(it.frame.maxY) - side - 4, width: side,
            height: side)
        UIColor.systemBackground.setFill()
        UIBezierPath(roundedRect: r, cornerRadius: 5).fill()
        UIColor.label.withAlphaComponent(0.5).setStroke()
        UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 4.5).stroke()
        let icon = UIImage(
            systemName: "square.on.square.intersection.dashed",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: side * 0.6, weight: .semibold))?
            .withTintColor(.label, renderingMode: .alwaysOriginal)
        if let icon {
            icon.draw(at: CGPoint(x: r.midX - icon.size.width / 2, y: r.midY - icon.size.height / 2))
        }
    }

    private func ghosted(_ it: TimelinePlacedItem) -> Bool { scene.ghosts[it.key] != nil }

    /// A small dark badge with an icon and a word; returns its width.
    @discardableResult
    private func chip(_ text: String, symbol: String, at x: Double, y: Double, max maxX: CGFloat) -> Double {
        let f = font(.caption2, weight: .semibold, maxSize: 16)
        let s = NSAttributedString(string: text, attributes: [.font: f, .foregroundColor: UIColor.white])
        let size = s.size()
        let icon = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(font: f))?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        let iconW = icon.map { Double($0.size.width) + 3 } ?? 0
        let w = Double(size.width) + iconW + 10
        guard x + w <= Double(maxX) - 4 else { return 0 }
        let rect = CGRect(x: x, y: y, width: w, height: Double(size.height) + 2)
        UIColor.black.withAlphaComponent(0.6).setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2).fill()
        if let icon {
            let ih = min(Double(icon.size.height), rect.height - 4)
            icon.draw(
                in: CGRect(
                    x: x + 5, y: y + (rect.height - ih) / 2, width: Double(icon.size.width), height: ih))
        }
        s.draw(at: CGPoint(x: x + 5 + iconW, y: y + 1))
        return w
    }

    private func drawThumbs(_ ctx: CGContext, _ it: TimelinePlacedItem, track: CGRect) {
        let camera = it.ref.kind == .cameraClip
        let clips = scene.model.clips(for: it.ref.kind)
        let i = it.index
        let take = i < clips.count ? clips[i].take : nil
        guard let set = scene.model.thumbSet(it.ref.kind, take: take), set.count > 0, set.h > 0,
            let thumbnail
        else { return }
        let st = camera ? scene.cameraStarts : scene.starts
        guard i + 1 < st.count else { return }
        let h = Double(it.frame.height)
        let tileW = max(24, Double(set.w) / Double(set.h) * h)
        let x0 = viewport.viewX(st[i])
        let x1 = min(Double(it.frame.maxX), Double(track.maxX))
        var tx = x0 + ((Double(track.minX) - x0) / tileW).rounded(.down) * tileW
        if tx < x0 { tx = x0 }
        while tx < x1 {
            let mid =
                st[i] + Int64(((tx + tileW / 2 - x0) / viewport.pxPerSec * Double(TimelineMath.ns)).rounded())
            if let loc = TimelineMath.locate(clips, st, min(mid, st[i + 1] - 1)) {
                let idx = TimelineMath.thumbIndex(recNs: loc.recNs, stepMs: set.stepMs, count: set.count)
                if set.ready.contains(idx), let img = thumbnail(it.ref.kind, take, idx) {
                    img.draw(in: CGRect(x: tx, y: Double(it.frame.minY), width: tileW, height: h))
                }
            }
            tx += tileW
        }
    }

    private func drawGap(_ ctx: CGContext, _ it: TimelinePlacedItem, path: UIBezierPath) {
        ctx.saveGState()
        path.addClip()
        UIColor.tertiaryLabel.withAlphaComponent(0.25).setStroke()
        let hatch = UIBezierPath()
        var x = Double(it.frame.minX) - Double(it.frame.height)
        while x < Double(it.frame.maxX) {
            hatch.move(to: CGPoint(x: x, y: Double(it.frame.maxY)))
            hatch.addLine(to: CGPoint(x: x + Double(it.frame.height), y: Double(it.frame.minY)))
            x += 7
        }
        hatch.lineWidth = 1
        hatch.stroke()
        ctx.restoreGState()
        UIColor.separator.setStroke()
        path.stroke()
        let s = NSAttributedString(
            string: "Gap",
            attributes: [.font: font(.caption2, maxSize: 16), .foregroundColor: UIColor.secondaryLabel])
        let size = s.size()
        if size.width + 8 < it.frame.width {
            s.draw(at: CGPoint(x: it.frame.midX - size.width / 2, y: it.frame.midY - size.height / 2))
        }
    }

    /// The Mac's TAKE_COLORS (desktop Timeline.svelte): purple, orange, pink, green, in turn.
    static func takeColor(_ index: Int) -> UIColor {
        let palette: [UIColor] = [
            UIColor.systemPurple.withAlphaComponent(0.34), UIColor.systemOrange.withAlphaComponent(0.34),
            UIColor.systemPink.withAlphaComponent(0.30), UIColor.systemGreen.withAlphaComponent(0.32),
        ]
        return palette[max(0, index) % palette.count]
    }

    private func drawSpan(
        _ ctx: CGContext, _ it: TimelinePlacedItem, style: TimelineSpanItem.Style, path: UIBezierPath
    ) {
        let fill: UIColor =
            switch style {
            // The accent fill (desktop `--accent`), so the white label stays readable in dark mode.
            case .text: (UIColor(named: "AccentFill") ?? view.tintColor).withAlphaComponent(0.75)
            case .blur: UIColor.systemGray.withAlphaComponent(0.7)
            case .black: UIColor.label.withAlphaComponent(0.75)
            // The desktop lanes' purple and orange.
            case .zoom: UIColor(red: 0.54, green: 0.31, blue: 0.71, alpha: 1)
            case .draw: UIColor(red: 0.70, green: 0.33, blue: 0.12, alpha: 1)
            // Deep enough for the white label over the waveform.
            case .voice: UIColor(red: 0.13, green: 0.40, blue: 0.62, alpha: 1)
            case .music: UIColor(red: 0.56, green: 0.20, blue: 0.44, alpha: 1)
            case .picture: UIColor(red: 0.11, green: 0.42, blue: 0.42, alpha: 1)
            }
        fill.setFill()
        path.fill()
        let items = scene.model.spans(it.ref.kind)
        if it.ref.kind.isSound, items.indices.contains(it.index) {
            drawSoundWave(ctx, it, item: items[it.index], path: path)
        }
        let label: String =
            switch style {
            case .text, .zoom, .draw, .voice, .music, .picture:
                items.indices.contains(it.index) ? firstLine(items[it.index].label) : ""
            case .blur: "Blur"
            case .black: "Black"
            }
        let symbol: String =
            switch style {
            case .text: "textformat"
            case .blur: "mosaic"
            case .zoom: "plus.magnifyingglass"
            case .draw: "arrow.up.right"
            case .voice: "mic"
            case .music: "music.note"
            case .picture: "photo"
            case .black: "rectangle.fill"
            }
        let textColor: UIColor = style == .black ? .systemBackground : .white
        let f = font(.caption1, weight: .medium, maxSize: min(it.frame.height - 6, 24))
        let icon = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(font: f))?
            .withTintColor(textColor, renderingMode: .alwaysOriginal)
        var x = Double(it.frame.minX) + 8
        // Leave room for the selection handle and check badge.
        let available =
            Double(it.frame.maxX) - (it.selected ? 8 + min(18, Double(it.frame.height) - 6) + 6 : 8)
        let labelWidth = Double(NSAttributedString(string: label, attributes: [.font: f]).size().width)
        if let icon, x + Double(icon.size.width) + 4 + min(labelWidth, 40) <= available {
            let ih = min(Double(icon.size.height), Double(it.frame.height) - 4)
            icon.draw(
                in: CGRect(
                    x: x, y: Double(it.frame.midY) - ih / 2, width: Double(icon.size.width), height: ih))
            x += Double(icon.size.width) + 4
        }
        let s = NSAttributedString(string: label, attributes: [.font: f, .foregroundColor: textColor])
        let h = Double(s.size().height)
        if available - x > 8 {
            draw(s, in: CGRect(x: x, y: Double(it.frame.midY) - h / 2, width: available - x, height: h))
        }
    }

    private func firstLine(_ s: String) -> String {
        String(s.split(separator: "\n", omittingEmptySubsequences: false).first ?? "")
    }

    private func drawWave(
        _ ctx: CGContext, _ it: TimelinePlacedItem, laneID: String, path: UIBezierPath, track: CGRect
    ) {
        guard let lane = scene.model.audio.first(where: { $0.id == laneID }) else { return }
        let camera = it.ref.kind == .cameraClip
        let clips = scene.model.clips(for: it.ref.kind)
        let st = camera ? scene.cameraStarts : scene.starts
        guard it.index < clips.count else { return }
        let muted = lane.muted || clips[it.index].muted
        // The Mac's waveform: a green band with white bars; grey when muted (desktop Timeline.svelte).
        (muted
            ? UIColor.systemGray.withAlphaComponent(0.18)
            : UIColor(red: 47 / 255, green: 160 / 255, blue: 111 / 255, alpha: 0.85))
            .setFill()
        path.fill()
        let peaks = lane.peaks(take: clips[it.index].take)
        guard !peaks.isEmpty, !clips[it.index].isHold else { return }
        (muted ? UIColor.systemGray : UIColor.white.withAlphaComponent(0.9)).setFill()
        let x0 = Double(it.frame.minX)
        let from = max(x0, Double(track.minX))
        let to = min(Double(it.frame.maxX), Double(track.maxX))
        let mid = Double(it.frame.midY)
        let hMax = Double(it.frame.height) / 2 - 3
        var px = from
        while px < to {
            let tl = st[it.index] + Int64(((px - x0) / viewport.pxPerSec * Double(TimelineMath.ns)).rounded())
            if let m = TimelineMath.peak(
                peaks, clips: clips, starts: st, index: it.index, tl: tl, pxPerSec: viewport.pxPerSec)
            {
                let h = max(0.5, Double(m) / 255 * hMax)
                ctx.fill(CGRect(x: px, y: mid - h, width: 1.5, height: h * 2))
            }
            px += 2
        }
    }

    private func drawSoundWave(
        _ ctx: CGContext, _ it: TimelinePlacedItem, item: TimelineSpanItem, path: UIBezierPath
    ) {
        guard let track = item.track, let peaks = scene.model.voicePeaks[track], !peaks.isEmpty else {
            return
        }
        ctx.saveGState()
        path.addClip()
        UIColor.white.withAlphaComponent(0.35).setFill()
        let perPoint = Double(TimelineMath.ns) / viewport.pxPerSec * item.rate
        // While its start is dragged the rest stays where it was said.
        let moved = it.endNs == item.endTlNs ? Double(it.startNs - item.startTlNs) * item.rate : 0
        let src = item.srcInNs + Int64(moved)
        let half = Double(it.frame.height) / 2 - 2
        var x = max(Double(it.frame.minX), viewport.trackX)
        let to = min(Double(it.frame.maxX), viewport.trackX + viewport.trackWidth)
        while x < to {
            let at = src + Int64((x - Double(it.frame.minX)) * perPoint)
            let bin = Int(max(at, 0) / TimelineMath.peakBinNs)
            let span = max(1, Int((2 * perPoint / Double(TimelineMath.peakBinNs)).rounded(.up)))
            if bin < peaks.count, let m = peaks[bin..<min(bin + span, peaks.count)].max() {
                let h = max(0.5, Double(m) / 255 * half)
                ctx.fill(CGRect(x: x, y: Double(it.frame.midY) - h, width: 1.5, height: h * 2))
            }
            x += 2
        }
        ctx.restoreGState()
    }

    private func drawSelection(_ ctx: CGContext, _ it: TimelinePlacedItem, path: UIBezierPath) {
        if case .audio = it.look { return }
        let r = it.frame.insetBy(dx: 1, dy: 0)
        UIColor.systemYellow.setStroke()
        let border = UIBezierPath(roundedRect: r.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 5)
        border.lineWidth = 3
        border.stroke()
        guard it.look != .gap else { return }
        // Edge handles with a grip line, which also show where to drag to trim.
        let handleW: CGFloat = 8
        for x in [r.minX, r.maxX - handleW] where r.width > handleW * 2 + 4 {
            let h = CGRect(x: x, y: r.minY, width: handleW, height: r.height)
            UIColor.systemYellow.setFill()
            UIBezierPath(
                roundedRect: h,
                byRoundingCorners: x == r.minX ? [.topLeft, .bottomLeft] : [.topRight, .bottomRight],
                cornerRadii: CGSize(width: 5, height: 5)
            ).fill()
            UIColor.black.withAlphaComponent(0.55).setFill()
            ctx.fill(
                CGRect(
                    x: h.midX - 0.75, y: h.midY - min(8, h.height / 4), width: 1.5,
                    height: min(16, h.height / 2)))
        }
        // Check badge.
        let d = min(18, r.height - 6)
        guard d >= 10, r.width > d + handleW * 2 + 8 else { return }
        let badge = CGRect(x: r.maxX - handleW - d - 3, y: r.minY + 3, width: d, height: d)
        UIColor.systemYellow.setFill()
        UIBezierPath(ovalIn: badge).fill()
        let check = UIImage(
            systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: d * 0.55, weight: .bold))?
            .withTintColor(.black, renderingMode: .alwaysOriginal)
        if let check {
            check.draw(
                at: CGPoint(x: badge.midX - check.size.width / 2, y: badge.midY - check.size.height / 2))
        }
    }

    // MARK: Overlays

    private func drawMarks(_ ctx: CGContext, bounds: CGRect) {
        let top = geometry.rulerHeight
        let bottom = (geometry.lanes.last?.maxY ?? top)
        for m in scene.model.marks {
            let x0 = viewport.viewX(m.startNs)
            let x1 = viewport.viewX(m.endNs)
            UIColor.systemRed.withAlphaComponent(0.28).setFill()
            ctx.fill(CGRect(x: x0, y: top, width: max(1, x1 - x0), height: bottom - top))
        }
        if let r = scene.model.range {
            let x0 = viewport.viewX(min(r.startNs, r.endNs))
            let x1 = viewport.viewX(max(r.startNs, r.endNs))
            let rect = CGRect(x: x0, y: 0, width: x1 - x0, height: bottom)
            view.tintColor.withAlphaComponent(0.22).setFill()
            ctx.fill(rect)
            view.tintColor.setFill()
            ctx.fill(CGRect(x: x0, y: 0, width: 1, height: bottom))
            ctx.fill(CGRect(x: x1 - 1, y: 0, width: 1, height: bottom))
        }
    }

    private func drawKeyMarks(_ ctx: CGContext) {
        guard let lane = geometry.lane(.camera) ?? geometry.lane(.video) else { return }
        UIColor.systemOrange.setFill()
        UIColor.black.withAlphaComponent(0.3).setStroke()
        for k in scene.model.cameraKeyMarks {
            let x = viewport.viewX(k)
            guard x > viewport.trackX - 8, x < viewport.trackX + viewport.trackWidth + 8 else { continue }
            let y = lane.maxY - 2
            let p = UIBezierPath()
            p.move(to: CGPoint(x: x, y: y - 5))
            p.addLine(to: CGPoint(x: x + 5, y: y))
            p.addLine(to: CGPoint(x: x, y: y + 5))
            p.addLine(to: CGPoint(x: x - 5, y: y))
            p.close()
            p.fill()
            p.stroke()
        }
    }

    private func drawDrop(_ ctx: CGContext) {
        guard let drop = dropBoundary,
            let lane = geometry.lane(drop.kind == .cameraClip ? .camera : .video)
        else { return }
        let st = drop.kind == .cameraClip ? scene.cameraStarts : scene.starts
        guard drop.index < st.count else { return }
        let x = viewport.viewX(st[drop.index])
        view.tintColor.setFill()
        UIBezierPath(
            roundedRect: CGRect(x: x - 2, y: lane.y - 4, width: 4, height: lane.height + 8), cornerRadius: 2
        )
        .fill()
    }

    private func drawPlayhead(_ ctx: CGContext, bounds: CGRect) {
        let x = viewport.viewX(playhead)
        let bottom = (geometry.lanes.last?.maxY ?? geometry.rulerHeight) + 4
        UIColor.systemRed.setFill()
        ctx.fill(CGRect(x: x - 1, y: 0, width: 2, height: bottom))
        let head = CGRect(x: x - 6, y: 0, width: 12, height: 12)
        UIBezierPath(
            roundedRect: head, byRoundingCorners: [.bottomLeft, .bottomRight],
            cornerRadii: CGSize(width: 6, height: 6)
        ).fill()
    }
}

extension UIFont {
    fileprivate var monospacedDigitFont: UIFont {
        UIFont.monospacedDigitSystemFont(ofSize: pointSize, weight: .regular)
    }
}
