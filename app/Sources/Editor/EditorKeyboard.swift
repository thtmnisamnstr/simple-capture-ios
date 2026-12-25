import SwiftUI
import UIKit

// MARK: - Hardware keyboard (docs/PLAN.md M8.2, D.8 keyboard paragraph)
//
// The editor's keys mirror the desktop key handler (engine/ui/src/routes/Editor.svelte
// `onkeydown`). They are menu commands (`EditorCommands`, installed on the app's scene), so they
// show in the iPadOS menu bar and in the list that appears while ⌘ is held. The open editor
// publishes an `EditorKeyTarget` as a focused scene value; with no editor (or with a sheet or
// alert over it) the editor commands are disabled and ⌘Z, ⌘C, ⌘X, ⌘V and ⌘A go to whatever has
// focus, as the system's own Edit menu would. While a text field is being typed in, keys go to
// the field, as on the desktop (`typing(e)`).

/// Every editor key, in menu order. `title` is the menu and ⌘-hold name.
nonisolated enum EditorKey: String, CaseIterable, Identifiable {
    case undo, redo
    case cut, copy, paste, duplicate, selectAll
    case playPause, shuttleBack, shuttleStop, shuttleForward
    case frameBack, frameForward, secondBack, secondForward, previousCut, nextCut, previousMarker, nextMarker
    case start, end
    case split, hold, delete, markIn, markOut, clear
    case addText, addBlur, addZoom, draw, addMarker
    case zoomIn, zoomOut, snapping
    case saveFrame, export

    var id: String { rawValue }

    var title: String {
        switch self {
        case .undo: "Undo"
        case .redo: "Redo"
        case .cut: "Cut"
        case .copy: "Copy"
        case .paste: "Paste"
        case .duplicate: "Duplicate"
        case .selectAll: "Select All"
        case .playPause: "Play or Pause"
        case .shuttleBack: "Play Backward"
        case .shuttleStop: "Stop"
        case .shuttleForward: "Play Forward"
        case .frameBack: "Back One Frame"
        case .frameForward: "Forward One Frame"
        case .secondBack: "Back One Second"
        case .secondForward: "Forward One Second"
        case .previousCut: "Previous Cut"
        case .nextCut: "Next Cut"
        case .previousMarker: "Previous Marker"
        case .nextMarker: "Next Marker"
        case .start: "Go to Start"
        case .end: "Go to End"
        case .split: "Split at Playhead"
        case .hold: "Hold Frame"
        case .delete: "Delete"
        case .markIn: "Mark In"
        case .markOut: "Mark Out"
        case .clear: "Clear Selection"
        case .addText: "Add Text"
        case .addBlur: "Add Blur Box"
        case .addZoom: "Add Zoom"
        case .draw: "Draw on the Screen"
        case .addMarker: "Add Marker"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .snapping: "Snapping"
        case .saveFrame: "Save Frame"
        case .export: "Export…"
        }
    }

    var key: KeyEquivalent {
        switch self {
        case .undo, .redo: "z"
        case .cut: "x"
        case .copy: "c"
        case .paste: "v"
        case .duplicate: "d"
        case .selectAll: "a"
        case .playPause: .space
        case .shuttleBack: "j"
        case .shuttleStop: "k"
        case .shuttleForward: "l"
        case .frameBack, .secondBack: .leftArrow
        case .frameForward, .secondForward: .rightArrow
        case .previousCut: .upArrow
        case .nextCut: .downArrow
        case .previousMarker: ";"
        case .nextMarker: "'"
        case .start: .home
        case .end: .end
        case .split: "s"
        case .hold: "h"
        case .delete: .delete
        case .markIn: "i"
        case .markOut: "o"
        case .clear: .escape
        case .addText: "t"
        case .addBlur: "b"
        case .addZoom: "z"
        case .draw: "d"
        case .addMarker: "m"
        case .zoomIn: "="
        case .zoomOut: "-"
        case .snapping: "n"
        case .saveFrame: "f"
        case .export: "e"
        }
    }

    /// More keys for the same command, with no menu item of their own (`EditorAlternateKeys`):
    /// Forward Delete deletes too, as the desktop's `Delete` and `Backspace` both do.
    var alternateKeys: [KeyEquivalent] {
        switch self {
        case .delete: [.deleteForward]
        default: []
        }
    }

    var modifiers: EventModifiers {
        switch self {
        case .undo, .cut, .copy, .paste, .duplicate, .selectAll, .zoomIn, .zoomOut, .export: .command
        case .redo: [.command, .shift]
        case .secondBack, .secondForward: .shift
        default: []
        }
    }

    /// The keys as people read them, for the shortcut table ("⇧⌘Z", "Space", "←").
    var keysLabel: String {
        var out = ""
        if modifiers.contains(.shift) { out += "⇧" }
        if modifiers.contains(.command) { out += "⌘" }
        let name: String =
            switch key {
            case .space: "Space"
            case .leftArrow: "←"
            case .rightArrow: "→"
            case .upArrow: "↑"
            case .downArrow: "↓"
            case .home: "Home"
            case .end: "End"
            case .delete: "Delete"
            case .escape: "Esc"
            default: String(key.character).uppercased()
            }
        return out + name
    }

    /// Keys that also act for a focused text field, so they pass to it instead while typing.
    var passesToTextField: Bool {
        switch self {
        case .undo, .redo, .cut, .copy, .paste, .selectAll: true
        default: false
        }
    }
}

