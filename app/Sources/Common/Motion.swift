import SwiftUI

/// Reduce Motion (docs/PLAN.md M8.4): every decorative animation in the app goes through here,
/// so with the setting on, changes happen at once.
nonisolated enum Motion {
    static func animation(_ animation: Animation, reduce: Bool) -> Animation? {
        reduce ? nil : animation
    }

    static func symbolTransition(reduce: Bool) -> ContentTransition {
        reduce ? .identity : .symbolEffect(.replace)
    }
}
