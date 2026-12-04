import Foundation
import Testing
import UIKit

@testable import SimpleCapture

@MainActor
final class FakeOrientation: OrientationLocking {
    private(set) var locks = 0
    private(set) var unlocks = 0
    private(set) var isLocked = false

    func lock() {
        guard !isLocked else { return }
        locks += 1
        isLocked = true
    }

    func unlock() {
        guard isLocked else { return }
        unlocks += 1
        isLocked = false
    }
}

@MainActor
final class FakeAudioSession: RecordAudioSessionControlling {
    private(set) var begun = 0
    private(set) var ended = 0
    var active = false

    func begin() throws {
        if !active { begun += 1 }
        active = true
    }

    func end() {
        if active { ended += 1 }
        active = false
    }

    /// The interruption handler the owner registered; tests call it to simulate a phone call.
    private(set) var interruption: (@MainActor (String) -> Void)?

    func onInterruption(_ handler: (@MainActor (String) -> Void)?) {
        interruption = handler
    }
}

/// A configurable world for `RecordModel`: fake permissions, small synthetic sources, a fake
/// backend that writes real files, and counters for every side effect.
@MainActor
final class RecordRig {
    var camera: CapturePermissionStatus = .granted
    var microphone: CapturePermissionStatus = .granted
    var grant: [CapturePermissionKind: Bool] = [.camera: true, .microphone: true]
    var requested: [CapturePermissionKind] = []
    var settingsOpened = 0
    var free: Int64 = 10_000_000_000
    var thermal: ProcessInfo.ThermalState = .nominal
    var multiCam = true
    /// No countdown, so tests record at once; the countdown has its own test.
    var defaults = {
        var d = RecordingDefaults(); d.countdown = 0; return d
    }()
    var saved: [RecordingDefaults] = []
    var sources: [SyntheticCaptureSource] = []
    var backgroundBegun = 0
    var backgroundEnded = 0
    var idleTimerDisabled = false
    var done: [String?] = []
    let orientation = FakeOrientation()
    let audio = FakeAudioSession()
    let root: URL
    let backend: FakeRecordingBackend

    init(_ name: String = #function) throws {
        root = try CaptureTestSupport.tempDir(name)
        backend = FakeRecordingBackend(root: root)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func services(backend: (any RecordingBackend)? = nil, noBackend: Bool = false) -> RecordServices {
        RecordServices(
            multiCamSupported: multiCam,
            permissionStatus: { [weak self] kind in
                guard let self else { return .denied }
                return kind == .camera ? camera : microphone
            },
            requestPermission: { [weak self] kind in
                guard let self else { return false }
                requested.append(kind)
                let ok = grant[kind] ?? false
                if kind == .camera {
                    camera = ok ? .granted : .denied
                } else {
                    microphone = ok ? .granted : .denied
                }
                return ok
            },
            openSettings: { [weak self] in self?.settingsOpened += 1 },
            freeBytes: { [weak self] in self?.free },
            thermalState: { [weak self] in self?.thermal ?? .nominal },
            makeSource: { [weak self] options in
                var o = SyntheticCaptureSource.Options()
                o.mainWidth = 320
                o.mainHeight = 180
                o.cameraSize = options.mode == .both ? (192, 112) : nil
                o.microphone = options.microphone
                o.fps = options.fps
                let s = SyntheticCaptureSource(options: o)
                self?.sources.append(s)
                return s
            },
            backend: noBackend ? nil : (backend ?? self.backend),
            startupError: noBackend ? "The engine failed on purpose." : nil,
            recorderEnvironment: RecorderEnvironment(
                thermalState: { .nominal }, freeBytes: { _ in 10_000_000_000 }, checkIntervalMs: 50),
            orientation: orientation,
            audioSession: audio,
            beginBackgroundTask: { [weak self] in
                self?.backgroundBegun += 1
                return { [weak self] in self?.backgroundEnded += 1 }
            },
            setIdleTimerDisabled: { [weak self] in self?.idleTimerDisabled = $0 },
            autostart: false,
            defaults: defaults,
            saveDefaults: { [weak self] in self?.saved.append($0) })
    }

    func model(backend: (any RecordingBackend)? = nil, noBackend: Bool = false) -> RecordModel {
        RecordModel(services: services(backend: backend, noBackend: noBackend)) { [weak self] dir in
            self?.done.append(dir)
        }
    }

    /// Polls on the main actor until `condition` holds.
    func wait(timeout: Duration = .seconds(20), _ condition: () -> Bool) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }
}
