import Foundation
import SwiftUI
import Testing

@testable import SimpleCapture

private let NS: Int64 = 1_000_000_000

/// The editor's keys follow the desktop key handler (engine/ui/src/routes/Editor.svelte
/// `onkeydown`, `shuttle`, `stepFrames`, `jumpCut`, `pasteText`), and the layout rules of M8.1.
@Suite struct EditorKeyboardTests {
    @Test func everyDesktopKeyIsBoundOnce() {
        let bound = EditorKey.allCases.map(\.keysLabel)
        #expect(Set(bound).count == bound.count, "\(bound)")
        let desktop = [
            "Space", "J", "K", "L", "←", "→", "⇧←", "⇧→", "↑", "↓", "S", "I", "O", "Delete", "T", "B", "N",
            "Esc", "Home", "End", "⌘Z", "⇧⌘Z", "⌘C", "⌘X", "⌘V", "⌘D", "⌘A", "⌘E", "⌘=", "⌘-",
            // Recording markers (desktop ADR-085).
            ";", "'",
            // Zooms and drawings (desktop ADR-099, ADR-100).
            "Z", "D",
            // Hold a frame (desktop ADR-105).
            "H",
            // Add a marker, save a frame (desktop ADR-111, ADR-112).
            "M", "F",
            // Add a picture (desktop ADR-121), text to speech (desktop ADR-135).
            "P", "R",
        ]
        for key in desktop { #expect(bound.contains(key), "\(key) is not bound") }
        #expect(bound.count == desktop.count)
    }

    @Test func everyKeyIsInTheMenusOnce() {
        let shown =
            EditorCommands.undo + EditorCommands.edit
            + (EditorCommands.playback + EditorCommands.timeline).flatMap { $0 }
        #expect(shown.count == EditorKey.allCases.count)
        #expect(Set(shown) == Set(EditorKey.allCases))
    }

    /// The desktop deletes on both `Delete` and `Backspace`: Forward Delete is an alternate key
    /// for the one Delete command, not a second menu item.
    @Test func forwardDeleteIsAnAlternateForDelete() {
        let alternates = EditorAlternateKeys.bindings
        #expect(alternates.map(\.key) == [.delete])
        #expect(alternates.map(\.shortcut.character) == [KeyEquivalent.deleteForward.character])
        #expect(EditorKey.delete.key.character == KeyEquivalent.delete.character)
        // No alternate takes a key another command is bound to.
        for a in alternates {
            for k in EditorKey.allCases {
                #expect(
                    !(k.key.character == a.shortcut.character && k.modifiers == a.key.modifiers),
                    "\(a.id) clashes with \(k.rawValue)")
            }
        }
        // The menu still has one Delete.
        #expect(EditorKey.allCases.filter { $0.title == "Delete" } == [.delete])
    }

    @Test func aHeldKeyIsOnePress() {
        var p = KeyPresses()
        func expect(_ new: Bool, _ why: Comment) {
            let got = p.isNewPress()
            #expect(got == new, why)
        }
        expect(true, "a menu item tapped with no key down")
        expect(true, "and tapped again")
        p.began(.keyboardLeftGUI)
        p.began(.keyboardV)
        expect(true, "the press")
        expect(false, "UIKit's repeat")
        p.ended(.keyboardV)
        p.began(.keyboardV)
        expect(true, "⌘ stayed down, V was pressed again")
        p.ended(.keyboardLeftGUI)
        expect(false, "V is still down")
        p.began(.keyboardD)
        p.ended(.keyboardV)
        expect(true, "the next key went down before the last came up")
    }

    @Test func onlyMovingAndZoomingRepeat() {
        let repeating = Set(EditorKey.allCases.filter(\.repeats))
        let moving: Set<EditorKey> = [
            .frameBack, .frameForward, .secondBack, .secondForward, .previousCut, .nextCut,
            .previousMarker, .nextMarker, .zoomIn, .zoomOut,
        ]
        #expect(repeating == moving)
    }

    /// Desktop `markerJump`: the next marker more than `eps` after the playhead, or the previous
    /// one more than `eps` before it.
    @Test func markerJumpSkipsTheMarkerUnderThePlayhead() {
        let m: [Int64] = [1 * NS, 3 * NS, 5 * NS]
        #expect(EditorModel.markerJump(m, from: 3 * NS, dir: 1, eps: 10) == 5 * NS)
        #expect(EditorModel.markerJump(m, from: 3 * NS + 5, dir: -1, eps: 10) == 1 * NS)
        #expect(EditorModel.markerJump(m, from: 6 * NS, dir: 1, eps: 10) == nil)
        #expect(EditorModel.markerJump([], from: 0, dir: -1, eps: 10) == nil)
    }

    @Test func onlyTheStandardEditKeysPassToATextField() {
        let passing = EditorKey.allCases.filter(\.passesToTextField).map(\.keysLabel)
        #expect(passing == ["⌘Z", "⇧⌘Z", "⌘X", "⌘C", "⌘V", "⌘A"])
    }

    @Test func shuttleFollowsTheDesktop() {
        // L plays; L again 2×, then 4×, and no faster.
        #expect(EditorKeys.shuttleRate(current: 0, playing: false, dir: 1) == 1)
        #expect(EditorKeys.shuttleRate(current: 0, playing: true, dir: 1) == 2)
        #expect(EditorKeys.shuttleRate(current: 2, playing: false, dir: 1) == 4)
        #expect(EditorKeys.shuttleRate(current: 4, playing: false, dir: 1) == 4)
        // J the same backward; J while playing forward starts backward at 1×.
        #expect(EditorKeys.shuttleRate(current: 0, playing: false, dir: -1) == -1)
        #expect(EditorKeys.shuttleRate(current: -1, playing: false, dir: -1) == -2)
        #expect(EditorKeys.shuttleRate(current: -2, playing: false, dir: -1) == -4)
        #expect(EditorKeys.shuttleRate(current: 0, playing: true, dir: -1) == -1)
        // L while going backward plays forward; K stops.
        #expect(EditorKeys.shuttleRate(current: -4, playing: false, dir: 1) == 1)
        #expect(EditorKeys.shuttleRate(current: 4, playing: false, dir: 0) == 0)
    }

