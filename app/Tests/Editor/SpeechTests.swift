import AVFoundation
import EngineFFI
import Foundation
import Testing

@testable import SimpleCapture

private let S = 1e9
private func ns(_ s: Double) -> Int64 { Int64((s * S).rounded()) }

private func word(_ from: Double, _ to: Double, _ text: String) -> SpeechWord {
    SpeechWord(start_ns: ns(from), end_ns: ns(to), text: text)
}

private let speech = Speech(
    text: "One two. Three.", voice: "af_heart", speed: 1,
    lines: [
        SpeechLine(start_ns: 0, end_ns: ns(1), words: [word(0.1, 0.4, "One"), word(0.6, 0.9, "two.")]),
        SpeechLine(
            start_ns: ns(1.2), end_ns: ns(2), ends_paragraph: true, words: [word(1.3, 1.9, "Three.")]),
    ])

private func sound(in a: Double = 0, out b: Double = 1, speed: Speed = .one) -> Sound {
    Sound(
        id: "s", track_id: "t", start_tl_ns: ns(5), src_in_ns: ns(a), src_out_ns: ns(b), speed: speed)
}

/// What the sheet and a sentence's controls say, case for case as engine/ui/tests/speech.test.ts.
@Suite struct SpeechTextTests {
    @Test func aSoundShowsTheWordsItPlaysAndWhereItCanBeCut() {
        #expect(SpeechText.said(speech, by: sound()) == "One two.")
        #expect(SpeechText.words(speech, in: sound()).map(\.cutNs) == [0, ns(0.5)])
        #expect(SpeechText.said(speech, by: sound(in: 0.5)) == "two.")
        #expect(SpeechText.said(speech, by: sound(in: 1.2, out: 2)) == "Three.")
    }

    @Test func aWordIsHeardWhereItsSoundWasPut() {
        #expect(SpeechText.bare("there.") == "there")
        #expect(SpeechText.bare("don’t") == "don’t")
        #expect(SpeechText.bare("…") == "…")
        #expect(SpeechText.heardAt(sound(), ns(0.6)) == ns(5.6))
        #expect(SpeechText.heardAt(sound(speed: Speed(num: 2, den: 1)), ns(0.6)) == ns(5.3))
        #expect(SpeechText.heardAt(sound(in: 0.5), ns(0.6)) == ns(5.1))
    }

    @Test func theTextSaysHowMuchThereIs() {
        let line = SpeechLook.Line(text: "One.", ends_paragraph: true)
        func look(_ n: Int, _ s: Double) -> String {
            SpeechText.look(
                SpeechLook(lines: Array(repeating: line, count: n), guessed: [], left_out: [], seconds: s))
        }
        #expect(look(0, 0) == "Nothing to say yet.")
        #expect(look(1, 0.2) == "1 sentence, about 1 s")
        #expect(look(2, 75.4) == "2 sentences, about 1 min 15 s")
        #expect(SpeechText.leftOut(["你好"]).hasPrefix("“你好” isn’t"))
        #expect(SpeechText.overrun(end: ns(10), total: ns(10)) == nil)
        #expect(SpeechText.overrun(end: ns(12.5), total: ns(10))?.contains("for 2.5 s after") == true)
        #expect(
            SpeechText.captions(SpeechStatus(words: 3, count: 0, stale: false))
                == "No captions from the text yet.")
        #expect(
            SpeechText.captions(SpeechStatus(words: 3, count: 2, stale: true))
                == "The speech changed since its captions were made.")
    }

    @Test func halfFilledRowsAreLeftOutAndChangingStartsFromWhatWasSaid() {
        let asked = SpeechAsked(
            text: "Hi", voice: "af_heart",
            say_as: [SayAs(word: " nginx ", say: " engine x "), SayAs(word: "x", say: " ")])
        #expect(SpeechText.clean(asked).say_as == [SayAs(word: "nginx", say: "engine x")])
        var said = speech
        said.say_as = [SayAs(word: "a", say: "b")]
        #expect(
            SpeechText.asked(of: said)
                == SpeechAsked(text: speech.text, voice: "af_heart", say_as: [SayAs(word: "a", say: "b")]))
    }

    /// Its item says the sentence, and the timeline is long enough to show all of it.
    @Test func theTimelineShowsWhatIsSaidAlsoAfterTheVideo() throws {
        var st = try EditorTimelineMappingTests.fixture()
        st.tracks.append(EditorTrack(id: "t", kind: .voiceOver, name: "Speech", speech: speech))
        st.doc.sounds = [sound(in: 1.2, out: 2)]
        let m = EditorTimelineMapping.timeline(doc: st.doc, tracks: st.tracks, media: EditorMediaState())
        #expect(m.voices.map(\.label) == ["Three."])
        #expect(m.lastEndNs == ns(5.8))
        #expect(m.durationNs < m.lastEndNs)
    }
}

