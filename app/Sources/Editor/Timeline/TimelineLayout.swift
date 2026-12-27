import CoreGraphics
import Foundation

/// One horizontal lane of the timeline, in view points.
nonisolated struct TimelineLane: Equatable, Sendable {
    var kind: TimelineLaneKind
    var title: String
    var subtitle: String?
    var y: Double
    var height: Double
    var rows = 1
    var rowHeight: Double

    var maxY: Double { y + height }
}

/// Sizes in points. Everything that holds text grows with Dynamic Type through `scale`.
nonisolated struct TimelineMetrics: Equatable, Sendable {
    var scale: Double = 1
    var style: TimelineLayoutStyle = .compact

    var rulerHeight: Double { (24 * scale).rounded() }
    var videoHeight: Double { style == .tall ? 64 : 56 }
    /// Rows and lanes that take touches are at least 44 points tall (docs/PLAN.md D.8); the drawn
    /// bar is 4 points shorter and the hit band covers the whole row.
    var textRowHeight: Double { max(minTouch, (30 * scale).rounded()) }
    var blurRowHeight: Double { max(minTouch, (26 * scale).rounded()) }
    var audioHeight: Double { minTouch }
    var gap: Double { 6 }
    var bottom: Double { 10 }
    /// Lane names sit in a column on the left in the tall layout only.
    var headerWidth: Double { style == .tall ? min(max(96 * scale, 96), 200) : 0 }
    /// The smallest touch target in points.
    var minTouch: Double { 44 }
    /// How far outside and inside an edge a touch still grabs it (44 points in all).
    var edgeOutside: Double { 22 }
    var edgeInside: Double { 22 }
    /// Distance in points within which drags snap.
    var snapPx: Double { 12 }
}

/// Lanes for a model in a layout style.
nonisolated struct TimelineGeometry: Equatable, Sendable {
    var metrics: TimelineMetrics
    var lanes: [TimelineLane]
    var totalHeight: Double

    var rulerHeight: Double { metrics.rulerHeight }
    var headerWidth: Double { metrics.headerWidth }

    func lane(_ kind: TimelineLaneKind) -> TimelineLane? { lanes.first { $0.kind == kind } }

    /// The lane a point at `y` belongs to; the gap between two lanes is split between them.
    func lane(atY y: Double) -> TimelineLane? {
        let half = metrics.gap / 2
        return lanes.first { y >= $0.y - half && y < $0.maxY + half }
    }

    init(model: TimelineModel, metrics: TimelineMetrics) {
        self.metrics = metrics
        var kinds: [TimelineLaneKind] = []
        switch metrics.style {
        case .tall:
            kinds.append(.text)
            if !model.pictures.isEmpty { kinds.append(.picture) }
            if !model.drawings.isEmpty { kinds.append(.draw) }
            if !model.zooms.isEmpty { kinds.append(.zoom) }
            if !model.blurs.isEmpty { kinds.append(.blur) }
            kinds.append(.video)
            if model.cameraClips != nil { kinds.append(.camera) }
            kinds += model.audio.map { .audio($0.id) }
            if !model.voices.isEmpty { kinds.append(.voice) }
            if !model.music.isEmpty { kinds.append(.music) }
        case .compact:
            let focus = model.focusLane ?? Self.selectionLane(model)
            if focus == .text { kinds.append(.text) }
            if let focus, [.picture, .draw, .zoom, .blur].contains(focus) { kinds.append(focus) }
            kinds.append(.video)
            if focus == .camera, model.cameraClips != nil { kinds.append(.camera) }
            if case .audio(let id)? = focus, model.audio.contains(where: { $0.id == id }) {
                kinds.append(.audio(id))
            } else if let main = model.audio.first(where: { $0.follows == .main }) ?? model.audio.first {
                kinds.append(.audio(main.id))
            }
            if focus == .voice || focus == .music {
                if !model.voices.isEmpty { kinds.append(.voice) }
                if !model.music.isEmpty { kinds.append(.music) }
            }
        }
        var y = metrics.rulerHeight + metrics.gap
        var lanes: [TimelineLane] = []
        let textRows = TimelineMath.stackRows(model.text.map { ($0.id, $0.startTlNs, $0.endTlNs) }).rows
        func recordingLane(_ kind: TimelineLaneKind, _ title: String, _ items: [TimelineSpanItem], y: Double)
            -> TimelineLane
        {
            let rows = TimelineMath.stackRows(items.map { ($0.id, $0.startTlNs, $0.endTlNs) }).rows
            return TimelineLane(
                kind: kind, title: title, y: y, height: Double(rows) * metrics.blurRowHeight,
                rows: rows, rowHeight: metrics.blurRowHeight)
        }
        for kind in kinds {
            var lane: TimelineLane
            switch kind {
            case .text:
                lane = TimelineLane(
                    kind: kind, title: "Text", y: y, height: Double(textRows) * metrics.textRowHeight,
                    rows: textRows, rowHeight: metrics.textRowHeight)
            case .blur:
                lane = recordingLane(kind, "Blur", model.blurs, y: y)
            case .zoom:
                lane = recordingLane(kind, "Zoom", model.zooms, y: y)
            case .draw:
                lane = recordingLane(kind, "Draw", model.drawings, y: y)
            case .picture:
                lane = recordingLane(kind, "Pictures", model.pictures, y: y)
            case .voice:
                lane = recordingLane(kind, "Voice", model.voices, y: y)
            case .music:
                lane = recordingLane(kind, "Music", model.music, y: y)
            case .video:
                lane = TimelineLane(
                    kind: kind, title: model.cameraClips == nil ? "Video" : "Screen", y: y,
                    height: metrics.videoHeight, rowHeight: metrics.videoHeight)
            case .camera:
                lane = TimelineLane(
                    kind: kind, title: "Camera", y: y, height: metrics.videoHeight,
                    rowHeight: metrics.videoHeight)
            case .audio(let id):
                let a = model.audio.first { $0.id == id }
                lane = TimelineLane(
                    kind: kind, title: a?.title ?? "Sound", subtitle: a?.muted == true ? "Muted" : nil, y: y,
                    height: metrics.audioHeight, rowHeight: metrics.audioHeight)
            }
            lanes.append(lane)
            y += lane.height + metrics.gap
        }
        self.lanes = lanes
        self.totalHeight = y - metrics.gap + metrics.bottom
    }

    static func selectionLane(_ model: TimelineModel) -> TimelineLaneKind? {
        let kinds = Set(model.selection.map(\.kind))
        if kinds.contains(.text) { return .text }
        if kinds.contains(.picture) { return .picture }
        if kinds.contains(.blur) { return .blur }
        if kinds.contains(.zoom) { return .zoom }
        if kinds.contains(.draw) { return .draw }
        if kinds.contains(.voice) { return .voice }
        if kinds.contains(.music) { return .music }
        if kinds.contains(.cameraClip) { return .camera }
        return nil
    }
}

