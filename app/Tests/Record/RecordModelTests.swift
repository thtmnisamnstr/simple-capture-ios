import Foundation
import Testing

@testable import SimpleCapture

/// docs/PLAN.md M2.6: the Record screen's state machine with fake permissions, the synthetic
/// source and a fake backend.
@MainActor
@Suite(.serialized) struct RecordModelTests {
    @Test func explainersComeBeforeTheSystemPrompts() async throws {
        let rig = try RecordRig()
        rig.camera = .notDetermined
        rig.microphone = .notDetermined
        let m = rig.model()
        await m.appear()
        #expect(m.phase == .explain(.camera))
        #expect(rig.requested.isEmpty, "no system prompt before the explainer")
        await m.continuePermission()
        #expect(m.phase == .explain(.microphone))
        #expect(rig.requested == [.camera])
        await m.continuePermission()
        #expect(rig.requested == [.camera, .microphone])
        #expect(m.phase == .ready)
        #expect(m.microphoneOn)
        #expect(m.source != nil)
        #expect(rig.audio.active, "playAndRecord while the screen records sound")
        await m.close()
        #expect(rig.done == [nil])
        #expect(!rig.audio.active)
    }

    /// ADR-063: the Mac's countdown before a camera take; Record again cancels it.
    @Test func aCountdownComesBeforeTheTakeAndCanBeCanceled() async throws {
        let rig = try RecordRig()
        rig.defaults.countdown = 3
        let m = rig.model()
        await m.appear()
        #expect(m.phase == .ready)
        #expect(m.countdownSeconds == 3)
        let first = Task { await m.record() }
        try await Task.sleep(for: .milliseconds(300))
        #expect(m.countdown == 3)
        #expect(m.phase == .ready, "nothing records during the countdown")
        await m.record()
        await first.value
        #expect(m.countdown == nil)
        #expect(m.phase == .ready, "canceled")
        #expect(rig.backend.calls.isEmpty)
        await m.close()
    }

    @Test func aCountdownStartedRightAfterACanceledOneIsWhole() async throws {
        let rig = try RecordRig()
        rig.defaults.countdown = 3
        let m = rig.model()
        await m.appear()
        let first = Task { await m.record() }
        try await Task.sleep(for: .milliseconds(500))
        await m.record()
        let second = Task { await m.record() }
        // The canceled one wakes up now, half a second before the new one's first tick.
        await first.value
        #expect(m.countdown == 3)
        await m.record()
        await second.value
        #expect(m.countdown == nil && m.phase == .ready)
        await m.close()
    }

    @Test func deniedCameraShowsTheDeniedStateAndOpensSettings() async throws {
        let rig = try RecordRig()
        rig.camera = .denied
        let m = rig.model()
        await m.appear()
        #expect(m.phase == .denied(.camera))
        m.openSettings()
        #expect(rig.settingsOpened == 1)
        await m.close()
        #expect(rig.done == [nil])
    }

    @Test func refusingTheCameraPromptShowsTheDeniedState() async throws {
        let rig = try RecordRig()
        rig.camera = .notDetermined
        rig.grant[.camera] = false
        let m = rig.model()
        await m.appear()
        await m.continuePermission()
        #expect(m.phase == .denied(.camera))
    }

    @Test func aDeniedMicrophoneRecordsWithoutSound() async throws {
        let rig = try RecordRig()
        rig.microphone = .denied
        let m = rig.model()
        await m.appear()
        #expect(m.phase == .ready)
        #expect(!m.microphoneOn)
        #expect(m.microphoneDenied)
        #expect(rig.sources.last?.options.microphone == false)
        await m.setMicrophone(true)
        #expect(m.notice == RecordModel.microphoneDeniedNotice)
        #expect(!m.microphoneOn)
        await m.close()
    }

    @Test func refusingTheMicrophonePromptRecordsWithoutSound() async throws {
        let rig = try RecordRig()
        rig.microphone = .notDetermined
        rig.grant[.microphone] = false
        let m = rig.model()
        await m.appear()
        #expect(m.phase == .explain(.microphone))
        await m.continuePermission()
        #expect(rig.requested == [.microphone], "Continue always leads to the system prompt")
        #expect(m.phase == .ready)
        #expect(!m.microphoneOn)
        #expect(!rig.audio.active)
        await m.close()
    }

    @Test func modesFollowMultiCamSupport() async throws {
        let rig = try RecordRig()
        rig.multiCam = false
        let single = rig.model()
        #expect(single.availableModes == [.back, .front])
        #expect(single.mode == .back)

        let rig2 = try RecordRig()
        let m = rig2.model()
        #expect(m.availableModes == [.both, .back, .front])
        #expect(m.mode == .both)
        await m.appear()
        #expect(rig2.sources.last?.options.cameraSize != nil)
        let generation = m.sourceGeneration
        await m.setMode(.front)
        #expect(m.mode == .front)
        #expect(m.phase == .ready)
        #expect(m.sourceGeneration > generation)
        #expect(rig2.sources.count == 2)
        #expect(rig2.sources.last?.options.cameraSize == nil, "one camera")
        await m.setMicrophone(false)
        #expect(rig2.sources.last?.options.microphone == false)
        await m.close()
    }

