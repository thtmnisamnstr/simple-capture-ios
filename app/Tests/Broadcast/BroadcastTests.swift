import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import Testing

@testable import SimpleCapture

/// ADR-058: the picture's geometry, the Record screen's stored choices, and a whole screen
/// recording, from the extension's `BroadcastTake` (fed synthetic ReplayKit-like buffers) to the
/// project a real engine made of it.
struct BroadcastGeometryTests {
    func apply(_ t: CGAffineTransform, _ p: CGPoint) -> CGPoint { p.applying(t) }

    @Test func upIsUntouched() {
        let p = BroadcastGeometry.plan(natural: CGSize(width: 100, height: 200), orientation: 1, region: nil)
        #expect(p.width == 100 && p.height == 200)
        #expect(!p.uprightLandscape)
        #expect(p.region == nil)
        #expect(apply(p.transform, CGPoint(x: 10, y: 20)) == CGPoint(x: 10, y: 20))
    }

    /// ADR-076: ReplayKit's key describes how the device is turned, so `.left` (8) buffers turn
    /// clockwise and `.right` (6) ones counter-clockwise, as WebRTC's screen capturer reads them
    /// (Left → `RTCVideoRotation_90`, Right → `_270`, clockwise). The earlier expectations here
    /// read the key as an image-file orientation (6 clockwise, 8 counter-clockwise), which is
    /// what turned an iPad recording held in portrait upside down.
    @Test func leftTurnsClockwiseAndRightCounterClockwise() {
        // A landscape screen stored portrait.
        let left = BroadcastGeometry.plan(
            natural: CGSize(width: 100, height: 200), orientation: 8, region: nil)
        #expect(left.width == 200 && left.height == 100)
        #expect(left.uprightLandscape)
        let c1 = apply(left.transform, .zero)
        #expect(abs(c1.x - 200) < 0.001 && abs(c1.y) < 0.001, "left: top-left goes to top-right")
        let right = BroadcastGeometry.plan(
            natural: CGSize(width: 100, height: 200), orientation: 6, region: nil)
        #expect(right.width == 200 && right.height == 100)
        let c2 = apply(right.transform, .zero)
        #expect(abs(c2.x) < 0.001 && abs(c2.y - 100) < 0.001, "right: top-left goes to bottom-left")
    }

    @Test func theTurnForEachKeyValue() {
        func angle(_ raw: UInt32?) -> Double {
            let t = BroadcastGeometry.orientationTransform(raw)
            return atan2(Double(t.b), Double(t.a))
        }
        #expect(abs(angle(nil)) < 1e-9 && abs(angle(1)) < 1e-9)
        #expect(abs(abs(angle(3)) - .pi) < 1e-9, "down: half turn")
        #expect(abs(angle(8) - .pi / 2) < 1e-9, "left: clockwise on screen (y down)")
        #expect(abs(angle(6) + .pi / 2) < 1e-9, "right: counter-clockwise on screen")
    }

    /// The owner's iPad (iPad8,1, held in portrait): ReplayKit hands over landscape buffers with
    /// a quarter-turn key, and the project's picture must come out portrait. Which quarter turn
    /// is upright is the device check in docs/MANUAL_TEST.md (screen recording step 4); here the
    /// two keys must give opposite turns of the same portrait frame.
    @Test func landscapeBuffersOfAPortraitIPadComeOutPortrait() {
        let natural = CGSize(width: 2388, height: 1668)
        let a = BroadcastGeometry.plan(natural: natural, orientation: 6, region: nil, maxLongSide: 1920)
        let b = BroadcastGeometry.plan(natural: natural, orientation: 8, region: nil, maxLongSide: 1920)
        #expect(!a.uprightLandscape && !b.uprightLandscape)
        #expect(a.height == 1920 && b.height == 1920 && a.width == b.width)
        // The stored top-left corner lands in opposite corners: 6 bottom-left, 8 top-right.
        let pa = apply(a.transform, .zero)
        let pb = apply(b.transform, .zero)
        #expect(abs(pa.x) < 0.5 && abs(pa.y - 1920) < 0.5, "6: \(pa)")
        #expect(abs(pb.x - Double(b.width)) < 1.5 && abs(pb.y) < 0.5, "8: \(pb)")
    }