/// The real voice, engine and demo project; only the loudspeaker is missing.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct SpeechEngineTests {
    @MainActor
    final class Voiced: SpeechEngine {
        let client: EngineClient
        let session: EditorSession

        init(_ client: EngineClient, _ session: EditorSession) {
            self.client = client
            self.session = session
        }

        func callAside(_ action: String, _ argsJSON: String) async throws -> Data {
            try await client.editorAside(action, argsJSON: argsJSON)
        }

        func stopSpeech() { _ = try? session.call(action: "speech_stop", argsJson: "{}") }
    }

    private struct Rig {
        let env: EngineTestEnvironment
        let voiced: Voiced
    }

    private func rig() async throws -> Rig {
        let env = try EngineTestEnvironment()
        let dir = try await env.makeDemo(seconds: 6)
        return Rig(env: env, voiced: Voiced(env.client, try await env.client.openEditor(dir: dir)))
    }

    private func until(_ what: Comment, _ ok: () -> Bool) async throws {
        for _ in 0..<1200 where !ok() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(ok(), what)
    }

    @Test func aTextIsHeardSentenceBySentenceAndStops() async throws {
        let r = try await rig()
        defer { r.env.remove() }
        var played: [Double] = []
        var wait = false
        let model = SpeechModel(engine: r.voiced, draft: SpeechAsked(voice: "af_heart")) { url in
            played.append(try RealSound.seconds(url))
            if wait { try await Task.sleep(for: .seconds(600)) }
        }
        await model.load()
        #expect(model.ready)
        #expect(model.voices.count == 15)
        #expect(!model.canAdd)
        model.asked.text = "Open the settings. Then press Blorptastic."
        try await until("two sentences") { model.look?.lines.count == 2 }
        #expect(model.canAdd)
        #expect(model.unsure == ["Blorptastic"])
        model.asked.say_as.append(SayAs(word: "blorptastic", say: ""))
        #expect(model.unsure.isEmpty)

        model.listen()
        #expect(model.isListening)
        await model.played()
        #expect(model.error == nil)
        #expect(!model.isListening)
        #expect(played.count == 2)
        #expect(played.allSatisfy { (0.5..<6).contains($0) }, "\(played)")

        wait = true
        model.listen()
        try await until("the first sentence plays") { played.count == 3 }
        #expect(model.status.hasPrefix("Playing sentence 1 of 2"))
        model.asked.speed = 1.5
        #expect(!model.isListening, "a change stops it")
        await model.played()
        #expect(played.count == 3)
        model.close()
    }

    @Test func speechIsAddedChangedAndCaptioned() async throws {
        let r = try await rig()
        defer { r.env.remove() }
        let asked = SpeechAsked(text: "Hello there. This is a test.", voice: "bf_emma")
        func add(_ asked: SpeechAsked, instead: String? = nil, captions: Bool = false) async throws
            -> EditorState
        {
            let args = try EngineArgs.speechAdd(
                asked, instead: instead, atMarkers: false, captions: captions)
            let reply = try await r.voiced.callAside("speech_add", args)
            return try #require(try EngineJSON.decode(EditorState?.self, from: reply))
        }
        let first = try await add(asked, captions: true)
        #expect(first.doc.sounds.count == 2)
        let s = try #require(first.doc.sounds.first { $0.id == first.added?.sound })
        let said = try #require(SpeechText.of(first.tracks, s))
        #expect(SpeechText.said(said, by: s) == "Hello there.")
        #expect(SpeechText.asked(of: said) == asked)
        #expect(VoiceEdits.name(first.tracks, s.track_id) == "Speech")
        #expect(first.doc.text.filter { $0.caption != nil }.count >= 1)

        let word = SpeechText.words(said, in: s)[1]
        let args = try EngineArgs.edit(
            .syncSound(id: s.id, src_ns: word.cutNs, at_tl_ns: 3_000_000_000))
        let moved = try EngineJSON.decode(
            DocUpdate.self, from: try await r.env.client.editorRaw("edit", argsJSON: args))
        let there = try #require(moved.doc?.sounds.first { $0.start_tl_ns == 3_000_000_000 })
        #expect(SpeechText.said(said, by: there) == "there.")
        let before = try #require(moved.doc?.sounds.first { $0.id == s.id })
        #expect(SpeechText.said(said, by: before) == "Hello", "what is said before it stays there")

        var other = asked
        other.text = "Hello there. This is another test."
        let changed = try await add(other, instead: s.track_id)
        #expect(changed.doc.sounds.count == 3)
        #expect(changed.doc.sounds.contains { $0.start_tl_ns == there.start_tl_ns }, "it keeps its place")
        let status = try EngineJSON.decode(
            SpeechStatus.self, from: try await r.env.client.editorRaw("speech_status", argsJSON: "{}"))
        #expect(status.count > 0 && !status.stale, "the captions follow the text")
    }
}

private enum RealSound {
    static func seconds(_ url: URL) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        return Double(file.length) / file.processingFormat.sampleRate
    }
}
