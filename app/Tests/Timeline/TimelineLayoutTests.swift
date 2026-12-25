import CoreGraphics
import Testing

@testable import SimpleCapture

private let NS = TimelineMath.ns

private func model(clipSeconds: [Int64]) -> TimelineModel {
    var m = TimelineModel()
    var rec: Int64 = 0
    m.clips = clipSeconds.enumerated().map { i, len in
        defer { rec += len * NS }
        return TimelineClip(id: "c\(i + 1)", srcInRecNs: rec, srcOutRecNs: rec + len * NS)
    }
    m.audio = [
        TimelineAudioLane(id: "mic", title: "Microphone", peaks: [], follows: .camera),
        TimelineAudioLane(id: "system", title: "Device sound", peaks: [], follows: .main),
    ]
    m.pxPerSec = 40
    return m
}

private func scene(
    _ m: TimelineModel, style: TimelineLayoutStyle = .compact, scrollX: Double = 0, width: Double = 400
) -> TimelineScene {
    let g = TimelineGeometry(model: m, metrics: TimelineMetrics(scale: 1, style: style))
    return TimelineScene(
        model: m, geometry: g,
        viewport: TimelineViewport(
            pxPerSec: m.pxPerSec, scrollX: scrollX, trackX: g.headerWidth, trackWidth: width - g.headerWidth))
}

@Suite struct TimelineGeometryTests {
    @Test func compactShowsVideoSoundAndTheSelectedKind() {
        var m = model(clipSeconds: [4, 2])
        m.text = [TimelineSpanItem(id: "t", ownerID: "t", startTlNs: 0, endTlNs: NS, label: "Hi")]
        let plain = TimelineGeometry(model: m, metrics: TimelineMetrics(style: .compact))
        #expect(plain.lanes.map(\.kind) == [.video, .audio("system")])
        #expect(plain.lanes[0].y == 30)
        #expect(plain.totalHeight == 30 + 56 + 6 + 44 + 10)

        m.selection = [.text("t")]
        #expect(
            TimelineGeometry(model: m, metrics: TimelineMetrics(style: .compact)).lanes.map(\.kind) == [
                .text, .video, .audio("system"),
            ])
        m.selection = []
        m.cameraClips = m.clips
        m.focusLane = .camera
        #expect(
            TimelineGeometry(model: m, metrics: TimelineMetrics(style: .compact)).lanes.map(\.kind) == [
                .video, .camera, .audio("system"),
            ])
        m.focusLane = .audio("mic")
        #expect(
            TimelineGeometry(model: m, metrics: TimelineMetrics(style: .compact)).lanes.map(\.kind) == [
                .video, .audio("mic"),
            ])
    }

    @Test func tallShowsEveryLane() {
        var m = model(clipSeconds: [4, 2])
        m.cameraClips = m.clips
        m.blurs = TimelineSpanItem.blurItems(
            id: "b", startRecNs: 0, endRecNs: NS, black: false, clips: m.clips)
        let g = TimelineGeometry(model: m, metrics: TimelineMetrics(style: .tall))
        #expect(g.lanes.map(\.kind) == [.text, .blur, .video, .camera, .audio("mic"), .audio("system")])
        #expect(g.headerWidth == 96)
        #expect(g.lanes.map(\.title) == ["Text", "Blur", "Screen", "Camera", "Microphone", "Device sound"])
    }

    @Test func zoomsAndDrawingsHaveLanesOfTheirOwn() {
        var m = model(clipSeconds: [4, 2])
        m.zooms = TimelineSpanItem.recordingItems(
            id: "z", startRecNs: 0, endRecNs: NS, label: "Zoom 1.8×", style: .zoom, clips: m.clips)
        m.drawings = TimelineSpanItem.recordingItems(
            id: "d", startRecNs: 0, endRecNs: NS, label: "Arrow", style: .draw, clips: m.clips)
        let tall = TimelineGeometry(model: m, metrics: TimelineMetrics(style: .tall))
        #expect(tall.lanes.prefix(4).map(\.kind) == [.text, .draw, .zoom, .video])
        m.selection = [.draw("d")]
        let compact = TimelineGeometry(model: m, metrics: TimelineMetrics(style: .compact))
        #expect(compact.lanes.prefix(2).map(\.kind) == [.draw, .video])
        let scene = TimelineScene(
            model: m, geometry: compact,
            viewport: TimelineViewport(pxPerSec: 50, scrollX: 0, trackX: 0, trackWidth: 400))
        let placed = scene.placedItems().first { $0.ref == .draw("d") }
        #expect(placed?.selected == true)
        #expect(placed.map { TimelineAccessibility.label(for: $0, model: m) } == "Arrow, 0:00 to 0:01")
    }

    @Test func theVoiceLaneIsThereOnlyWithAVoiceOver() {
        var m = model(clipSeconds: [10])
        func lanes(_ style: TimelineLayoutStyle, _ focus: TimelineLaneKind?) -> [TimelineLaneKind] {
            m.focusLane = focus
            return TimelineGeometry(model: m, metrics: TimelineMetrics(scale: 1, style: style)).lanes.map(
                \.kind)
        }
        #expect(!lanes(.tall, nil).contains(.voice))
        m.voices = [
            TimelineSpanItem(id: "v", ownerID: "v", startTlNs: 0, endTlNs: 1, label: "", style: .voice)
        ]
        #expect(lanes(.tall, nil).contains(.voice))
        #expect(lanes(.compact, .voice).contains(.voice))
        #expect(!lanes(.compact, .text).contains(.voice))
    }

    @Test func dynamicTypeGrowsTextLanes() {
        var m = model(clipSeconds: [4])
        m.text = [
            TimelineSpanItem(id: "a", ownerID: "a", startTlNs: 0, endTlNs: 2 * NS),
            TimelineSpanItem(id: "b", ownerID: "b", startTlNs: NS, endTlNs: 3 * NS),
        ]
        let small = TimelineGeometry(model: m, metrics: TimelineMetrics(scale: 1, style: .tall))
        let big = TimelineGeometry(model: m, metrics: TimelineMetrics(scale: 2, style: .tall))
        #expect(small.lane(.text)?.rows == 2)
        // Rows are at least 44 points tall, then grow with the text.
        #expect(small.lane(.text)!.rowHeight == 44)
        #expect(big.lane(.text)!.rowHeight == 60)
        #expect(big.lane(.text)!.height == 120)
        #expect(big.rulerHeight == 48)
        #expect(big.totalHeight > small.totalHeight)
    }
}