    @Test func aSelectionCropsTheUprightPicture() {
        let r = CGRect(x: 0.5, y: 0.25, width: 0.5, height: 0.5)
        let p = BroadcastGeometry.plan(natural: CGSize(width: 100, height: 200), orientation: 1, region: r)
        #expect(p.width == 50 && p.height == 100)
        #expect(p.region == r)
        let origin = apply(p.transform, CGPoint(x: 50, y: 50))
        #expect(abs(origin.x) < 0.001 && abs(origin.y) < 0.001)
    }

    @Test func bigPicturesAreScaledToTheImportLimit() {
        let p = BroadcastGeometry.plan(
            natural: CGSize(width: 2000, height: 4000), orientation: 1, region: nil, maxLongSide: 1000)
        #expect(p.width == 500 && p.height == 1000)
    }

    @Test func unusableSelectionsRecordTheWholeScreen() {
        #expect(BroadcastGeometry.usableRegion(nil) == nil)
        #expect(BroadcastGeometry.usableRegion(CGRect(x: 0, y: 0, width: 1, height: 1)) == nil)
        #expect(BroadcastGeometry.usableRegion(CGRect(x: 0.5, y: 0.5, width: 0.01, height: 0.5)) == nil)
        #expect(BroadcastGeometry.usableRegion(CGRect(x: 2, y: 2, width: 0.5, height: 0.5)) == nil)
        let clipped = BroadcastGeometry.usableRegion(CGRect(x: 0.8, y: 0, width: 0.5, height: 0.5))
        #expect(clipped.map { abs($0.width - 0.2) < 0.0001 } == true)
    }

    @Test func theScreenFrameTurnsWithTheRecording() {
        let s = CGSize(width: 393, height: 852)
        let portrait = BroadcastGeometry.screenFrame(portraitSizePt: s, landscape: false, region: nil)
        #expect(portrait.frame == RectPt(x: 0, y: 0, w: 393, h: 852))
        #expect(portrait.region == nil)
        let landscape = BroadcastGeometry.screenFrame(
            portraitSizePt: s, landscape: true, region: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        #expect(landscape.frame == RectPt(x: 0, y: 0, w: 852, h: 393))
        #expect(landscape.region == RectPt(x: 426, y: 196.5, w: 426, h: 196.5))
    }
}

struct ScreenRecordingChoicesTests {
    @Test func defaultsRoundTrip() throws {
        let d = try #require(UserDefaults(suiteName: "screen-defaults-\(UUID().uuidString)"))
        #expect(ScreenRecordingDefaults.load(from: d) == ScreenRecordingDefaults())
        var v = ScreenRecordingDefaults()
        v.source = .screenCamera
        v.area = .selection
        v.selection = CGRect(x: 0.25, y: 0.125, width: 0.5, height: 0.5)
        v.camera = .back
        v.save(to: d)
        #expect(ScreenRecordingDefaults.load(from: d) == v)
        d.set("nonsense", forKey: ScreenRecordingDefaults.Keys.selection)
        #expect(ScreenRecordingDefaults.load(from: d).selection == ScreenRecordingDefaults.defaultSelection)
    }

    @Test func resizingKeepsTheOppositeCornerAndTheMinimum() {
        let r = CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
        let grown = SelectionEditor.resize(r, corner: .bottomTrailing, dx: 0.1, dy: 0.2)
        #expect(grown.minX == 0.2 && grown.minY == 0.2)
        #expect(abs(grown.width - 0.5) < 1e-9 && abs(grown.height - 0.6) < 1e-9)
        let squashed = SelectionEditor.resize(r, corner: .topLeading, dx: 0.9, dy: 0.9)
        #expect(abs(squashed.width - SelectionEditor.minSide) < 1e-9)
        #expect(abs(squashed.maxX - 0.6) < 1e-9)
        let past = SelectionEditor.resize(r, corner: .topLeading, dx: -1, dy: -1)
        #expect(past.minX == 0 && past.minY == 0)
    }

