import Foundation
import Observation
import SCSpeech

/// The editor calls captions need: raw session actions and taking a `DocUpdate`. `EditorModel`
/// is one; tests drive an `EngineClient` directly.
protocol CaptionsEngine: AnyObject {
    func call(_ action: String, argsJSON: String) async throws -> Data
    func callAside(_ action: String) async throws -> Data
    func absorb(_ u: DocUpdate)
}

extension EditorModel: CaptionsEngine {}

/// The Captions panel's state and actions (docs/PLAN.md M10.3, G.7). Generate: Rust writes one
/// track's WAV (`captions_audio`), `SCSpeech.Transcriber` recognizes it on the device, Rust places
/// the words (`captions_apply`, one undo step). Regenerate reuses the saved transcript. The
/// speech model is downloaded only from `download()`, the "Download from Apple" button.
@Observable
final class CaptionsModel {
    enum Step: Equatable {
        case idle
        case loading
        case downloading(Double)
        case readingSound
        case recognizing
        case placing
        case removing

        var text: String {
            switch self {
            case .idle: ""
            case .loading: "Checking captions…"
            case .downloading(let f): "Downloading from Apple… \(Int((f * 100).rounded())) %"
            case .readingSound: "Reading the sound…"
            case .recognizing: "Recognizing speech on this device…"
            case .placing: "Placing captions…"
            case .removing: "Removing captions…"
            }
        }
    }

    private(set) var status: CaptionsStatus?
    private(set) var languages: [LocaleInfo] = []
    private(set) var locale: String = ""
    private(set) var modelStatus: ModelStatus?
    private(set) var step: Step = .idle
    private(set) var errorText: String?
    /// Set after Generate, Regenerate or Remove, for VoiceOver and the summary line.
    private(set) var lastResult: String?

    @ObservationIgnored private let engine: any CaptionsEngine
    @ObservationIgnored private let transcriber: Transcriber?

    init(engine: any CaptionsEngine, transcriber: Transcriber? = CaptionsRecognizers.current()) {
        self.engine = engine
        self.transcriber = transcriber
    }

    // MARK: Derived

    var busy: Bool { step != .idle }
    var supported: Bool { transcriber != nil }
    var hasSound: Bool { status?.track != nil }
    var count: Int { status?.count ?? 0 }
    /// The typed speech on the timeline, whose captions need no recognition.
    var spoken: SpeechStatus? { status?.speech.flatMap { $0.words > 0 ? $0 : nil } }
    var recognized: Int { count - (spoken?.count ?? 0) }
    var canGenerate: Bool { supported && hasSound && modelStatus == .installed && !busy && !locale.isEmpty }
    /// Regenerating needs no recognizer when the transcript for the language is saved.
    var canRegenerate: Bool {
        guard !busy, hasSound, !locale.isEmpty else { return false }
        return status?.cached.contains(locale) == true || canGenerate
    }
    var showRegenerate: Bool { status?.regenerate == true }

    static func languageName(_ id: String) -> String {
        Locale.current.localizedString(forIdentifier: id) ?? id
    }

    // MARK: Loading

    func load() async {
        step = .loading
        await refreshStatus()
        if let transcriber {
            languages = await transcriber.locales()
        }
        if locale.isEmpty {
            locale = Self.defaultLocale(stored: status?.captions?.locale, languages: languages)
        }
        await refreshModel()
        step = .idle
    }

    func refreshStatus() async {
        do {
            status = try EngineJSON.decode(
                CaptionsStatus.self, from: try await engine.call("captions_status", argsJSON: EngineArgs.none)
            )
        } catch {
            errorText = EngineErrorText.of(error)
        }
    }

    func select(locale id: String) async {
        guard id != locale else { return }
        locale = id
        errorText = nil
        await refreshModel()
    }

    private func refreshModel() async {
        guard let transcriber, !locale.isEmpty else {
            modelStatus = nil
            return
        }
        modelStatus = await transcriber.status(locale: Locale(identifier: locale))
    }

    /// The stored captions' language, else the phone's own, else US English, else the first.
    static func defaultLocale(stored: String?, languages: [LocaleInfo], current: Locale = .current) -> String
    {
        let ids = languages.map(\.id)
        if let stored, ids.contains(stored) || ids.isEmpty { return stored }
        let mine = current.identifier(.bcp47)
        if ids.contains(mine) { return mine }
        if let lang = current.language.languageCode?.identifier,
            let same = ids.first(where: { $0.hasPrefix(lang + "-") })
        {
            return same
        }
        if ids.contains("en-US") { return "en-US" }
        return ids.first ?? mine
    }

