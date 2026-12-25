import UIKit

/// The editor timeline (docs/PLAN.md D.8): one view that draws only the visible time range and
/// handles its own gestures. It never changes the model; it reports what the user asked for
/// through `actions`, and the editor answers with a new model.
final class TimelineView: UIView, UIGestureRecognizerDelegate, UIPointerInteractionDelegate {
    /// Intents the timeline reports. Times are timeline nanoseconds unless named otherwise.
    struct Actions {
        /// Move the playhead; `done` is false while a scrub is still in progress.
        var seek: (_ tlNs: Int64, _ done: Bool) -> Void = { _, _ in }
        /// Select an item (nil clears the selection). `additive` toggles it in a multiple
        /// selection (Command-click with a pointer).
        var select: (_ item: TimelineItemRef?, _ additive: Bool) -> Void = { _, _ in }
        /// Trim a clip edge to a recording time (the desktop `trim` op's `rec_ns`).
        var trim: (_ clip: TimelineItemRef, _ edge: TimelineEdge, _ recNs: Int64) -> Void = { _, _, _ in }
        /// Give a held frame a new length (the `set_hold_length` op).
        var holdLength: (_ clip: TimelineItemRef, _ lenNs: Int64) -> Void = { _, _ in }
        /// Move a clip to a new index (the `move_clip` op).
        var move: (_ clip: TimelineItemRef, _ toIndex: Int) -> Void = { _, _ in }
        /// Slide a clip in time while the screen and camera are separate (the `slide_clip` op).
        var slide: (_ clip: TimelineItemRef, _ byNs: Int64) -> Void = { _, _ in }
        /// Move or trim a text item or a blur box's appearance to a new timeline span.
        var retime: (_ item: TimelineItemRef, _ startNs: Int64, _ endNs: Int64) -> Void = { _, _, _ in }
        /// The zoom changed (points per second).
        var zoomChanged: (_ pxPerSec: Double) -> Void = { _ in }
    }

    var actions = Actions()

    /// Supplies a thumbnail image by track, camera take (nil for the recording's own) and index (see `TimelineThumbs`). It runs on the main
    /// thread while drawing, so it must return an image already decoded in memory (or nil) and
    /// never read the disk; the editor decodes thumbnails elsewhere and marks them `ready`. The
    /// view keeps what it returns, so it is asked at most once per index of a thumbnail set.
    var thumbnail: ((TimelineItemKind, String?, Int) -> UIImage?)? {
        didSet { setNeedsDisplay() }
    }

    private let thumbCache = NSCache<NSString, UIImage>()

    /// Forces a layout; nil follows the horizontal size class (regular width is tall).
    var layoutStyle: TimelineLayoutStyle? {
        didSet { if oldValue != layoutStyle { geometryChanged() } }
    }

    var model = TimelineModel() {
        didSet { modelChanged(from: oldValue) }
    }

    private(set) var pxPerSec: Double = 40
    private(set) var scrollX: Double = 0

    var resolvedStyle: TimelineLayoutStyle {
        layoutStyle ?? (traitCollection.horizontalSizeClass == .regular ? .tall : .compact)
    }

    private(set) var geometry = TimelineGeometry(model: TimelineModel(), metrics: TimelineMetrics())
    private var placedCache: [TimelinePlacedItem]?
    private var ghosts: [String: TimelineRange] = [:]
    private var dropBoundary: (kind: TimelineItemKind, index: Int)?
    private var scrubNs: Int64?
    private var hover: (key: String, part: TimelineMath.SpanPart)?
    private var drag: Drag?
    private var pinchBase: Double?
    private var decelLink: CADisplayLink?
    private var decelVelocity: Double = 0
    private var decelLast: CFTimeInterval = 0
    private let haptics = UISelectionFeedbackGenerator()
    private var lastSnapTarget: Int64?
    var accessibilityCache: [UIAccessibilityElement]?