    @Test func movingStopsAtTheEdges() {
        let r = SelectionEditor.clamp(CGRect(x: 0.9, y: -0.3, width: 0.4, height: 0.4))
        #expect(abs(r.minX - 0.6) < 1e-9 && r.minY == 0 && abs(r.width - 0.4) < 1e-9)
    }
}

@Suite(.serialized) struct BroadcastImportTests {
    static let w = 128
    static let h = 256
    static let rate = 48_000

    /// Writes a 1 s recording through `BroadcastTake` the way ReplayKit calls it: 30 portrait
    /// frames, the microphone (mono) and the apps' sound (stereo), audio starting a little before
    /// the first frame.
    static func record(inbox: URL, request: BroadcastRequest?) throws -> BroadcastTake {
        let take = try BroadcastTake.start(inbox: inbox, request: request)
        let pool = try SampleBuffers.pool420v(width: w, height: h)
        let mono = try SampleBuffers.floatFormat(sampleRate: rate, channels: 1)
        let stereo = try SampleBuffers.floatFormat(sampleRate: rate, channels: 2)
        let base = HostTime.nowNs()
        let frameNs: Int64 = 33_333_333
        let chunk = 1024
        var audioNs = base - 10_000_000
        for i in 0..<30 {
            let t = base + Int64(i) * frameNs
            while audioNs < t + frameNs {
                let pts = HostTime.cmTime(ns: audioNs)
                take.append(try SampleBuffers.pcmBuffer(format: mono, frames: chunk, pts: pts), kind: .mic)
                take.append(
                    try SampleBuffers.pcmBuffer(format: stereo, frames: chunk, pts: pts), kind: .appAudio)
                audioNs += Int64(chunk) * 1_000_000_000 / Int64(rate)
            }
            take.append(try videoBuffer(pool: pool, hostNs: t), kind: .video, orientation: 1)
            // At the screen's own pace, as ReplayKit delivers it: the extension drops a frame
            // when the writer isn't ready (live input), so feeding 30 frames in 0.1 s made a
            // slow CI runner drop most of them.
            usleep(UInt32(frameNs / 1_000))
        }
        return take
    }

