import AVFoundation
import AVKit
import CoreMedia
import Observation
import UIKit

/// The camera bubble recorded live during a screen recording (Screen + Camera, ADR-058), on
/// devices where iOS keeps the camera running while another app is on screen (iPads with M1 or
/// later). The camera shows in a Picture in Picture window while the user is in other apps,
/// which keeps simple-capture running. Frames are written only once the extension reports the
/// recording's `t0`, in the recording's time, so the bubble lines up with the screen.
@Observable
final class LiveScreenCamera {
    static var isSupported: Bool {
        CameraCaptureSource.isMultitaskingCameraSupported
            && AVPictureInPictureController.isPictureInPictureSupported()
    }

    let camera: BroadcastRequest.Camera
    let pip = CameraPiP()
    private(set) var broadcastID: String?
    private(set) var running = false
    private var source: (any CaptureSource)?
    private var sink: LiveCameraSink?
    private var configuration: CaptureConfiguration?
    private let workDir: URL
    private var audio = false
    private var cancelled = false
    private var ending: Task<BroadcastCameraTake?, Never>?
    private let makeSource: () -> any CaptureSource
    private let requestAccess: () async -> Bool

    init(
        camera: BroadcastRequest.Camera, workDir: URL,
        makeSource: (() -> any CaptureSource)? = nil,
        requestAccess: @escaping () async -> Bool = { await AVCaptureDevice.requestAccess(for: .video) }
    ) {
        self.camera = camera
        self.workDir = workDir
        self.makeSource =
            makeSource ?? {
                CameraCaptureSource(
                    options: .init(
                        mode: camera == .front ? .front : .back, microphone: false, fps: 30,
                        multitasking: true))
            }
        self.requestAccess = requestAccess
    }

    /// Starts the camera (preview and Picture in Picture); nothing is written yet.
    func start() async throws {
        guard source == nil, !cancelled else { return }
        guard await requestAccess() else {
            throw CaptureError.message(
                "Recording yourself with the screen needs the camera. You can change this in Settings.")
        }
        guard !cancelled else { throw CancellationError() }
        let src = makeSource()
        let config = try await src.prepare()
        guard let spec = config.tracks.first(where: { $0.id == RecordingTrackID.main })?.video else {
            throw CaptureError.message("The camera did not start.")
        }
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        let s = LiveCameraSink(
            url: workDir.appendingPathComponent("camera.mov"), width: spec.width, height: spec.height,
            fps: spec.fps, display: pip.displays)
        try await src.start(sink: s, queue: s.queue)
        guard !cancelled else {
            await src.endSession()
            throw CancellationError()
        }
        do {
            try AudioSessionCoordinator.shared.beginRecording()
            audio = true
        } catch {
            audio = false
        }
        source = src
        sink = s
        configuration = config
        running = true
        pip.setUp()
    }

    /// The extension's recording started at host time `t0HostNs`: frames from then on are
    /// written.
    func attach(broadcastID: String, t0HostNs: Int64) {
        guard running, ending == nil, self.broadcastID == nil else { return }
        self.broadcastID = broadcastID
        sink?.attach(t0HostNs: t0HostNs)
    }

    /// Stops the camera and returns the recorded bubble, or nil when nothing was written. Called
    /// when the screen recording ends and again when it is imported: the second call gets the
    /// first one's answer.
    func finish() async -> BroadcastCameraTake? {
        if let ending { return await ending.value }
        let task = Task { await self.end() }
        ending = task
        return await task.value
    }

    private func end() async -> BroadcastCameraTake? {
        guard let source, let sink else { return nil }
        await source.endSession()
        let finished = await sink.finish()
        teardown()
        guard let finished, finished.frames > 0, let spec = configuration?.tracks.first?.video else {
            return nil
        }
        let device =
            configuration?.device ?? RecordingDevice(id: "ios:\(camera.rawValue)-camera", name: "Camera")
        return BroadcastCameraTake(
            file: finished.url, firstSampleRecNs: max(finished.firstSampleRecNs ?? 0, 0),
            frames: finished.frames,
            dropped: finished.dropped, width: spec.width, height: spec.height, fps: spec.fps, device: device,
            mirror: camera == .front)
    }

    func cancel() async {
        cancelled = true
        await source?.endSession()
        sink?.cancel()
        teardown()
        try? FileManager.default.removeItem(at: workDir)
    }

    private func teardown() {
        pip.tearDown()
        source = nil
        sink = nil
        running = false
        if audio { AudioSessionCoordinator.shared.endRecording() }
        audio = false
    }
}

