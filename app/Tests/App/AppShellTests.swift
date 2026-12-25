import Foundation
import Testing
import UIKit

@testable import SimpleCapture

/// Records the lifecycle's engine calls in order.
final class LifecycleRecorder: LifecycleEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []

    var calls: [String] { lock.withLock { _calls } }

    private func add(_ s: String) { lock.withLock { _calls.append(s) } }

    func setActive(_ active: Bool) { add("setActive(\(active))") }
    func memoryWarning() { add("memoryWarning") }
    func audioReset() async { add("audioReset") }
}

final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.withLock { n } }
    func bump() { lock.withLock { n += 1 } }
}

@MainActor
@Suite struct AppLifecycleTests {
    /// D.6: `set_active(false)` happens synchronously inside the will-resign-active notification,
    /// before `post` returns.
    @Test func willResignActiveDeactivatesSynchronously() {
        let engine = LifecycleRecorder()
        let lifecycle = AppLifecycle(client: engine)
        let center = NotificationCenter()
        lifecycle.start(center: center)
        defer { lifecycle.stop(center: center) }
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        #expect(engine.calls == ["setActive(false)"])
        #expect(lifecycle.log.last == "inactive")
    }

    @Test func becomingActiveResumesResetsAudioAndAsksForReattach() async throws {
        let engine = LifecycleRecorder()
        let lifecycle = AppLifecycle(client: engine)
        let center = NotificationCenter()
        lifecycle.start(center: center)
        defer { lifecycle.stop(center: center) }
        let reattach = CallCounter()
        let token = NotificationCenter.default.addObserver(
            forName: .scReattachPreview, object: nil, queue: nil
        ) {
            _ in reattach.bump()
        }
        defer { NotificationCenter.default.removeObserver(token) }
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        #expect(engine.calls.first == "setActive(true)")
        #expect(reattach.value == 1)
        for _ in 0..<100 where !engine.calls.contains("audioReset") {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(engine.calls == ["setActive(true)", "audioReset"])
    }

    @Test func memoryWarningTellsTheEngineAndDropsCaches() {
        let engine = LifecycleRecorder()
        let lifecycle = AppLifecycle(client: engine)
        let center = NotificationCenter()
        lifecycle.start(center: center)
        defer { lifecycle.stop(center: center) }
        let dropped = CallCounter()
        let token = NotificationCenter.default.addObserver(
            forName: .scDropImageCaches, object: nil, queue: nil
        ) {
            _ in dropped.bump()
        }
        defer { NotificationCenter.default.removeObserver(token) }
        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        #expect(engine.calls == ["memoryWarning"])
        #expect(dropped.value == 1)
    }

    @Test func stopRemovesTheObservers() {
        let engine = LifecycleRecorder()
        let lifecycle = AppLifecycle(client: engine)
        let center = NotificationCenter()
        lifecycle.start(center: center)
        lifecycle.stop(center: center)
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        #expect(engine.calls.isEmpty)
    }

    @Test func playbackIsTheDefaultAudioMode() {
        #expect(AudioSessionCoordinator.shared.mode == .playback)
    }
}

@MainActor
@Suite struct AppRouterTests {
    @Test func oneSheetOrCoverAtATime() {
        let r = AppRouter()
        r.present(.record)
        #expect(r.cover == .record)
        r.present(.settings)
        #expect(r.sheet == .settings && r.cover == nil)
        r.present(.addYourself(projectDir: "/p/a.sc"))
        #expect(r.sheet == nil && r.cover == .addYourself(projectDir: "/p/a.sc"))
    }

    @Test func openEditorReplacesThePathAndClosesPresentations() {
        let r = AppRouter()
        r.present(.importer)
        r.openEditor("/p/a.sc")
        #expect(r.path == [.editor(projectDir: "/p/a.sc")])
        #expect(r.sheet == nil && r.cover == nil)
        r.showLibrary()
        #expect(r.path.isEmpty)
    }

    @Test func aProjectThatTookAWhileOpensOnlyWhereItWasAskedFor() {
        let r = AppRouter()
        r.arrive(dir: "/p/new.sc", over: nil, message: "Here")
        #expect(r.path == [.editor(projectDir: "/p/new.sc")])
        r.arrive(dir: "/p/copy.sc", over: "/p/new.sc", message: "Here")
        #expect(r.path == [.editor(projectDir: "/p/copy.sc")])

        r.arrive(dir: "/p/other.sc", over: "/p/new.sc", message: "Here")
        #expect(r.path == [.editor(projectDir: "/p/copy.sc")] && r.pendingArrival?.dir == "/p/other.sc")
        r.dismissPendingArrival()
        r.showLibrary()
        r.present(.record)
        r.arrive(dir: "/p/other.sc", over: nil, message: "Here")
        #expect(r.cover == .record && r.pendingArrival?.dir == "/p/other.sc")
    }