    @Test func theScreenStartsFromTheSettingsDefaults() async throws {
        let rig = try RecordRig()
        rig.defaults = RecordingDefaults(mode: .front, microphone: false, fps: 60)
        rig.microphone = .notDetermined
        let m = rig.model()
        #expect(m.mode == .front)
        #expect(!m.microphoneOn)
        #expect(m.fps == 60)
        await m.appear()
        #expect(m.phase == .ready, "microphone off in Settings: no microphone explainer")
        #expect(rig.requested.isEmpty)
        #expect(!rig.audio.active)
        let source = try #require(rig.sources.last)
        #expect(source.options.cameraSize == nil, "front camera only")
        #expect(!source.options.microphone)
        #expect(source.options.fps == 60)
        await m.close()
    }

    @Test func bothCamerasInSettingsFallsBackToTheBackCameraWithoutMultiCam() async throws {
        let rig = try RecordRig()
        rig.multiCam = false
        rig.defaults = RecordingDefaults(mode: .both, microphone: true, fps: 30)
        let m = rig.model()
        #expect(m.mode == .back)
        #expect(m.microphoneOn)
    }

    @Test func choicesMadeHereBecomeTheDefaultsButRefusalsDoNot() async throws {
        let rig = try RecordRig()
        rig.defaults = RecordingDefaults(mode: .both, microphone: true, fps: 60)
        rig.microphone = .denied
        let m = rig.model()
        await m.appear()
        #expect(!m.microphoneOn)
        #expect(rig.saved.isEmpty, "a refused microphone is not saved as a choice")
        await m.setMode(.back)
        #expect(rig.saved.last == RecordingDefaults(mode: .back, microphone: true, fps: 60))
        rig.microphone = .granted
        await m.setMicrophone(true)
        #expect(m.microphoneOn)
        await m.setMicrophone(false)
        #expect(rig.saved.last == RecordingDefaults(mode: .back, microphone: false, fps: 60))
        #expect(rig.saved.count == 3)
        await m.close()
    }

    @Test func lowStorageRefusesToStart() async throws {
        let rig = try RecordRig()
        rig.free = 100 * 1_000_000
        let m = rig.model()
        await m.appear()
        await m.record()
        #expect(m.phase == .ready)
        #expect(m.notice?.hasPrefix(RecordModel.lowSpaceRefusalPrefix) == true)
        #expect(m.notice?.contains("500 MB") == true)
        #expect(rig.backend.calls.isEmpty)
        #expect(rig.orientation.locks == 0)
        await m.close()
    }

    @Test func criticalHeatRefusesToStart() async throws {
        let rig = try RecordRig()
        rig.thermal = .critical
        let m = rig.model()
        await m.appear()
        await m.record()
        #expect(m.phase == .ready)
        #expect(m.notice == RecordModel.tooHotRefusal)
        #expect(rig.backend.calls.isEmpty)
        await m.close()
    }

    @Test func aTakeWithAPauseLocksOrientationAndOpensTheEditor() async throws {
        let rig = try RecordRig()
        let m = rig.model()
        await m.appear()
        #expect(!rig.orientation.isLocked)
        await m.record()
        #expect(m.phase == .recording)
        #expect(m.isTakeActive)
        #expect(rig.orientation.isLocked, "orientation is locked from the moment recording starts")
        #expect(rig.idleTimerDisabled)
        #expect(try await rig.wait { m.elapsedNs > 400_000_000 })
        m.togglePause()
        #expect(m.phase == .paused)
        try await Task.sleep(for: .milliseconds(300))
        let frozen = m.elapsedNs
        try await Task.sleep(for: .milliseconds(500))
        #expect(m.elapsedNs == frozen, "elapsed time stands still while paused")
        m.togglePause()
        #expect(m.phase == .recording)
        #expect(try await rig.wait { m.elapsedNs > frozen + 300_000_000 })
        await m.stop()
        #expect(m.phase == .done)
        #expect(rig.backend.calls == ["begin", "finish"])
        #expect(rig.done == [rig.root.appendingPathComponent("take.sc", isDirectory: true).path])
        #expect(!rig.orientation.isLocked)
        #expect(rig.orientation.locks == 1 && rig.orientation.unlocks == 1)
        #expect(!rig.idleTimerDisabled)
    }

