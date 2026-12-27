import SwiftUI
import UIKit

/// Which key is down on a hardware keyboard, so a command can tell a new press from UIKit's repeat
/// of the same one. UIKit starts repeating 0.4 s after a key goes down unless it has seen the key
/// come up, so when the app is busy that long (a panel opening), a tap repeats as a hold would.
nonisolated struct KeyPresses {
    private var down: UIKeyboardHIDUsage?
    private var acted = false
    /// How many it has seen, for UI tests.
    private(set) var seen = 0

    mutating func began(_ key: UIKeyboardHIDUsage) {
        guard !Self.modifiers.contains(key) else { return }
        down = key
        acted = false
        seen += 1
    }

    mutating func ended(_ key: UIKeyboardHIDUsage) {
        if down == key { down = nil }
    }

    /// True the first time it is asked during a press, and always with no key down (a menu item
    /// that was tapped).
    mutating func isNewPress() -> Bool {
        guard down != nil else { return true }
        defer { acted = true }
        return !acted
    }

    private static let modifiers: Set<UIKeyboardHIDUsage> = [
        .keyboardLeftGUI, .keyboardRightGUI, .keyboardLeftShift, .keyboardRightShift,
        .keyboardLeftAlt, .keyboardRightAlt, .keyboardLeftControl, .keyboardRightControl,
        .keyboardCapsLock,
    ]
}

/// Watches the window's key presses without taking part in them.
struct KeyPressWatcher: UIViewRepresentable {
    func makeUIView(context: Context) -> WatcherView {
        let v = WatcherView()
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ view: WatcherView, context: Context) {}

    final class WatcherView: UIView {
        private let recognizer = Recognizer()

        override func willMove(toWindow new: UIWindow?) {
            super.willMove(toWindow: new)
            recognizer.view?.removeGestureRecognizer(recognizer)
            new?.addGestureRecognizer(recognizer)
            EditorKeyRouting.presses = KeyPresses()
        }
    }

    private final class Recognizer: UIGestureRecognizer {
        init() {
            super.init(target: nil, action: nil)
            allowedTouchTypes = []
            // UIKit gives a key's press the type 2000 + its HID usage; the default allows none.
            allowedPressTypes = (0...UIKeyboardHIDUsage.keyboardRightGUI.rawValue).map {
                NSNumber(value: 2000 + $0)
            }
            cancelsTouchesInView = false
            delaysTouchesEnded = false
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            for k in presses.compactMap(\.key) { EditorKeyRouting.presses.began(k.keyCode) }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            for k in presses.compactMap(\.key) { EditorKeyRouting.presses.ended(k.keyCode) }
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            pressesEnded(presses, with: event)
        }
    }
}