@Suite struct TimelineCullingTests {
    @Test func binarySearchFindsOnlyOverlappingClips() {
        let st: [Int64] = (0...100).map { Int64($0) * NS }
        #expect(TimelineScene.visibleClipIndices(starts: st, lo: 10 * NS, hi: 15 * NS) == 10..<15)
        #expect(TimelineScene.visibleClipIndices(starts: st, lo: 10 * NS + 1, hi: 15 * NS + 1) == 10..<16)
        #expect(TimelineScene.visibleClipIndices(starts: st, lo: -NS, hi: NS / 2) == 0..<1)
        #expect(TimelineScene.visibleClipIndices(starts: st, lo: 200 * NS, hi: 300 * NS).isEmpty)
        #expect(TimelineScene.visibleClipIndices(starts: [0], lo: 0, hi: NS).isEmpty)
    }

    @Test func itemsOutsideTheVisibleRangeAreNotProduced() {
        var m = model(clipSeconds: Array(repeating: 1, count: 1000))
        m.text = (0..<500).map {
            TimelineSpanItem(
                id: "t\($0)", ownerID: "t\($0)", startTlNs: Int64($0) * 2 * NS,
                endTlNs: Int64($0) * 2 * NS + NS)
        }
        m.focusLane = .text
        // 400 points at 40 points per second, scrolled to 100 s: about 100 s to 110 s.
        let s = scene(m, scrollX: TimelineMath.contentX(100 * NS, pxPerSec: 40) - 16)
        let (lo, hi) = s.viewport.visibleRange
        #expect(lo == 100 * NS - 400_000_000)
        let placed = s.placedItems()
        let clips = placed.filter { $0.lane == .video }
        let text = placed.filter { $0.lane == .text }
        let audio = placed.filter { $0.lane == .audio("system") }
        #expect(clips.count == 11)
        #expect(clips.map(\.ref.id).first == "c100")
        #expect(text.count <= 6)
        #expect(audio.count == clips.count)
        #expect(placed.allSatisfy { $0.endNs > lo && $0.startNs < hi })
        #expect(!placed.contains { $0.ref.id == "c1" || $0.ref.id == "t0" })
    }