    // MARK: Actions

    /// "Download from Apple": the OS fetches the language's speech model. Never called on its own.
    func download() async {
        guard let transcriber, !busy else { return }
        errorText = nil
        step = .downloading(0)
        do {
            try await transcriber.download(locale: Locale(identifier: locale)) { [weak self] fraction in
                Task { @MainActor in
                    guard let self, case .downloading = self.step else { return }
                    self.step = .downloading(min(max(fraction, 0), 1))
                }
            }
        } catch {
            errorText = Self.text(error)
        }
        languages = await transcriber.locales()
        await refreshModel()
        step = .idle
    }

    /// Recognizes the track again and puts new captions in place of all old ones (one undo step).
    func generate() async {
        guard canGenerate, let transcriber else { return }
        errorText = nil
        var wav: URL?
        do {
            step = .readingSound
            let audio = try EngineJSON.decode(
                CaptionsAudio.self, from: try await engine.callAside("captions_audio"))
            wav = URL(fileURLWithPath: audio.path)
            step = .recognizing
            let transcript = try await transcriber.transcribe(
                wav: URL(fileURLWithPath: audio.path), locale: Locale(identifier: locale))
            step = .placing
            let args = try EngineJSON.args(["transcript": transcript, "track": audio.track])
            try await apply("captions_apply", args)
            wav = nil
        } catch {
            errorText = Self.text(error)
        }
        if let wav { try? FileManager.default.removeItem(at: wav) }
        await refreshStatus()
        step = .idle
    }

    /// Places the saved transcript through the current clips; recognizes again only when none is
    /// saved for the language.
    func regenerate() async {
        guard canRegenerate else { return }
        guard status?.cached.contains(locale) == true else {
            await generate()
            return
        }
        errorText = nil
        step = .placing
        do {
            try await apply("captions_apply", try EngineJSON.args(["locale": locale]))
        } catch {
            errorText = Self.text(error)
        }
        await refreshStatus()
        step = .idle
    }

    /// Makes captions of the text that is spoken, in place of the ones made of it before.
    func captionSpeech() async {
        guard !busy, spoken != nil else { return }
        errorText = nil
        step = .placing
        do {
            try await apply("speech_caption", EngineArgs.none)
        } catch {
            errorText = Self.text(error)
        }
        await refreshStatus()
        step = .idle
    }

    func remove() async {
        guard !busy, count > 0 else { return }
        errorText = nil
        step = .removing
        do {
            let data = try await engine.call("captions_remove", argsJSON: EngineArgs.none)
            engine.absorb(try EngineJSON.decode(DocUpdate.self, from: data))
            let r = try EngineJSON.decode(CaptionsRemoved.self, from: data)
            lastResult = r.removed == 1 ? "Removed 1 caption." : "Removed \(r.removed) captions."
        } catch {
            errorText = Self.text(error)
        }
        await refreshStatus()
        step = .idle
    }

    private func apply(_ action: String, _ args: String) async throws {
        let data = try await engine.call(action, argsJSON: args)
        engine.absorb(try EngineJSON.decode(DocUpdate.self, from: data))
        let r = try EngineJSON.decode(CaptionsMade.self, from: data)
        lastResult =
            switch r.count {
            case 0: "No speech was found."
            case 1: "Made 1 caption."
            default: "Made \(r.count) captions."
            }
    }

    static func text(_ error: any Error) -> String {
        guard let e = error as? TranscriberError else { return EngineErrorText.of(error) }
        switch e {
        case .unavailable: return "Captions need iOS 26 or later."
        case .unsupportedLocale(let id): return "Captions aren't available in \(languageName(id))."
        case .modelNotInstalled(let id):
            return
                "The speech model for \(languageName(id)) isn't on this device. Download it from Apple first."
        case .badWAV(let why): return "The sound couldn't be read for captions (\(why))."
        case .unsupportedTranscriptVersion(let v): return "This transcript (version \(v)) can't be read."
        case .recognition(let why): return "Speech recognition failed: \(why)"
        }
    }
}