    @Test func arrowsStepWholeFrames() {
        #expect(EditorKeys.frameStep(playheadNs: NS, frames: 1, fps: 30) == NS + 33_333_333)
        #expect(EditorKeys.frameStep(playheadNs: NS, frames: -1, fps: 60) == NS - 16_666_666)
    }

    @Test func upAndDownJumpBetweenCuts() {
        let starts: [Int64] = [0, 2 * NS, 4 * NS]
        func jump(_ at: Int64, _ dir: Int) -> Int64? {
            EditorKeys.jumpCut(starts: starts, durationNs: 6 * NS, playheadNs: at, fps: 30, dir: dir)
        }
        #expect(jump(NS, 1) == 2 * NS)
        #expect(jump(NS, -1) == 0)
        // A cut within half a frame of the playhead is the one it is on, so it is skipped.
        #expect(jump(2 * NS + 10_000_000, 1) == 4 * NS)
        #expect(jump(2 * NS - 10_000_000, -1) == 0)
        #expect(jump(4 * NS, 1) == 6 * NS)
        #expect(jump(6 * NS, 1) == nil)
        #expect(jump(0, -1) == nil)
    }

    @Test func pastedTextKeepsItsLengthAndStyleAtThePlayhead() {
        let src = TextStyling.itemForAdding(id: "a", playheadNs: NS, durationNs: 6 * NS, style: nil)
        let out = EditorKeys.pasteText(src, id: "b", playheadNs: 3 * NS)
        #expect(out.id == "b")
        #expect(out.start_tl_ns == 3 * NS)
        #expect(out.end_tl_ns - out.start_tl_ns == src.end_tl_ns - src.start_tl_ns)
        #expect(out.style == src.style)
        #expect(out.content == src.content)
    }

    @Test func deleteRemovesABoxOrTextOnlyWithoutClipsOrRange() {
        #expect(EditorKeys.deleteTarget(selection: [.blur("x")], range: nil) == .item(.blur("x")))
        #expect(EditorKeys.deleteTarget(selection: [.zoom("z")], range: nil) == .item(.zoom("z")))
        #expect(EditorKeys.deleteTarget(selection: [.draw("d")], range: nil) == .item(.draw("d")))
        #expect(EditorKeys.deleteTarget(selection: [.text("t")], range: nil) == .item(.text("t")))
        #expect(EditorKeys.deleteTarget(selection: [.clip("a")], range: nil) == .selection)
        #expect(
            EditorKeys.deleteTarget(selection: [.text("t")], range: TimelineRange(startNs: 0, endNs: NS))
                == .selection)
        // An empty range does not count, as on the desktop.
        #expect(
            EditorKeys.deleteTarget(selection: [.text("t")], range: TimelineRange(startNs: NS, endNs: NS))
                == .item(.text("t")))
        #expect(EditorKeys.deleteTarget(selection: [], range: nil) == .selection)
    }

    // MARK: Layout (M8.1)

    @Test func inspectorIsAThirdOfTheEditorWithinLimits() {
        #expect(EditorLayout.inspectorWidth(editorWidth: 1000, largeText: false) == 340)
        #expect(EditorLayout.inspectorWidth(editorWidth: 700, largeText: false) == 320)
        #expect(EditorLayout.inspectorWidth(editorWidth: 1400, largeText: false) == 440)
        #expect(EditorLayout.inspectorWidth(editorWidth: 1000, largeText: true) == 450)
        #expect(EditorLayout.inspectorWidth(editorWidth: 0, largeText: false) == 320)
    }

    @Test func tallTimelineOnlyWhenItFits() {
        #expect(EditorLayout.regularTimelineStyle(tallHeight: 360, editorHeight: 1100) == .tall)
        #expect(EditorLayout.regularTimelineStyle(tallHeight: 500, editorHeight: 700) == .compact)
        #expect(EditorLayout.regularTimelineStyle(tallHeight: 500, editorHeight: 0) == .tall)
    }

    @Test func compactLayoutRisesOnlyToTheSmallDetent() {
        // At the small detent the layout rises by what the sheet covers.
        #expect(EditorLayout.sheetInset(editorMaxY: 800, sheetTop: 520, smallCover: 280, room: 400) == 280)
        // Dragged higher, it stays at the small detent's height.
        #expect(EditorLayout.sheetInset(editorMaxY: 800, sheetTop: 400, smallCover: 280, room: 400) == 280)
        // Being dismissed (lower), it follows the sheet down.
        #expect(EditorLayout.sheetInset(editorMaxY: 800, sheetTop: 700, smallCover: 280, room: 400) == 100)
        #expect(EditorLayout.sheetInset(editorMaxY: 800, sheetTop: 900, smallCover: 280, room: 400) == 0)
        // Never more than the preview can give up (largest text), and never negative.
        #expect(EditorLayout.sheetInset(editorMaxY: 800, sheetTop: 520, smallCover: 280, room: 140) == 140)
        #expect(EditorLayout.sheetInset(editorMaxY: 800, sheetTop: 520, smallCover: 280, room: -30) == 0)
    }
}