/// The pure parts of the desktop key handler, unit-tested against its rules.
nonisolated enum EditorKeys {
    /// J/K/L (desktop `shuttle`): L plays, again for 2× and 4×; J the same backward; K stops.
    /// Returns the next rate; 1 means ordinary playback.
    static func shuttleRate(current: Int, playing: Bool, dir: Int) -> Int {
        let cur = current != 0 ? current : (playing ? 1 : 0)
        if dir == 0 { return 0 }
        if cur.signum() == dir { return min(abs(cur) * 2, 4) * dir }
        return dir
    }

    /// The playhead `frames` frames away (desktop `stepFrames`).
    static func frameStep(playheadNs: Int64, frames: Int, fps: Int) -> Int64 {
        playheadNs + Int64(frames) * 1_000_000_000 / Int64(max(fps, 1))
    }

    /// The next (`dir` 1) or previous (-1) cut from the playhead (desktop `jumpCut`): clip
    /// starts and the end; a cut within half a frame of the playhead does not count.
    static func jumpCut(starts: [Int64], durationNs: Int64, playheadNs: Int64, fps: Int, dir: Int) -> Int64? {
        let cuts = starts + [durationNs]
        let eps = 1_000_000_000 / Int64(max(fps, 1)) / 2
        return dir > 0
            ? cuts.first { $0 > playheadNs + eps }
            : cuts.reversed().first { $0 < playheadNs - eps }
    }

    /// A copied text item pasted at the playhead with a new id (desktop `pasteText`).
    static func pasteText(_ src: TextItem, id: String, playheadNs: Int64) -> TextItem {
        var item = src
        item.id = id
        item.start_tl_ns = playheadNs
        item.end_tl_ns = playheadNs + (src.end_tl_ns - src.start_tl_ns)
        return item
    }

    /// What Delete removes (desktop `Delete`/`Backspace`): a selected blur box, zoom, drawing or
    /// text item when no clip or range is selected, else the clips or range.
    enum DeleteTarget: Equatable {
        case item(TimelineItemRef)
        case selection
    }

    static func deleteTarget(selection: Set<TimelineItemRef>, range: TimelineRange?) -> DeleteTarget {
        let noClips = EditorEdits.clipIDs(selection).isEmpty && (range.map { $0.startNs == $0.endNs } ?? true)
        for kind in [TimelineItemKind.blur, .zoom, .draw, .voice, .text] {
            if noClips, let i = selection.first(where: { $0.kind == kind }) { return .item(i) }
        }
        return .selection
    }
}

