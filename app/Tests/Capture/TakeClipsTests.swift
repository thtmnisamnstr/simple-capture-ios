import CoreMedia
import CoreVideo
import Foundation
import Testing

@testable import SimpleCapture

/// iOS ADR-113: the clips of a take, their speeds and the length limit.
@Suite struct TakeClipsTests {
    private static let s: Int64 = 1_000_000_000

    @Test func clipsPlayAtTheSpeedTheyBeganWith() {
        var t = TakeClips()
        t.begin(atRecNs: 0)
        t.speed = Speed(num: 1, den: 2)
        #expect(t.playsNs(atRecNs: 2 * Self.s) == 2 * Self.s, "the open clip keeps its speed")
        t.end(atRecNs: 2 * Self.s)
        t.begin(atRecNs: 2 * Self.s)
        t.end(atRecNs: 3 * Self.s)
        #expect(t.playsNs(atRecNs: 0) == 4 * Self.s, "one second at half speed is two")
        t.speed = Speed(num: 3, den: 1)
        t.begin(atRecNs: 3 * Self.s)
        #expect(t.playsNs(atRecNs: 6 * Self.s) == 5 * Self.s)
    }

    @Test func aClipStartsWithItsOwnFirstFrame() {
        var t = TakeClips()
        t.begin(atRecNs: 0)
        t.frame(atRecNs: 0)
        t.end(atRecNs: 1_000)
        t.begin(atRecNs: 1_000)
        t.frame(atRecNs: 990)
        #expect(t.clips[1].startNs == 1_000, "a late frame of the clip before")
        t.frame(atRecNs: 1_020)
        t.frame(atRecNs: 1_050)
        #expect(t.clips[1].startNs == 1_020)
    }

    @Test func theLastClipComesOffOnceItEnded() {
        var t = TakeClips()
        t.begin(atRecNs: 0)
        t.removeLast()
        #expect(t.clips.count == 1, "it still records")
        t.end(atRecNs: Self.s)
        t.begin(atRecNs: Self.s)
        t.end(atRecNs: 2 * Self.s)
        t.removeLast()
        #expect(t.playsNs(atRecNs: 0) == Self.s)
        t.begin(atRecNs: 2 * Self.s)
        t.end(atRecNs: 3 * Self.s)
        #expect(
            t.result == [
                RecordingClip(startRecNs: 0, endRecNs: Self.s, speed: .one),
                RecordingClip(startRecNs: 2 * Self.s, endRecNs: 3 * Self.s, speed: .one),
            ])
    }

    @Test func aPlainTakeSaysNothingAboutClips() {
        var t = TakeClips()
        t.begin(atRecNs: 0)
        t.end(atRecNs: Self.s)
        #expect(t.result == nil)
        t.begin(atRecNs: Self.s)
        t.end(atRecNs: 2 * Self.s)
        t.removeLast()
        #expect(t.result?.count == 1, "what was deleted has to stay off the timeline")
        var fast = TakeClips()
        fast.speed = Speed(num: 2, den: 1)
        fast.begin(atRecNs: 0)
        fast.end(atRecNs: Self.s)
        #expect(fast.result?.first?.speed == Speed(num: 2, den: 1))
    }

    @Test func theLimitCountsWhatPlays() {
        var t = TakeClips()
        t.limitNs = 15 * Self.s
        t.begin(atRecNs: 0)
        #expect(t.fullAtRecNs == 15 * Self.s)
        t.end(atRecNs: 5 * Self.s)
        #expect(t.fullAtRecNs == nil && !t.isFull)
        t.speed = Speed(num: 1, den: 2)
        t.begin(atRecNs: 5 * Self.s)
        #expect(t.fullAtRecNs == 10 * Self.s, "five more seconds fill the ten that are left")
        t.end(atRecNs: 10 * Self.s)
        #expect(t.isFull)
        t.removeLast()
        #expect(!t.isFull)
    }

    @Test func theBarShowsEachClipsShare() {
        var t = TakeClips()
        t.limitNs = 10 * Self.s
        t.begin(atRecNs: 0)
        t.end(atRecNs: 2 * Self.s)
        t.begin(atRecNs: 2 * Self.s)
        #expect(ClipBar.shares(t, playing: 5 * Self.s) == [0.2, 0.3])
        t.limitNs = nil
        #expect(ClipBar.shares(t, playing: 8 * Self.s) == [0.25, 0.75])
    }

    @Test func zoomButtonsAreTheLensesAndOneAndTwo() {
        #expect(CameraAbilities.stops(in: 0.5...10, lenses: [1, 5]) == [0.5, 1, 2, 5])
        #expect(CameraAbilities.stops(in: 1...5, lenses: []) == [1, 2])
        #expect(CameraAbilities.stops(in: 1...1, lenses: []).isEmpty, "a camera that can't zoom")
    }

    @Test func slowClipsAskForMoreFrames() {
        #expect(TakeSpeed.all.map { $0.frameRate(for: 30) } == [100, 60, 30, 30, 30])
    }
}

