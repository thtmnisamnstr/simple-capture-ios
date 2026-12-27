import CoreMedia
import CoreVideo
import Foundation

/// Encodes a frame index into a picture that survives HEVC/H.264 compression: a 4 × 4 grid of
/// solid blocks, one bit each (Gray code, so one block changes per frame), bright for 1 and dark
/// for 0. The chroma identifies the track.
nonisolated enum SyntheticFrameCode {
    static let columns = 4
    static let rows = 4
    static let bits = columns * rows
    static let one: UInt8 = 200
    static let zero: UInt8 = 48

    static func gray(_ n: Int) -> Int { n ^ (n >> 1) }

    static func fromGray(_ g: Int) -> Int {
        var n = g
        var shift = g >> 1
        while shift != 0 {
            n ^= shift
            shift >>= 1
        }
        return n
    }

    /// Fills a 420v (bi-planar, video range) pixel buffer with the code for `index`.
    static func fill(_ pb: CVPixelBuffer, index: Int, cb: UInt8 = 128, cr: UInt8 = 128) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        let g = gray(index & ((1 << bits) - 1))
        if let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
            let w = CVPixelBufferGetWidthOfPlane(pb, 0)
            let h = CVPixelBufferGetHeightOfPlane(pb, 0)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            let base = y.assumingMemoryBound(to: UInt8.self)
            for row in 0..<h {
                let br = min(row * rows / max(h, 1), rows - 1)
                let line = base + row * stride
                for bc in 0..<columns {
                    let x0 = bc * w / columns
                    let x1 = (bc + 1) * w / columns
                    let bit = (g >> (br * columns + bc)) & 1
                    memset(line + x0, Int32(bit == 1 ? one : zero), x1 - x0)
                }
            }
        }
        if let uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1) {
            let w = CVPixelBufferGetWidthOfPlane(pb, 1)
            let h = CVPixelBufferGetHeightOfPlane(pb, 1)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
            let base = uv.assumingMemoryBound(to: UInt8.self)
            for row in 0..<h {
                let line = base + row * stride
                for x in 0..<w {
                    line[2 * x] = cb
                    line[2 * x + 1] = cr
                }
            }
        }
    }

    /// Reads the index back from a 420v or 420f frame (after decoding).
    static func decode(_ pb: CVPixelBuffer) -> Int? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard CVPixelBufferGetPlaneCount(pb) >= 1, let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)
        else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0)
        let h = CVPixelBufferGetHeightOfPlane(pb, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let base = y.assumingMemoryBound(to: UInt8.self)
        let threshold = (Int(one) + Int(zero)) / 2
        var g = 0
        for br in 0..<rows {
            for bc in 0..<columns {
                let cx = (2 * bc + 1) * w / (2 * columns)
                let cy = (2 * br + 1) * h / (2 * rows)
                if Int(base[cy * stride + cx]) > threshold { g |= 1 << (br * columns + bc) }
            }
        }
        return fromGray(g)
    }
}

