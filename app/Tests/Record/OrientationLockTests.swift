import Testing
import UIKit

@testable import SimpleCapture

@MainActor
final class FakeOrientationTarget: OrientationTarget {
    var currentOrientation: UIInterfaceOrientation = .landscapeRight
    private(set) var applied: [UIInterfaceOrientationMask?] = []

    func apply(_ mask: UIInterfaceOrientationMask?) { applied.append(mask) }
}

@MainActor
@Suite struct OrientationLockTests {
    @Test func locksToTheCurrentOrientationUntilUnlocked() {
        let target = FakeOrientationTarget()
        let lock = OrientationLock(target: target)
        #expect(!lock.isLocked)
        #expect(lock.supportedOrientations(default: .all) == .all)

        lock.lock()
        #expect(lock.isLocked)
        #expect(lock.lockedMask == .landscapeRight)
        #expect(lock.supportedOrientations(default: .all) == .landscapeRight)
        #expect(target.applied == [.landscapeRight])

        target.currentOrientation = .portrait
        lock.lock()
        #expect(lock.lockedMask == .landscapeRight, "a second lock keeps the first")
        #expect(target.applied.count == 1)

        lock.unlock()
        #expect(!lock.isLocked)
        #expect(lock.supportedOrientations(default: .allButUpsideDown) == .allButUpsideDown)
        #expect(target.applied == [.landscapeRight, nil], "unlocking asks the system to re-read")
        lock.unlock()
        #expect(target.applied.count == 2, "unlocking twice does nothing")
    }

    @Test func eachOrientationLocksToItself() {
        #expect(OrientationLock.mask(for: .portrait) == .portrait)
        #expect(OrientationLock.mask(for: .portraitUpsideDown) == .portraitUpsideDown)
        #expect(OrientationLock.mask(for: .landscapeLeft) == .landscapeLeft)
        #expect(OrientationLock.mask(for: .landscapeRight) == .landscapeRight)
        #expect(OrientationLock.mask(for: .unknown) == .portrait)
    }

    @Test func theUnlockedMaskComesFromInfoPlist() {
        #expect(
            OrientationLock.mask(names: [
                "UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft",
            ])
                == [.portrait, .landscapeLeft])
        #expect(OrientationLock.mask(names: []) == .allButUpsideDown)
        let expected: UIInterfaceOrientationMask =
            UIDevice.current.userInterfaceIdiom == .pad ? .all : [.portrait, .landscapeLeft, .landscapeRight]
        #expect(OrientationLock.infoPlistMask() == expected, "app/project.yml's orientations for this device")
    }

    @Test func theAppDelegateReturnsTheLock() {
        let delegate = OrientationLockAppDelegate()
        let unlocked = delegate.application(.shared, supportedInterfaceOrientationsFor: nil)
        #expect(unlocked == OrientationLock.infoPlistMask())
    }
}