    private enum Drag {
        case scroll
        case scrub
        case trim(item: TimelinePlacedItem, edge: TimelineEdge, startX: Double)
        case span(item: TimelinePlacedItem, part: TimelineMath.SpanPart, startX: Double, moved: Bool)
        case move(item: TimelinePlacedItem, startX: Double)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isMultipleTouchEnabled = true
        accessibilityIdentifier = "timeline"
        shouldGroupAccessibilityChildren = true

        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.allowedScrollTypesMask = .all
        pan.delegate = self
        addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)

        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)

        let press = UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
        press.minimumPressDuration = 0.35
        press.delegate = self
        addGestureRecognizer(press)

        let hoverRecognizer = UIHoverGestureRecognizer(target: self, action: #selector(onHover(_:)))
        addGestureRecognizer(hoverRecognizer)
        addInteraction(UIPointerInteraction(delegate: self))

        registerForTraitChanges([
            UITraitHorizontalSizeClass.self, UITraitPreferredContentSizeCategory.self,
            UITraitUserInterfaceStyle.self,
        ]) { (view: TimelineView, _: UITraitCollection) in
            view.geometryChanged()
        }
        geometryChanged()
    }

    // MARK: State

    /// The model laid out at the current size, zoom and scroll.
    var scene: TimelineScene {
        var s = TimelineScene(model: model, geometry: geometry, viewport: viewport)
        s.ghosts = ghosts
        return s
    }

    var viewport: TimelineViewport {
        TimelineViewport(
            pxPerSec: pxPerSec, scrollX: scrollX, trackX: geometry.headerWidth,
            trackWidth: max(1, Double(bounds.width) - geometry.headerWidth))
    }

    /// Visible items, computed once per change.
    var placedItems: [TimelinePlacedItem] {
        if let placedCache { return placedCache }
        let items = scene.placedItems()
        placedCache = items
        return items
    }

    var shownPlayhead: Int64 { scrubNs ?? model.playheadNs }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: geometry.totalHeight)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: geometry.totalHeight)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        clampScroll()
        invalidate()
    }

    private func modelChanged(from old: TimelineModel) {
        if abs(model.pxPerSec - pxPerSec) > 0.0001, pinchBase == nil {
            let anchor = anchorForZoom()
            setZoom(TimelineMath.clampZoom(model.pxPerSec), anchorX: anchor, report: false)
        }
        if model.playheadNs != old.playheadNs, drag == nil, decelLink == nil, scrubNs == nil {
            if let s = TimelineMath.followPlayhead(
                model.playheadNs, scrollX: scrollX, width: viewport.trackWidth, pxPerSec: pxPerSec)
            {
                scrollX = s
                clampScroll()
            }
        }
        let newGeometry = TimelineGeometry(model: model, metrics: metrics())
        if newGeometry != geometry {
            geometry = newGeometry
            invalidateIntrinsicContentSize()
        }
        invalidate()
    }

    private func metrics() -> TimelineMetrics {
        let scale = min(
            Double(
                UIFontMetrics(forTextStyle: .caption1).scaledValue(for: 1, compatibleWith: traitCollection)),
            3)
        return TimelineMetrics(scale: scale, style: resolvedStyle)
    }

    func geometryChanged() {
        geometry = TimelineGeometry(model: model, metrics: metrics())
        invalidateIntrinsicContentSize()
        invalidate()
    }

    private func invalidate() {
        placedCache = nil
        accessibilityCache = nil
        setNeedsDisplay()
    }

    private func clampScroll() {
        let maxScroll = TimelineMath.maxScroll(
            duration: model.durationNs, pxPerSec: pxPerSec, width: viewport.trackWidth)
        scrollX = min(max(scrollX, 0), maxScroll)
    }

    /// Scroll so the track area's left edge shows content x `x`.
    func scroll(to x: Double) {
        scrollX = x
        clampScroll()
        invalidate()
    }

    private func anchorForZoom() -> Double {
        let px = viewport.viewX(model.playheadNs) - viewport.trackX
        return px >= 0 && px <= viewport.trackWidth ? px : 0
    }

    /// Zoom to `newPx`, keeping the time under `anchorX` (track-area points) in place.
    private func setZoom(_ newPx: Double, anchorX: Double, report: Bool) {
        let next = TimelineMath.clampZoom(newPx)
        scrollX = TimelineMath.scrollAfterZoom(
            scrollX: scrollX, anchorX: anchorX, oldPxPerSec: pxPerSec, newPxPerSec: next)
        pxPerSec = next
        clampScroll()
        invalidate()
        if report { actions.zoomChanged(next) }
    }

    /// Zoom so the whole timeline fits, and report it.
    func fitZoom() {
        let px = TimelineMath.fitPxPerSec(trackWidth: viewport.trackWidth, duration: model.durationNs)
        scrollX = 0
        setZoom(px, anchorX: 0, report: true)
    }

    // MARK: Snapping

    /// Times a drag snaps to. A scrub leaves out the playhead: the editor writes each scrub
    /// position back to the model, and snapping to it would hold the playhead in place.
    private func snapTargets(excluding key: String?, playhead: Bool = true) -> [Int64] {
        var out = scene.starts + scene.cameraStarts
        if playhead { out.append(model.playheadNs) }
        for kind in [TimelineItemKind.text, .draw, .zoom, .blur, .voice] {
            for it in model.spans(kind) where "\(kind.rawValue):\(it.id)" != key {
                out.append(it.startTlNs)
                out.append(it.endTlNs)
            }
        }
        return out
    }

    /// Snaps `t` when snapping is on, with a haptic tick each time it lands on a new target.
    private func snapped(_ t: Int64, targets: [Int64]) -> Int64 {
        guard model.snapping else { return t }
        let s = TimelineMath.snapTo(
            t, targets, TimelineMath.snapThresholdNs(px: geometry.metrics.snapPx, pxPerSec: pxPerSec))
        let target: Int64? = s != t ? s : nil
        if let target, target != lastSnapTarget { haptics.selectionChanged() }
        lastSnapTarget = target
        return s
    }

    // MARK: Gestures

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g is UILongPressGestureRecognizer else { return super.gestureRecognizerShouldBegin(g) }
        return longPressShouldBegin(at: g.location(in: self))
    }

    /// A long press only begins on the body of a clip, text or blur item; everywhere else (the
    /// ruler, the playhead, empty lanes, the edges of a selected item) it fails so a drag
    /// scrubs, scrolls or trims instead.
    func longPressShouldBegin(at p: CGPoint) -> Bool {
        guard case .item(let it, .body) = scene.hitTest(p, in: placedItems), it.look != .gap else {
            return false
        }
        if case .scrub = beginDragKind(at: p, touched: p) { return false }
        return true
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if g is UIPanGestureRecognizer { touchDown = touch.location(in: self) }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        (gestureRecognizer is UIPinchGestureRecognizer && other is UIPanGestureRecognizer)
            || (gestureRecognizer is UIPanGestureRecognizer && other is UIPinchGestureRecognizer)
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        stopDeceleration()
        let p = g.location(in: self)
        let additive = g.modifierFlags.contains(.command) || g.modifierFlags.contains(.shift)
        switch scene.hitTest(p, in: placedItems) {
        case .ruler(let t):
            actions.seek(t, true)
        case .item(let it, _):
            actions.select(it.ref, additive)
            if it.ref.kind == .clip || it.ref.kind == .cameraClip {
                let st = it.ref.kind == .cameraClip ? scene.cameraStarts : scene.starts
                let end = min(st[it.index + 1], model.durationNs) - 1
                let at = min(max(viewport.time(atViewX: Double(p.x)), st[it.index]), end)
                actions.seek(max(0, at), true)
            }
        case .lane(_, let t):
            actions.select(nil, false)
            actions.seek(t, true)
        case .header, .none:
            break
        }
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        let p = g.location(in: self)
        let tr = g.translation(in: self)
        switch g.state {
        case .began:
            stopDeceleration()
            lastSnapTarget = nil
            haptics.prepare()
            if pinchBase != nil || g.numberOfTouches == 0 {
                drag = .scroll
                return
            }
            let start = CGPoint(x: p.x - tr.x, y: p.y - tr.y)
            drag = beginDrag(at: start, touched: touchDown ?? start)
            panChanged(to: p, translationX: Double(tr.x))
        case .changed:
            if pinchBase != nil, case .scroll? = drag { return }
            panChanged(to: p, translationX: Double(tr.x))
        case .ended:
            if case .scroll? = drag {
                drag = nil
                startDeceleration(velocity: -Double(g.velocity(in: self).x))
            } else {
                endDrag(at: p, translationX: Double(tr.x), commit: true)
            }
        default:
            endDrag(at: p, translationX: Double(tr.x), commit: false)
        }
    }

    private var lastPanX: Double = 0
    private var touchDown: CGPoint?

    private func beginDrag(at start: CGPoint, touched: CGPoint) -> Drag {
        lastPanX = 0
        return beginDragKind(at: start, touched: touched)
    }

    /// A pan begins only once the finger has moved some 10 points, so what it took hold of is under
    /// `touched`, not `start`.
    private func beginDragKind(at start: CGPoint, touched: CGPoint) -> Drag {
        let hit = scene.hitTest(touched, in: placedItems)
        switch hit {
        case .ruler:
            return .scrub
        case .item(let it, .start) where isHold(it):
            return .scroll
        case .item(let it, .start) where it.ref.kind == .clip || it.ref.kind == .cameraClip:
            return .trim(item: it, edge: .start, startX: Double(start.x))
        case .item(let it, .end) where it.ref.kind == .clip || it.ref.kind == .cameraClip:
            return .trim(item: it, edge: .end, startX: Double(start.x))
        case .item(let it, let part) where it.ref.kind.isSpan && it.selected:
            return .span(item: it, part: part, startX: Double(start.x), moved: false)
        default:
            let px = viewport.viewX(shownPlayhead)
            if abs(Double(touched.x) - px) <= 12, Double(touched.x) >= viewport.trackX { return .scrub }
            return .scroll
        }
    }

    private func isHold(_ it: TimelinePlacedItem) -> Bool {
        let clips = model.clips(for: it.ref.kind)
        return clips.indices.contains(it.index) && clips[it.index].isHold
    }

    private func heldLength(_ it: TimelinePlacedItem, dx: Double) -> Int64 {
        let st = it.ref.kind == .cameraClip ? scene.cameraStarts : scene.starts
        let targets = snapTargets(excluding: nil).filter { $0 != st[it.index + 1] }
        return TimelineMath.heldLength(index: it.index, starts: st, dxPx: dx, pxPerSec: pxPerSec) {
            self.snapped($0, targets: targets)
        }
    }

    private func panChanged(to p: CGPoint, translationX: Double) {
        guard let drag else { return }
        let x = Double(p.x)
        switch drag {
        case .scroll:
            scrollX -= translationX - lastPanX
            lastPanX = translationX
            clampScroll()
            invalidate()
        case .scrub:
            scrubChanged(toViewX: x)
        case .trim(let it, _, let startX) where isHold(it):
            let len = heldLength(it, dx: x - startX)
            ghosts = [it.key: TimelineRange(startNs: it.startNs, endNs: it.startNs + len)]
            invalidate()
        case .trim(let it, let edge, let startX):
            let rec = trimRec(it, edge: edge, dx: x - startX)
            let clips = model.clips(for: it.ref.kind)
            let st = it.ref.kind == .cameraClip ? scene.cameraStarts : scene.starts
            let g = TimelineMath.trimGhost(
                clip: clips[it.index], index: it.index, starts: st, edge: edge, rec: rec, linked: model.linked
            )
            ghosts = [it.key: TimelineRange(startNs: g.start, endNs: g.end)]
            invalidate()
        case .span(let it, let part, let startX, var moved):
            if !moved && abs(x - startX) < 3 { return }
            moved = true
            self.drag = .span(item: it, part: part, startX: startX, moved: true)
            let span = retimed(it, part: part, dx: x - startX)
            ghosts = [it.key: TimelineRange(startNs: span.start, endNs: span.end)]
            invalidate()
        case .move(let it, let startX):
            moveChanged(it, startX: startX, x: x)
        }
    }

    /// Moves a scrub to view x `x` and reports it.
    func scrubChanged(toViewX x: Double) {
        let t = snapped(scene.clampedTime(atViewX: x), targets: snapTargets(excluding: nil, playhead: false))
        scrubNs = t
        invalidate()
        actions.seek(t, false)
    }

    private func endDrag(at p: CGPoint, translationX: Double, commit: Bool) {
        guard let d = drag else { return }
        drag = nil
        let x = Double(p.x)
        defer {
            ghosts = [:]
            dropBoundary = nil
            lastSnapTarget = nil
            invalidate()
        }
        switch d {
        case .scroll:
            break
        case .scrub:
            let t = scrubNs ?? model.playheadNs
            scrubNs = nil
            actions.seek(t, true)
        case .trim(let it, let edge, let startX):
            let dx = x - startX
            if commit, abs(dx) >= 1, isHold(it) {
                actions.holdLength(it.ref, heldLength(it, dx: dx))
            } else if commit, abs(dx) >= 1 {
                actions.trim(it.ref, edge, trimRec(it, edge: edge, dx: dx))
            }
        case .span(let it, let part, let startX, let moved):
            if commit, moved {
                let span = retimed(it, part: part, dx: x - startX)
                actions.retime(it.ref, span.start, span.end)
            }
        case .move(let it, let startX):
            commitMove(it, startX: startX, x: x, commit: commit)
        }
    }

    private func trimRec(_ it: TimelinePlacedItem, edge: TimelineEdge, dx: Double) -> Int64 {
        let clips = model.clips(for: it.ref.kind)
        let st = it.ref.kind == .cameraClip ? scene.cameraStarts : scene.starts
        let targets = snapTargets(excluding: nil).filter {
            $0 != st[edge == .start ? it.index : it.index + 1]
        }
        return TimelineMath.trimRec(
            clip: clips[it.index], index: it.index, starts: st, edge: edge, dxPx: dx, pxPerSec: pxPerSec
        ) { self.snapped($0, targets: targets) }
    }

    private func retimed(_ it: TimelinePlacedItem, part: TimelineMath.SpanPart, dx: Double) -> (
        start: Int64, end: Int64
    ) {
        let items = model.spans(it.ref.kind)
        let base = items[it.index]
        let targets = snapTargets(excluding: it.key)
        let dt = Int64((dx / pxPerSec * Double(TimelineMath.ns)).rounded())
        return TimelineMath.retimeSpan(
            start: base.startTlNs, end: base.endTlNs, part: part, dt: dt, duration: model.durationNs
        ) { self.snapped($0, targets: targets) }
    }

    @objc private func onLongPress(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began: longPressBegan(at: p)
        case .changed: longPressChanged(to: p)
        case .ended: longPressEnded(at: p, commit: true)
        default: longPressEnded(at: p, commit: false)
        }
    }

    /// Starts a move (clips) or a retime (text and blur items) after a long press at `p`.
    func longPressBegan(at p: CGPoint) {
        let x = Double(p.x)
        stopDeceleration()
        guard case .item(let it, .body) = scene.hitTest(p, in: placedItems), it.look != .gap else { return }
        haptics.prepare()
        lastSnapTarget = nil
        if !it.selected { actions.select(it.ref, false) }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        switch it.ref.kind {
        case .clip, .cameraClip:
            drag = .move(item: it, startX: x)
            moveChanged(it, startX: x, x: x)
        case .text, .blur, .zoom, .draw, .voice:
            drag = .span(item: it, part: .body, startX: x, moved: false)
        }
    }

    /// Follows a long-press drag to `p`.
    func longPressChanged(to p: CGPoint) { panChanged(to: p, translationX: 0) }

    /// Ends a long-press drag at `p`, committing it unless it was cancelled.
    func longPressEnded(at p: CGPoint, commit: Bool) { endDrag(at: p, translationX: 0, commit: commit) }

    private func moveChanged(_ it: TimelinePlacedItem, startX: Double, x: Double) {
        let st = it.ref.kind == .cameraClip ? scene.cameraStarts : scene.starts
        if !model.linked {
            let dt = Int64(((x - startX) / pxPerSec * Double(TimelineMath.ns)).rounded())
            let by = TimelineMath.slideBy(clipStart: st[it.index], dt: dt) {
                self.snapped($0, targets: self.snapTargets(excluding: it.key))
            }
            // Keyed by the clip, so a drag that starts on a waveform moves the clip and its sound.
            ghosts = [
                TimelineScene.clipKey(it.ref.kind, it.ref.id): TimelineRange(
                    startNs: st[it.index] + by, endNs: st[it.index + 1] + by)
            ]
        } else {
            let contentX = x - viewport.trackX + scrollX
            let b = TimelineMath.dropBoundary(starts: st, pointerX: contentX, pxPerSec: pxPerSec)
            if dropBoundary?.index != b { haptics.selectionChanged() }
            dropBoundary = (it.ref.kind, b)
            ghosts = [:]
        }
        draggedKey = TimelineScene.clipKey(it.ref.kind, it.ref.id)
        invalidate()
    }

    private var draggedKey: String?

    private func commitMove(_ it: TimelinePlacedItem, startX: Double, x: Double, commit: Bool) {
        draggedKey = nil
        guard commit else { return }
        let st = it.ref.kind == .cameraClip ? scene.cameraStarts : scene.starts
        if !model.linked {
            if let g = ghosts[TimelineScene.clipKey(it.ref.kind, it.ref.id)] {
                let by = g.startNs - st[it.index]
                if by != 0 { actions.slide(it.ref, by) }
            }
        } else if let b = dropBoundary, let to = TimelineMath.moveTarget(from: it.index, boundary: b.index) {
            actions.move(it.ref, to)
        }
    }

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        switch g.state {
        case .began:
            stopDeceleration()
            pinchBase = pxPerSec
        case .changed:
            guard let base = pinchBase, g.numberOfTouches >= 2 || g.scale > 0 else { return }
            let anchor = Double(g.location(in: self).x) - viewport.trackX
            setZoom(base * Double(g.scale), anchorX: anchor, report: true)
        default:
            pinchBase = nil
        }
    }

    @objc private func onHover(_ g: UIHoverGestureRecognizer) {
        var next: (key: String, part: TimelineMath.SpanPart)?
        if g.state == .began || g.state == .changed,
            case .item(let it, let part) = scene.hitTest(g.location(in: self), in: placedItems)
        {
            next = (it.key, part)
        }
        if next?.key != hover?.key || next?.part != hover?.part {
            hover = next
            setNeedsDisplay()
        }
    }

    /// The item key the pointer is over, if any (for tests and the demo).
    var hoveredKey: String? { hover?.key }

    // MARK: Pointer

    func pointerInteraction(
        _ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest,
        defaultRegion: UIPointerRegion
    ) -> UIPointerRegion? {
        let p = request.location
        switch scene.hitTest(p, in: placedItems) {
        case .item(let it, .start), .item(let it, .end):
            return UIPointerRegion(
                rect: it.frame.insetBy(dx: -geometry.metrics.edgeOutside, dy: 0), identifier: "edge:\(it.key)"
            )
        case .ruler:
            return UIPointerRegion(
                rect: CGRect(
                    x: viewport.trackX, y: 0, width: viewport.trackWidth, height: geometry.rulerHeight),
                identifier: "ruler")
        default:
            return nil
        }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion)
        -> UIPointerStyle?
    {
        guard let id = region.identifier as? String else { return nil }
        if id.hasPrefix("edge:") {
            return UIPointerStyle(
                shape: .verticalBeam(length: max(20, geometry.metrics.videoHeight - 16)), constrainedAxes: [])
        }
        return UIPointerStyle(shape: .verticalBeam(length: geometry.rulerHeight), constrainedAxes: [])
    }

    // MARK: Deceleration

    private func startDeceleration(velocity: Double) {
        guard abs(velocity) > 40, !UIAccessibility.isReduceMotionEnabled else { return }
        decelVelocity = velocity
        decelLast = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(decelStep(_:)))
        link.add(to: .main, forMode: .common)
        decelLink = link
    }

    @objc private func decelStep(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = max(0, min(0.05, now - decelLast))
        decelLast = now
        let before = scrollX
        scrollX += decelVelocity * dt
        clampScroll()
        decelVelocity *= pow(0.998, dt * 1000)
        invalidate()
        if abs(decelVelocity) < 10 || scrollX == before { stopDeceleration() }
    }

    private func stopDeceleration() {
        decelLink?.invalidate()
        decelLink = nil
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { stopDeceleration() }
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        TimelineRenderer(
            view: self, scene: scene, items: placedItems, hoverKey: hover?.key, draggedKey: draggedKey,
            dropBoundary: dropBoundary, playhead: shownPlayhead,
            thumbnail: thumbnail == nil
                ? nil : { [unowned self] kind, take, index in cachedThumbnail(kind, take, index) }
        ).draw(in: ctx, bounds: bounds)
    }

    /// The image for a thumbnail, asking `thumbnail` only the first time for each index of a set.
    private func cachedThumbnail(_ kind: TimelineItemKind, _ take: String?, _ index: Int) -> UIImage? {
        guard let thumbnail, let set = model.thumbSet(kind, take: take) else { return nil }
        let key =
            "\(kind.rawValue):\(take ?? ""):\(set.stepMs):\(set.count):\(set.w)x\(set.h):\(index)" as NSString
        if let img = thumbCache.object(forKey: key) { return img }
        guard let img = thumbnail(kind, take, index) else { return nil }
        thumbCache.setObject(img, forKey: key)
        return img
    }

    /// Forgets the thumbnails the view kept, for when the editor replaces images at the same
    /// indices (for example after regenerating them).
    func thumbnailsChanged() {
        thumbCache.removeAllObjects()
        setNeedsDisplay()
    }
}