/// The recorder with several clips (iOS ADR-113).
@Suite(.serialized) struct RecorderClipsTests {
    private func rig(_ name: String = #function) throws -> (Recorder, FakeRecordingBackend, EventLog, URL) {
        let root = try CaptureTestSupport.tempDir(name)
        let backend = FakeRecordingBackend(root: root)
        let log = EventLog()
        let recorder = Recorder(
            source: RecorderTests.smallSource(), backend: backend,
            environment: RecorderTests.quietEnvironment(), onEvent: { log.append($0) })
        return (recorder, backend, log, root)
    }

    @Test func aDeletedClipStaysOffTheTimeline() async throws {
        let (recorder, backend, _, root) = try rig()
        defer { try? FileManager.default.removeItem(at: root) }
        try await recorder.start()
        try await Task.sleep(for: .milliseconds(600))
        recorder.removeLastClip()
        #expect(recorder.clips.clips.count == 1, "not while it records")
        recorder.pause()
        let first = recorder.elapsedNs
        #expect(recorder.lastFrame != nil, "the frame to line up with")
        recorder.resume()
        try await Task.sleep(for: .milliseconds(500))
        recorder.pause()
        #expect(recorder.elapsedNs > first)
        recorder.removeLastClip()
        #expect(recorder.elapsedNs == first)
        recorder.setSpeed(Speed(num: 1, den: 2))
        recorder.resume()
        try await Task.sleep(for: .milliseconds(500))
        try await recorder.stop()

        let clips = try #require(backend.result?.clips)
        #expect(clips.count == 2)
        #expect(clips[0].startRecNs == 0 && clips[0].speed == .one)
        #expect(clips[1].speed == Speed(num: 1, den: 2))
        #expect(clips[1].startRecNs - clips[0].endRecNs > 400_000_000, "the deleted clip is between them")
        #expect(clips[1].endRecNs > clips[1].startRecNs)
    }

    @Test func theTakePausesAtTheLimitAndGoesOnAfterADelete() async throws {
        let (recorder, backend, log, root) = try rig()
        defer { try? FileManager.default.removeItem(at: root) }
        recorder.setLimit(700_000_000)
        try await recorder.start()
        #expect(try await CaptureTestSupport.waitUntil { recorder.state == .paused })
        #expect(recorder.elapsedNs == 700_000_000, "exactly as long as asked")
        #expect(log.events.contains(.limitReached))
        recorder.resume()
        #expect(recorder.state == .paused, "there is no room for another clip")
        recorder.removeLastClip()
        recorder.resume()
        #expect(recorder.state == .recording)
        try await Task.sleep(for: .milliseconds(300))
        try await recorder.stop()
        let clips = try #require(backend.result?.clips)
        #expect(clips.count == 1)
        #expect(clips[0].startRecNs >= 700_000_000)
    }

