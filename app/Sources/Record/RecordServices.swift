import AVFoundation
import Foundation
import UIKit

enum CapturePermissionKind: String, Sendable {
    case camera
    case microphone
}

enum CapturePermissionStatus: Sendable {
    case notDetermined
    case granted
    case denied
}

/// Debug launch arguments the Record screen reads itself (docs/PLAN.md D.3 router style), so the
/// whole flow runs in the simulator and in UI tests without taps:
/// `-scSyntheticCamera 1` (the synthetic source; always on in the simulator),
/// `-scRecordPermissions explain|denied` (fake permission answers, for screenshots),
/// `-scRecordStart 1` (start a take as soon as the screen is ready),
/// `-scRecordSource camera` (open on a source instead of the saved one).
nonisolated struct RecordLaunchOptions: Sendable, Equatable {
    enum Permissions: String, Sendable {
        case explain
        case denied
    }

    var synthetic = false
    var permissions: Permissions?
    var autostart = false
    /// `-scRecordSource screen|camera|screen_camera`: what the Record screen opens on.
    var source: RecordSource?

    static func parse(_ args: [String]) -> RecordLaunchOptions {
        var out = RecordLaunchOptions()
        #if targetEnvironment(simulator)
            out.synthetic = true
        #endif
        #if DEBUG
            func value(_ key: String) -> String? {
                guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
                return args[i + 1]
            }
            if value("-scSyntheticCamera") == "1" { out.synthetic = true }
            out.permissions = value("-scRecordPermissions").flatMap(Permissions.init(rawValue:))
            out.autostart = value("-scRecordStart") == "1"
            out.source = value("-scRecordSource").flatMap(RecordSource.init(rawValue:))
        #endif
        return out
    }

    static let current = RecordLaunchOptions.parse(ProcessInfo.processInfo.arguments)
}

/// Everything the Record screen's model needs from the device, behind closures so the state
/// machine is unit-tested with fakes (app/Tests/Record/RecordModelTests.swift).
struct RecordServices {
    var multiCamSupported: Bool
    var permissionStatus: (CapturePermissionKind) -> CapturePermissionStatus
    var requestPermission: (CapturePermissionKind) async -> Bool
    var openSettings: () -> Void
    /// Bytes free for new takes, or nil when unknown.
    var freeBytes: () -> Int64?
    var thermalState: () -> ProcessInfo.ThermalState
    /// A capture source for the cameras, microphone and frame rate of the next take.
    var makeSource: (CameraCaptureSource.Options) -> any CaptureSource
    /// nil when the engine failed to start; the screen then shows `startupError`.
    var backend: (any RecordingBackend)?
    var startupError: String?
    var recorderEnvironment: RecorderEnvironment
    var orientation: any OrientationLocking
    var audioSession: any RecordAudioSessionControlling
    /// Begins a background task and returns the call that ends it.
    var beginBackgroundTask: () -> (() -> Void)
    var setIdleTimerDisabled: (Bool) -> Void
    /// Turns the screen up to light a face in front of it, and back.
    var setScreenBright: (Bool) -> Void = { _ in }
    /// Start a take as soon as the screen is ready (`-scRecordStart 1`).
    var autostart: Bool
    /// What Settings chose (cameras, microphone, frame rate); the screen starts from it.
    var defaults = RecordingDefaults()
    /// Stores the user's choices made on the Record screen as the new defaults.
    var saveDefaults: (RecordingDefaults) -> Void = { _ in }
    /// A take was saved in this project folder, whatever happens on screen next.
    var recorded: (String) -> Void = { _ in }

    static func live(app: AppModel, options: RecordLaunchOptions = .current) -> RecordServices {
        let synthetic = options.synthetic
        var permissionStatus: (CapturePermissionKind) -> CapturePermissionStatus = { kind in
            if synthetic { return .granted }
            return Self.systemStatus(kind)
        }
        var requestPermission: (CapturePermissionKind) async -> Bool = { kind in
            if synthetic { return true }
            return await AVCaptureDevice.requestAccess(for: kind == .camera ? .video : .audio)
        }
        switch options.permissions {
        case .explain:
            let answered = PermissionAnswers()
            permissionStatus = { answered.contains($0) ? .granted : .notDetermined }
            requestPermission = { kind in
                answered.insert(kind)
                return true
            }
        case .denied:
            permissionStatus = { _ in .denied }
            requestPermission = { _ in false }
        case nil:
            break
        }
        return RecordServices(
            multiCamSupported: synthetic || CameraCaptureSource.isMultiCamSupported,
            permissionStatus: permissionStatus,
            requestPermission: requestPermission,
            openSettings: {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            },
            freeBytes: { app.paths.freeBytes() },
            thermalState: { ProcessInfo.processInfo.thermalState },
            makeSource: { options -> any CaptureSource in
                if synthetic { return Self.syntheticSource(options) }
                return CameraCaptureSource(options: options)
            },
            backend: app.client.map { EngineRecordingBackend(client: $0) },
            startupError: app.startupError,
            recorderEnvironment: .live,
            orientation: OrientationLock.shared,
            audioSession: synthetic ? NoAudioSession() : RecordAudioSession(),
            beginBackgroundTask: {
                let task = BackgroundTask()
                return { task.end() }
            },
            setIdleTimerDisabled: { ScreenAwake.shared.set("record", $0) },
            setScreenBright: { ScreenLight.shared.set($0) },
            autostart: options.autostart,
            defaults: RecordingDefaults.load(),
            saveDefaults: { $0.save() },
            recorded: { app.recorded($0) })
    }

    static func systemStatus(_ kind: CapturePermissionKind) -> CapturePermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: kind == .camera ? .video : .audio) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    /// The simulator has no camera: generated frames, sized for the interface orientation so the
    /// preview fills the screen, small enough for the simulator's software HEVC encoder.
    static func syntheticSource(_ options: CameraCaptureSource.Options) -> SyntheticCaptureSource {
        var o = SyntheticCaptureSource.Options()
        let portrait = OrientationLock.currentInterfaceOrientation().isPortrait
        o.mainWidth = portrait ? 288 : 512
        o.mainHeight = portrait ? 512 : 288
        o.cameraSize = options.mode == .both ? (192, 192) : nil
        o.microphone = options.microphone
        o.fps = options.fps
        if options.mode == .front {
            o.abilities.light = .screen
            o.abilities.zoom = 1...5
            o.abilities.zoomStops = [1, 2]
        }
        return SyntheticCaptureSource(options: o)
    }
}

/// The screen as a light for the front camera: fully bright while it is on.
final class ScreenLight {
    static let shared = ScreenLight()
    private var before: CGFloat?

    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }

    func set(_ on: Bool) {
        guard let screen else { return }
        if on, before == nil {
            before = screen.brightness
            screen.brightness = 1
        } else if !on, let before {
            screen.brightness = before
            self.before = nil
        }
    }
}

/// Fake permission answers for `-scRecordPermissions explain`: each kind is granted once asked.
final class PermissionAnswers {
    private var kinds: Set<CapturePermissionKind> = []

    func contains(_ k: CapturePermissionKind) -> Bool { kinds.contains(k) }
    func insert(_ k: CapturePermissionKind) { kinds.insert(k) }
}

/// A `UIApplication` background task that ends once, by `end()` or by expiry.
final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask(withName: "Finish recording") { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
