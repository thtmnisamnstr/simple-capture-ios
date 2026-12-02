import CoreMedia
import CoreVideo
import Foundation

/// What a source will deliver once started: the `recording_begin` case, tracks and device.
nonisolated struct CaptureConfiguration: Equatable, Sendable {
    var recordingCase: RecordingCase
    var tracks: [RecordingTrackSpec]
    var device: RecordingDevice?

    func spec(title: String?) -> RecordingSpec {
        RecordingSpec(title: title, recordingCase: recordingCase, tracks: tracks, device: device)
    }

    var videoTracks: [RecordingTrackSpec] { tracks.filter { $0.video != nil } }
    var audioTracks: [RecordingTrackSpec] { tracks.filter { $0.audio != nil } }
}

/// Receives samples from a `CaptureSource`. Every call arrives on the delivery queue the
/// recorder passed to `start`, one at a time.
nonisolated protocol CaptureSink: AnyObject, Sendable {
    /// An upright 420v frame of the video track `trackID`, presented at host time `hostNs`.
    func captureVideo(_ pixelBuffer: CVPixelBuffer, trackID: String, hostNs: Int64)
    /// An LPCM buffer of the audio track `trackID` whose first sample is at host time `hostNs`.
    func captureAudio(_ sampleBuffer: CMSampleBuffer, trackID: String, hostNs: Int64)
    /// Frames the capture pipeline dropped before they reached the sink.
    func captureDropped(trackID: String, count: Int)
    /// The source stopped by itself (another app took the camera, a phone call, a media-services
    /// reset). The recorder finalizes the take up to this point.
    func captureInterrupted(reason: String)
}

/// A recording source: the cameras and microphone, or a synthetic generator.
nonisolated protocol CaptureSource: AnyObject, Sendable {
    /// Configures the source (choosing formats) and returns what it will deliver. Safe to call
    /// more than once; later calls return the same configuration.
    func prepare() async throws -> CaptureConfiguration
    /// Starts delivering samples to `sink` on `queue`.
    func start(sink: any CaptureSink, queue: DispatchQueue) async throws
    /// Stops delivery. When it returns, no further sink calls are queued.
    func stop() async
    /// `AVCaptureMultiCamSession.hardwareCost` (0 for single-camera and synthetic sources).
    var hardwareCost: Double { get }
}
