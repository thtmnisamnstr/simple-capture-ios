import UIKit

/// VoiceOver text for timeline items.
nonisolated enum TimelineAccessibility {
    /// "Clip 2, 0:03 to 0:07", "Camera clip 1, …", "Text Hello, …", "Blur box, …", "Gap, …".
    static func label(for it: TimelinePlacedItem, model: TimelineModel) -> String {
        let span = "\(TimelineMath.shortTime(it.startNs)) to \(TimelineMath.shortTime(it.endNs))"
        switch it.look {
        case .gap:
            return "Gap, \(span)"
        case .clip, .audio:
            let name = it.ref.kind == .cameraClip ? "Camera clip" : "Clip"
            let clips = model.clips(for: it.ref.kind)
            if clips.indices.contains(it.index), clips[it.index].isHold {
                return "Held frame, \(name.lowercased()) \(it.index + 1), \(span)"
            }
            if it.ref.kind == .cameraClip, clips.indices.contains(it.index),
                let take = model.takeLabel(clips[it.index].take)
            {
                return "\(name) \(it.index + 1), \(take), \(span)"
            }
            return "\(name) \(it.index + 1), \(span)"
        case .span(.text):
            let content = model.text.indices.contains(it.index) ? model.text[it.index].label : ""
            let line = content.split(separator: "\n").first.map(String.init) ?? ""
            return line.isEmpty ? "Text, \(span)" : "Text \(line), \(span)"
        case .span(.blur):
            return "Blur box, \(span)"
        case .span(.black):
            return "Black box, \(span)"
        case .span(.zoom), .span(.draw), .span(.voice), .span(.music), .span(.picture):
            let items = model.spans(it.ref.kind)
            return "\(items.indices.contains(it.index) ? items[it.index].label : "Item"), \(span)"
        }
    }

    /// Badges spoken after the label: speed, mute and the transition into the clip.
    static func value(for it: TimelinePlacedItem, model: TimelineModel) -> String? {
        guard it.ref.kind == .clip || it.ref.kind == .cameraClip else { return nil }
        let clips = model.clips(for: it.ref.kind)
        guard clips.indices.contains(it.index) else { return nil }
        let c = clips[it.index]
        var parts: [String] = []
        if let t = c.transition { parts.append("Transition \(t)") }
        if !c.isHold {
            if !TimelineMath.sameSpeed(c.speed, .normal) {
                parts.append("Speed \(TimelineMath.speedLabel(c.speed))")
            }
            if c.muted { parts.append("Muted") }
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// An item on the timeline as VoiceOver sees it. Activating it selects the item.
final class TimelineItemElement: UIAccessibilityElement {
    let item: TimelinePlacedItem
    private weak var timeline: TimelineView?

    init(container: TimelineView, item: TimelinePlacedItem, touchRect: CGRect) {
        self.item = item
        self.timeline = container
        super.init(accessibilityContainer: container)
        let model = container.model
        accessibilityLabel = TimelineAccessibility.label(for: item, model: model)
        accessibilityValue = TimelineAccessibility.value(for: item, model: model)
        accessibilityTraits = item.selected ? [.button, .selected] : [.button]
        accessibilityFrameInContainerSpace = touchRect
        accessibilityIdentifier = "timeline-\(item.key)"
        accessibilityCustomActions = customActions(model: model)
    }

    override func accessibilityActivate() -> Bool {
        timeline?.actions.select(item.ref, false)
        return true
    }

    private func customActions(model: TimelineModel) -> [UIAccessibilityCustomAction] {
        guard item.ref.kind == .clip || item.ref.kind == .cameraClip, item.look == .clip else { return [] }
        var out: [UIAccessibilityCustomAction] = []
        let count = model.clips(for: item.ref.kind).count
        let ref = item.ref
        let index = item.index
        if model.linked {
            if index > 0 {
                out.append(
                    UIAccessibilityCustomAction(name: "Move earlier") { [weak self] _ in
                        self?.timeline?.actions.move(ref, index - 1)
                        return true
                    })
            }
            if index + 1 < count {
                out.append(
                    UIAccessibilityCustomAction(name: "Move later") { [weak self] _ in
                        self?.timeline?.actions.move(ref, index + 1)
                        return true
                    })
            }
        }
        let clips = model.clips(for: ref.kind)
        let st = TimelineMath.starts(clips)
        if clips[index].isHold { return out }
        if let loc = TimelineMath.locate(clips, st, model.playheadNs), loc.index == index,
            model.playheadNs > st[index]
        {
            let rec = loc.recNs
            out.append(
                UIAccessibilityCustomAction(name: "Trim start to playhead") { [weak self] _ in
                    self?.timeline?.actions.trim(ref, .start, rec)
                    return true
                })
            out.append(
                UIAccessibilityCustomAction(name: "Trim end to playhead") { [weak self] _ in
                    self?.timeline?.actions.trim(ref, .end, rec)
                    return true
                })
        }
        return out
    }
}

/// The playhead: an adjustable element; swiping up or down moves it by one ruler step.
final class TimelinePlayheadElement: UIAccessibilityElement {
    private weak var timeline: TimelineView?

    init(container: TimelineView) {
        self.timeline = container
        super.init(accessibilityContainer: container)
        let model = container.model
        let t = container.shownPlayhead
        accessibilityLabel = "Playhead"
        accessibilityValue = "\(TimelineMath.formatTime(t)) of \(TimelineMath.formatTime(model.durationNs))"
        accessibilityTraits = .adjustable
        accessibilityIdentifier = "timeline-playhead"
        let x = container.viewport.viewX(t)
        accessibilityFrameInContainerSpace = CGRect(
            x: x - 22, y: 0, width: 44, height: max(44, container.geometry.rulerHeight))
        // Recording markers (desktop ADR-085): jump to the previous or next one.
        if !model.markers.isEmpty {
            accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: "Previous Marker") { [weak self] _ in
                    self?.jump(-1) ?? false
                },
                UIAccessibilityCustomAction(name: "Next Marker") { [weak self] _ in self?.jump(1) ?? false },
            ]
        }
    }

    private func jump(_ dir: Int) -> Bool {
        guard let timeline else { return false }
        let times = timeline.model.markers.map(\.tlNs)
        guard
            let t = EditorModel.markerJump(times, from: timeline.shownPlayhead, dir: dir, eps: 16_000_000)
        else { return false }
        timeline.actions.seek(t, true)
        let label = timeline.model.markers.first { $0.tlNs == t }?.spoken ?? "Marker"
        accessibilityValue = "\(label), \(TimelineMath.formatTime(t))"
        return true
    }

    private func step(_ sign: Int64) {
        guard let timeline else { return }
        let step = max(TimelineMath.tickStep(timeline.pxPerSec), 100_000_000)
        let t = min(max(timeline.shownPlayhead + sign * step, 0), timeline.model.durationNs)
        timeline.actions.seek(t, true)
        accessibilityValue =
            "\(TimelineMath.formatTime(t)) of \(TimelineMath.formatTime(timeline.model.durationNs))"
    }

    override func accessibilityIncrement() { step(1) }
    override func accessibilityDecrement() { step(-1) }
}

extension TimelineView {
    override var accessibilityElements: [Any]? {
        get {
            if let accessibilityCache { return accessibilityCache }
            var out: [UIAccessibilityElement] = [TimelinePlayheadElement(container: self)]
            var audioLanes: [String: CGRect] = [:]
            let scene = self.scene
            for it in placedItems {
                if case .audio(let id) = it.look {
                    audioLanes[id] = (audioLanes[id] ?? it.frame).union(it.frame)
                    continue
                }
                out.append(TimelineItemElement(container: self, item: it, touchRect: scene.touchRect(it)))
            }
            for lane in geometry.lanes {
                guard case .audio(let id) = lane.kind, let a = model.audio.first(where: { $0.id == id })
                else {
                    continue
                }
                let e = UIAccessibilityElement(accessibilityContainer: self)
                e.accessibilityLabel = "\(a.title) sound"
                e.accessibilityValue = a.muted ? "Muted" : nil
                e.accessibilityTraits = .staticText
                e.accessibilityIdentifier = "timeline-audio-\(id)"
                e.accessibilityFrameInContainerSpace =
                    audioLanes[id]
                    ?? CGRect(x: viewport.trackX, y: lane.y, width: viewport.trackWidth, height: lane.height)
                out.append(e)
            }
            accessibilityCache = out
            return out
        }
        set {}
    }

    /// Three-finger swipes page the timeline.
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        let page = viewport.trackWidth * 0.8
        switch direction {
        case .left: scroll(to: scrollX + page)
        case .right: scroll(to: scrollX - page)
        default: return false
        }
        let (lo, hi) = viewport.visibleRange
        let text =
            "Showing \(TimelineMath.shortTime(max(0, lo))) to \(TimelineMath.shortTime(min(hi, model.durationNs)))"
        UIAccessibility.post(notification: .pageScrolled, argument: text)
        return true
    }
}