// MARK: - Editor actions behind the keys

extension EditorModel {
    /// J, K or L (`dir` -1, 0, 1), as the desktop `shuttle`: backward and fast-forward move the
    /// playhead every 66 ms by the time that passed times the rate.
    func shuttle(_ dir: Int) async {
        let next = EditorKeys.shuttleRate(current: shuttleRate, playing: playing, dir: dir)
        shuttleTask?.cancel()
        shuttleTask = nil
        if next == 1 {
            shuttleRate = 0
            if !playing { await play() }
            return
        }
        if playing { await pause() }
        shuttleRate = next
        if next == 0 {
            seek(playheadNs, done: true)
            return
        }
        shuttleTask = Task { [weak self] in
            let clock = ContinuousClock()
            var last = clock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(66))
                guard let self, !Task.isCancelled else { return }
                let now = clock.now
                let dt = now - last
                last = now
                let dtNs = dt.components.seconds * 1_000_000_000 + dt.components.attoseconds / 1_000_000_000
                let t = self.playheadNs + dtNs * Int64(next)
                if t <= 0 || t >= self.durationNs {
                    self.seek(t, done: true)
                    self.stopShuttle()
                    return
                }
                self.seek(t, done: false)
            }
        }
    }

    func stopShuttle() {
        shuttleTask?.cancel()
        shuttleTask = nil
        shuttleRate = 0
    }

    /// Arrow keys (desktop `stepFrames`): pauses, then moves by whole frames.
    func stepFrames(_ n: Int) async {
        stopShuttle()
        if playing { await pause() }
        seek(EditorKeys.frameStep(playheadNs: playheadNs, frames: n, fps: fps), done: true)
    }

    /// ⇧ arrow keys: one second.
    func stepSeconds(_ n: Int) {
        stopShuttle()
        seek(playheadNs + Int64(n) * 1_000_000_000, done: true)
    }

    /// ↑ and ↓ (desktop `jumpCut`).
    func jumpCut(_ dir: Int) {
        guard let doc else { return }
        let starts = TimelineMath.starts(EditorTimelineMapping.clips(doc.edl))
        if let t = EditorKeys.jumpCut(
            starts: starts, durationNs: durationNs, playheadNs: playheadNs, fps: fps, dir: dir)
        {
            stopShuttle()
            seek(t, done: true)
        }
    }

    var selectedText: TextItem? { TextEdits.selected(selection, in: doc) }

    /// ⌘C: the selected text item, else the clips or range (desktop order).
    func copyKey() async {
        if let t = selectedText {
            textClipboard = t
            show(notice: "Copied")
        } else {
            await copy()
        }
    }

    /// ⌘X: the selected text item (copied, then deleted), else the clips or range.
    func cutKey() async {
        if let t = selectedText {
            textClipboard = t
            selection = []
            await send(TextEdits.delete(t.id))
            show(notice: "Cut")
        } else {
            await cut()
        }
    }

    /// ⌘V: copied text when no clip or range is selected, else the clip clipboard.
    func pasteKey() async {
        let noTarget = EditorEdits.target(selection: selection, range: range) == nil
        if let src = textClipboard, noTarget {
            let item = EditorKeys.pasteText(src, id: TextEdits.newID(), playheadNs: playheadNs)
            if await send(TextEdits.upsert(item)) { selection = [.text(item.id)] }
        } else {
            await paste()
        }
    }

    /// ⌘D: the selected text item right after itself, else the selected clips.
    func duplicateKey() async {
        if let t = selectedText {
            let (op, copy) = TextEdits.duplicate(t, id: TextEdits.newID())
            if await send(op) { selection = [.text(copy.id)] }
        } else {
            await duplicate()
        }
    }

    /// Delete and Backspace.
    func deleteKey() async {
        switch EditorKeys.deleteTarget(selection: selection, range: range) {
        case .item(let ref):
            selection = []
            if let op = EditorEdits.delete(ref) { await send(op) }
        case .selection:
            await deleteSelection()
        }
    }
}

