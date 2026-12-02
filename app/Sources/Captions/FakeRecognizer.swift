import Foundation
import SCSpeech

/// Stands in for SpeechAnalyzer (docs/PLAN.md G.7): it answers with a fixed transcript, so tests
/// never use a microphone, a speech model or the network. `modelInstalled` false makes the
/// language need "Download from Apple" first; the fake download installs it at once.
actor FakeRecognizer: Recognizer {
    private let transcript: Transcript
    private let others: [String]
    private var installed: Set<String>
    private(set) var downloads: [String] = []
    private(set) var recognized: [String] = []

    init(transcript: Transcript, modelInstalled: Bool = true, otherLocales: [String] = ["fr-FR"]) {
        self.transcript = transcript
        self.others = otherLocales
        self.installed = modelInstalled ? [transcript.locale] : []
    }

    /// `SC_CAPTIONS_FAKE`: a path to a G.6 transcript file, or the JSON itself.
    static func from(spec: String, modelInstalled: Bool) throws -> FakeRecognizer {
        let trimmed = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        let data: Data =
            trimmed.hasPrefix("{")
            ? Data(trimmed.utf8) : try Data(contentsOf: URL(fileURLWithPath: trimmed))
        return FakeRecognizer(transcript: try Transcript.decode(data), modelInstalled: modelInstalled)
    }

    private var supported: [String] { [transcript.locale] + others }

    func supportedLocales() async -> [Locale] { supported.map { Locale(identifier: $0) } }

    func installedLocales() async -> [Locale] { installed.sorted().map { Locale(identifier: $0) } }

    func modelStatus(for locale: Locale) async -> ModelStatus {
        let id = Transcriber.id(locale)
        if installed.contains(id) { return .installed }
        return supported.contains(id) ? .supported : .unsupported
    }

    func downloadModel(for locale: Locale, progress: (@Sendable (Double) -> Void)?) async throws {
        let id = Transcriber.id(locale)
        downloads.append(id)
        progress?(0.5)
        installed.insert(id)
        progress?(1)
    }

    func recognize(wav: URL, locale: Locale) async throws -> [Word] {
        recognized.append(wav.lastPathComponent)
        return Transcriber.id(locale) == transcript.locale ? transcript.words : []
    }
}
