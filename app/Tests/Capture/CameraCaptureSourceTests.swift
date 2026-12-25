import AVFoundation
import Foundation
import Testing

@testable import SimpleCapture

/// The device-free parts of `CameraCaptureSource`: interruption reasons and upright track sizes.
/// Camera behaviour itself is a ★ gate item on a device.
struct CameraCaptureSourceTests {
    static func info(_ reason: AVCaptureSession.InterruptionReason) -> [AnyHashable: Any] {
        [AVCaptureSessionInterruptionReasonKey: NSNumber(value: reason.rawValue)]
    }

    @Test func backgroundIsAnOrdinaryStop() {
        #expect(
            CameraCaptureSource.interruption(from: Self.info(.videoDeviceNotAvailableInBackground))
                == .appInBackground)
    }

    @Test(arguments: [
        AVCaptureSession.InterruptionReason.audioDeviceInUseByAnotherClient,
        .videoDeviceInUseByAnotherClient,
        .videoDeviceNotAvailableWithMultipleForegroundApps,
        .videoDeviceNotAvailableDueToSystemPressure,
    ])
    func otherReasonsMeanTheCameraWasNeeded(reason: AVCaptureSession.InterruptionReason) {
        guard case .cameraNeeded = CameraCaptureSource.interruption(from: Self.info(reason)) else {
            Issue.record("reason \(reason.rawValue) should stop with the interruption message")
            return
        }
    }

    @Test func noReasonMeansTheCameraWasNeeded() {
        #expect(CameraCaptureSource.interruption(from: nil) == .cameraNeeded("interrupted"))
    }

    @Test(arguments: [(CGFloat(0), false), (90, true), (180, false), (270, true)])
    func trackSizesFollowTheAngle(angle: CGFloat, swapped: Bool) {
        let tracks = CameraCaptureSource.trackSpecs(
            main: .init(width: 1920, height: 1080), mainAngle: angle,
            camera: .init(width: 1280, height: 720), cameraAngle: angle, fps: 30, microphone: true)
        #expect(tracks.map(\.id) == [RecordingTrackID.main, RecordingTrackID.camera, RecordingTrackID.mic])
        let main = tracks[0].video
        let cam = tracks[1].video
        #expect(
            main == RecordingVideoSpec(width: swapped ? 1080 : 1920, height: swapped ? 1920 : 1080, fps: 30))
        #expect(cam == RecordingVideoSpec(width: swapped ? 720 : 1280, height: swapped ? 1280 : 720, fps: 30))
        #expect(tracks[2].audio == RecordingAudioSpec(sampleRate: 48_000, channels: 1))
    }

    @Test func aCameraWithout1080pUsesTheBestItHas() {
        #expect(CameraCaptureSource.preset(exactFormat: true, offers1080p: true) == .inputPriority)
        #expect(CameraCaptureSource.preset(exactFormat: false, offers1080p: true) == .hd1920x1080)
        #expect(CameraCaptureSource.preset(exactFormat: false, offers1080p: false) == .high)
    }

    @Test func oneCameraWithoutAMicrophone() {
        let tracks = CameraCaptureSource.trackSpecs(
            main: .init(width: 1920, height: 1080), mainAngle: 90, camera: nil, cameraAngle: 0, fps: 30,
            microphone: false)
        #expect(tracks.map(\.id) == [RecordingTrackID.main])
        #expect(tracks[0].video == RecordingVideoSpec(width: 1080, height: 1920, fps: 30))
    }
}