/// The visible slice of the timeline: zoom, scroll and where the track area sits in the view.
nonisolated struct TimelineViewport: Equatable, Sendable {
    var pxPerSec: Double
    /// Content offset of the left edge of the track area, in points.
    var scrollX: Double
    /// View x where the track area starts (after the lane headers).
    var trackX: Double
    var trackWidth: Double

    func viewX(_ t: Int64) -> Double { trackX + TimelineMath.contentX(t, pxPerSec: pxPerSec) - scrollX }

    func time(atViewX x: Double) -> Int64 {
        TimelineMath.time(atContentX: x - trackX + scrollX, pxPerSec: pxPerSec)
    }

    /// Timeline times at the left and right edges of the track area.
    var visibleRange: (lo: Int64, hi: Int64) { (time(atViewX: trackX), time(atViewX: trackX + trackWidth)) }
}

/// One drawn item: a clip, a gap, a text or blur item, or the part of a waveform under a clip.
nonisolated struct TimelinePlacedItem: Equatable, Sendable {
    nonisolated enum Look: Equatable, Sendable {
        case clip
        case gap
        case span(TimelineSpanItem.Style)
        case audio(String)
    }

    /// What tapping it selects (an audio item selects the clip it plays with).
    var ref: TimelineItemRef
    /// Unique per drawn item.
    var key: String
    var lane: TimelineLaneKind
    var look: Look
    /// Clip index in its track, or item index in its lane.
    var index: Int
    var startNs: Int64
    var endNs: Int64
    var frame: CGRect
    var selected: Bool
}

