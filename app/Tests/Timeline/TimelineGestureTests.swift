import Testing
import UIKit

@testable import SimpleCapture

private let NS = TimelineMath.ns

@MainActor
private final class Recorder {
    var seeks: [Int64] = []
    var slides: [(TimelineItemRef, Int64)] = []
    var thumbCalls = 0
}

private final class FakePan: UIPanGestureRecognizer {
    var at = CGPoint.zero
    var moved = CGPoint.zero
    var speed = CGPoint.zero
    var touches = 1
    var phase = UIGestureRecognizer.State.possible

    override var state: UIGestureRecognizer.State {
        get { phase }
        set { phase = newValue }
    }
    override var numberOfTouches: Int { touches }
    override func location(in view: UIView?) -> CGPoint { at }
    override func translation(in view: UIView?) -> CGPoint { moved }
    override func velocity(in view: UIView?) -> CGPoint { speed }

    func send(_ phase: UIGestureRecognizer.State, to view: TimelineView) {
        self.phase = phase
        view.perform(NSSelectorFromString("onPan:"), with: self)
    }
}

private final class FakeTouch: UITouch {
    var at = CGPoint.zero
    override func location(in view: UIView?) -> CGPoint { at }
}

@MainActor
@Suite struct TimelineGestureTests {
    /// Compact, 400 points wide, 40 points per second: clip 1 spans x 16...176, clip 2 (selected)
    /// 176...256, clip 3 256...336. Video lane y 30...86, sound lane y 92...136.
    func makeView(linked: Bool = true, playhead: Int64 = 0) -> TimelineView {
        let view = TimelineView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        view.layoutStyle = .compact
        var m = TimelineModel()
        m.clips = [
            TimelineClip(id: "c1", srcInRecNs: 0, srcOutRecNs: 4 * NS),
            TimelineClip(id: "c2", srcInRecNs: 4 * NS, srcOutRecNs: 6 * NS),
            TimelineClip(id: "c3", srcInRecNs: 6 * NS, srcOutRecNs: 8 * NS),
        ]
        if !linked {
            m.cameraClips = m.clips
            m.linked = false
        }
        m.audio = [TimelineAudioLane(id: "system", title: "Device sound", peaks: [], follows: .main)]
        m.selection = [.clip("c2")]
        m.pxPerSec = 40
        m.playheadNs = playhead
        view.model = m
        view.layoutIfNeeded()
        return view
    }

    @Test func scrubKeepsUpWithTheFingerWhenTheEditorEchoesThePlayhead() {
        let view = makeView()
        let rec = Recorder()
        view.actions.seek = { [unowned view] t, _ in
            rec.seeks.append(t)
            view.model.playheadNs = t
        }
        // 2-point steps, well inside the 12-point snap radius, away from every clip boundary.
        let xs = stride(from: 40.0, through: 140.0, by: 2.0).map { $0 }
        for x in xs { view.scrubChanged(toViewX: x) }
        #expect(rec.seeks.count == xs.count)
        for (x, t) in zip(xs, rec.seeks) {
            #expect(t == view.scene.clampedTime(atViewX: x))
        }
        #expect(view.model.playheadNs == 3_100_000_000)
    }

    @Test func scrubStillSnapsToClipBoundaries() {
        let view = makeView()
        view.actions.seek = { [unowned view] t, _ in view.model.playheadNs = t }
        view.scrubChanged(toViewX: 181)
        #expect(view.model.playheadNs == 4 * NS)
    }

    @Test func touchingASlidingTimelineStopsIt() async throws {
        let view = makeView()
        view.model.pxPerSec = 400
        let pan = FakePan()
        pan.at = CGPoint(x: 200, y: 50)
        pan.send(.began, to: view)
        pan.speed = CGPoint(x: -1500, y: 0)
        pan.send(.ended, to: view)
        try await Task.sleep(for: .milliseconds(200))
        #expect(view.scrollX > 20, "slides on: \(view.scrollX)")
        pan.touches = 0
        _ = view.gestureRecognizer(pan, shouldReceive: FakeTouch())
        let stopped = view.scrollX
        try await Task.sleep(for: .milliseconds(200))
        #expect(view.scrollX == stopped)
    }

    @Test func aSecondFingerDoesNotChangeWhatTheFirstTookHoldOf() {
        let view = makeView()
        var trims = 0
        view.actions.trim = { _, _, _ in trims += 1 }
        let pan = FakePan()
        let first = FakeTouch()
        first.at = CGPoint(x: 180, y: 50)  // clip 2's start
        pan.touches = 0
        _ = view.gestureRecognizer(pan, shouldReceive: first)
        let second = FakeTouch()
        second.at = CGPoint(x: 60, y: 50)
        pan.touches = 1
        _ = view.gestureRecognizer(pan, shouldReceive: second)
        pan.at = CGPoint(x: 192, y: 50)
        pan.moved = CGPoint(x: 12, y: 0)
        pan.send(.began, to: view)
        pan.at.x = 200
        pan.moved.x = 20
        pan.send(.ended, to: view)
        #expect(trims == 1)
    }