    static func videoBuffer(pool: CVPixelBufferPool, hostNs: Int64) throws -> CMSampleBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        let buffer = try #require(pb)
        CVPixelBufferLockBaseAddress(buffer, [])
        for plane in 0..<CVPixelBufferGetPlaneCount(buffer) {
            if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) {
                memset(
                    base, plane == 0 ? 120 : 128,
                    CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
                        * CVPixelBufferGetHeightOfPlane(buffer, plane))
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        var fd: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescriptionOut: &fd)
        var timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: HostTime.cmTime(ns: hostNs), decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescription: try #require(fd), sampleTiming: &timing,
            sampleBufferOut: &sb)
        return try #require(sb)
    }

    static func inbox() throws -> BroadcastInbox {
        let container = TestEngine.paths.tmp.appendingPathComponent(
            "group-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        return BroadcastInbox(container: container)
    }

    static let screen = ScreenInfo(
        name: "iPhone screen", scale: 2, portraitSizePt: CGSize(width: 64, height: 128))

    @Test func theExtensionWritesTracksAndAManifest() throws {
        let box = try Self.inbox()
        let take = try Self.record(inbox: box.root, request: nil)
        #expect(box.live()?.manifest.id == take.currentManifest.id, "running, touched recently")
        let m = take.finish()
        #expect(m.state == .finished)
        #expect(m.t0HostNs != nil)
        #expect(m.orientation == 1)
        let screen = try #require(m.tracks[BroadcastManifest.screen])
        #expect(screen.frames > 20, "frames \(screen.frames)")
        #expect(screen.firstSampleRecNs == 0)
        #expect(m.tracks[BroadcastManifest.mic] != nil)
        #expect(m.tracks[BroadcastManifest.appAudio] != nil)
        #expect(box.live() == nil)
        #expect(box.ready().map(\.manifest.id) == [m.id])
        #expect(BroadcastInbox.tracks(of: try #require(box.ready().first)) == m.tracks)
    }

    /// ADR-076: the first frame's key turns the picture; later changes are kept for diagnosis.
    @Test func orientationChangesAreRecordedAndTheFirstIsKept() throws {
        let box = try Self.inbox()
        let take = try BroadcastTake.start(inbox: box.root, request: nil)
        let pool = try SampleBuffers.pool420v(width: Self.w, height: Self.h)
        let base = HostTime.nowNs()
        let frameNs: Int64 = 33_333_333
        for i in 0..<12 {
            let o: UInt32 = i < 4 ? 1 : (i < 8 ? 6 : 1)
            take.append(
                try Self.videoBuffer(pool: pool, hostNs: base + Int64(i) * frameNs), kind: .video,
                orientation: o)
            usleep(UInt32(frameNs / 1_000))
        }
        let m = take.finish()
        #expect(m.orientation == 1)
        #expect(m.orientationChanges?.map(\.orientation) == [6, 1])
        let first = try #require(m.orientationChanges?.first)
        #expect(abs(first.recNs - 4 * frameNs) < 2_000_000, "at frame 4: \(first.recNs)")
        let reread = try BroadcastShared.read(
            BroadcastManifest.self, from: take.dir.appendingPathComponent(BroadcastShared.manifestName))
        #expect(reread.orientationChanges == m.orientationChanges)
    }

    @Test func aManifestWithoutChangesDecodes() throws {
        let json =
            #"{"id":"a","state":"finished","startedAt":"2026-12-04T10:00:00Z","#
            + #""touchedAt":"2026-12-04T10:00:01Z","orientation":6,"tracks":{},"version":1}"#
        let m = try BroadcastShared.decoder().decode(BroadcastManifest.self, from: Data(json.utf8))
        #expect(m.orientation == 6 && m.orientationChanges == nil)
    }

    @Test func anOldRequestIsIgnored() throws {
        let box = try Self.inbox()
        let old = BroadcastRequest(
            camera: .back, liveCamera: false, region: nil, fps: 60,
            requestedAt: Date(timeIntervalSinceNow: -3600))
        let take = try BroadcastTake.start(inbox: box.root, request: old)
        #expect(take.currentManifest.request == nil)
        take.finish()
        #expect(take.currentManifest.state == .failed, "no picture")
        #expect(box.empty().count == 1)
    }

    @Test func aCutOffRecordingIsImportedFromItsFiles() throws {
        let box = try Self.inbox()
        let take = try Self.record(inbox: box.root, request: nil)
        var m = take.currentManifest
        #expect(box.ready().isEmpty, "still running")
        // The system stopped the extension a minute ago: the manifest was never finished.
        m.touchedAt = Date(timeIntervalSinceNow: -60)
        try BroadcastShared.write(m, to: take.dir.appendingPathComponent(BroadcastShared.manifestName))
        let entry = try #require(box.ready().first)
        #expect(entry.manifest.state == .recording)
        let files = BroadcastInbox.tracks(of: entry)
        #expect(files[BroadcastManifest.screen]?.file == BroadcastTake.screenFile)
        #expect(files[BroadcastManifest.mic] != nil)
        take.finish()
    }

    /// A picture whose file could not be finished in time is still imported, up to its last
    /// fragment.
    @Test func aRecordingWhoseFilesWereNotFinishedInTimeIsKept() async throws {
        let box = try Self.inbox()
        let take = try Self.record(inbox: box.root, request: nil)
        let m = take.finish(timeoutS: 0)
        #expect(m.state == .finished && m.error == nil)
        #expect(m.tracks[BroadcastManifest.screen]?.file == BroadcastTake.screenFile)
        #expect(box.empty().isEmpty)
        #expect(box.ready().map(\.manifest.id) == [m.id])
    }

    @Test func aPictureThatCannotBeWrittenEndsTheRecording() throws {
        let box = try Self.inbox()
        let take = try BroadcastTake.start(inbox: box.root, request: nil)
        try FileManager.default.removeItem(at: take.dir)
        #expect(take.failure == nil)
        let pool = try SampleBuffers.pool420v(width: Self.w, height: Self.h)
        take.append(
            try Self.videoBuffer(pool: pool, hostNs: HostTime.nowNs()), kind: .video, orientation: 1)
        #expect(take.failure != nil)
    }

    @Test func aFailedImportLosesNothingAndCanBeTriedAgain() async throws {
        let box = try Self.inbox()
        let take = try Self.record(inbox: box.root, request: nil)
        take.finish()
        let entry = try #require(box.ready().first)
        let files = try FileManager.default.contentsOfDirectory(atPath: entry.dir.path).sorted()
        let backend = FakeRecordingBackend(root: try CaptureTestSupport.tempDir())
        defer { try? FileManager.default.removeItem(at: backend.root) }
        let camera = backend.root.appendingPathComponent("camera.mov")
        try FileManager.default.copyItem(
            at: entry.dir.appendingPathComponent(BroadcastTake.screenFile), to: camera)
        let importer = BroadcastImporter(
            entry: entry, inbox: box, backend: backend, projectsDir: TestEngine.paths.projects,
            screen: Self.screen,
            camera: BroadcastCameraTake(
                file: camera, firstSampleRecNs: 0, frames: 30, dropped: 0, width: Self.w, height: Self.h,
                fps: 30, device: RecordingDevice(id: "front", name: "Front Camera"), mirror: true),
            freeBytes: { _ in 50_000_000_000 })
        backend.failFinish = true
        let error = await #expect(throws: ImportError.self) { try await importer.run() }
        #expect(error?.localizedDescription.contains("finish failed on purpose") == true)
        #expect(error?.localizedDescription.contains("ScError") == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: entry.dir.path).sorted() == files)
        #expect(FileManager.default.fileExists(atPath: camera.path))

        backend.failFinish = false
        _ = try await importer.run()
        #expect(
            backend.result?.tracks.keys.sorted()
                == [
                    RecordingTrackID.camera, RecordingTrackID.deviceAudio, RecordingTrackID.mic,
                    RecordingTrackID.main,
                ].sorted())
        #expect(box.entries().isEmpty)
    }

    @Test func aSoundFileThatIsGoneIsLeftOut() throws {
        let box = try Self.inbox()
        let take = try Self.record(inbox: box.root, request: nil)
        take.finish()
        try FileManager.default.removeItem(at: take.dir.appendingPathComponent(BroadcastTake.micFile))
        let tracks = BroadcastInbox.tracks(of: try #require(box.ready().first))
        #expect(tracks.keys.sorted() == [BroadcastManifest.appAudio, BroadcastManifest.screen].sorted())
    }

    @Test @MainActor func aRecordingThatCannotBeReadDoesNotHoldUpTheNext() async throws {
        let box = try Self.inbox()
        let broken = try Self.record(inbox: box.root, request: nil)
        broken.finish()
        try Data("not a movie".utf8).write(to: broken.dir.appendingPathComponent(BroadcastTake.screenFile))
        let good = try Self.record(inbox: box.root, request: nil)
        good.finish()
        let backend = FakeRecordingBackend(root: try CaptureTestSupport.tempDir())
        defer { try? FileManager.default.removeItem(at: backend.root) }
        var imported = 0
        let recordings = ScreenRecordings(
            inbox: box, backend: backend, projectsDir: TestEngine.paths.projects, isActive: { true }
        ) { _, _, _ in imported += 1 }
        await recordings.refresh()
        #expect(imported == 0 && recordings.failure != nil)
        await recordings.refresh()
        #expect(imported == 1)
        #expect(box.entries().map(\.manifest.id) == [broken.currentManifest.id], "kept, not thrown away")
        await recordings.refresh()
        #expect(imported == 1 && recordings.saving == nil)
    }

    /// iOS stops the decoder of an app that leaves the screen or is locked.
    @Test @MainActor func anImportStoppedByLeavingGoesOnWhenTheAppIsBack() async throws {
        let box = try Self.inbox()
        try Self.record(inbox: box.root, request: nil).finish()
        let backend = FakeRecordingBackend(root: try CaptureTestSupport.tempDir())
        defer { try? FileManager.default.removeItem(at: backend.root) }
        var active = true
        var awake = false
        var imported = 0
        let recordings = ScreenRecordings(
            inbox: box, backend: backend, projectsDir: TestEngine.paths.projects, isActive: { active }
        ) { _, _, _ in imported += 1 }
        backend.failFinish = true
        backend.onBegin = {
            awake = ScreenAwake.shared.holders.contains("screen-recording")
            active = false
        }
        await recordings.refresh()
        #expect(imported == 0 && recordings.failure == nil, "nothing failed as far as the person can tell")
        #expect(awake && !ScreenAwake.shared.holders.contains("screen-recording"))

        // Back before the error is.
        active = true
        backend.onBegin = { recordings.leftScreen() }
        await recordings.refresh()
        #expect(imported == 0 && recordings.failure == nil)
        #expect(box.entries().count == 1)

        backend.failFinish = false
        backend.onBegin = nil
        active = true
        await recordings.refresh()
        #expect(imported == 1 && box.entries().isEmpty)
    }

    @Test @MainActor func aPictureThatCannotBeReadHalfwayDoesNotDeleteTheRecording() async throws {
        let box = try Self.inbox()
        let take = try Self.record(inbox: box.root, request: nil)
        take.finish()
        let screen = take.dir.appendingPathComponent(BroadcastTake.screenFile)
        let whole = try Data(contentsOf: screen)
        let backend = FakeRecordingBackend(root: try CaptureTestSupport.tempDir())
        defer { try? FileManager.default.removeItem(at: backend.root) }
        var imported = 0
        let recordings = ScreenRecordings(
            inbox: box, backend: backend, projectsDir: TestEngine.paths.projects, isActive: { true }
        ) { _, _, _ in imported += 1 }
        backend.onBegin = {
            try? Data(contentsOf: take.dir.appendingPathComponent(BroadcastTake.micFile)).write(to: screen)
        }
        await recordings.refresh()
        #expect(imported == 0 && recordings.failure != nil && box.entries().count == 1)

        backend.onBegin = nil
        try whole.write(to: screen)
        await recordings.refresh()
        #expect(imported == 1 && recordings.failure == nil && box.entries().isEmpty)
    }

    @Test @MainActor func failedRecordingsTakeTurnsAndWaitLongerEachTime() async throws {
        let box = try Self.inbox()
        for fps in [24, 30] {
            let request = BroadcastRequest(
                camera: nil, liveCamera: false, region: nil, fps: fps, requestedAt: Date())
            try Self.record(inbox: box.root, request: request).finish()
        }
        let backend = FakeRecordingBackend(root: try CaptureTestSupport.tempDir())
        defer { try? FileManager.default.removeItem(at: backend.root) }
        backend.failFinish = true
        var now = Date()
        let recordings = ScreenRecordings(
            inbox: box, backend: backend, projectsDir: TestEngine.paths.projects, isActive: { true },
            now: { now }
        ) { _, _, _ in }
        var tried: [Int?] = []
        func turn(after s: TimeInterval = 3) async {
            now += s
            let before = backend.calls.count
            await recordings.refresh()
            tried.append(backend.calls.count > before ? backend.spec?.tracks.first?.video?.fps : nil)
        }
        for _ in 0..<5 { await turn() }
        #expect(tried == [24, 30, 24, 30, nil])
        await turn(after: 60)
        #expect(tried.last == 24)
        await recordings.becameActive()
        await turn()
        #expect(tried.last == 24, "becoming active tried the other one at once")
    }

    @Test @MainActor func eachRecordingKeepsItsOwnCamera() async throws {
        let box = try Self.inbox()
        let backend = FakeRecordingBackend(root: try CaptureTestSupport.tempDir())
        defer { try? FileManager.default.removeItem(at: backend.root) }
        var withCamera: [Bool] = []
        let recordings = ScreenRecordings(
            inbox: box, backend: backend, projectsDir: TestEngine.paths.projects, isActive: { true }
        ) { _, _, camera in withCamera.append(camera) }
        func folder(_ name: String) -> URL { backend.root.appendingPathComponent(name) }
        func startCamera(_ name: String) async throws -> LiveScreenCamera {
            let camera = LiveScreenCamera(
                camera: .front, workDir: folder(name),
                makeSource: { AddYourselfSession.syntheticSource(microphone: false) },
                requestAccess: { true })
            try await camera.start()
            recordings.liveCamera = camera
            return camera
        }
        func record() async throws -> BroadcastTake {
            let request = BroadcastRequest(
                camera: .front, liveCamera: true, region: nil, fps: 30, requestedAt: Date())
            let take = try BroadcastTake.start(inbox: box.root, request: request)
            let pool = try SampleBuffers.pool420v(width: Self.w, height: Self.h)
            for i in 0..<30 {
                take.append(
                    try Self.videoBuffer(pool: pool, hostNs: HostTime.nowNs()), kind: .video, orientation: 1)
                if i == 1 { await recordings.refresh() }
                try await Task.sleep(for: .milliseconds(33))
            }
            return take
        }
        let first = try await startCamera("first")
        let take = try await record()
        #expect(first.broadcastID == take.currentManifest.id && recordings.cameraInUse)
        take.finish()
        backend.failFinish = true
        await recordings.refresh()
        #expect(recordings.failure != nil && !recordings.cameraInUse && !first.running)

        // The Record screen is closed and opened again.
        let second = try await startCamera("second")
        backend.failFinish = false
        await recordings.refresh()
        #expect(withCamera == [true] && box.entries().isEmpty)
        #expect(backend.result?.tracks[RecordingTrackID.camera] != nil)
        #expect(recordings.cameras.isEmpty && !FileManager.default.fileExists(atPath: folder("first").path))
        #expect(recordings.liveCamera === second && second.running)

        let empty = try await record()
        empty.finish()
        try FileManager.default.removeItem(at: empty.dir.appendingPathComponent(BroadcastTake.screenFile))
        await recordings.refresh()
        #expect(withCamera == [true] && box.entries().isEmpty && recordings.cameras.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder("second").path))
    }

    @Test func aSelectionBecomesACroppedRegionProject() async throws {
        let box = try Self.inbox()
        let region = CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        let request = BroadcastRequest(
            camera: nil, liveCamera: false, region: region, fps: 30, requestedAt: Date())
        let take = try Self.record(inbox: box.root, request: request)
        take.finish()
        let entry = try #require(box.ready().first)
        let summary = try await BroadcastImporter(
            entry: entry, inbox: box, backend: EngineRecordingBackend(client: TestEngine.client),
            projectsDir: TestEngine.paths.projects, screen: Self.screen, freeBytes: { _ in 50_000_000_000 }
        ).run()
        #expect(abs(Double(summary.durationNs) / 1e9 - 1.0) < 0.1, "duration \(summary.durationNs)")
        #expect(box.entries().isEmpty, "the recording's folder is removed")

        let tracks = URL(fileURLWithPath: summary.dir).appendingPathComponent("tracks")
        let video = try await ImportedFile.video(tracks.appendingPathComponent("screen-000.mov"))
        #expect(video.width == Self.w && video.height == Self.h / 2, "cropped \(video.width)×\(video.height)")
        #expect(video.codec == "hvc1")
        let project = try TestEngine.project(dir: summary.dir)
        #expect(project.state == .finalized)
        #expect(project.recording.ios == IosProvenance(origin: "broadcast"))
        // ADR-076: the first frame's key and ReplayKit's buffer size are kept for diagnosis.
        let raw = try JSONSerialization.jsonObject(
            with: Data(contentsOf: URL(fileURLWithPath: summary.dir).appendingPathComponent("project.json")))
        let ios = ((raw as? [String: Any])?["recording"] as? [String: Any])?["ios"] as? [String: Any]
        #expect(ios?["orientation"] as? Int == 1)
        #expect((ios?["natural_px"] as? [String: Int]) == ["w": Self.w, "h": Self.h])
        #expect(ios?["orientation_changes"] == nil)
        #expect(project.recording.tracks.map(\.id).sorted() == ["device_audio", "mic", "screen-000"])
        #expect(
            project.recording.screen.segments.first?.source
                == .region(
                    display_id: "ios:screen", scale: 2, region_pt: RectPt(x: 0, y: 64, w: 64, h: 64),
                    method: .crop))
        let item = try #require(try await TestEngine.libraryItem(dir: summary.dir))
        #expect(item.title == BroadcastImporter.projectTitle)
        let mic = try await CaptureTestSupport.audioInfo(tracks.appendingPathComponent("mic.mov"))
        #expect(mic.channels == 1 && mic.sampleRate == 48_000)
        let apps = try await CaptureTestSupport.audioInfo(tracks.appendingPathComponent("device_audio.mov"))
        #expect(apps.channels == 2)
    }

    @Test func theWholeScreenIsADisplayProject() async throws {
        let box = try Self.inbox()
        let take = try Self.record(inbox: box.root, request: nil)
        take.finish()
        let entry = try #require(box.ready().first)
        let summary = try await BroadcastImporter(
            entry: entry, inbox: box, backend: EngineRecordingBackend(client: TestEngine.client),
            projectsDir: TestEngine.paths.projects, screen: Self.screen, freeBytes: { _ in 50_000_000_000 }
        ).run()
        let project = try TestEngine.project(dir: summary.dir)
        #expect(
            project.recording.screen.segments.first?.source
                == .display(
                    display_id: "ios:screen", display_name: "iPhone screen", scale: 2,
                    frame_pt: RectPt(x: 0, y: 0, w: 64, h: 128)))
        #expect(project.camera_layout.overlays.isEmpty)
    }

    @Test func theSpecNamesTheLiveCameraUnmirroredForTheBackCamera() throws {
        let info = ImportClipInfo(
            naturalWidth: 100, naturalHeight: 200, preferredTransform: .identity, width: 100, height: 200,
            renderTransform: .identity, fps: 60, durationNs: 1_000_000_000, audioTrackCount: 0, isHDR: false)
        let m = BroadcastManifest(
            id: "x", state: .finished, startedAt: Date(), touchedAt: Date(),
            request: BroadcastRequest(
                camera: .back, liveCamera: true, region: nil, fps: 60, requestedAt: Date()),
            t0HostNs: 1, orientation: 1,
            tracks: [
                BroadcastManifest.screen: .init(
                    file: "screen.mov", firstSampleRecNs: 0, frames: 1, dropped: 0)
            ])
        let cam = BroadcastCameraTake(
            file: URL(fileURLWithPath: "/tmp/camera.mov"), firstSampleRecNs: 0, frames: 1, dropped: 0,
            width: 1920,
            height: 1080, fps: 30, device: RecordingDevice(id: "back", name: "Back Camera"), mirror: false)
        let (spec, out) = BroadcastImporter.spec(
            manifest: m, tracks: m.tracks, info: info, screen: Self.screen, camera: cam)
        #expect(out.fps == 60)
        #expect(spec.recordingCase == .screen)
        #expect(spec.tracks.map(\.id) == ["screen-000", "camera"])
        #expect(spec.tracks[1].mirror == false)
        #expect(spec.screen?.regionPt == nil)
        // ADR-076: the raw facts go to `recording.ios` for diagnosis.
        #expect(
            spec.screen?.capture
                == RecordingScreenCapture(
                    orientation: 1, naturalPx: SizePx(w: 100, h: 200), orientationChanges: []))
    }
}