    /// Strong steadying delivers frames most of a second after the sound of the same moment.
    @Test func soundFromBeforeTheFirstFrameIsKept() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = FakeRecordingBackend(root: root)
        let recorder = Recorder(
            source: LateVideoSource(), backend: backend, environment: RecorderTests.quietEnvironment())
        try await recorder.start()
        #expect(try await CaptureTestSupport.waitUntil { recorder.elapsedNs > 600_000_000 })
        try await recorder.stop()
        let result = try #require(backend.result)
        let mic = try #require(result.tracks[RecordingTrackID.mic])
        #expect(mic.firstSampleRecNs < 100_000_000, "the sound starts with the picture")
        let main = try #require(result.tracks[RecordingTrackID.main])
        #expect(main.firstSampleRecNs == 0)
    }

    @Test func anOldFrameDoesNotStartTheTake() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = LateVideoSource(earlierNs: 2_000_000_000)
        let before = HostTime.nowNs()
        let recorder = Recorder(
            source: source, backend: FakeRecordingBackend(root: root),
            environment: RecorderTests.quietEnvironment())
        try await recorder.start()
        #expect(try await CaptureTestSupport.waitUntil { recorder.clock.isStarted })
        #expect(try #require(recorder.clock.t0HostNs) >= before)
        try await recorder.stop()
    }
}

/// Delivers sound as it happens and pictures 400 ms late, starting `earlierNs` before `start`.
final class LateVideoSource: CaptureSource, @unchecked Sendable {
    let earlierNs: Int64
    private var task: Task<Void, Never>?
    static let lateNs: Int64 = 400_000_000

    init(earlierNs: Int64 = 0) { self.earlierNs = earlierNs }

    var hardwareCost: Double { 0 }

    func prepare() async throws -> CaptureConfiguration {
        CaptureConfiguration(
            recordingCase: .oneCamera,
            tracks: [
                RecordingTrackSpec(
                    id: RecordingTrackID.main, kind: .screen,
                    video: RecordingVideoSpec(width: 64, height: 64, fps: 30), audio: nil),
                RecordingTrackSpec(
                    id: RecordingTrackID.mic, kind: .mic, video: nil,
                    audio: RecordingAudioSpec(sampleRate: 48_000, channels: 1)),
            ], device: nil)
    }

    private struct Sound: @unchecked Sendable { let sample: CMSampleBuffer }
    private struct Frame: @unchecked Sendable { let buffer: CVPixelBuffer }

    func start(sink: any CaptureSink, queue: DispatchQueue) async throws {
        let pool = try SampleBuffers.pool420v(width: 64, height: 64)
        let format = try SampleBuffers.floatFormat(sampleRate: 48_000, channels: 1)
        let t0 = HostTime.nowNs() - earlierNs
        task = Task.detached {
            let frameNs: Int64 = 33_333_333
            var frame: Int64 = 0
            var sound: Int64 = 0
            while !Task.isCancelled {
                let now = HostTime.nowNs()
                while t0 + sound * 20_000_000 <= now {
                    let host = t0 + sound * 20_000_000
                    if let sample = try? SampleBuffers.pcmBuffer(
                        format: format, frames: 960, pts: HostTime.cmTime(ns: host), fill: { _ in })
                    {
                        let box = Sound(sample: sample)
                        queue.async {
                            sink.captureAudio(box.sample, trackID: RecordingTrackID.mic, hostNs: host)
                        }
                    }
                    sound += 1
                }
                while t0 + frame * frameNs + Self.lateNs <= now {
                    let host = t0 + frame * frameNs
                    var pb: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb)
                    if let pb {
                        let box = Frame(buffer: pb)
                        queue.async {
                            sink.captureVideo(box.buffer, trackID: RecordingTrackID.main, hostNs: host)
                        }
                    }
                    frame += 1
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    func stop() async {
        task?.cancel()
        await task?.value
    }
}