    @Test func anInterruptionStopsWithItsMessageAndThenOpensTheTake() async throws {
        let rig = try RecordRig()
        let m = rig.model()
        await m.appear()
        await m.record()
        try await Task.sleep(for: .milliseconds(600))
        let source = try #require(rig.sources.last)
        source.simulateInterruption()
        let stopped = try await rig.wait {
            if case .stopped = m.phase { return true }
            return false
        }
        #expect(stopped)
        guard case .stopped(let dir, let message) = m.phase else { return }
        #expect(message == "Recording stopped: the camera was needed elsewhere.")
        #expect(rig.done.isEmpty, "the message is read first")
        #expect(!rig.orientation.isLocked)
        m.openStoppedTake()
        #expect(rig.done == [dir])
    }

    @Test func goingToTheBackgroundSavesTheTakeAtOnce() async throws {
        let rig = try RecordRig()
        let m = rig.model()
        await m.appear()
        await m.record()
        try await Task.sleep(for: .milliseconds(600))
        m.sceneEnteredBackground()
        #expect(rig.backgroundBegun == 1)
        #expect(try await rig.wait { rig.done.count == 1 })
        #expect(rig.done.first??.hasSuffix("take.sc") == true)
        #expect(try await rig.wait { rig.backgroundEnded == 1 })
        #expect(rig.backend.calls == ["begin", "finish"])
    }

    /// The Mac's Discard and Restart during a take: the take is deleted, nothing opens, and the
    /// camera is ready again (Restart records a new take at once).
    @Test func discardAndRestartThrowTheTakeAway() async throws {
        let rig = try RecordRig()
        let m = rig.model()
        await m.appear()
        await m.record()
        try await Task.sleep(for: .milliseconds(400))
        await m.discard()
        #expect(m.phase == .ready)
        #expect(!m.isTakeActive)
        #expect(rig.done.isEmpty, "nothing opens in the editor")
        #expect(rig.backend.calls.contains("discard"))
        #expect(!rig.orientation.isLocked)
        #expect(!rig.idleTimerDisabled)

        await m.record()
        try await Task.sleep(for: .milliseconds(400))
        await m.restart()
        #expect(m.phase == .recording, "Restart records again")
        #expect(rig.backend.calls.filter { $0 == "discard" }.count == 2)
        try await Task.sleep(for: .milliseconds(300))
        await m.stop()
        #expect(rig.done.count == 1, "only the last take is kept")
    }

    @Test func closingBeforeATakeLeavesNothingBehind() async throws {
        let rig = try RecordRig()
        let m = rig.model()
        await m.appear()
        await m.close()
        #expect(rig.done == [nil])
        #expect(rig.backend.calls.isEmpty)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: rig.root.path)
        #expect(leftovers.isEmpty)
    }

    @Test func closeIsRefusedDuringATake() async throws {
        let rig = try RecordRig()
        let m = rig.model()
        await m.appear()
        await m.record()
        await m.close()
        #expect(rig.done.isEmpty)
        try await Task.sleep(for: .milliseconds(300))
        await m.stop()
        #expect(rig.done.count == 1)
    }

    @Test func aFailedStartShowsTheErrorAndCanRetry() async throws {
        let rig = try RecordRig()
        rig.backend.failBegin = true
        let m = rig.model()
        await m.appear()
        await m.record()
        guard case .failed(let text) = m.phase else {
            Issue.record("phase \(m.phase)")
            return
        }
        #expect(text.contains("begin failed on purpose"))
        #expect(!rig.orientation.isLocked)
        rig.backend.failBegin = false
        await m.retry()
        #expect(m.phase == .ready)
        await m.close()
        #expect(rig.done == [nil])
    }

    @Test func aTakeThatCouldNotBeSavedDoesNotStopTheNextOne() async throws {
        let rig = try RecordRig()
        rig.backend.failFinish = true
        let m = rig.model()
        await m.appear()
        await m.record()
        try await Task.sleep(for: .milliseconds(400))
        await m.stop()
        guard case .failed(let text) = m.phase else {
            Issue.record("phase \(m.phase)")
            return
        }
        #expect(
            text == "Recording could not be saved: finish failed on purpose. "
                + "The take will be recovered the next time simple-capture opens.")
        rig.backend.failFinish = false
        await m.retry()
        #expect(m.phase == .ready)
        await m.record()
        #expect(m.phase == .recording)
        try await Task.sleep(for: .milliseconds(400))
        await m.stop()
        #expect(m.phase == .done)
        #expect(rig.done.count == 1)
    }

    @Test func aMissingEngineFailsWithItsError() async throws {
        let rig = try RecordRig()
        let m = rig.model(noBackend: true)
        await m.appear()
        #expect(m.phase == .failed("The engine failed on purpose."))
    }

    @Test func elapsedTimeFormatsLikeTheDesktop() {
        #expect(RecordModel.formatElapsed(0) == "0:00")
        #expect(RecordModel.formatElapsed(3_400_000_000) == "0:03")
        #expect(RecordModel.formatElapsed(65_000_000_000) == "1:05")
        #expect(RecordModel.formatElapsed(3_725_000_000_000) == "1:02:05")
        #expect(RecordModel.spokenElapsed(65_000_000_000).contains("1 minute"))
    }
}
