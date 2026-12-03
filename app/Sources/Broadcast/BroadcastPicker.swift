import ReplayKit
import SwiftUI
import UIKit

/// iOS starts and stops a screen recording only from its own broadcast sheet, opened by
/// `RPSystemBroadcastPickerView` (ADR-058). The picker sits invisibly in the Record screen and
/// `BroadcastPickerHandle.open()` presses its button, so the screen's own Record and Stop
/// buttons (with their own labels and sizes) open the sheet.
final class BroadcastPickerHandle {
    fileprivate weak var picker: RPSystemBroadcastPickerView?

    /// Opens the system sheet: "Start Broadcast", or "Stop Broadcast" while one runs. Returns
    /// false when the picker is not on screen (the simulator has no broadcast sheet).
    @discardableResult
    func open() -> Bool {
        guard let picker, let button = Self.button(in: picker) else { return false }
        button.sendActions(for: .touchUpInside)
        return true
    }

    private static func button(in view: UIView) -> UIButton? {
        if let b = view as? UIButton { return b }
        for v in view.subviews {
            if let b = button(in: v) { return b }
        }
        return nil
    }
}

struct BroadcastPicker: UIViewRepresentable {
    let handle: BroadcastPickerHandle

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let v = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        v.preferredExtension = BroadcastShared.extensionBundleID
        v.showsMicrophoneButton = true
        v.isAccessibilityElement = false
        v.accessibilityElementsHidden = true
        handle.picker = v
        return v
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {
        handle.picker = uiView
    }
}