// MARK: - The focused editor and the menu commands

/// What the open editor offers the menu commands.
struct EditorKeyTarget {
    let model: EditorModel
    var openTool: (EditorTool) -> Void
    var export: () -> Void

    func perform(_ key: EditorKey) {
        let m = model
        guard m.phase == .ready else { return }
        if key == .export {
            export()
            return
        }
        Task {
            switch key {
            case .undo: await m.undo()
            case .redo: await m.redo()
            case .cut: await m.cutKey()
            case .copy: await m.copyKey()
            case .paste: await m.pasteKey()
            case .duplicate: await m.duplicateKey()
            case .selectAll: m.selectAll()
            case .playPause:
                m.stopShuttle()
                await m.togglePlay()
            case .shuttleBack: await m.shuttle(-1)
            case .shuttleStop: await m.shuttle(0)
            case .shuttleForward: await m.shuttle(1)
            case .frameBack: await m.stepFrames(-1)
            case .frameForward: await m.stepFrames(1)
            case .secondBack: m.stepSeconds(-1)
            case .secondForward: m.stepSeconds(1)
            case .previousCut: m.jumpCut(-1)
            case .nextCut: m.jumpCut(1)
            case .start:
                m.stopShuttle()
                m.seek(0, done: true)
            case .end:
                m.stopShuttle()
                m.seek(m.durationNs, done: true)
            case .previousMarker: m.jumpMarker(-1)
            case .nextMarker: m.jumpMarker(1)
            case .split: await m.split()
            case .hold: await m.hold()
            case .delete: await m.deleteKey()
            case .markIn: m.markIn()
            case .markOut: m.markOut()
            case .clear:
                m.clearSelection()
                PreviewEditSession.of(m).editingTextID = nil
                PreviewEditSession.of(m).drawing = nil
            case .addText:
                TextPanel.add(model: m, session: .of(m))
                openTool(.text)
            case .addBlur:
                BlurPanel.add(model: m, session: .of(m), rect: BlurEdits.defaultRect)
                openTool(.blur)
            case .addZoom:
                ZoomPanel.add(model: m)
                openTool(.zoom)
            case .draw:
                openTool(.draw)
                PreviewEditSession.of(m).toggleDrawing(model: m)
            case .addMarker:
                if await m.addMarker() != nil { openTool(.markers) }
            case .saveFrame: await m.saveFrame()
            case .zoomIn:
                m.zoom(by: 1.4)
            case .zoomOut:
                m.zoom(by: 1 / 1.4)
            case .snapping: m.snapping.toggle()
            case .export: break
            }
        }
    }
}

extension FocusedValues {
    /// The editor the keyboard commands act on; nil with no editor, or with a sheet or alert
    /// over it.
    @Entry var editorKeys: EditorKeyTarget?
}

/// The keyboard commands, installed once on the app's scene (`SimpleCaptureApp`).
struct EditorCommands: Commands {
    @FocusedValue(\.editorKeys) private var target

    var body: some Commands {
        let _ = EditorKeyRouting.focused = target
        CommandGroup(replacing: .undoRedo) {
            item(.undo)
            item(.redo)
        }
        CommandGroup(replacing: .pasteboard) {
            item(.cut)
            item(.copy)
            item(.paste)
            item(.duplicate)
            item(.selectAll)
        }
        CommandMenu("Playback") {
            item(.playPause)
            Divider()
            item(.shuttleBack)
            item(.shuttleStop)
            item(.shuttleForward)
            Divider()
            item(.frameBack)
            item(.frameForward)
            item(.secondBack)
            item(.secondForward)
            item(.previousCut)
            item(.nextCut)
            item(.previousMarker)
            item(.nextMarker)
            item(.start)
            item(.end)
        }
        CommandMenu("Timeline") {
            item(.split)
            item(.delete)
            Divider()
            item(.markIn)
            item(.markOut)
            item(.clear)
            Divider()
            item(.addText)
            item(.addBlur)
            item(.addZoom)
            item(.draw)
            item(.addMarker)
            Divider()
            item(.zoomIn)
            item(.zoomOut)
            item(.snapping)
            Divider()
            item(.saveFrame)
            item(.export)
        }
    }

