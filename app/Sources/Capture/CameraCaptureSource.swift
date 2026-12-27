import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// The cameras and microphone (docs/PLAN.md D.7, M0.12, M2.5).
///
/// - `.both`: `AVCaptureMultiCamSession` with the back camera as the main track
///   (`screen-000`), the front camera as `camera` and the microphone, when
///   `AVCaptureMultiCamSession.isMultiCamSupported`. Formats follow the M0.12 ladder (both
///   1080p30, then front 720p30) and must keep `hardwareCost` at or under 1.0; otherwise the
///   source falls back to the back camera alone.
/// - `.back` / `.front`: one camera (the main track) and the microphone in a plain
///   `AVCaptureSession`.
///
/// Frames are upright (`videoRotationAngle` on every connection, trap 9), 8-bit `420v` with HDR
/// off and the sRGB/BT.709 colour space where the format offers it (trap 10). The front camera is
/// written unmirrored: the project's `cam0` overlay is the one that mirrors.
///
/// Orientation follows the device until a take starts: every `prepare()` while no sink is
/// attached re-reads the `RotationCoordinator` horizon-level angle, sets it on each data
/// connection and returns track sizes swapped to match. The `Recorder` calls `prepare()` at Record, so a phone rotated
/// after the preview opened still records upright. While recording the angle is frozen.
///
/// Configuration and start/stop run on a private session queue; samples are delivered on the
/// recorder's queue. Behaviour on a device is a ★ gate item (M2).
nonisolated final class CameraCaptureSource: NSObject, CaptureSource,
    AVCaptureVideoDataOutputSampleBufferDelegate,
    AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable
{
    enum Mode: String, CaseIterable, Sendable {
        case both
        case back
        case front
    }

    struct Size: Equatable, Sendable {
        var width: Int32
        var height: Int32
    }

    struct Options: Equatable, Sendable {
        var mode: Mode = .both
        var microphone = true
        var fps = 30
        /// Keep the camera running while another app is on screen, where iOS allows it (a
        /// one-camera session; live Screen + Camera, ADR-058).
        var multitasking = false
        /// A USB camera's `uniqueID` (ADR-080): records with it alone instead of `mode`.
        var deviceID: String?
        /// A back camera alone zooms through all of the device's lenses (ADR-113).
        var allLenses = false
    }

    /// M0.12 fallback ladder for two cameras: (back, front).
    static let multiCamLadder: [(back: Size, front: Size)] = [
        (Size(width: 1920, height: 1080), Size(width: 1920, height: 1080)),
        (Size(width: 1920, height: 1080), Size(width: 1280, height: 720)),
    ]
    static let singleCameraSize = Size(width: 1920, height: 1080)
    static let audioSampleRate = 48_000
    /// How long `stop` lets frames already in the pipeline arrive before detaching.
    static let drainMilliseconds = 150
    /// The most `stop` waits for them: strong steadying hands frames over late.
    static let longestDrainMilliseconds = 2_000
    static let highestFrameRate = 120

    static var isMultiCamSupported: Bool { AVCaptureMultiCamSession.isMultiCamSupported }

    /// Whether this device lets the camera run while another app is on screen (iPads with M1 or
    /// later; iPhone only with an entitlement Apple grants to video-call apps).
    static let isMultitaskingCameraSupported: Bool = AVCaptureSession().isMultitaskingCameraAccessSupported

    let options: Options
    private let sessionQueue = DispatchQueue(label: "com.simplecapture.camera.session")
    private let lock = NSLock()
    private var sessionValue: AVCaptureSession?
    private var configurationValue: CaptureConfiguration?
    private var layout: Layout?
    private var sink: (any CaptureSink)?
    private var mainOutput: AVCaptureVideoDataOutput?
    private var cameraOutput: AVCaptureVideoDataOutput?
    private var audioOutput: AVCaptureAudioDataOutput?
    private var mainPortValue: AVCaptureInput.Port?
    private var cameraPortValue: AVCaptureInput.Port?
    private var observers: [any NSObjectProtocol] = []
    private var steadiness = Steadiness.off
    private var lastMainNs: Int64 = 0
    private var sceneChanged: (@Sendable () -> Void)?
    private var sceneObserver: (any NSObjectProtocol)?

    init(options: Options = Options()) {
        self.options = options
    }

    /// One camera feeding one data output, with its sensor-orientation (landscape) size.
    fileprivate struct Branch {
        let device: AVCaptureDevice
        let connection: AVCaptureConnection?
        let size: Size
        let coordinator: AVCaptureDevice.RotationCoordinator
    }

    /// What a successful configuration built, before orientation.
    fileprivate struct Layout {
        let recordingCase: RecordingCase
        let device: RecordingDevice
        let main: Branch
        let camera: Branch?
        var fps: Int
        let microphone: Bool
    }

    /// The running session, for preview layers. With two cameras it is an
    /// `AVCaptureMultiCamSession` and the front camera's preview connects to `cameraVideoPort`
    /// with `AVCaptureConnection(inputPort:videoPreviewLayer:)`.
    var session: AVCaptureSession? { lock.withLock { sessionValue } }
    var cameraVideoPort: AVCaptureInput.Port? { lock.withLock { cameraPortValue } }

    /// The main camera and, with two cameras, the front camera (for preview rotation).
    var mainDevice: AVCaptureDevice? { lock.withLock { layout?.main.device } }
    var cameraDevice: AVCaptureDevice? { lock.withLock { layout?.camera?.device } }

    enum PreviewBranch: Sendable {
        case main
        case camera
    }

    /// Connects a preview layer to the running session: the main camera, or the front camera of
    /// a two-camera session. A multi-cam session needs an explicit connection per layer
    /// (`AVCaptureConnection(inputPort:videoPreviewLayer:)`); a one-camera session connects the
    /// layer itself. The front camera's preview is mirrored, like the `cam0` overlay.
    func attachPreview(_ box: PreviewLayerHandle, branch: PreviewBranch) async throws {
        try await onSessionQueue {
            let (session, port) = self.lock.withLock {
                (self.sessionValue, branch == .main ? self.mainPortValue : self.cameraPortValue)
            }
            guard let session else { throw CaptureError.message("The camera is not configured.") }
            guard let multi = session as? AVCaptureMultiCamSession else {
                guard branch == .main else { throw CaptureError.message("There is no second camera.") }
                box.layer.session = session
                self.steadyPreview(box.layer.connection)
                return
            }
            guard let port else { throw CaptureError.message("There is no second camera.") }
            box.layer.setSessionWithNoConnection(multi)
            let conn = AVCaptureConnection(inputPort: port, videoPreviewLayer: box.layer)
            multi.beginConfiguration()
            defer { multi.commitConfiguration() }
            guard multi.canAddConnection(conn) else {
                throw CaptureError.message("The camera preview could not be connected.")
            }
            multi.addConnection(conn)
            if branch == .camera, conn.isVideoMirroringSupported {
                conn.automaticallyAdjustsVideoMirroring = false
                conn.isVideoMirrored = true
            }
            self.steadyPreview(conn)
        }
    }

    var hardwareCost: Double {
        Double((session as? AVCaptureMultiCamSession)?.hardwareCost ?? 0)
    }

    // MARK: Prepare

    /// Configures the session the first time; every call while no take is recording re-orients
    /// the data connections for the current rotation angle and returns sizes to match.
    func prepare() async throws -> CaptureConfiguration {
        try await onSessionQueue { try self.configure(reorient: true) }
    }

    private func onSessionQueue<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            sessionQueue.async { cont.resume(with: Result { try body() }) }
        }
    }

    /// On the session queue.
    private func configure(reorient: Bool) throws -> CaptureConfiguration {
        let (built, current) = lock.withLock { (layout, configurationValue) }
        if let built {
            if !reorient, let current { return current }
            return applyOrientation(built)
        }
        let made = try buildLayout()
        lock.withLock { layout = made }
        return applyOrientation(made)
    }

    private func buildLayout() throws -> Layout {
        let mic = options.microphone ? AVCaptureDevice.default(for: .audio) : nil
        if options.microphone && mic == nil {
            throw CaptureError.message("No microphone is available on this device.")
        }
        if let id = options.deviceID {
            guard let device = AVCaptureDevice(uniqueID: id) else {
                throw CaptureError.message("The USB camera is not connected.")
            }
            return try configureSingle(device: device, mic: mic)
        }
        let back = options.allLenses && options.mode == .back ? Self.backCamera() : Self.camera(.back)
        let front = Self.camera(.front)
        if options.mode == .both, Self.isMultiCamSupported, let back, let front {
            for rung in Self.multiCamLadder {
                if let c = try? configureMultiCam(back: back, front: front, rung: rung, mic: mic) {
                    return c
                }
            }
        }
        let device: AVCaptureDevice?
        switch options.mode {
        case .front: device = front ?? back
        case .both, .back: device = back ?? front
        }
        guard let device else { throw CaptureError.message("No camera is available on this device.") }
        return try configureSingle(device: device, mic: mic)
    }

    static func camera(_ position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
    }

    /// The back camera that zooms through the most lenses, the ultra wide one included.
    static func backCamera() -> AVCaptureDevice? {
        let kinds: [AVCaptureDevice.DeviceType] = [
            .builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera,
        ]
        return kinds.lazy.compactMap { AVCaptureDevice.default($0, for: .video, position: .back) }.first
    }

    /// The first 8-bit 4:2:0 format of exactly `size` that runs at `fps` (and supports
    /// multi-cam when asked), preferring video range and formats that offer sRGB/BT.709.
    static func format(for device: AVCaptureDevice, size: Size, fps: Int, multiCam: Bool)
        -> AVCaptureDevice.Format?
    {
        let candidates = device.formats.filter { f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let sub = CMFormatDescriptionGetMediaSubType(f.formatDescription)
            let eightBit =
                sub == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                || sub == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            return d.width == size.width && d.height == size.height && eightBit
                && (!multiCam || f.isMultiCamSupported)
                && f.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate
                }
        }
        func score(_ f: AVCaptureDevice.Format) -> Int {
            var s = 0
            if CMFormatDescriptionGetMediaSubType(f.formatDescription)
                == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            {
                s += 2
            }
            if f.supportedColorSpaces.contains(.sRGB) { s += 1 }
            return s
        }
        return candidates.max { score($0) < score($1) }
    }

    private func apply(_ format: AVCaptureDevice.Format, to device: AVCaptureDevice, fps: Int) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        let frame = CMTime(value: 1, timescale: CMTimeScale(fps))
        device.activeVideoMinFrameDuration = frame
        device.activeVideoMaxFrameDuration = frame
        if format.isVideoHDRSupported {
            device.automaticallyAdjustsVideoHDREnabled = false
            device.isVideoHDREnabled = false
        }
        if format.supportedColorSpaces.contains(.sRGB) {
            device.activeColorSpace = .sRGB
        }
    }

    private static func coordinator(for device: AVCaptureDevice) -> AVCaptureDevice.RotationCoordinator {
        AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
    }

    /// Sets the current angle on `branch`'s connection and returns the angle it actually has.
    private func orient(_ branch: Branch) -> CGFloat {
        guard let conn = branch.connection else { return 0 }
        orient(conn, angle: branch.coordinator.videoRotationAngleForHorizonLevelCapture)
        return conn.videoRotationAngle
    }

    /// On the session queue: applies the current rotation to every data connection and stores
    /// the configuration with upright sizes. Frozen while a sink is attached (recording).
    private func applyOrientation(_ layout: Layout) -> CaptureConfiguration {
        let (recording, current) = lock.withLock { (sink != nil, configurationValue) }
        if recording, let current { return current }
        let mainAngle = orient(layout.main)
        let cameraAngle = layout.camera.map { orient($0) }
        let tracks = Self.trackSpecs(
            main: layout.main.size, mainAngle: mainAngle, camera: layout.camera?.size,
            cameraAngle: cameraAngle ?? 0, fps: layout.fps, microphone: layout.microphone)
        let config = CaptureConfiguration(
            recordingCase: layout.recordingCase, tracks: tracks, device: layout.device)
        lock.withLock { configurationValue = config }
        return config
    }

    /// The tracks a camera layout records, with each video size rotated upright for its angle.
    static func trackSpecs(
        main: Size, mainAngle: CGFloat, camera: Size?, cameraAngle: CGFloat, fps: Int, microphone: Bool
    ) -> [RecordingTrackSpec] {
        let m = uprightSize(main, angle: mainAngle)
        var tracks = [
            RecordingTrackSpec(
                id: RecordingTrackID.main, kind: .screen,
                video: RecordingVideoSpec(width: m.width, height: m.height, fps: fps), audio: nil)
        ]
        if let camera {
            let c = uprightSize(camera, angle: cameraAngle)
            tracks.append(
                RecordingTrackSpec(
                    id: RecordingTrackID.camera, kind: .camera,
                    video: RecordingVideoSpec(width: c.width, height: c.height, fps: fps), audio: nil))
        }
        if microphone { tracks.append(micTrack) }
        return tracks
    }

    private func videoOutput() -> AVCaptureVideoDataOutput {
        let out = AVCaptureVideoDataOutput()
        out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: SampleBuffers.pixelFormat420v]
        out.alwaysDiscardsLateVideoFrames = true
        return out
    }

    private func orient(_ conn: AVCaptureConnection, angle: CGFloat) {
        if conn.isVideoRotationAngleSupported(angle) { conn.videoRotationAngle = angle }
        if conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = false
        }
    }

    static func uprightSize(_ s: Size, angle: CGFloat) -> (width: Int, height: Int) {
        let quarter = Int((angle / 90).rounded()) & 3
        return quarter % 2 == 1 ? (Int(s.height), Int(s.width)) : (Int(s.width), Int(s.height))
    }

    private func configureMultiCam(
        back: AVCaptureDevice, front: AVCaptureDevice, rung: (back: Size, front: Size), mic: AVCaptureDevice?
    ) throws -> Layout {
        guard let backFormat = Self.format(for: back, size: rung.back, fps: options.fps, multiCam: true),
            let frontFormat = Self.format(for: front, size: rung.front, fps: options.fps, multiCam: true)
        else { throw CaptureError.message("no multi-cam format at this rung") }
        let session = AVCaptureMultiCamSession()
        session.beginConfiguration()
        var committed = false
        defer { if !committed { session.commitConfiguration() } }
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        Self.useAppAudioSession(session)

        let backInput = try AVCaptureDeviceInput(device: back)
        let frontInput = try AVCaptureDeviceInput(device: front)
        guard session.canAddInput(backInput), session.canAddInput(frontInput) else {
            throw CaptureError.message("cannot add both cameras")
        }
        session.addInputWithNoConnections(backInput)
        session.addInputWithNoConnections(frontInput)
        guard
            let backPort = backInput.ports(
                for: .video, sourceDeviceType: back.deviceType, sourceDevicePosition: .back
            )
            .first,
            let frontPort = frontInput.ports(
                for: .video, sourceDeviceType: front.deviceType, sourceDevicePosition: .front
            ).first
        else { throw CaptureError.message("no camera ports") }
        let backOut = videoOutput()
        let frontOut = videoOutput()
        guard session.canAddOutput(backOut), session.canAddOutput(frontOut) else {
            throw CaptureError.message("cannot add the camera outputs")
        }
        session.addOutputWithNoConnections(backOut)
        session.addOutputWithNoConnections(frontOut)
        let backConn = AVCaptureConnection(inputPorts: [backPort], output: backOut)
        let frontConn = AVCaptureConnection(inputPorts: [frontPort], output: frontOut)
        guard session.canAddConnection(backConn), session.canAddConnection(frontConn) else {
            throw CaptureError.message("cannot connect the cameras")
        }
        session.addConnection(backConn)
        session.addConnection(frontConn)

        var audioOut: AVCaptureAudioDataOutput?
        if let mic {
            let micInput = try AVCaptureDeviceInput(device: mic)
            guard session.canAddInput(micInput) else {
                throw CaptureError.message("cannot add the microphone")
            }
            session.addInputWithNoConnections(micInput)
            let port =
                micInput.ports(for: .audio, sourceDeviceType: mic.deviceType, sourceDevicePosition: .back)
                .first
                ?? micInput.ports.first { $0.mediaType == .audio }
            let out = AVCaptureAudioDataOutput()
            guard let port, session.canAddOutput(out) else {
                throw CaptureError.message("cannot add the microphone")
            }
            session.addOutputWithNoConnections(out)
            let conn = AVCaptureConnection(inputPorts: [port], output: out)
            guard session.canAddConnection(conn) else {
                throw CaptureError.message("cannot connect the microphone")
            }
            session.addConnection(conn)
            audioOut = out
        }
        try apply(backFormat, to: back, fps: options.fps)
        try apply(frontFormat, to: front, fps: options.fps)
        session.commitConfiguration()
        committed = true
        guard session.hardwareCost <= 1.0 else {
            throw CaptureError.message("hardware cost \(session.hardwareCost) is over 1.0")
        }
        let made = Layout(
            recordingCase: .twoCameras,
            device: RecordingDevice(id: back.uniqueID, name: back.localizedName),
            main: Branch(
                device: back, connection: backConn, size: rung.back, coordinator: Self.coordinator(for: back)),
            camera: Branch(
                device: front, connection: frontConn, size: rung.front,
                coordinator: Self.coordinator(for: front)),
            fps: options.fps, microphone: audioOut != nil)
        lock.withLock {
            sessionValue = session
            mainOutput = backOut
            cameraOutput = frontOut
            audioOutput = audioOut
            mainPortValue = backPort
            cameraPortValue = frontPort
        }
        return made
    }

    private func configureSingle(device: AVCaptureDevice, mic: AVCaptureDevice?) throws -> Layout {
        let size = Self.singleCameraSize
        let format = Self.format(for: device, size: size, fps: options.fps, multiCam: false)
        let session = AVCaptureSession()
        session.beginConfiguration()
        var committed = false
        defer { if !committed { session.commitConfiguration() } }
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        Self.useAppAudioSession(session)
        session.sessionPreset = Self.preset(
            exactFormat: format != nil,
            offers1080p: device.deviceType != .external && device.supportsSessionPreset(.hd1920x1080))
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CaptureError.message("The camera could not be used.") }
        session.addInput(input)
        let out = videoOutput()
        guard session.canAddOutput(out) else { throw CaptureError.message("The camera could not be used.") }
        session.addOutput(out)
        var audioOut: AVCaptureAudioDataOutput?
        if let mic {
            let micInput = try AVCaptureDeviceInput(device: mic)
            let a = AVCaptureAudioDataOutput()
            guard session.canAddInput(micInput), session.canAddOutput(a) else {
                throw CaptureError.message("The microphone could not be used.")
            }
            session.addInput(micInput)
            session.addOutput(a)
            audioOut = a
        }
        if let format { try apply(format, to: device, fps: options.fps) }
        Self.showMainLens(of: device)
        if options.multitasking, session.isMultitaskingCameraAccessSupported {
            session.isMultitaskingCameraAccessEnabled = true
        }
        session.commitConfiguration()
        committed = true
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        let frame = device.activeVideoMinFrameDuration.seconds
        let made = Layout(
            recordingCase: .oneCamera,
            device: RecordingDevice(id: device.uniqueID, name: device.localizedName),
            main: Branch(
                device: device, connection: out.connection(with: .video),
                size: format == nil ? Size(width: dims.width, height: dims.height) : size,
                coordinator: Self.coordinator(for: device)),
            camera: nil,
            fps: format == nil && frame > 0 ? Int((1 / frame).rounded()) : options.fps,
            microphone: audioOut != nil)
        let port = input.ports.first { $0.mediaType == .video }
        lock.withLock {
            sessionValue = session
            mainOutput = out
            cameraOutput = nil
            audioOutput = audioOut
            mainPortValue = port
            cameraPortValue = nil
        }
        return made
    }

    /// A camera without an exact 1080p format (a USB camera, the front camera of older iPads)
    /// records at the best preset it has.
    static func preset(exactFormat: Bool, offers1080p: Bool) -> AVCaptureSession.Preset {
        exactFormat ? .inputPriority : offers1080p ? .hd1920x1080 : .high
    }

    /// Only Swift's own code configures `AVAudioSession` (D.6): the capture session records
    /// through the app's session, which the Record screen sets to `.playAndRecord` with the
    /// `.videoRecording` mode, and never changes its category itself.
    private static func useAppAudioSession(_ session: AVCaptureSession) {
        session.usesApplicationAudioSession = true
        session.automaticallyConfiguresApplicationAudioSession = false
    }

    private static let micTrack = RecordingTrackSpec(
        id: RecordingTrackID.mic, kind: .mic, video: nil,
        audio: RecordingAudioSpec(sampleRate: audioSampleRate, channels: 1))

    // MARK: Start, stop

    /// Starts the session without delivering samples (for the preview before recording).
    func startPreview() async throws {
        _ = try await prepare()
        try await runSession()
    }

    /// Starts delivery with the orientation the last `prepare()` set (the `Recorder` declared
    /// those sizes to `recording_begin`), then freezes it until `stop()`.
    func start(sink: any CaptureSink, queue: DispatchQueue) async throws {
        _ = try await onSessionQueue { try self.configure(reorient: false) }
        let (main, cam, audio) = lock.withLock {
            () -> (AVCaptureVideoDataOutput?, AVCaptureVideoDataOutput?, AVCaptureAudioDataOutput?) in
            self.sink = sink
            return (mainOutput, cameraOutput, audioOutput)
        }
        main?.setSampleBufferDelegate(self, queue: queue)
        cam?.setSampleBufferDelegate(self, queue: queue)
        audio?.setSampleBufferDelegate(self, queue: queue)
        observeInterruptions()
        try await runSession()
    }

    private func runSession() async throws {
        guard session != nil else { throw CaptureError.message("The camera is not configured.") }
        let running = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            sessionQueue.async {
                guard let session = self.session else { return cont.resume(returning: false) }
                if !session.isRunning { session.startRunning() }
                cont.resume(returning: session.isRunning)
            }
        }
        if !running { throw CaptureError.message("The camera could not start.") }
    }

    /// Stops delivering samples, once a recording has the frames captured before now. The session
    /// keeps running for the preview; `endSession` stops it.
    func stop() async {
        let (keeps, steadied) = lock.withLock { (sink?.keepsEveryFrame ?? false, steadiness != .off) }
        if keeps {
            let asked = HostTime.nowNs()
            try? await Task.sleep(for: .milliseconds(Self.drainMilliseconds))
            let longest = steadied ? Self.longestDrainMilliseconds : Self.drainMilliseconds
            while lock.withLock({ lastMainNs }) < asked, session?.isRunning == true,
                HostTime.nowNs() - asked < Int64(longest) * 1_000_000
            {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        let outputs = lock.withLock { () -> [AVCaptureOutput] in
            sink = nil
            return [mainOutput, cameraOutput].compactMap { $0 } + [audioOutput].compactMap { $0 }
        }
        for o in outputs {
            (o as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
            (o as? AVCaptureAudioDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
        }
        removeObservers()
    }

    /// Stops the capture session (leaving the Record screen).
    func endSession() async {
        await stop()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                if let session = self.session, session.isRunning { session.stopRunning() }
                cont.resume()
            }
        }
    }

    // MARK: Interruptions

    private func observeInterruptions() {
        guard let session else { return }
        removeObservers()
        let center = NotificationCenter.default
        let tokens = [
            center.addObserver(
                forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil
            ) {
                [weak self] note in self?.interrupted(Self.interruption(from: note.userInfo))
            },
            center.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
            ) {
                [weak self] _ in self?.interrupted(.cameraNeeded("runtime error"))
            },
        ]
        lock.withLock { observers = tokens }
    }

    private func removeObservers() {
        let tokens = lock.withLock { () -> [any NSObjectProtocol] in
            defer { observers = [] }
            return observers
        }
        for t in tokens { NotificationCenter.default.removeObserver(t) }
    }

    /// Maps a `wasInterruptedNotification` to what the recorder should do. Going to the
    /// background is an ordinary stop (D.6 "Scene entered background"), not "the camera was
    /// needed elsewhere"; every other reason (another app or a call took the camera or the
    /// microphone, Split View, system pressure, or no reason given) is an interruption.
    static func interruption(from userInfo: [AnyHashable: Any]?) -> CaptureInterruption {
        let raw = (userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue
        guard let raw, let reason = AVCaptureSession.InterruptionReason(rawValue: raw) else {
            return .cameraNeeded("interrupted")
        }
        if reason == .videoDeviceNotAvailableInBackground { return .appInBackground }
        let described: [AVCaptureSession.InterruptionReason: String] = [
            .audioDeviceInUseByAnotherClient: "microphone in use by another client",
            .videoDeviceInUseByAnotherClient: "camera in use by another client",
            .videoDeviceNotAvailableWithMultipleForegroundApps:
                "camera unavailable with multiple foreground apps",
            .videoDeviceNotAvailableDueToSystemPressure: "system pressure",
        ]
        return .cameraNeeded(described[reason] ?? "interrupted (reason \(raw))")
    }

    private func interrupted(_ interruption: CaptureInterruption) {
        guard let sink = lock.withLock({ sink }) else { return }
        sink.captureInterrupted(interruption)
    }

    // MARK: Delegate (on the recorder's queue)

    private func hostNs(_ pts: CMTime) -> Int64 {
        guard let clock = session?.synchronizationClock else { return HostTime.ns(pts) }
        let host = CMClockGetHostTimeClock()
        if clock === host { return HostTime.ns(pts) }
        return HostTime.ns(CMSyncConvertTime(pts, from: clock, to: host))
    }

    private func trackID(for output: AVCaptureOutput) -> String? {
        lock.withLock {
            if output === mainOutput { return RecordingTrackID.main }
            if output === cameraOutput { return RecordingTrackID.camera }
            if output === audioOutput { return RecordingTrackID.mic }
            return nil
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let sink = lock.withLock({ sink }), let id = trackID(for: output) else { return }
        let h = hostNs(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        if id == RecordingTrackID.mic {
            sink.captureAudio(sampleBuffer, trackID: id, hostNs: h)
        } else if let pb = CMSampleBufferGetImageBuffer(sampleBuffer) {
            sink.captureVideo(pb, trackID: id, hostNs: h)
            if id == RecordingTrackID.main { lock.withLock { lastMainNs = h } }
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        guard let sink = lock.withLock({ sink }), let id = trackID(for: output) else { return }
        sink.captureDropped(trackID: id, count: 1)
    }
}

// MARK: Controls (iOS ADR-113)

extension CameraCaptureSource: CameraControls {
    var controls: (any CameraControls)? { self }

    private static let steadyModes: [Steadiness: [AVCaptureVideoStabilizationMode]] = [
        .off: [.off],
        .standard: [.standard, .lowLatency],
        .strong: [.cinematicExtendedEnhanced, .cinematicExtended, .cinematic],
    ]

    private static func steadyMode(_ s: Steadiness, _ format: AVCaptureDevice.Format)
        -> AVCaptureVideoStabilizationMode?
    {
        steadyModes[s]?.first { $0 == .off || format.isVideoStabilizationModeSupported($0) }
    }

    /// `videoZoomFactor` of the zoom people call 1×: a camera with an ultra wide lens starts there.
    private static func mainLensFactor(_ d: AVCaptureDevice) -> CGFloat {
        1 / max(d.displayVideoZoomFactorMultiplier, 0.01)
    }

    fileprivate static func showMainLens(of device: AVCaptureDevice) {
        setZoom(1, of: device, smoothly: false)
    }

    private static func setZoom(_ factor: Double, of d: AVCaptureDevice, smoothly: Bool) {
        let want = CGFloat(factor) * mainLensFactor(d)
        let z = min(max(want, d.minAvailableVideoZoomFactor), d.maxAvailableVideoZoomFactor)
        guard (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        if smoothly { d.ramp(toVideoZoomFactor: z, withRate: 6) } else { d.videoZoomFactor = z }
    }

    var abilities: CameraAbilities {
        guard let layout = lock.withLock({ layout }) else { return CameraAbilities() }
        let d = layout.main.device
        let format = d.activeFormat
        let one = Self.mainLensFactor(d)
        var a = CameraAbilities()
        let widest = Double(d.minAvailableVideoZoomFactor / one)
        let sensible = format.systemRecommendedVideoZoomRange.map { Double($0.upperBound / one) } ?? 5
        let closest = min(Double(d.maxAvailableVideoZoomFactor / one), max(sensible, 1))
        if closest > widest {
            a.zoom = widest...closest
            a.zoomStops = CameraAbilities.stops(
                in: a.zoom,
                lenses: d.virtualDeviceSwitchOverVideoZoomFactors.map { $0.doubleValue / Double(one) })
        }
        a.focuses = d.isFocusPointOfInterestSupported || d.isExposurePointOfInterestSupported
        let low = max(Double(d.minExposureTargetBias), -2)
        let high = min(Double(d.maxExposureTargetBias), 2)
        if low < high { a.exposure = low...high }
        a.light = d.hasTorch && d.isTorchModeSupported(.on) ? .torch : d.position == .front ? .screen : .none
        let modes: [Steadiness] = layout.camera == nil ? [.standard, .strong] : [.standard]
        if layout.main.connection?.isVideoStabilizationSupported == true {
            a.steadiness += modes.filter { Self.steadyMode($0, format) != nil }
        }
        return a
    }

    private var mainCamera: AVCaptureDevice? { mainDevice }

    func setZoom(_ factor: Double, smoothly: Bool) {
        sessionQueue.async { [self] in
            guard let d = mainCamera else { return }
            Self.setZoom(factor, of: d, smoothly: smoothly)
        }
    }

    func focus(at point: CGPoint, locked: Bool) {
        aim(at: point, focus: .autoFocus, exposure: .autoExpose, watch: !locked)
    }

    func focusAutomatically() {
        aim(
            at: CGPoint(x: 0.5, y: 0.5), focus: .continuousAutoFocus, exposure: .continuousAutoExposure,
            watch: false)
    }

    private func aim(
        at point: CGPoint, focus: AVCaptureDevice.FocusMode, exposure: AVCaptureDevice.ExposureMode,
        watch: Bool
    ) {
        sessionQueue.async { [self] in
            guard let d = mainCamera, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            if d.isFocusPointOfInterestSupported, d.isFocusModeSupported(focus) {
                d.focusPointOfInterest = point
                d.focusMode = focus
            }
            if d.isExposurePointOfInterestSupported, d.isExposureModeSupported(exposure) {
                d.exposurePointOfInterest = point
                d.exposureMode = exposure
            }
            d.isSubjectAreaChangeMonitoringEnabled = watch
        }
    }

    func setExposure(_ stops: Double) {
        sessionQueue.async { [self] in
            guard let d = mainCamera, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            d.setExposureTargetBias(
                min(max(Float(stops), d.minExposureTargetBias), d.maxExposureTargetBias),
                completionHandler: nil)
        }
    }

    func setLight(_ on: Bool) async -> Bool {
        (try? await onSessionQueue {
            guard let d = self.mainCamera, d.hasTorch else { return false }
            try d.lockForConfiguration()
            defer { d.unlockForConfiguration() }
            guard on, d.isTorchAvailable, d.isTorchModeSupported(.on) else {
                d.torchMode = .off
                return false
            }
            try d.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
            return true
        }) ?? false
    }

    func setSteadiness(_ s: Steadiness) async {
        try? await onSessionQueue {
            self.lock.withLock { self.steadiness = s }
            guard let (session, layout) = self.lock.withLock({ self.sessionAndLayout }) else { return }
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            for b in [layout.main, layout.camera].compactMap({ $0 }) { self.steady(b) }
            for c in session.connections where c.videoPreviewLayer != nil { self.steadyPreview(c) }
        }
    }

    private var sessionAndLayout: (AVCaptureSession, Layout)? {
        guard let sessionValue, let layout else { return nil }
        return (sessionValue, layout)
    }

    private func steady(_ b: Branch) {
        guard let c = b.connection, c.isVideoStabilizationSupported else { return }
        c.preferredVideoStabilizationMode = Self.steadyMode(steadiness, b.device.activeFormat) ?? .off
    }

    /// Steadying crops the recording, so the preview is steadied too and shows about what is kept.
    fileprivate func steadyPreview(_ connection: AVCaptureConnection?) {
        guard let connection, connection.isVideoStabilizationSupported else { return }
        connection.preferredVideoStabilizationMode = steadiness == .off ? .off : .previewOptimized
    }

    func setFrameRate(_ fps: Int) async {
        try? await onSessionQueue {
            guard let (session, layout) = self.lock.withLock({ self.sessionAndLayout }),
                layout.camera == nil, self.options.deviceID == nil
            else { return }
            let d = layout.main.device
            let rates = [min(fps, Self.highestFrameRate), 60, self.options.fps]
            let found = rates.lazy.filter { $0 <= max(fps, self.options.fps) }.compactMap { rate in
                Self.format(for: d, size: layout.main.size, fps: rate, multiCam: false).map { (rate, $0) }
            }.first
            guard let (rate, format) = found, rate != layout.fps else { return }
            let zoom = d.videoZoomFactor
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            try self.apply(format, to: d, fps: rate)
            Self.setZoom(Double(zoom / Self.mainLensFactor(d)), of: d, smoothly: false)
            self.steady(layout.main)
            self.lock.withLock { self.layout?.fps = rate }
        }
    }

    func onSceneChange(_ handler: (@Sendable () -> Void)?) {
        let device = mainDevice
        let old = lock.withLock { () -> (any NSObjectProtocol)? in
            defer { sceneObserver = nil }
            sceneChanged = handler
            return sceneObserver
        }
        if let old { NotificationCenter.default.removeObserver(old) }
        guard handler != nil, let device else { return }
        let token = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.subjectAreaDidChangeNotification, object: device, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.lock.withLock { self.sceneChanged }?()
        }
        lock.withLock { sceneObserver = token }
    }
}

/// Carries a preview layer onto the session queue; the layer is only touched there while the
/// connection is made.
nonisolated struct PreviewLayerHandle: @unchecked Sendable {
    let layer: AVCaptureVideoPreviewLayer
}
