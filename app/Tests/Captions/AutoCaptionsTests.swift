import Foundation
import SCSpeech
import Testing

@testable import SimpleCapture

/// ADR-097: new recordings captioned by themselves, with the fake recognizer.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(3)))
struct AutoCaptionsTests {
    /// Answers from a script; a project folder is needed only for its id.
    actor Script: NewCaptionsBackend {
        var waits = 0
        var failures = 0
        private(set) var asked: [String] = []
        private(set) var applied: [String] = []

        init(waits: Int = 0, failures: Int = 0) {
            self.waits = waits
            self.failures = failures
        }

        func newCaptionsAudio(projectID: String) async throws -> CaptionsAudio? {
            asked.append(projectID)
            if failures > 0 {
                failures -= 1
                throw TranscriberError.badWAV("scripted")
            }
            let wav = FileManager.default.temporaryDirectory.appendingPathComponent(
                "\(UUID().uuidString).wav")
            try AutoCaptionsTests.silence.write(to: wav)
            return CaptionsAudio(path: wav.path, track: "mic", sample_rate: 16000, duration_ns: 1)
        }

        func newCaptionsApply(projectID: String, track: String, transcript: Transcript) async throws
            -> NewCaptions
        {
            if waits > 0 {
                waits -= 1
                return NewCaptions(waiting: true, count: 0, dir: nil)
            }
            applied.append(projectID)
            return NewCaptions(waiting: false, count: 2, dir: "/now/\(projectID).sc")
        }
    }

    /// A tenth of a second of 16 kHz mono PCM.
    nonisolated static var silence: Data {
        func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        let bytes: UInt32 = 3200
        var d = Data("RIFF".utf8) + le(36 + bytes) + Data("WAVEfmt ".utf8)
        d += le(UInt32(16)) + le(UInt16(1)) + le(UInt16(1)) + le(UInt32(16_000)) + le(UInt32(32_000))
        d += le(UInt16(2)) + le(UInt16(16)) + Data("data".utf8) + le(bytes)
        return d + Data(count: Int(bytes))
    }

    private let defaults = UserDefaults(suiteName: "auto-captions-\(UUID().uuidString)")!

    private func fake(installed: Bool = true) -> FakeRecognizer {
        FakeRecognizer(transcript: CaptionsModelTests.transcript, modelInstalled: installed)
    }

    private func auto(_ backend: any NewCaptionsBackend, _ fake: FakeRecognizer) -> AutoCaptions {
        AutoCaptions(
            backend: backend, transcriber: Transcriber(recognizer: fake), defaults: defaults,
            pause: .milliseconds(10))
    }

    private func recording(_ id: String) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(UUID().uuidString)/\(id).sc")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"id":"\#(id)"}"#.utf8).write(to: dir.appendingPathComponent("project.json"))
        return dir.path
    }

    private func wait(_ what: String, _ ok: @MainActor () async throws -> Bool) async throws {
        for _ in 0..<1000 {
            if try await ok() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("never: \(what)")
    }

    @Test func aRecordingInTheLibraryAndOneInTheEditorAreCaptioned() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let closed = try await env.makeDemo(seconds: 3)
        let a = auto(env.client, fake())
        #expect(!a.recorded(closed), "off at first")
        await a.choose("en-US")
        #expect(a.recorded(closed) && a.awaits(closed))
        try await wait("captions in the file") { !a.awaits(closed) }
        let project = try EngineJSON.decode(
            ProjectV1.self,
            from: try Data(contentsOf: URL(fileURLWithPath: closed).appendingPathComponent("project.json")))
        #expect(project.text.filter { $0.caption != nil }.count == 2)
        #expect(a.outcome?.dir == closed && a.outcome?.text == "Made 2 captions.")

        let open = try await env.makeDemo(seconds: 3)
        _ = try await env.client.openEditor(dir: open)
        a.recorded(open)
        try await wait("captions in the editor") { !a.awaits(open) }
        let state = try EngineJSON.decode(EditorState.self, from: try await env.client.editor("state"))
        #expect(state.doc.text.filter { $0.caption != nil }.count == 2 && state.can_undo)
        #expect(a.problem == nil && a.makingDir == nil)
    }

    @Test func aFailureIsTriedOnceMoreAndThenSaid() async throws {
        let once = Script(failures: 1)
        let a = auto(once, fake())
        await a.choose("en-US")
        let dir = try recording("r1")
        a.recorded(dir)
        try await wait("the second try") { !a.awaits(dir) }
        #expect(await once.applied == ["r1"])
        #expect(a.problem == nil)

        let always = Script(failures: 9)
        let b = auto(always, fake())
        var settled = 0
        b.onSettled = { settled += 1 }
        b.recorded(dir)
        try await wait("giving up") { !b.awaits(dir) }
        #expect(await always.asked.count == 2)
        #expect(b.outcome?.failed == true && b.outcome?.dir == dir)
        #expect(b.problem?.hasPrefix("Captions could not be made.") == true)
        #expect(settled == 1, "sending it to another device goes on without captions")
    }

    @Test func itWaitsForTheCameraAndForAnExport() async throws {
        let script = Script(waits: 3)
        let a = auto(script, fake())
        await a.choose("en-US")
        var camera = true
        a.awaitsCamera = { _ in camera }
        let dir = try recording("r1")
        a.recorded(dir)
        try await Task.sleep(for: .milliseconds(60))
        #expect(await script.asked.isEmpty && a.awaits(dir))
        camera = false
        try await wait("captions") { !a.awaits(dir) }
        #expect(await script.asked.count == 1, "the speech is recognized once however long the wait")
        #expect(await script.applied == ["r1"])
    }

    @Test func theQueueOutlivesTheAppButNotTwoCrashes() async throws {
        let dir = try recording("r1")
        let first = auto(Script(), fake())
        await first.choose("en-US")
        first.isPaused = { true }
        first.recorded(dir)

        let script = Script()
        let second = auto(script, fake())
        #expect(second.locale == "en-US" && second.awaits(dir))
        second.resume()
        try await wait("captions after a relaunch") { !second.awaits(dir) }
        #expect(await script.applied == ["r1"])
        #expect(!auto(Script(), fake()).awaits(dir))

        defaults.set(Data(#"[{"id":"r1","dir":"\#(dir)","tries":2}]"#.utf8), forKey: AutoCaptions.queueKey)
        #expect(!auto(Script(), fake()).awaits(dir), "it was running when the app ended, twice")
    }

    @Test func aModelIsDownloadedWhenItsLanguageIsChosenAndNeverLater() async throws {
        let f = fake(installed: false)
        let a = auto(Script(), f)
        await a.choose("en-US")
        #expect(await f.downloads == ["en-US"])
        #expect(a.locale == "en-US" && a.downloading == nil)

        let removed = fake(installed: false)
        let script = Script()
        let b = auto(script, removed)
        let dir = try recording("r1")
        b.recorded(dir)
        try await wait("giving up") { !b.awaits(dir) }
        #expect(await removed.downloads.isEmpty)
        #expect(await script.asked.isEmpty)
        #expect(b.problem?.contains("isn't on this device") == true)
    }

    @Test func offForgetsWhatWaits() async throws {
        let script = Script()
        let a = auto(script, fake())
        await a.choose("en-US")
        a.isPaused = { true }
        let dir = try recording("r1")
        a.recorded(dir)
        var settled = false
        a.onSettled = { settled = true }
        await a.choose(nil)
        #expect(!a.awaits(dir) && settled && a.locale == nil)
        #expect(!a.recorded(dir))
        #expect(await script.asked.isEmpty)
    }
}