    @Test func longPressBeginsOnlyOnItemBodies() {
        let view = makeView(playhead: 7_500_000_000)
        #expect(view.longPressShouldBegin(at: CGPoint(x: 80, y: 50)))
        #expect(view.longPressShouldBegin(at: CGPoint(x: 80, y: 110)))
        // The selected clip's edges trim, so a held drag there must not reorder.
        #expect(!view.longPressShouldBegin(at: CGPoint(x: 180, y: 50)))
        #expect(!view.longPressShouldBegin(at: CGPoint(x: 252, y: 50)))
        #expect(!view.longPressShouldBegin(at: CGPoint(x: 80, y: 10)))
        #expect(!view.longPressShouldBegin(at: CGPoint(x: 380, y: 50)))
        // Within 12 points of the playhead (x 316) a held drag scrubs.
        #expect(!view.longPressShouldBegin(at: CGPoint(x: 321, y: 50)))
        // Clip 2's end grabs touches to x 278; past that, clip 3's body takes a long press.
        #expect(!view.longPressShouldBegin(at: CGPoint(x: 270, y: 50)))
        #expect(view.longPressShouldBegin(at: CGPoint(x: 290, y: 50)))
    }

    @Test func slidingFromASoundItemPreviewsTheClipAndItsSound() throws {
        let view = makeView(linked: false)
        var m = view.model
        m.snapping = false
        view.model = m
        let rec = Recorder()
        view.actions.slide = { ref, by in rec.slides.append((ref, by)) }
        view.actions.select = { _, _ in }
        view.longPressBegan(at: CGPoint(x: 60, y: 110))
        view.longPressChanged(to: CGPoint(x: 100, y: 110))
        let items = view.placedItems
        let video = try #require(items.first { $0.key == "clip:c1" })
        let sound = try #require(items.first { $0.key == "audio:system:c1" })
        #expect(video.startNs == NS)
        #expect(sound.startNs == NS)
        view.longPressEnded(at: CGPoint(x: 100, y: 110), commit: true)
        #expect(rec.slides.count == 1)
        #expect(rec.slides.first?.0 == .clip("c1"))
        #expect(rec.slides.first?.1 == NS)
    }

    @Test func touchTargetsAreAtLeast44Points() {
        var m = makeView().model
        m.text = [TimelineSpanItem(id: "t", ownerID: "t", startTlNs: 0, endTlNs: NS / 10, label: "A")]
        m.blurs = TimelineSpanItem.blurItems(
            id: "b", startRecNs: 0, endRecNs: NS / 10, black: false, clips: m.clips)
        for style in [TimelineLayoutStyle.compact, .tall] {
            for focus in [TimelineLaneKind.text, .blur] {
                m.focusLane = focus
                let g = TimelineGeometry(model: m, metrics: TimelineMetrics(scale: 1, style: style))
                let s = TimelineScene(
                    model: m, geometry: g,
                    viewport: TimelineViewport(
                        pxPerSec: 40, scrollX: 0, trackX: g.headerWidth, trackWidth: 400 - g.headerWidth))
                let items = s.placedItems()
                #expect(!items.isEmpty)
                for it in items {
                    let r = s.touchRect(it)
                    #expect(r.width >= 44 && r.height >= 44, "\(it.key) \(r)")
                }
            }
        }
        #expect(TimelineMetrics().edgeInside + TimelineMetrics().edgeOutside >= 44)
    }

    @Test func narrowItemsTakeTouchesAFingerWide() {
        var m = makeView().model
        m.text = [TimelineSpanItem(id: "t", ownerID: "t", startTlNs: 2 * NS, endTlNs: 2 * NS + NS / 10)]
        m.focusLane = .text
        let g = TimelineGeometry(model: m, metrics: TimelineMetrics(scale: 1, style: .compact))
        let s = TimelineScene(
            model: m, geometry: g,
            viewport: TimelineViewport(pxPerSec: 40, scrollX: 0, trackX: 0, trackWidth: 400))
        // The item is drawn 6 points wide at x 96; a touch 15 points to its side still lands on it.
        guard case .item(let it, .body) = s.hitTest(CGPoint(x: 117, y: 50)) else {
            Issue.record("expected the text item")
            return
        }
        #expect(it.key == "text:t")
        #expect(s.hitTest(CGPoint(x: 150, y: 50)) == .lane(.text, 3_350_000_000))
    }

    @Test func thumbnailsAreAskedForOncePerIndex() {
        let view = makeView()
        var m = view.model
        m.thumbs = TimelineThumbs(stepMs: 1000, count: 8, w: 160, h: 90, ready: Set(0..<8))
        view.model = m
        let rec = Recorder()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        view.thumbnail = { _, _, _ in
            rec.thumbCalls += 1
            return image
        }
        let renderer = UIGraphicsImageRenderer(bounds: view.bounds)
        _ = renderer.image { _ in view.draw(view.bounds) }
        let first = rec.thumbCalls
        #expect(first > 0)
        view.scroll(to: 4)
        _ = renderer.image { _ in view.draw(view.bounds) }
        #expect(rec.thumbCalls == first)
    }
}