/// Generated input for the simulator and tests (docs/PLAN.md D.7): a main track and an optional
/// camera track whose pictures encode the frame index, and a 48 kHz mono click track (a 10 ms
/// 1 kHz burst at every whole second). Timestamps are on a fixed host-clock grid from the start,
/// so the click at second `k` belongs with main frame `k × fps`.
nonisolated final class SyntheticCaptureSource: CaptureSource, @unchecked Sendable {
    struct Options: Equatable, Sendable {
        var mainWidth = 1920
        var mainHeight = 1080
        /// nil records one camera.
        var cameraSize: (width: Int, height: Int)? = (1280, 720)
        var fps = 30
        var microphone = true
        var sampleRate = 48_000
        /// Camera frames are presented this much after the main frame of the same index.
        var cameraOffsetNs: Int64 = 0
        /// What the pretended camera can do (`CameraControls`).
        var abilities = CameraAbilities(
            zoom: 0.5...10, zoomStops: [0.5, 1, 2, 5], focuses: true, exposure: -2...2, light: .torch,
            steadiness: Steadiness.allCases)

        static func == (a: Options, b: Options) -> Bool {
            a.mainWidth == b.mainWidth && a.mainHeight == b.mainHeight
                && a.cameraSize?.width == b.cameraSize?.width
                && a.cameraSize?.height == b.cameraSize?.height && a.fps == b.fps
                && a.microphone == b.microphone
                && a.sampleRate == b.sampleRate && a.cameraOffsetNs == b.cameraOffsetNs
                && a.abilities == b.abilities
        }
    }

    static let clickHz = 1_000.0
    static let clickSeconds = 0.010

    let options: Options
    private let lock = NSLock()
    private var queue: DispatchQueue?
    private var sink: (any CaptureSink)?
    private var timer: (any DispatchSourceTimer)?
    private var startHostNs: Int64 = 0
    private var nextFrame = 0
    private var audioWritten: Int64 = 0
    private var mainPool: CVPixelBufferPool?
    private var cameraPool: CVPixelBufferPool?
    private var audioFormat: CMAudioFormatDescription?
    private var running = false
    private var cameraState = CameraState()
    private var sceneChanged: (@Sendable () -> Void)?

    /// What the controls were last set to, for tests.
    struct CameraState: Equatable, Sendable {
        var zoom = 1.0
        var focus: CGPoint?
        var focusLocked = false
        var exposure = 0.0
        var light = false
        var steadiness = Steadiness.off
        var fps: Int?
    }

    init(options: Options = Options()) {
        self.options = options
    }

    var hardwareCost: Double { 0 }

    var frameNs: Int64 { Int64((1e9 / Double(max(options.fps, 1))).rounded()) }

    func prepare() async throws -> CaptureConfiguration {
        configuration
    }

    var configuration: CaptureConfiguration {
        var tracks = [
            RecordingTrackSpec(
                id: RecordingTrackID.main, kind: .screen,
                video: RecordingVideoSpec(
                    width: options.mainWidth, height: options.mainHeight, fps: options.fps),
                audio: nil)
        ]
        if let cam = options.cameraSize {
            tracks.append(
                RecordingTrackSpec(
                    id: RecordingTrackID.camera, kind: .camera,
                    video: RecordingVideoSpec(width: cam.width, height: cam.height, fps: options.fps),
                    audio: nil))
        }
        if options.microphone {
            tracks.append(
                RecordingTrackSpec(
                    id: RecordingTrackID.mic, kind: .mic, video: nil,
                    audio: RecordingAudioSpec(sampleRate: options.sampleRate, channels: 1)))
        }
        return CaptureConfiguration(
            recordingCase: options.cameraSize == nil ? .oneCamera : .twoCameras, tracks: tracks,
            device: RecordingDevice(id: "ios:synthetic", name: "Synthetic camera"))
    }

    func start(sink: any CaptureSink, queue: DispatchQueue) async throws {
        lock.withLock { self.queue = queue }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            queue.async {
                cont.resume(with: Result { try self.begin(sink: sink, queue: queue) })
            }
        }
    }

    /// On `queue`.
    private func begin(sink: any CaptureSink, queue: DispatchQueue) throws {
        mainPool = try SampleBuffers.pool420v(width: options.mainWidth, height: options.mainHeight)
        cameraPool = try options.cameraSize.map {
            try SampleBuffers.pool420v(width: $0.width, height: $0.height)
        }
        audioFormat =
            options.microphone
            ? try SampleBuffers.floatFormat(sampleRate: options.sampleRate, channels: 1) : nil
        self.sink = sink
        nextFrame = 0
        audioWritten = 0
        startHostNs = HostTime.nowNs()
        running = true
        let t = DispatchSource.makeTimerSource(queue: queue)
        let interval = max(frameNs / 2, 1_000_000)
        t.schedule(deadline: .now(), repeating: .nanoseconds(Int(interval)), leeway: .milliseconds(1))
        t.setEventHandler { self.tick() }
        timer = t
        t.resume()
    }

    func stop() async {
        guard let queue = onQueueState() else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async {
                if self.running {
                    self.tick()
                    self.running = false
                    self.timer?.cancel()
                    self.timer = nil
                    self.sink = nil
                }
                cont.resume()
            }
        }
    }

    /// Test hook: behave as if another app took the camera (or the app went to the background).
    func simulateInterruption(_ interruption: CaptureInterruption = .cameraNeeded("synthetic interruption")) {
        guard let queue = onQueueState() else { return }
        queue.async {
            guard self.running else { return }
            self.sink?.captureInterrupted(interruption)
        }
    }

    var camera: CameraState { lock.withLock { cameraState } }

    /// Test hook: the scene changed after a tap to focus.
    func simulateSceneChange() {
        lock.withLock { sceneChanged }?()
    }

    private func onQueueState() -> DispatchQueue? {
        lock.withLock { queue }
    }

    /// Emits every frame and audio sample whose host time has passed.
    private func tick() {
        guard running, let sink else { return }
        let now = HostTime.nowNs()
        while startHostNs + Int64(nextFrame) * frameNs <= now {
            let n = nextFrame
            let host = startHostNs + Int64(n) * frameNs
            if let pb = makeFrame(pool: mainPool, index: n, cb: 128, cr: 128) {
                sink.captureVideo(pb, trackID: RecordingTrackID.main, hostNs: host)
            } else {
                sink.captureDropped(trackID: RecordingTrackID.main, count: 1)
            }
            if cameraPool != nil {
                if let pb = makeFrame(pool: cameraPool, index: n, cb: 90, cr: 170) {
                    sink.captureVideo(
                        pb, trackID: RecordingTrackID.camera, hostNs: host + options.cameraOffsetNs)
                } else {
                    sink.captureDropped(trackID: RecordingTrackID.camera, count: 1)
                }
            }
            nextFrame += 1
        }
        guard let audioFormat else { return }
        let rate = Int64(options.sampleRate)
        let due = AudioGapFiller.nsToFrames(now - startHostNs, rate: rate)
        while audioWritten < due {
            let n = Int(min(due - audioWritten, rate / 10))
            let first = audioWritten
            let host = startHostNs + AudioGapFiller.framesToNs(first, rate: rate)
            guard
                let sb = try? SampleBuffers.pcmBuffer(
                    format: audioFormat, frames: n, pts: HostTime.cmTime(ns: host),
                    fill: { raw in Self.clicks(into: raw, firstSample: first, rate: rate) })
            else { return }
            sink.captureAudio(sb, trackID: RecordingTrackID.mic, hostNs: host)
            audioWritten += Int64(n)
        }
    }

    private func makeFrame(pool: CVPixelBufferPool?, index: Int, cb: UInt8, cr: UInt8) -> CVPixelBuffer? {
        guard let pool else { return nil }
        var pb: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb) == kCVReturnSuccess, let pb
        else { return nil }
        SyntheticFrameCode.fill(pb, index: index, cb: cb, cr: cr)
        SampleBuffers.tagBT709(pb)
        return pb
    }

    /// Mono float samples: a 1 kHz burst for the first 10 ms of every second, silence otherwise.
    static func clicks(into raw: UnsafeMutableRawBufferPointer, firstSample: Int64, rate: Int64) {
        let out = raw.bindMemory(to: Float.self)
        let clickLen = Int64(Double(rate) * clickSeconds)
        for i in 0..<out.count {
            let s = firstSample + Int64(i)
            let inSecond = s % rate
            if inSecond < clickLen {
                out[i] = Float(0.8 * sin(2 * Double.pi * clickHz * Double(inSecond) / Double(rate)))
            }
        }
    }
}

extension SyntheticCaptureSource: CameraControls {
    var controls: (any CameraControls)? { self }
    var abilities: CameraAbilities { options.abilities }

    private func change(_ body: (inout CameraState) -> Void) {
        lock.withLock { body(&cameraState) }
    }

    func setZoom(_ factor: Double, smoothly: Bool) { change { $0.zoom = factor } }

    func focus(at point: CGPoint, locked: Bool) {
        change {
            $0.focus = point
            $0.focusLocked = locked
        }
    }

    func focusAutomatically() {
        change {
            $0.focus = nil
            $0.focusLocked = false
        }
    }

    func setExposure(_ stops: Double) { change { $0.exposure = stops } }

    func setLight(_ on: Bool) async -> Bool {
        change { $0.light = on }
        return on
    }

    func setSteadiness(_ s: Steadiness) async { change { $0.steadiness = s } }

    func setFrameRate(_ fps: Int) async { change { $0.fps = fps } }

    func onSceneChange(_ handler: (@Sendable () -> Void)?) {
        lock.withLock { sceneChanged = handler }
    }
}