    private func item(_ key: EditorKey) -> some View {
        Button(key.title) { EditorKeyRouting.run(key, target: target) }
            .keyboardShortcut(key.key, modifiers: key.modifiers)
            .disabled(target == nil && !key.passesToTextField)
    }
}

/// Where every editor key goes, from a menu command or an alternate key.
enum EditorKeyRouting {
    /// The editor the menu commands act on, as they last saw it: nil with no editor, or with a
    /// sheet or alert over it. The alternate keys act on the same one.
    static var focused: EditorKeyTarget?

    static func run(_ key: EditorKey, target: EditorKeyTarget?) {
        let typing = FirstResponder.isTextInput
        if key.passesToTextField, typing || target == nil {
            FirstResponder.forward(key)
            return
        }
        guard !typing else { return }
        target?.perform(key)
    }
}

/// The alternate keys (`EditorKey.alternateKeys`), in the open editor: a keyboard shortcut on a
/// button that cannot be seen, touched or read by VoiceOver, so the key works without a second
/// menu item. The menu bar shows only `EditorCommands`.
struct EditorAlternateKeys: View {
    var body: some View {
        ZStack {
            ForEach(EditorAlternateKeys.bindings, id: \.id) { b in
                Button(b.key.title) { EditorKeyRouting.run(b.key, target: EditorKeyRouting.focused) }
                    .keyboardShortcut(b.shortcut, modifiers: b.key.modifiers)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    nonisolated struct Alternate {
        let key: EditorKey
        let shortcut: KeyEquivalent
        var id: String { "\(key.rawValue)-\(shortcut.character)" }
    }

    nonisolated static var bindings: [Alternate] {
        EditorKey.allCases.flatMap { key in key.alternateKeys.map { Alternate(key: key, shortcut: $0) } }
    }
}

/// The first responder, found the UIKit way (an action sent to nil reaches it first), so the
/// commands can tell when a text field has focus and pass the standard edit keys on to it.
enum FirstResponder {
    private static weak var found: UIResponder?

    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(
            #selector(UIResponder.sc_captureFirstResponder), to: nil, from: nil, for: nil)
        return found
    }

    static var isTextInput: Bool { current is UITextInput }

    fileprivate static func capture(_ r: UIResponder) { found = r }

    /// The system's own handling of an edit key: the standard action up the responder chain,
    /// or the focused responder's undo manager.
    static func forward(_ key: EditorKey) {
        let app = UIApplication.shared
        switch key {
        case .undo: current?.undoManager?.undo()
        case .redo: current?.undoManager?.redo()
        case .cut:
            app.sendAction(#selector(UIResponderStandardEditActions.cut(_:)), to: nil, from: nil, for: nil)
        case .copy:
            app.sendAction(#selector(UIResponderStandardEditActions.copy(_:)), to: nil, from: nil, for: nil)
        case .paste:
            app.sendAction(#selector(UIResponderStandardEditActions.paste(_:)), to: nil, from: nil, for: nil)
        case .selectAll:
            app.sendAction(
                #selector(UIResponderStandardEditActions.selectAll(_:)), to: nil, from: nil, for: nil)
        default: break
        }
    }
}

extension UIResponder {
    @objc fileprivate func sc_captureFirstResponder() {
        FirstResponder.capture(self)
    }
}
