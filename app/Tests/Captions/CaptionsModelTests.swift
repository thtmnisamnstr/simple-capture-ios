import Foundation
import SCSpeech
import Testing

@testable import SimpleCapture

/// docs/PLAN.md M10.4: the Captions panel's model against the REAL engine on the demo project,
/// with the fake recognizer (no microphone, speech model or network).
@MainActor
final class RecordingCaptionsEngine: CaptionsEngine {
    let client: EngineClient
    private(set) var doc: Doc?

    init(client: EngineClient) { self.client = client }

    func call(_ action: String, argsJSON: String) async throws -> Data {
        try await client.editorRaw(action, argsJSON: argsJSON)
    }

    func callAside(_ action: String) async throws -> Data { try await client.editorAside(action) }

    func absorb(_ u: DocUpdate) {
        if let d = u.doc { doc = d }
    }

    func current() async throws -> Doc {
        let s = try EngineJSON.decode(EditorState.self, from: try await client.editor("state"))
        doc = s.doc
        return s.doc
    }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct CaptionsModelTests {
    static let transcript = Transcript(
        locale: "en-US",
        words: [
            Word(startNs: 200_000_000, endNs: 500_000_000, text: "Hello"),
            Word(startNs: 550_000_000, endNs: 900_000_000, text: "there."),
            Word(startNs: 1_800_000_000, endNs: 2_100_000_000, text: "Second"),
            Word(startNs: 2_150_000_000, endNs: 2_500_000_000, text: "caption."),
        ])

    struct Rig {
        let env: EngineTestEnvironment
        let dir: String
        let engine: RecordingCaptionsEngine
        let fake: FakeRecognizer
        let model: CaptionsModel
    }

    func rig(modelInstalled: Bool = true) async throws -> Rig {
        let env = try EngineTestEnvironment()
        let dir = try await env.makeDemo(seconds: 3)
        _ = try await env.client.openEditor(dir: dir)
        let engine = RecordingCaptionsEngine(client: env.client)
        let fake = FakeRecognizer(transcript: Self.transcript, modelInstalled: modelInstalled)
        let model = CaptionsModel(engine: engine, transcriber: Transcriber(recognizer: fake))
        await model.load()
        return Rig(env: env, dir: dir, engine: engine, fake: fake, model: model)
    }

    func captions(_ d: Doc) -> [TextItem] { d.text.filter { $0.caption != nil } }

    @Test func generateIsOneUndoStepAndRemoveDeletesThem() async throws {
        let r = try await rig()
        defer { r.env.remove() }
        #expect(r.model.status?.track == "mic")
        #expect(r.model.locale == "en-US" || r.model.languages.map(\.id).contains(r.model.locale))
        await r.model.select(locale: "en-US")
        #expect(r.model.modelStatus == .installed)
        #expect(r.model.canGenerate)
        let before = try await r.engine.current()

        await r.model.generate()
        #expect(r.model.errorText == nil)
        #expect(r.model.count == 2)
        #expect(await r.fake.recognized == ["speech-mic.wav"])
        let wav = URL(fileURLWithPath: r.dir).appendingPathComponent("thumbs/speech-mic.wav")
        #expect(!FileManager.default.fileExists(atPath: wav.path), "the WAV goes once captions are in")
        let made = try #require(r.engine.doc)
        #expect(captions(made).map(\.content) == ["Hello there.", "Second caption."])
        #expect(captions(made).first?.caption?.locale == "en-US")
        #expect(made.output.captions?.track == "mic")
        #expect(r.model.status?.cached == ["en-US"])

        _ = try await r.env.client.editor("undo")
        #expect(try await r.engine.current() == before, "one undo step")
        _ = try await r.env.client.editor("redo")
        await r.model.refreshStatus()
        #expect(r.model.count == 2)

        await r.model.remove()
        #expect(r.model.count == 0)
        let removed = try #require(r.engine.doc)
        #expect(captions(removed).isEmpty)
        #expect(r.engine.doc?.output.captions == nil)
        _ = try await r.env.client.editor("undo")
        #expect(captions(try await r.engine.current()).count == 2, "remove is one undo step too")
    }

    @Test func editingACaptionsTextKeepsItsCaptionKey() async throws {
        let r = try await rig()
        defer { r.env.remove() }
        await r.model.select(locale: "en-US")
        await r.model.generate()
        let made = try #require(r.engine.doc)
        var item = try #require(captions(made).first)
        let marker = item.caption
        item.content = "Hello there, friend."
        item.style.size_1080 = 80
        _ = try await r.env.client.editorRaw("edit", argsJSON: try EngineArgs.edit(.upsertText(item: item)))
        let edited = try await r.engine.current()
        let after = try #require(edited.text.first { $0.id == item.id })
        #expect(after.content == "Hello there, friend.")
        #expect(after.style.size_1080 == 80, "captions restyle like any text")
        #expect(after.caption == marker)
        await r.model.refreshStatus()
        #expect(r.model.count == 2)
    }

    @Test func regenerateAfterACutUsesTheSavedTranscript() async throws {
        let r = try await rig()
        defer { r.env.remove() }
        await r.model.select(locale: "en-US")
        await r.model.generate()
        _ = try await r.env.client.editorRaw(
            "edit", argsJSON: try EngineArgs.edit(.deleteRange(a_tl_ns: 0, b_tl_ns: 1_000_000_000)))
        await r.model.refreshStatus()
        #expect(r.model.showRegenerate)
        #expect(r.model.canRegenerate)
        await r.model.regenerate()
        #expect(r.model.errorText == nil)
        #expect(!r.model.showRegenerate)
        #expect(await r.fake.recognized.count == 1, "no second recognition")
        let regenerated = try #require(r.engine.doc)
        let left = captions(regenerated)
        #expect(left.map(\.content) == ["Second caption."])
        #expect(left.first?.start_tl_ns == 800_000_000)
    }

    @Test func theModelIsDownloadedOnlyFromTheButton() async throws {
        let r = try await rig(modelInstalled: false)
        defer { r.env.remove() }
        await r.model.select(locale: "en-US")
        #expect(r.model.modelStatus == .supported)
        #expect(!r.model.canGenerate)
        await r.model.generate()
        #expect(await r.fake.downloads.isEmpty)
        #expect(await r.fake.recognized.isEmpty)
        #expect(r.model.count == 0)

        await r.model.download()
        #expect(await r.fake.downloads == ["en-US"])
        #expect(r.model.modelStatus == .installed)
        #expect(r.model.canGenerate)
    }

    @Test func defaultLanguage() {
        let ls = ["de-DE", "en-GB", "en-US", "fr-FR"].map { LocaleInfo(id: $0, installed: false) }
        #expect(CaptionsModel.defaultLocale(stored: "fr-FR", languages: ls) == "fr-FR")
        #expect(
            CaptionsModel.defaultLocale(stored: nil, languages: ls, current: Locale(identifier: "de-DE"))
                == "de-DE")
        #expect(
            CaptionsModel.defaultLocale(stored: nil, languages: ls, current: Locale(identifier: "en-AU"))
                == "en-GB")
        #expect(
            CaptionsModel.defaultLocale(stored: nil, languages: ls, current: Locale(identifier: "ja-JP"))
                == "en-US")
    }

    @Test func fakeRecognizerFromTheEnvironment() async throws {
        let json = String(decoding: try Self.transcript.encoded(), as: UTF8.self)
        let t = try #require(CaptionsRecognizers.current(environment: ["SC_CAPTIONS_FAKE": json]))
        #expect(await t.status(locale: Locale(identifier: "en-US")) == .installed)
        let missing = try #require(
            CaptionsRecognizers.current(environment: [
                "SC_CAPTIONS_FAKE": json, "SC_CAPTIONS_FAKE_MODEL": "missing",
            ]))
        #expect(await missing.status(locale: Locale(identifier: "en-US")) == .supported)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(
            "fake-\(UUID().uuidString).json")
        try Self.transcript.encoded().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let fromFile = try FakeRecognizer.from(spec: file.path, modelInstalled: true)
        #expect(await fromFile.modelStatus(for: Locale(identifier: "en-US")) == .installed)
    }
}
