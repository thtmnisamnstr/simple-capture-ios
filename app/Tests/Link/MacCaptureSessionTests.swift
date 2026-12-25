import AVFoundation
import Foundation
import SCLink
import SCLinkProtocol
import Testing

@testable import SimpleCapture

/// iOS ADR-071: "Record for this Mac" as the link's `CaptureProvider`, driven the way the Mac's
/// helper drives it (desktop ADR-086 D8), with synthetic sources, the real recorder and
/// capture-folder backend, a fake audio session and an injected wall clock.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(3)))
struct MacCaptureSessionTests {
    static let macA = ConnectedPeer(
        role: "mac", app: "simple-capture 1", deviceID: "a1a1a1a1a1a1a1a1", deviceName: "Mac A",
        model: "Mac15,3")
    static let macB = ConnectedPeer(
        role: "mac", app: "simple-capture 1", deviceID: "b2b2b2b2b2b2b2b2", deviceName: "Mac B",
        model: "Mac15,3")
    static let s1 = "0123456789abcdef"
    static let s2 = "fedcba9876543210"
    /// Mac host time is phone host time − 5 s.
    static let gap: Int64 = 5_000_000_000

    static func macNow() -> Int64 { HostTime.nowNs() - gap }

    /// A value read from the recorder's queue.
    final class Locked<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: T
        init(_ value: T) { stored = value }
        var value: T {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    @MainActor
    final class World {
        let root: URL
        var now = Date(timeIntervalSince1970: 2_000_000_000)
        private let freeBox = Locked<Int64>(64_000_000_000)
        var free: Int64 {
            get { freeBox.value }
            set { freeBox.value = newValue }
        }
        let audio = FakeAudioSession()
        var session: MacCaptureSession!
        /// What the session asked of the screen's idle timer, in order.
        var awake: [Bool] = []

        init() throws {
            root = try LinkFixtures.tempDir("captures")
            let env = MacCaptureEnvironment(
                makeSource: { MacCaptureEnvironment.syntheticSource(camera: $0 != nil, microphone: $1) },
                audioSession: audio,
                recorderEnvironment: RecorderEnvironment(
                    thermalState: { .nominal }, freeBytes: { [freeBox] _ in freeBox.value },
                    checkIntervalMs: 50),
                device: CaptureDevice(name: "Test iPhone", model: "iPhone17,1", id: "phone-1"),
                now: { [unowned self] in self.now }, macLostAfter: 600, watchdogEvery: .seconds(3600),
                setScreenAwake: { [unowned self] in self.awake.append($0) })
            session = MacCaptureSession(store: CaptureStore(root: root), environment: env)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        func arm(
            _ s: String = MacCaptureSessionTests.s1, mic: Bool = true, camera: CaptureLens? = nil,
            from peer: ConnectedPeer = MacCaptureSessionTests.macA
        ) async throws -> [CaptureTrackInfo] {
            try await session.arm(
                CapArmRequest(
                    id: 1, session: s, mic: mic, camera: camera, title: "Demo", macProjectID: "p-1"),
                from: peer)
        }

        /// Arms, syncs and starts `s`, then lets samples arrive.
        func record(_ s: String = MacCaptureSessionTests.s1, camera: CaptureLens? = nil) async throws {
            _ = try await arm(s, mic: camera == nil, camera: camera)
            try sync(s)
            let start = CapStartRequest(id: 3, session: s, startMacNs: MacCaptureSessionTests.macNow())
            #expect(try session.start(start, from: MacCaptureSessionTests.macA) == .recording)
            try await Task.sleep(for: .milliseconds(400))
        }

        func sync(
            _ s: String = MacCaptureSessionTests.s1, from peer: ConnectedPeer = MacCaptureSessionTests.macA
        ) throws {
            let state = try session.sync(
                CapSyncRequest(
                    id: 2, session: s, anchorMacNs: MacCaptureSessionTests.macNow(),
                    offsetNs: MacCaptureSessionTests.gap, skewPpm: 0,
                    rttNs: 1_000_000),
                from: peer)
            #expect(state == .armed || state == .recording)
        }

        func stop(_ s: String = MacCaptureSessionTests.s1) async throws -> CaptureStopResult {
            try await session.stop(
                CapStopRequest(id: 9, session: s, atMacNs: MacCaptureSessionTests.macNow()),
                from: MacCaptureSessionTests.macA)
        }

        func manifest(_ s: String) throws -> CaptureManifest {
            let url = root.appendingPathComponent(s).appendingPathComponent(CaptureManifest.fileName)
            return try EngineJSON.decode(CaptureManifest.self, from: Data(contentsOf: url), strict: true)
        }

        func waitForState(_ state: CaptureState) async throws {
            try await LinkFixtures.waitUntil("state \(state.rawValue)", timeout: .seconds(30)) {
                self.session.state == state
            }
        }
    }

    /// The link code a call throws, or nil.
    static func code(_ body: () async throws -> Void) async -> LinkErrorCode? {
        do {
            try await body()
            return nil
        } catch let e as LinkCaptureError {
            return e.code
        } catch {
            Issue.record("unexpected error \(error)")
            return nil
        }
    }

    /// ADR-093: closing the screen ends the mode, except for a take a Mac already started.
    @Test func closingTheScreenEndsTheModeUnlessATakeIsUnderWay() async throws {
        let w = try World()
        defer { w.remove() }
        let session = w.session!
        await session.enter(
            CaptureOfferRoles(mic: true, camera: nil), macID: Self.macA.deviceID, macName: "Mac A")
        _ = try session.hello(from: Self.macA)
        await session.screenHidden()
        #expect(session.state == .idle && session.txt.isEmpty)
        #expect(await Self.code { _ = try session.hello(from: Self.macA) } == .notReady)
        #expect(await Self.code { _ = try await w.arm() } == .notReady)

        session.screenShown()
        await session.enter(
            CaptureOfferRoles(mic: true, camera: nil), macID: Self.macA.deviceID, macName: "Mac A")
        try await w.record()
        await session.screenHidden()
        #expect(session.state == .recording && session.holdsListener, "the take goes on")
        #expect(session.targetName == "Mac A", "the banner names the Mac")
        _ = try await w.stop()
        try await LinkFixtures.waitUntil("the mode ended") { session.roles == nil }
        #expect(!w.audio.active)
        #expect(session.status(from: Self.macA).state == .finished, "the Mac can still ask")
        #expect(await Self.code { _ = try await w.arm(Self.s2) } == .notReady, "no new take unseen")
    }

    @Test func onlyTheChosenMacSeesTheCamera() async throws {
        let w = try World()
        defer { w.remove() }
        let session = w.session!
        await session.enter(
            CaptureOfferRoles(mic: false, camera: .front), macID: Self.macA.deviceID, macName: "Mac A")
        #expect(await Self.code { try session.allowPreview(to: Self.macA) } == nil)
        #expect(await Self.code { try session.allowPreview(to: Self.macB) } == .notReady)
        let nobody = ConnectedPeer(
            role: "mac", app: "simple-capture 1", deviceID: nil, deviceName: nil, model: nil)
        #expect(await Self.code { try session.allowPreview(to: nobody) } == .notReady)
        await session.leave()
        #expect(await Self.code { try session.allowPreview(to: Self.macA) } == .notReady)
    }

    @Test func everyTransitionFromWaitingToMerged() async throws {
        let w = try World()
        defer { w.remove() }
        let session = w.session!
        #expect(session.state == .idle)
        #expect(await Self.code { _ = try session.hello(from: Self.macA) } == .notReady)

        await session.enter(
            CaptureOfferRoles(mic: true, camera: nil), macID: Self.macA.deviceID, macName: "Mac A")
        #expect(session.state == .waiting)
        #expect(session.txt == ["cap": "m"])
        #expect(!session.holdsListener)

        let offer = try session.hello(from: Self.macA)
        #expect(offer.mic && offer.camera == nil && offer.state == .connected && offer.session == nil)
        #expect(offer.freeBytes == 0, "free space stays on the phone (ADR-093)")
        #expect(session.state == .connected && session.macName == "Mac A")
        #expect(
            await Self.code { _ = try session.hello(from: Self.macB) } == .notReady, "only the screen's Mac")

        let tracks = try await w.arm()
        #expect(tracks == [CaptureTrackInfo(kind: "mic", codec: "aac", sampleRate: 48_000)])
        #expect(session.state == .armed && session.holdsListener)
        #expect(w.audio.active, "the audio session is begun at arm")
        #expect(try await w.arm() == tracks, "arming again answers the same")
        #expect(try session.hello(from: Self.macA).session == Self.s1)
        #expect(
            await Self.code {
                _ = try session.pause(CapPauseRequest(id: 4, session: Self.s1, atMacNs: 1), from: Self.macA)
            } == .changed)

        try w.sync()
        let start = Self.macNow()
        #expect(
            try session.start(CapStartRequest(id: 3, session: Self.s1, startMacNs: start), from: Self.macA)
                == .recording)
        #expect(
            try session.start(CapStartRequest(id: 3, session: Self.s1, startMacNs: start), from: Self.macA)
                == .recording)
        #expect(
            await Self.code {
                _ = try session.start(
                    CapStartRequest(id: 3, session: Self.s1, startMacNs: start + 1), from: Self.macA)
            } == .changed)
        try await Task.sleep(for: .milliseconds(400))
        #expect(session.elapsedNs > 0)

        let pauseAt = Self.macNow()
        #expect(
            try session.pause(CapPauseRequest(id: 4, session: Self.s1, atMacNs: pauseAt), from: Self.macA)
                == .paused)
        #expect(
            try session.pause(CapPauseRequest(id: 4, session: Self.s1, atMacNs: pauseAt), from: Self.macA)
                == .paused)
        try await Task.sleep(for: .milliseconds(200))
        let resumeAt = Self.macNow()
        #expect(
            try session.resume(CapResumeRequest(id: 5, session: Self.s1, atMacNs: resumeAt), from: Self.macA)
                == .recording)
        #expect(
            try session.resume(CapResumeRequest(id: 5, session: Self.s1, atMacNs: resumeAt), from: Self.macA)
                == .recording)
        let status = session.status(from: Self.macA)
        #expect(status.state == .recording && status.session == Self.s1 && status.ended == nil)
        try await Task.sleep(for: .milliseconds(400))

        let result = try await w.stop()
        #expect(
            result.project == "cap-\(Self.s1)" && result.ended == CaptureEnded.stopped
                && result.totalBytes > 0)
        #expect(session.state == .finished && !session.holdsListener)
        #expect(!w.audio.active, "Mic mode gives the audio session back once finished")
        #expect(try await w.stop() == result, "a replayed stop answers as the first time")
        #expect(try await w.arm() == tracks, "a replayed arm after the take answers the same")
        #expect(session.state == .finished, "and changes nothing")
        #expect(
            try session.sync(
                CapSyncRequest(id: 2, session: Self.s1, anchorMacNs: 0, offsetNs: 0, skewPpm: 0, rttNs: 0),
                from: Self.macA) == .finished)
        #expect(
            try session.pause(CapPauseRequest(id: 4, session: Self.s1, atMacNs: 1), from: Self.macA)
                == .finished)

        let m = try w.manifest(Self.s1)
        #expect(m.session == Self.s1 && m.mac_device_id == Self.macA.deviceID && m.start_mac_ns == start)
        #expect(m.pauses_mac == [[pauseAt, resumeAt]])
        #expect(m.tracks.map(\.kind) == [.mic] && m.ended == CaptureEnded.stopped)
        #expect(m.device.id == "phone-1")
        #expect(session.status(from: Self.macA).ended == CaptureEnded.stopped)

        let listed = session.list(from: Self.macA)
        #expect(
            listed == [
                CaptureSummary(
                    session: Self.s1, project: "cap-\(Self.s1)", macProjectID: "p-1", state: .finished,
                    bytes: result.totalBytes, merged: false)
            ])
        #expect(
            session.uncollected.isEmpty, "the finished capture on screen is shown by the status, not listed")

        session.sendingProgress(Self.s1, 0.4)
        #expect(session.sending == 0.4)
        #expect(w.session.store.markMerged(Self.s1, at: w.now))
        session.markedMerged(Self.s1)
        #expect(session.merged && session.uncollected.isEmpty)
        #expect(session.list(from: Self.macA).first?.merged == true)

        // A new arm after a finished capture starts a new session.
        _ = try await w.arm(Self.s2)
        #expect(session.state == .armed && !session.merged)
        #expect(
            try await session.cancel(CapCancelRequest(id: 7, session: Self.s2), from: Self.macA) == .connected
        )
        #expect(!FileManager.default.fileExists(atPath: w.root.appendingPathComponent(Self.s2).path))

        // Cancel of a finished capture deletes it.
        #expect(
            try await session.cancel(CapCancelRequest(id: 7, session: Self.s1), from: Self.macA) == .connected
        )
        #expect(session.captures.isEmpty)

        await session.leave()
        #expect(session.state == .idle && session.txt.isEmpty)
    }

    /// ADR-092: the microphone is off on this device, so nothing it hears is recorded.
    @Test func cameraModeWithoutTheMicrophoneRecordsNoSound() async throws {
        let w = try World()
        defer { w.remove() }
        await w.session.enter(CaptureOfferRoles(mic: false, camera: .back), macID: nil, macName: "Mac A")
        #expect(w.session.txt == ["cap": "c"])
        #expect(w.session.cameraSource == nil, "synthetic sources have no preview")
        #expect(await Self.code { _ = try await w.arm(mic: true, camera: nil) } == .notReady)
        #expect(await Self.code { _ = try await w.arm(mic: false, camera: nil) } == .badRequest)
        let tracks = try await w.arm(mic: false, camera: .back)
        #expect(
            tracks == [
                CaptureTrackInfo(kind: "camera", codec: "hevc", width: 320, height: 180, fps: 30)
            ])
        try w.sync()
        _ = try w.session.start(
            CapStartRequest(id: 3, session: Self.s1, startMacNs: Self.macNow()), from: Self.macA)
        try await Task.sleep(for: .milliseconds(500))
        _ = try await w.stop()
        #expect(try w.manifest(Self.s1).tracks.map(\.kind) == [.camera])
        #expect(!w.audio.active)
        await w.session.leave()
    }

    @Test func cameraModeWithTheMicrophoneRecordsBoth() async throws {
        let w = try World()
        defer { w.remove() }
        await w.session.enter(CaptureOfferRoles(mic: true, camera: .back), macID: nil, macName: "Mac A")
        #expect(try await w.arm(mic: false, camera: .back).map(\.kind) == ["camera", "mic"])
        try w.sync()
        _ = try w.session.start(
            CapStartRequest(id: 3, session: Self.s1, startMacNs: Self.macNow()), from: Self.macA)
        try await Task.sleep(for: .milliseconds(500))
        _ = try await w.stop()
        #expect(try w.manifest(Self.s1).tracks.map(\.kind) == [.camera, .mic])
        #expect(w.audio.active, "Camera mode keeps the audio session for the preview")
        await w.session.leave()
        #expect(!w.audio.active)
    }

    @Test func theOwnerTakesOverAndAnotherMacIsBusy() async throws {
        let w = try World()
        defer { w.remove() }
        let session = w.session!
        await session.enter(CaptureOfferRoles(mic: true, camera: nil), macID: nil, macName: "Mac A")
        _ = try await w.arm()
        #expect(try session.hello(from: Self.macB).state == .armed, "another Mac sees the phone is taken")
        #expect(await Self.code { _ = try await w.arm(Self.s2, from: Self.macB) } == .busy)
        #expect(await Self.code { _ = try await w.arm(Self.s1, from: Self.macB) } == .busy)
        #expect(
            await Self.code {
                _ = try session.start(
                    CapStartRequest(id: 3, session: Self.s1, startMacNs: 1), from: Self.macB)
            } == .busy)
        #expect(
            await Self.code {
                _ = try await session.cancel(CapCancelRequest(id: 7, session: Self.s1), from: Self.macB)
            } == .busy)
        #expect(
            await Self.code {
                _ = try session.start(
                    CapStartRequest(id: 3, session: Self.s2, startMacNs: 1), from: Self.macA)
            } == .notReady)

        // The same Mac on a new connection (another `hello`, the same device id) goes on.
        var reconnected = Self.macA
        reconnected.app = "simple-capture 1 (reconnected)"
        try w.sync(from: reconnected)
        #expect(
            try session.start(
                CapStartRequest(id: 3, session: Self.s1, startMacNs: Self.macNow()), from: reconnected)
                == .recording)
        #expect(
            await Self.code { _ = try await w.arm(Self.s2) } == .changed,
            "a recording session is not replaced")
        try await Task.sleep(for: .milliseconds(300))
        _ = try await w.stop()

        // Arming another session while only armed replaces it.
        _ = try await w.arm(Self.s2, from: Self.macB)
        _ = try await w.arm("00000000aaaaaaaa", from: Self.macB)
        #expect(session.session == "00000000aaaaaaaa")
        #expect(!FileManager.default.fileExists(atPath: w.root.appendingPathComponent(Self.s2).path))
        #expect(session.list(from: Self.macB).map(\.session).sorted() == ["00000000aaaaaaaa", Self.s1])
        await session.leave()
        #expect(session.captures.map(\.session) == [Self.s1], "an armed capture is put away on leaving")
    }

    @Test func armingNeedsTwoGigabytesForTheCameraAndHalfAGigabyteForTheMicrophone() async throws {
        let w = try World()
        defer { w.remove() }
        await w.session.enter(CaptureOfferRoles(mic: true, camera: .front), macID: nil, macName: "Mac A")
        w.free = 1_999_999_999
        #expect(await Self.code { _ = try await w.arm(mic: false, camera: .front) } == .noSpace)
        #expect(try await w.arm(mic: true, camera: nil).map(\.kind) == ["mic"])
        #expect(
            try await w.session.cancel(CapCancelRequest(id: 7, session: Self.s1), from: Self.macA)
                == .connected)
        w.free = 499_999_999
        #expect(await Self.code { _ = try await w.arm(mic: true, camera: nil) } == .noSpace)
        #expect(w.session.state == .connected)
    }

    @Test func tenMinutesWithoutTheMacStopTheCaptureAsMacLost() async throws {
        let w = try World()
        defer { w.remove() }
        await w.session.enter(CaptureOfferRoles(mic: true, camera: nil), macID: nil, macName: "Mac A")

        // Armed and never started: put away, back to connected.
        _ = try await w.arm()
        w.now += 601
        await w.session.checkMacLost()
        #expect(w.session.state == .connected && w.session.captures.isEmpty)

        try await w.record()
        w.now += 599
        await w.session.checkMacLost()
        #expect(w.session.state == .recording)
        _ = w.session.status(from: Self.macB)
        w.now += 2
        await w.session.checkMacLost()
        #expect(w.session.state == .finished, "another Mac's status poll is not the owner's word")
        #expect(w.session.ended == CaptureEnded.macLost)
        #expect(try w.manifest(Self.s1).ended == CaptureEnded.macLost)
        let late = try await w.stop()
        #expect(late.ended == CaptureEnded.macLost, "the Mac's late stop hears how it ended")
    }

    @Test func aPollFromTheOwnerKeepsTheCaptureAlive() async throws {
        let w = try World()
        defer { w.remove() }
        await w.session.enter(CaptureOfferRoles(mic: true, camera: nil), macID: nil, macName: "Mac A")
        try await w.record()
        for _ in 0..<5 {
            w.now += 300
            _ = w.session.status(from: Self.macA)
            await w.session.checkMacLost()
        }
        #expect(w.session.state == .recording)
        _ = try await w.stop()
    }

    @Test func aCallEndsTheTakeAsInterruptedCall() async throws {
        let w = try World()
        defer { w.remove() }
        await w.session.enter(CaptureOfferRoles(mic: true, camera: nil), macID: nil, macName: "Mac A")
        try await w.record()
        let call = try #require(w.audio.interruption, "the session listens for audio interruptions")
        call("call")
        try await w.waitForState(.finished)
        #expect(w.session.ended == "interrupted:call")
        #expect(try w.manifest(Self.s1).ended == "interrupted:call")
        #expect(try await w.stop().ended == "interrupted:call")
        #expect(MacCaptureSession.describe("interrupted:call") == "A call stopped the recording.")

        // While only armed, a call puts the capture away.
        _ = try await w.arm(Self.s2)
        await w.session.interrupted("call")
        #expect(w.session.state == .connected)
    }

    @Test func theUserStopsOnThePhone() async throws {
        let w = try World()
        defer { w.remove() }
        await w.session.enter(CaptureOfferRoles(mic: true, camera: nil), macID: nil, macName: "Mac A")
        try await w.record()
        await w.session.stopFromPhone()
        #expect(w.session.state == .finished && w.session.ended == CaptureEnded.user)
        #expect(try w.manifest(Self.s1).ended == CaptureEnded.user)
    }

    @Test func theScreenStaysAwakeUntilAMicCaptureRecordsAndCapturesCanBeDeleted() async throws {
        let w = try World()
        defer { w.remove() }
        await w.session.enter(CaptureOfferRoles(mic: true, camera: nil), macID: nil, macName: "Mac A")
        #expect(w.awake.last == true, "waiting: the Mac must find the phone")
        _ = try await w.arm()
        #expect(w.awake.last == true, "armed: the Mac's countdown")
        try w.sync()
        _ = try w.session.start(
            CapStartRequest(id: 3, session: Self.s1, startMacNs: Self.macNow()), from: Self.macA)
        #expect(w.awake.last == false, "a Mic capture may lock the phone once it records")
        try await Task.sleep(for: .milliseconds(300))
        _ = try await w.stop()
        #expect(w.awake.last == true)
        #expect(w.session.uncollected.isEmpty, "the capture on screen is not listed twice")
        let capture = try #require(w.session.captures.first)
        #expect(
            CaptureForMacScreen.row(capture).title == "Recording for Mac A",
            "`arm` sends a title, as a later Mac may; it is accepted and not shown")
        w.session.delete(Self.s1)
        #expect(w.session.captures.isEmpty)
        await w.session.leave()
        #expect(w.awake.last == false)

        await w.session.enter(CaptureOfferRoles(mic: false, camera: .front), macID: nil, macName: "Mac A")
        try await w.record(Self.s2, camera: .front)
        #expect(w.awake.last == true, "Camera mode keeps the screen on while recording")
        _ = try await w.stop(Self.s2)
        await w.session.leave()
    }

    @Test func statusWording() {
        func text(_ state: CaptureState, sending: Double? = nil, merged: Bool = false) -> String {
            CaptureForMacScreen.statusText(
                state: state, device: "iPhone", mac: "Mac A", elapsedNs: 42_000_000_000, sending: sending,
                merged: merged, failure: nil)
        }
        #expect(text(.waiting) == "Choose iPhone in the Mac's Camera or Microphone menu")
        #expect(text(.connected) == "Connected to Mac A")
        #expect(text(.armed) == "Ready")
        #expect(text(.recording) == "● Recording 00:42 for Mac A")
        #expect(text(.paused) == "Paused")
        #expect(text(.finished, sending: 0.4) == "Sending to Mac A 40%")
        #expect(text(.finished, sending: 0.4, merged: true) == "Done")
        #expect(CaptureForMacScreen.clock(3_723_000_000_000) == "1:02:03")
        #expect(
            CaptureForMacScreen.spokenStatus(
                state: .recording, text: "", mac: "Mac A", elapsedNs: 42_000_000_000)
                == "Recording 42 seconds for Mac A")
    }

    @Test func audioInterruptionReasons() {
        func type(_ t: AVAudioSession.InterruptionType) -> NSNumber { NSNumber(value: t.rawValue) }
        #expect(
            RecordAudioSession.interruptionReason([AVAudioSessionInterruptionTypeKey: type(.began)]) == "call"
        )
        #expect(
            RecordAudioSession.interruptionReason([
                AVAudioSessionInterruptionTypeKey: type(.began),
                AVAudioSessionInterruptionReasonKey: NSNumber(
                    value: AVAudioSession.InterruptionReason.builtInMicMuted.rawValue),
            ]) == "mic_muted")
        #expect(
            RecordAudioSession.interruptionReason([AVAudioSessionInterruptionTypeKey: type(.ended)]) == nil)
        #expect(RecordAudioSession.interruptionReason(nil) == nil)
    }
}