    @Test func framesFollowZoomAndScroll() {
        let m = model(clipSeconds: [4, 2])
        let placed = scene(m).placedItems().filter { $0.lane == .video }
        #expect(placed.map(\.frame.minX) == [16, 176])
        #expect(placed.map(\.frame.width) == [160, 80])
        let scrolled = scene(m, scrollX: 100).placedItems().filter { $0.lane == .video }
        #expect(scrolled.map(\.frame.minX) == [-84, 76])
    }

    @Test func ghostsReplaceTheDraggedSpan() {
        let m = model(clipSeconds: [4, 2])
        var s = scene(m)
        s.ghosts = [TimelineScene.clipKey(.clip, "c2"): TimelineRange(startNs: 4 * NS, endNs: 5 * NS)]
        let c2 = s.placedItems().first { $0.lane == .video && $0.ref.id == "c2" }
        #expect(c2?.frame.width == 40)
    }
}

@Suite struct TimelineHitTests {
    var m: TimelineModel {
        var m = model(clipSeconds: [4, 2, 2])
        m.selection = [.clip("c2")]
        return m
    }

    private func part(_ hit: TimelineScene.Hit) -> (String, TimelineMath.SpanPart)? {
        if case .item(let it, let p) = hit { return (it.ref.id, p) }
        return nil
    }

    @Test func bodiesOfUnselectedClips() {
        let s = scene(m)
        // Clip 1 spans x 16...176, the video lane y 30...86.
        let hit = part(s.hitTest(CGPoint(x: 100, y: 50)))
        #expect(hit?.0 == "c1")
        #expect(hit?.1 == .body)
    }

    @Test func edgesOfTheSelectedClipWinNearTheEdge() {
        let s = scene(m)
        // Clip 2 (selected) spans x 176...256.
        #expect(part(s.hitTest(CGPoint(x: 180, y: 50)))?.1 == .start)
        #expect(part(s.hitTest(CGPoint(x: 170, y: 50)))?.0 == "c2")
        #expect(part(s.hitTest(CGPoint(x: 170, y: 50)))?.1 == .start)
        #expect(part(s.hitTest(CGPoint(x: 252, y: 50)))?.1 == .end)
        #expect(part(s.hitTest(CGPoint(x: 262, y: 50)))?.1 == .end)
        #expect(part(s.hitTest(CGPoint(x: 216, y: 50)))?.1 == .body)
        // Unselected clip edges are not handles.
        #expect(part(s.hitTest(CGPoint(x: 300, y: 50)))?.0 == "c3")
        #expect(part(s.hitTest(CGPoint(x: 333, y: 50)))?.1 == .body)
    }

    @Test func rulerLaneHeaderAndEmptySpace() {
        let s = scene(m)
        #expect(s.hitTest(CGPoint(x: 96, y: 10)) == .ruler(2 * NS))
        #expect(s.hitTest(CGPoint(x: 390, y: 50)) == .lane(.video, 8 * NS))
        #expect(s.hitTest(CGPoint(x: 100, y: 300)) == .none)
        let tall = scene(m, style: .tall, width: 496)
        #expect(tall.hitTest(CGPoint(x: 40, y: 80)) == .header(.video))
        #expect(part(tall.hitTest(CGPoint(x: 196, y: 80)))?.0 == "c1")
    }

    @Test func soundLanesSelectTheClipTheyPlayWith() {
        let s = scene(m)
        // The sound lane starts at y 92.
        let hit = part(s.hitTest(CGPoint(x: 100, y: 110)))
        #expect(hit?.0 == "c1")
        #expect(hit?.1 == .body)
    }

    @Test func textItemsInStackedRows() {
        var m = self.m
        m.text = [
            TimelineSpanItem(id: "a", ownerID: "a", startTlNs: 0, endTlNs: 3 * NS, label: "A"),
            TimelineSpanItem(id: "b", ownerID: "b", startTlNs: NS, endTlNs: 4 * NS, label: "B"),
        ]
        m.focusLane = .text
        let s = scene(m)
        // Text lane: y 30, rows of 44 points.
        #expect(part(s.hitTest(CGPoint(x: 40, y: 50)))?.0 == "a")
        #expect(part(s.hitTest(CGPoint(x: 100, y: 96)))?.0 == "b")
        #expect(s.hitTest(CGPoint(x: 40, y: 96)) == .lane(.text, 600_000_000))
    }
}
