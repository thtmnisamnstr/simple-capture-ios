import AVFoundation
import Observation

/// The camera a camera take or Add Yourself records with (ADR-080): the built-in front or back
/// camera, or a USB camera plugged into an iPad (iPadOS 17 and later).
nonisolated enum CameraChoice: Hashable, Sendable, Identifiable {
    case front
    case back
    case external(id: String, name: String)

    init(_ camera: BroadcastRequest.Camera) {
        self = camera == .front ? .front : .back
    }

    var id: String {
        switch self {
        case .front: "front"
        case .back: "back"
        case .external(let id, _): "external:\(id)"
        }
    }

    var title: String {
        switch self {
        case .front: "Front"
        case .back: "Back"
        case .external(_, let name): name
        }
    }

    /// "front camera", "back camera" or the USB camera's name, for instructions.
    var spokenName: String {
        switch self {
        case .front: "front camera"
        case .back: "back camera"
        case .external(_, let name): name
        }
    }

    /// A USB camera faces you like the front camera, so its bubble starts mirrored too.
    var mirrors: Bool { self != .back }

    var isExternal: Bool {
        if case .external = self { return true }
        return false
    }

    /// What `CameraCaptureSource` opens: a built-in camera by position, a USB camera by its id.
    func sourceOptions(microphone: Bool) -> CameraCaptureSource.Options {
        switch self {
        case .front: .init(mode: .front, microphone: microphone, fps: 30)
        case .back: .init(mode: .back, microphone: microphone, fps: 30)
        case .external(let id, _): .init(mode: .front, microphone: microphone, fps: 30, deviceID: id)
        }
    }
}

/// The cameras on offer, as pure rules so tests can use a fake device list.
nonisolated enum CameraChoices {
    struct Device: Equatable, Sendable {
        var id: String
        var name: String
    }

    /// Front and Back, then each connected USB camera in the order iOS lists them.
    static func options(external: [Device]) -> [CameraChoice] {
        [.front, .back] + external.map { .external(id: $0.id, name: $0.name) }
    }

    /// `choice` if it is still offered (a USB camera matched by id, its name refreshed), else
    /// Front: the camera that was chosen was unplugged.
    static func resolve(_ choice: CameraChoice, in options: [CameraChoice]) -> CameraChoice {
        guard case .external(let id, _) = choice else { return choice }
        return options.first { if case .external(let other, _) = $0 { other == id } else { false } } ?? .front
    }

    /// The USB cameras connected now.
    static func connectedExternal() -> [Device] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)
            .devices.map { Device(id: $0.uniqueID, name: $0.localizedName) }
    }
}

/// The USB cameras connected now, kept up to date as they are plugged in and out.
@Observable
final class ExternalCameras {
    private(set) var devices: [CameraChoices.Device]
    private var observers: [any NSObjectProtocol] = []

    init(list: @escaping @Sendable () -> [CameraChoices.Device] = CameraChoices.connectedExternal) {
        devices = list()
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                    [weak self] _ in
                    MainActor.assumeIsolated { self?.devices = list() }
                })
        }
    }

    isolated deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    var options: [CameraChoice] { CameraChoices.options(external: devices) }
}