/// Writes the camera from `t0` on and feeds the preview layers. All calls arrive on `queue`
/// except `attach`, `finish` and `cancel`, which take the lock.
nonisolated final class LiveCameraSink: CaptureSink, @unchecked Sendable {
    let queue = DispatchQueue(label: "com.simplecapture.live-camera", qos: .userInitiated)
    let url: URL
    private let width: Int
    private let height: Int
    private let fps: Int
    private let display: DisplayLayers
    private let lock = NSLock()
    private var writer: TrackWriter?
    private var t0: Int64?
    private var failed: String?

    init(url: URL, width: Int, height: Int, fps: Int, display: DisplayLayers) {
        self.url = url
        self.width = width
        self.height = height
        self.fps = fps
        self.display = display
    }

    func attach(t0HostNs: Int64) {
        lock.withLock {
            guard t0 == nil else { return }
            do {
                writer = try TrackWriter(url: url, media: .video(width: width, height: height, fps: fps))
                t0 = t0HostNs
            } catch {
                failed = error.localizedDescription
            }
        }
    }

    func captureVideo(_ pixelBuffer: CVPixelBuffer, trackID: String, hostNs: Int64) {
        display.show(pixelBuffer, hostNs: hostNs)
        lock.withLock {
            guard let writer, let t0 else { return }
            let rec = hostNs - t0
            guard rec >= 0 else { return }
            _ = writer.appendVideo(pixelBuffer, recNs: rec)
        }
    }

    func captureAudio(_ sampleBuffer: CMSampleBuffer, trackID: String, hostNs: Int64) {}
    func captureDropped(trackID: String, count: Int) {}
    func captureInterrupted(_ interruption: CaptureInterruption) {}

    func finish() async -> TrackWriter.Finished? {
        let w = lock.withLock { () -> TrackWriter? in
            defer { writer = nil }
            return writer
        }
        return try? await w?.finish()
    }

    func cancel() {
        lock.withLock {
            writer?.cancel()
            writer = nil
        }
    }
}

/// The preview layers the camera is drawn into: the inline preview on the Record screen and the
/// Picture in Picture window.
nonisolated final class DisplayLayers: @unchecked Sendable {
    private let lock = NSLock()
    private var renderers: [AVSampleBufferVideoRenderer] = []
    private var format: CMVideoFormatDescription?

    /// On the main actor, where a layer's renderer is read; frames are enqueued from the
    /// capture queue.
    @MainActor
    func add(_ layer: AVSampleBufferDisplayLayer) {
        let r = layer.sampleBufferRenderer
        lock.withLock { renderers.append(r) }
    }

    func removeAll() {
        lock.withLock { renderers.removeAll() }
    }

    func show(_ pb: CVPixelBuffer, hostNs: Int64) {
        let targets = lock.withLock { renderers }
        guard !targets.isEmpty, let own = SampleBuffers.copy(pb), let sb = sampleBuffer(own, hostNs: hostNs)
        else { return }
        for r in targets {
            if r.status == .failed { r.flush() }
            r.enqueue(sb)
        }
    }

    private func sampleBuffer(_ pb: CVPixelBuffer, hostNs: Int64) -> CMSampleBuffer? {
        var fd = lock.withLock { format }
        if fd == nil || !(fd.map { CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: pb) } ?? false)
        {
            var made: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: nil, imageBuffer: pb, formatDescriptionOut: &made)
            fd = made
            lock.withLock { format = made }
        }
        guard let fd else { return nil }
        var timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: HostTime.cmTime(ns: hostNs), decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: pb, formatDescription: fd, sampleTiming: &timing,
            sampleBufferOut: &out)
        if let out, let attachments = CMSampleBufferGetSampleAttachmentsArray(out, createIfNecessary: true),
            CFArrayGetCount(attachments) > 0
        {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return out
    }
}

/// A view whose layer is an `AVSampleBufferDisplayLayer`.
final class SampleDisplayView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    var displayLayer: AVSampleBufferDisplayLayer {
        // The layer class above makes this cast always succeed.
        layer as? AVSampleBufferDisplayLayer ?? AVSampleBufferDisplayLayer()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        displayLayer.videoGravity = .resizeAspectFill
        backgroundColor = .black
    }

    required init?(coder: NSCoder) { nil }
}

/// Picture in Picture for the live camera: started automatically when the user leaves for the
/// app they want to record, so iOS keeps the camera (and simple-capture) running.
final class CameraPiP: NSObject, AVPictureInPictureControllerDelegate {
    let displays = DisplayLayers()
    /// The inline preview; also the view Picture in Picture animates from.
    let sourceView = SampleDisplayView()
    private let pipContent = AVPictureInPictureVideoCallViewController()
    private let pipView = SampleDisplayView()
    private var controller: AVPictureInPictureController?

    override init() {
        super.init()
        displays.add(sourceView.displayLayer)
        pipView.translatesAutoresizingMaskIntoConstraints = false
        pipContent.view.addSubview(pipView)
        NSLayoutConstraint.activate([
            pipView.leadingAnchor.constraint(equalTo: pipContent.view.leadingAnchor),
            pipView.trailingAnchor.constraint(equalTo: pipContent.view.trailingAnchor),
            pipView.topAnchor.constraint(equalTo: pipContent.view.topAnchor),
            pipView.bottomAnchor.constraint(equalTo: pipContent.view.bottomAnchor),
        ])
        pipContent.preferredContentSize = CGSize(width: 1080, height: 1080)
        displays.add(pipView.displayLayer)
    }

    func setUp() {
        guard controller == nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: sourceView, contentViewController: pipContent)
        let c = AVPictureInPictureController(contentSource: source)
        c.canStartPictureInPictureAutomaticallyFromInline = true
        c.delegate = self
        controller = c
    }

    func tearDown() {
        controller?.stopPictureInPicture()
        controller = nil
        displays.removeAll()
        displays.add(sourceView.displayLayer)
        displays.add(pipView.displayLayer)
    }
}