    @Test func finishingWithAProjectOpensTheEditorAndNilJustCloses() {
        let r = AppRouter()
        r.present(.record)
        r.finished(with: "/p/take.sc")
        #expect(r.cover == nil && r.path == [.editor(projectDir: "/p/take.sc")])

        r.showLibrary()
        r.present(.importer)
        r.finished(with: nil)
        #expect(r.sheet == nil && r.cover == nil && r.path.isEmpty)
    }

    /// ADR-077: Screen + Camera "right after" opens Add Yourself over the Library, so the editor
    /// opens fresh once the camera is added, and still opens on the recording when cancelled.
    @Test func aCameraArrivalOpensAddYourselfWithoutTheEditorUnderIt() {
        let r = AppRouter()
        r.arrive(dir: "/p/screen.sc", camera: .back, message: "Saved")
        #expect(r.path.isEmpty, "no editor under Add Yourself")
        #expect(r.cover == .addYourself(projectDir: "/p/screen.sc", camera: .back))
        r.finished(with: "/p/screen.sc")
        #expect(r.cover == nil && r.path == [.editor(projectDir: "/p/screen.sc")])
    }

    /// ADR-091: only finished new recordings are announced, a Screen + Camera one once its camera
    /// is settled; imports and Add Yourself on an existing project are not recordings.
    /// ADR-093: a Screen + Camera recording waits only while its camera is offered or recorded.
    @Test func aRecordingAwaitsItsCameraUntilThatIsSettled() {
        let r = AppRouter()
        var settled = 0
        r.onChange = { if !r.awaitsCamera("/p/screen.sc") { settled += 1 } }
        r.openEditor("/p/open.sc")
        r.arrive(dir: "/p/screen.sc", camera: .back, message: "Saved")
        #expect(r.awaitsCamera("/p/screen.sc") && !r.awaitsCamera("/p/open.sc"))
        settled = 0
        r.arrive(dir: "/p/airdropped.sc", camera: nil, message: "A project arrived")
        #expect(!r.awaitsCamera("/p/screen.sc") && settled > 0, "replaced by another arrival")

        r.showLibrary()
        r.arrive(dir: "/p/screen.sc", camera: .back, message: "Saved")
        #expect(r.awaitsCamera("/p/screen.sc"), "Add Yourself is open on it")
        settled = 0
        r.showLibrary()
        #expect(!r.awaitsCamera("/p/screen.sc") && settled > 0, "left without an answer")

        r.openEditor("/p/open.sc")
        r.arrive(dir: "/p/screen.sc", camera: .back, message: "Saved")
        settled = 0
        r.dismissPendingArrival()
        #expect(settled > 0)
    }

    @Test func cancellingAnArrivalsAddYourselfOpensTheRecording() {
        let r = AppRouter()
        r.arrive(dir: "/p/screen.sc", camera: .front, message: "Saved")
        r.finished(with: nil)
        #expect(r.cover == nil && r.path == [.editor(projectDir: "/p/screen.sc")])
        // Only once: a later cancelled presentation just closes.
        r.showLibrary()
        r.present(.addYourself(projectDir: "/p/screen.sc"))
        r.finished(with: nil)
        #expect(r.cover == nil && r.path.isEmpty)
    }

    @Test func aPendingCameraArrivalClosesTheOpenEditorFirst() {
        let r = AppRouter()
        r.openEditor("/p/other.sc")
        r.arrive(dir: "/p/screen.sc", camera: .front, message: "Saved")
        #expect(r.pendingArrival != nil && r.path == [.editor(projectDir: "/p/other.sc")])
        r.openPendingArrival()
        #expect(r.path.isEmpty)
        #expect(r.cover == .addYourself(projectDir: "/p/screen.sc", camera: .front))
        r.finished(with: nil)
        #expect(r.path == [.editor(projectDir: "/p/screen.sc")])
    }

    @Test func addYourselfNeverRunsOverAnOpenEditor() {
        let r = AppRouter()
        r.openEditor("/p/a.sc")
        r.present(.addYourself(projectDir: "/p/a.sc"))
        #expect(r.path.isEmpty, "the editor on the project add_tracks changes is closed")
        r.finished(with: "/p/a.sc")
        #expect(r.path == [.editor(projectDir: "/p/a.sc")], "a new editor route, opened fresh")
        // Other covers and sheets leave the editor alone.
        r.present(.export(projectDir: "/p/a.sc"))
        #expect(r.path == [.editor(projectDir: "/p/a.sc")])
    }

