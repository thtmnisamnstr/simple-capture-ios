import AVFoundation
import Foundation
import Testing

@testable import SimpleCapture

/// ADR-080: USB cameras on an iPad are offered next to Front and Back for camera takes and Add
/// Yourself. The simulator has none, so the rules run on a fake device list.
@MainActor
struct CameraChoiceTests {
    private let brio = CameraChoices.Device(id: "usb-1", name: "Logitech BRIO")
    private let cam = CameraChoices.Device(id: "usb-2", name: "Capture Card")

    @Test func frontAndBackComeFirstThenEachUSBCamera() {
        #expect(CameraChoices.options(external: []) == [.front, .back])
        #expect(
            CameraChoices.options(external: [brio, cam])
                == [
                    .front, .back, .external(id: "usb-1", name: "Logitech BRIO"),
                    .external(id: "usb-2", name: "Capture Card"),
                ])
    }

    @Test func anUnpluggedCameraFallsBackToFront() {
        let usb = CameraChoice.external(id: "usb-1", name: "Logitech BRIO")
        let with = CameraChoices.options(external: [brio])
        let without = CameraChoices.options(external: [cam])
        #expect(CameraChoices.resolve(usb, in: with) == usb)
        #expect(CameraChoices.resolve(usb, in: without) == .front)
        #expect(CameraChoices.resolve(.back, in: without) == .back)
        // Matched by id: a camera that reports a new name keeps being chosen, with that name.
        let renamed = CameraChoices.options(external: [.init(id: "usb-1", name: "BRIO 4K")])
        #expect(CameraChoices.resolve(usb, in: renamed) == .external(id: "usb-1", name: "BRIO 4K"))
    }

    @Test func aUSBCameraOpensByItsIDAndStartsMirrored() {
        let usb = CameraChoice.external(id: "usb-1", name: "Logitech BRIO")
        #expect(usb.sourceOptions(microphone: true).deviceID == "usb-1")
        #expect(CameraChoice.front.sourceOptions(microphone: true).deviceID == nil)
        #expect(CameraChoice.front.sourceOptions(microphone: true).mode == .front)
        #expect(CameraChoice.back.sourceOptions(microphone: true).mode == .back)
        #expect(!CameraChoice.back.sourceOptions(microphone: false).microphone)
        #expect(usb.mirrors && CameraChoice.front.mirrors && !CameraChoice.back.mirrors)
        #expect(usb.title == "Logitech BRIO" && usb.spokenName == "Logitech BRIO")
        #expect(CameraChoice(.back) == .back && CameraChoice(.front) == .front)
        #expect(Set([usb, .front, .back].map(\.id)).count == 3)
    }

    @Test func theListFollowsCamerasBeingPluggedIn() async {
        final class Fake: @unchecked Sendable {
            var devices: [CameraChoices.Device] = []
        }
        let fake = Fake()
        let cameras = ExternalCameras(list: { fake.devices })
        #expect(cameras.options == [.front, .back])
        fake.devices = [brio]
        NotificationCenter.default.post(name: AVCaptureDevice.wasConnectedNotification, object: nil)
        for _ in 0..<100 where cameras.devices.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(cameras.devices == [brio])
        fake.devices = []
        NotificationCenter.default.post(name: AVCaptureDevice.wasDisconnectedNotification, object: nil)
        for _ in 0..<100 where !cameras.devices.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(cameras.options == [.front, .back])
    }
}
