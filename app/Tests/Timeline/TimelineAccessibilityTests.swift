import Testing
import UIKit

@testable import SimpleCapture

private let NS = TimelineMath.ns

@MainActor
@Suite struct TimelineAccessibilityTests {
    func makeView() -> TimelineView {
        let view = TimelineView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        view.layoutStyle = .compact
        var m = TimelineModel()
        m.clips = [
            TimelineClip(id: "a", srcInRecNs: 0, srcOutRecNs: 3 * NS),
            TimelineClip(id: "b", srcInRecNs: 10 * NS, srcOutRecNs: 14 * NS, muted: true),
            TimelineClip(
                id: "c", srcInRecNs: 20 * NS, srcOutRecNs: 22 * NS, speed: TimelineSpeed(num: 2, den: 1)),
        ]
        m.text = [
            TimelineSpanItem(id: "t", ownerID: "t", startTlNs: NS, endTlNs: 2 * NS, label: "Hello\nworld")
        ]
        m.audio = [TimelineAudioLane(id: "mic", title: "Microphone", peaks: [1, 2, 3], muted: true)]
        m.selection = [.clip("b")]
        m.focusLane = .text
        m.pxPerSec = 40
        m.playheadNs = 4 * NS
        view.model = m
        view.layoutIfNeeded()
        return view
    }

    func elements(_ view: TimelineView) -> [UIAccessibilityElement] {
        (view.accessibilityElements ?? []).compactMap { $0 as? UIAccessibilityElement }
    }

    @Test func itemsAreElementsWithTimeLabels() {
        let view = makeView()
        let labels = elements(view).compactMap(\.accessibilityLabel)
        #expect(labels.contains("Clip 1, 0:00 to 0:03"))
        #expect(labels.contains("Clip 2, 0:03 to 0:07"))
        #expect(labels.contains("Clip 3, 0:07 to 0:08"))
        #expect(labels.contains("Text Hello, 0:01 to 0:02"))
        #expect(labels.contains("Microphone sound"))
        #expect(view.isAccessibilityElement == false)
    }

    @Test func selectionAndBadgesDoNotRelyOnColour() throws {
        let view = makeView()
        let els = elements(view)
        let b = try #require(els.first { $0.accessibilityLabel?.hasPrefix("Clip 2") == true })
        #expect(b.accessibilityTraits.contains(.selected))
        #expect(b.accessibilityValue == "Muted")
        let c = try #require(els.first { $0.accessibilityLabel?.hasPrefix("Clip 3") == true })
        #expect(!c.accessibilityTraits.contains(.selected))
        #expect(c.accessibilityValue == "Speed 2×")
        let mic = try #require(els.first { $0.accessibilityLabel == "Microphone sound" })
        #expect(mic.accessibilityValue == "Muted")
    }

    @Test func playheadIsAdjustable() throws {
        let view = makeView()
        var sought: [Int64] = []
        view.actions.seek = { t, _ in sought.append(t) }
        let head = try #require(elements(view).first { $0.accessibilityLabel == "Playhead" })
        #expect(head.accessibilityTraits.contains(.adjustable))
        #expect(head.accessibilityValue == "0:04.0 of 0:08.0")
        head.accessibilityIncrement()
        head.accessibilityDecrement()
        // At 40 points per second the ruler step is two seconds.
        #expect(sought == [6 * NS, 2 * NS])
    }

    @Test func activatingAnItemSelectsIt() throws {
        let view = makeView()
        var selected: [TimelineItemRef?] = []
        view.actions.select = { ref, _ in selected.append(ref) }
        let a = try #require(elements(view).first { $0.accessibilityLabel?.hasPrefix("Clip 1") == true })
        #expect(a.accessibilityActivate())
        #expect(selected == [.clip("a")])
    }

    @Test func clipsOfferMoveActions() throws {
        let view = makeView()
        var moves: [(String, Int)] = []
        view.actions.move = { ref, to in moves.append((ref.id, to)) }
        let b = try #require(elements(view).first { $0.accessibilityLabel?.hasPrefix("Clip 2") == true })
        let names = (b.accessibilityCustomActions ?? []).map(\.name)
        #expect(names.contains("Move earlier"))
        #expect(names.contains("Move later"))
        #expect(names.contains("Trim start to playhead"))
        let later = try #require(b.accessibilityCustomActions?.first { $0.name == "Move later" })
        _ = later.actionHandler?(later)
        #expect(moves.count == 1 && moves[0] == ("b", 2))
    }

    @Test func onlyVisibleItemsAreExposed() {
        let view = makeView()
        var m = view.model
        m.clips = (0..<500).map {
            TimelineClip(id: "c\($0)", srcInRecNs: Int64($0) * NS, srcOutRecNs: Int64($0 + 1) * NS)
        }
        m.text = []
        m.selection = []
        m.playheadNs = 0
        view.model = m
        let clipLabels = elements(view).compactMap(\.accessibilityLabel).filter { $0.hasPrefix("Clip") }
        #expect(clipLabels.count == 10)
        #expect(clipLabels.first == "Clip 1, 0:00 to 0:01")
    }

    @Test func viewAdoptsTheModelZoomAndReportsFit() {
        let view = makeView()
        var zooms: [Double] = []
        view.actions.zoomChanged = { zooms.append($0) }
        var m = view.model
        m.pxPerSec = 100
        view.model = m
        #expect(view.pxPerSec == 100)
        #expect(zooms.isEmpty)
        view.fitZoom()
        // 400 points less 40 of padding over 8 seconds.
        #expect(zooms == [45])
        #expect(Double(view.intrinsicContentSize.height) == view.geometry.totalHeight)
    }
}
