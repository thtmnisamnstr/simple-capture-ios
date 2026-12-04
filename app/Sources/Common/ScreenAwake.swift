import UIKit

/// Keeps the screen awake while anything needs it. Recording, exporting, copying and the device
/// link each hold it under their own name, so one finishing never lets the screen sleep while
/// another is still running.
@MainActor final class ScreenAwake {
    static let shared = ScreenAwake()

    private(set) var holders: Set<String> = []
    var apply: @MainActor (Bool) -> Void = { UIApplication.shared.isIdleTimerDisabled = $0 }

    func set(_ holder: String, _ on: Bool) {
        if on { holders.insert(holder) } else { holders.remove(holder) }
        apply(!holders.isEmpty)
    }
}