    @Test func anotherPresentationForgetsTheArrival() {
        let r = AppRouter()
        r.arrive(dir: "/p/screen.sc", camera: .front, message: "Saved")
        r.present(.importer)
        r.finished(with: nil)
        #expect(r.path.isEmpty && r.sheet == nil && r.cover == nil)
        r.arrive(dir: "/p/screen.sc", camera: .front, message: "Saved")
        r.projectMoved(from: "/p/screen.sc", to: "/p/renamed.sc")
        r.finished(with: nil)
        #expect(r.path == [.editor(projectDir: "/p/renamed.sc")])
    }

    /// ADR-108: nothing opens over a recording, a take in the editor or an export.
    @Test func nothingOpensOverARecordingOrATake() {
        let r = AppRouter()
        r.present(.record)
        #expect(!r.isBusy, "the Record screen alone waits for what it records")
        r.occupied = true
        #expect(r.isBusy && r.isWorking)
        r.arrive(dir: "/p/new.sc", camera: nil, message: "Saved")
        #expect(r.cover == .record && r.path.isEmpty && r.pendingArrival?.dir == "/p/new.sc")
        r.dismissPendingArrival()

        r.occupied = false
        r.openEditor("/p/a.sc")
        r.occupied = true
        r.arrive(dir: "/p/copy.sc", over: "/p/a.sc", message: "Here")
        #expect(r.path == [.editor(projectDir: "/p/a.sc")] && r.pendingArrival?.dir == "/p/copy.sc")
        r.occupied = false
        #expect(!r.isWorking)
        r.present(.export(projectDir: "/p/a.sc"))
        #expect(r.isWorking && r.isBusy)
    }

    @Test func renamesFollowPresentationsButNotTheOpenEditor() {
        let r = AppRouter()
        r.openEditor("/p/a.sc")
        r.present(.export(projectDir: "/p/a.sc"))
        r.projectMoved(from: "/p/a.sc", to: "/p/b.sc")
        #expect(r.sheet == .export(projectDir: "/p/b.sc"))
        #expect(r.path == [.editor(projectDir: "/p/a.sc")])
    }

    @Test func sheetIdsAreDistinct() {
        let ids = [
            AppRouter.Sheet.importer, .export(projectDir: "/a"), .export(projectDir: "/b"), .settings, .lab,
        ].map(\.id)
        #expect(Set(ids).count == ids.count)
    }
}

@Suite struct LaunchArgumentsTests {
    @Test func parsesEveryArgument() {
        let a = LaunchArguments.parse([
            "app", "-scScreen", "editor", "-scDemo", "1", "-scAppearance", "dark", "-scTextSize", "xxxl",
            "-scNoAnimations", "1", "-scStoreShots", "1",
        ])
        #expect(a.screen == .editor)
        #expect(a.demo)
        #expect(a.appearance == .dark)
        #expect(a.largestText)
        #expect(a.noAnimations)
        #expect(a.storeShots)
        #expect(!LaunchArguments.parse(["app"]).noAnimations)
        #expect(!LaunchArguments.parse(["app"]).storeShots)
    }

    @Test func parsesTheStoreScreenshotArguments() {
        let a = LaunchArguments.parse([
            "app", "-scDemo", "store", "-scSeek", "2.25", "-scSelect", "text:store-title",
        ])
        #expect(a.demo && a.demoStore && !a.demoCamera)
        #expect(a.seekNs == 2_250_000_000)
        #expect(a.select == "text:store-title")
        let plain = LaunchArguments.parse(["app", "-scDemo", "camera"])
        #expect(plain.demo && plain.demoCamera && !plain.demoStore)
        #expect(plain.seekNs == nil && plain.select == nil)
    }

    @Test func everyScreenNameIsKnown() {
        for name in ["library", "record", "editor", "export", "import", "settings", "link", "lab"] {
            #expect(LaunchArguments.parse(["-scScreen", name]).screen?.rawValue == name)
        }
        #expect(LaunchArguments.parse(["-scScreen", "nope"]).screen == nil)
    }

    @Test func nothingByDefault() {
        let a = LaunchArguments.parse(["app"])
        #expect(a.screen == nil && !a.demo && a.appearance == nil && !a.largestText)
    }
}