/// A model laid out in a viewport: the visible items and hit testing.
nonisolated struct TimelineScene: Sendable {
    var model: TimelineModel
    var geometry: TimelineGeometry
    var viewport: TimelineViewport
    /// Spans to draw in place of the model's while an item is dragged, keyed by `key`.
    var ghosts: [String: TimelineRange] = [:]

    let starts: [Int64]
    let cameraStarts: [Int64]

    init(model: TimelineModel, geometry: TimelineGeometry, viewport: TimelineViewport) {
        self.model = model
        self.geometry = geometry
        self.viewport = viewport
        self.starts = model.starts
        self.cameraStarts = model.cameraStarts
    }

    var duration: Int64 { starts.last ?? 0 }

    static func clipKey(_ kind: TimelineItemKind, _ id: String) -> String { "\(kind.rawValue):\(id)" }

    /// Indices of the clips that overlap `[lo, hi)`, found by binary search so clips outside the
    /// visible range are never visited.
    static func visibleClipIndices(starts st: [Int64], lo: Int64, hi: Int64) -> Range<Int> {
        let n = st.count - 1
        guard n > 0 else { return 0..<0 }
        var a = 0
        var b = n
        while a < b {
            let mid = (a + b) / 2
            if st[mid + 1] <= lo { a = mid + 1 } else { b = mid }
        }
        var end = a
        while end < n && st[end] < hi { end += 1 }
        return a..<end
    }

    /// Every item that shows inside the track area, lane by lane. Items outside the visible
    /// time range are not produced.
    func placedItems() -> [TimelinePlacedItem] {
        var out: [TimelinePlacedItem] = []
        let (lo, hi) = viewport.visibleRange
        for lane in geometry.lanes {
            switch lane.kind {
            case .video:
                placeClips(.clip, model.clips, starts, lane: lane, lo: lo, hi: hi, into: &out)
            case .camera:
                placeClips(
                    .cameraClip, model.cameraClips ?? [], cameraStarts, lane: lane, lo: lo, hi: hi, into: &out
                )
            case .text:
                placeSpans(model.text, kind: .text, lane: lane, lo: lo, hi: hi, into: &out)
            case .blur:
                placeSpans(model.blurs, kind: .blur, lane: lane, lo: lo, hi: hi, into: &out)
            case .zoom:
                placeSpans(model.zooms, kind: .zoom, lane: lane, lo: lo, hi: hi, into: &out)
            case .draw:
                placeSpans(model.drawings, kind: .draw, lane: lane, lo: lo, hi: hi, into: &out)
            case .picture:
                placeSpans(model.pictures, kind: .picture, lane: lane, lo: lo, hi: hi, into: &out)
            case .voice:
                placeSpans(model.voices, kind: .voice, lane: lane, lo: lo, hi: hi, into: &out)
            case .music:
                placeSpans(model.music, kind: .music, lane: lane, lo: lo, hi: hi, into: &out)
            case .audio(let id):
                guard let a = model.audio.first(where: { $0.id == id }) else { continue }
                let camera = a.follows == .camera && model.cameraClips != nil
                var clips: [TimelinePlacedItem] = []
                placeClips(
                    camera ? .cameraClip : .clip, camera ? model.cameraClips ?? [] : model.clips,
                    camera ? cameraStarts : starts, lane: lane, lo: lo, hi: hi, into: &clips)
                for var c in clips where c.look == .clip {
                    c.look = .audio(id)
                    c.key = "audio:\(id):\(c.ref.id)"
                    c.lane = lane.kind
                    out.append(c)
                }
            }
        }
        return out
    }

    private func placeClips(
        _ kind: TimelineItemKind, _ clips: [TimelineClip], _ st: [Int64], lane: TimelineLane, lo: Int64,
        hi: Int64,
        into out: inout [TimelinePlacedItem]
    ) {
        guard !clips.isEmpty else { return }
        let camera = kind == .cameraClip
        // Ghosts and slides may draw a clip outside its usual span; widen the search for them.
        let slack = ghosts.isEmpty ? 0 : max(duration, st.last ?? 0)
        for i in Self.visibleClipIndices(starts: st, lo: lo - slack, hi: hi + slack) {
            let c = clips[i]
            let key = Self.clipKey(kind, c.id)
            let g = ghosts[key]
            let s0 = g?.startNs ?? st[i]
            var e0 = g?.endNs ?? st[i + 1]
            if camera { e0 = min(e0, max(duration, s0)) }
            guard e0 > s0, e0 > lo, s0 < hi else { continue }
            let x0 = viewport.viewX(s0)
            let x1 = viewport.viewX(e0)
            let ref = TimelineItemRef(kind: kind, id: c.id)
            out.append(
                TimelinePlacedItem(
                    ref: ref, key: key, lane: lane.kind, look: c.hidden ? .gap : .clip, index: i, startNs: s0,
                    endNs: e0,
                    frame: CGRect(x: x0, y: lane.y + 2, width: max(2, x1 - x0), height: lane.height - 4),
                    selected: model.isSelected(ref)))
        }
    }

    private func placeSpans(
        _ items: [TimelineSpanItem], kind: TimelineItemKind, lane: TimelineLane, lo: Int64, hi: Int64,
        into out: inout [TimelinePlacedItem]
    ) {
        let rows = TimelineMath.stackRows(items.map { ($0.id, $0.startTlNs, $0.endTlNs) }).row
        for (i, it) in items.enumerated() {
            let key = "\(kind.rawValue):\(it.id)"
            let g = ghosts[key]
            let s = g?.startNs ?? it.startTlNs
            let e = g?.endNs ?? it.endTlNs
            guard e > lo, s < hi else { continue }
            let row = Double(rows[it.id] ?? 0)
            let x0 = viewport.viewX(s)
            let x1 = viewport.viewX(e)
            let ref = TimelineItemRef(kind: kind, id: it.ownerID)
            out.append(
                TimelinePlacedItem(
                    ref: ref, key: key, lane: lane.kind, look: .span(it.style), index: i, startNs: s,
                    endNs: e,
                    frame: CGRect(
                        x: x0, y: lane.y + row * lane.rowHeight + 2, width: max(6, x1 - x0),
                        height: lane.rowHeight - 4),
                    selected: model.isSelected(ref)))
        }
    }

    // MARK: Hit testing

    nonisolated enum Hit: Equatable, Sendable {
        /// The ruler, at a timeline time (clamped to the timeline).
        case ruler(Int64)
        case item(TimelinePlacedItem, TimelineMath.SpanPart)
        /// An empty part of a lane, at a timeline time (clamped to the timeline).
        case lane(TimelineLaneKind, Int64)
        case header(TimelineLaneKind)
        case none
    }

    /// The area that takes touches for an item: its whole row, and at least 44 points wide
    /// around its centre. VoiceOver uses it as the element's frame.
    func touchRect(_ it: TimelinePlacedItem) -> CGRect {
        let m = geometry.metrics
        let w = max(Double(it.frame.width), m.minTouch)
        let h = max(Double(it.frame.height) + 4, m.minTouch)
        return CGRect(x: Double(it.frame.midX) - w / 2, y: Double(it.frame.midY) - h / 2, width: w, height: h)
    }

    func clampedTime(atViewX x: Double) -> Int64 {
        min(max(viewport.time(atViewX: x), 0), duration)
    }

    /// What a touch or pointer at `p` lands on. Edges of selected items win over bodies, and a
    /// touch near an edge (inside or just outside it) grabs it.
    func hitTest(_ p: CGPoint, in placed: [TimelinePlacedItem]? = nil) -> Hit {
        let x = Double(p.x)
        let y = Double(p.y)
        if y < geometry.rulerHeight + geometry.metrics.gap / 2 {
            return x >= viewport.trackX ? .ruler(clampedTime(atViewX: x)) : .none
        }
        guard let lane = geometry.lane(atY: y) else { return .none }
        if x < viewport.trackX { return .header(lane.kind) }
        let items = (placed ?? placedItems()).filter { $0.lane == lane.kind }
        let m = geometry.metrics
        func rowBand(_ it: TimelinePlacedItem) -> ClosedRange<Double> {
            let top = Double(it.frame.minY) - 2 - (lane.rows == 1 ? m.gap / 2 : 0)
            let bottom = Double(it.frame.maxY) + 2 + (lane.rows == 1 ? m.gap / 2 : 0)
            return top...bottom
        }
        var best: (item: TimelinePlacedItem, part: TimelineMath.SpanPart, d: Double)?
        for it in items where it.selected && it.look != .gap && rowBand(it).contains(y) {
            if case .audio = it.look { continue }
            let minX = Double(it.frame.minX)
            let maxX = Double(it.frame.maxX)
            let inside = min(m.edgeInside, Double(it.frame.width) / 3)
            let dStart = abs(x - minX)
            let dEnd = abs(x - maxX)
            if x >= minX - m.edgeOutside && x <= minX + inside, best == nil || dStart < best!.d {
                best = (it, .start, dStart)
            }
            if x >= maxX - inside && x <= maxX + m.edgeOutside, best == nil || dEnd < best!.d {
                best = (it, .end, dEnd)
            }
        }
        if let best { return .item(best.item, best.part) }
        let bodies = items.filter {
            rowBand($0).contains(y) && x >= Double($0.frame.minX) && x <= Double($0.frame.maxX)
        }
        if let hit = bodies.first(where: \.selected) ?? bodies.last { return .item(hit, .body) }
        // Items narrower than a finger still take touches 44 points wide around their centre.
        let near = items.filter { it in
            let r = touchRect(it)
            return rowBand(it).contains(y) && x >= Double(r.minX) && x <= Double(r.maxX)
        }
        if let hit = near.min(by: { abs(Double($0.frame.midX) - x) < abs(Double($1.frame.midX) - x) }) {
            return .item(hit, .body)
        }
        return .lane(lane.kind, clampedTime(atViewX: x))
    }

    /// Ruler ticks inside the track area.
    func ticks() -> [(t: Int64, label: String)] {
        TimelineMath.ticks(
            pxPerSec: viewport.pxPerSec, fromX: viewport.scrollX, toX: viewport.scrollX + viewport.trackWidth,
            duration: duration, minPx: 70 * max(1, geometry.metrics.scale))
    }
}
