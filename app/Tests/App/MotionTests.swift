import SwiftUI
import Testing

@testable import SimpleCapture

/// docs/PLAN.md M8.4: with Reduce Motion on, the app's decorative animations are dropped.
@Suite struct MotionTests {
    @Test func reduceMotionDropsTheAnimation() {
        #expect(Motion.animation(.spring(duration: 0.3), reduce: true) == nil)
        #expect(Motion.animation(.spring(duration: 0.3), reduce: false) == .spring(duration: 0.3))
    }

    @Test func reduceMotionReplacesSymbolsAtOnce() {
        #expect(Motion.symbolTransition(reduce: true) == .identity)
        #expect(Motion.symbolTransition(reduce: false) != .identity)
    }
}
