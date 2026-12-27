import AVFoundation
import Foundation
import Observation

/// The editor calls the Speech sheet needs. `EditorModel` is one; tests drive an `EngineClient`.
protocol SpeechEngine: AnyObject {
    func callAside(_ action: String, _ argsJSON: String) async throws -> Data
    func stopSpeech()
}

extension EditorModel: SpeechEngine {}

/// The Speech sheet's text, voice and listening (ADR-116, desktop SpeechSheet.svelte).
@Observable
final class SpeechModel {
    var asked: SpeechAsked {
        didSet { if asked != oldValue { changed() } }
    }
    private(set) var voices: [SpeechVoice] = []
    /// False in a build without the voice.
    private(set) var ready = true
    private(set) var look: SpeechLook?
    private(set) var error: String?
    /// The sentence that plays, or that is being made to play.
    private(set) var now: Int?
    private(set) var making = false

    @ObservationIgnored private let engine: any SpeechEngine
    @ObservationIgnored private let play: (URL) async throws -> Void
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var listening: Task<Void, Never>?

    static let voiceKey = "sc.speech.voice"
    static let speedKey = "sc.speech.speed"

    init(
        engine: any SpeechEngine, draft: SpeechAsked?,
        play: @escaping (URL) async throws -> Void = SpeechModel.playFile
    ) {
        self.engine = engine
        self.play = play
        asked = draft ?? Self.remembered()
    }

    var isListening: Bool { now != nil }
    var canAdd: Bool { ready && look.map { !$0.lines.isEmpty } ?? false }

    /// Guessed words that nobody has written the way they sound yet.
    var unsure: [String] {
        let said = Set(asked.say_as.map { $0.word.lowercased() })
        return (look?.guessed ?? []).filter { !said.contains($0.lowercased()) }
    }

    var voiceName: String {
        voices.first { $0.id == asked.voice }.map(SpeechText.voice) ?? ""
    }

    var status: String {
        if let now, let look, look.lines.indices.contains(now) {
            return
                "\(making ? "Making" : "Playing") sentence \(now + 1) of \(look.lines.count): “\(look.lines[now].text)”"
        }
        return look.map(SpeechText.look) ?? " "
    }

    func load() async {
        do {
            let reply = try EngineJSON.decode(
                SpeechVoices.self, from: try await engine.callAside("speech_voices", EngineArgs.none))
            (ready, voices) = (reply.ready, reply.voices)
            if !voices.contains(where: { $0.id == asked.voice }), let first = voices.first {
                asked.voice = first.id
            }
            look = try await looked(SpeechText.clean(asked))
        } catch {
            self.error = EngineErrorText.of(error)
        }
    }

    private static func remembered() -> SpeechAsked {
        let d = UserDefaults.standard
        let speed = d.double(forKey: speedKey)
        return SpeechAsked(
            voice: d.string(forKey: voiceKey) ?? SpeechText.firstVoice,
            speed: SpeechText.speeds.contains(speed) ? speed : 1)
    }

    /// The next new speech starts with this voice and speed.
    func remember() {
        UserDefaults.standard.set(asked.voice, forKey: Self.voiceKey)
        UserDefaults.standard.set(asked.speed, forKey: Self.speedKey)
    }

    private func looked(_ a: SpeechAsked) async throws -> SpeechLook {
        try EngineJSON.decode(
            SpeechLook.self, from: try await engine.callAside("speech_look", try EngineArgs.speechLook(a)))
    }

    private func changed() {
        stop()
        looking?.cancel()
        let a = SpeechText.clean(asked)
        looking = Task {
            do {
                try await Task.sleep(for: .milliseconds(250))
                let fresh = try await looked(a)
                guard !Task.isCancelled else { return }
                (look, error) = (fresh, nil)
            } catch {
                if !Task.isCancelled { self.error = EngineErrorText.of(error) }
            }
        }
    }

    // MARK: Listening

    /// Plays one sentence after another, or stops.
    func listen() {
        guard !isListening else { return stop() }
        error = nil
        (now, making) = (0, true)
        listening = Task { await playAll(SpeechText.clean(asked)) }
    }

    func stop() {
        guard isListening else { return }
        listening?.cancel()
        listening = nil
        (now, making) = (nil, false)
        engine.stopSpeech()
    }

    func close() {
        stop()
        looking?.cancel()
    }

    /// Waits until the last sentence was played (tests).
    func played() async { await listening?.value }

    /// Each sentence is made while the one before it plays.
    private func playAll(_ a: SpeechAsked) async {
        do {
            let fresh = try await looked(a)
            guard !Task.isCancelled else { return }
            look = fresh
            var next: Task<URL?, any Error>?
            defer { next?.cancel() }
            for i in fresh.lines.indices {
                let url = if let next { try await next.value } else { try await heard(a, i) }
                guard let url, !Task.isCancelled else { return }
                (now, making) = (i, false)
                let more = i + 1 < fresh.lines.count
                next = more ? Task { try await self.heard(a, i + 1) } : nil
                try await play(url)
                guard more, !Task.isCancelled else { break }
                try await Task.sleep(for: .milliseconds(fresh.lines[i].ends_paragraph ? 700 : 300))
                making = true
            }
        } catch {
            if !Task.isCancelled { self.error = EngineErrorText.of(error) }
        }
        if !Task.isCancelled { (now, making) = (nil, false) }
    }

    /// The file with a sentence's sound; nil when another took its place.
    private func heard(_ a: SpeechAsked, _ line: Int) async throws -> URL? {
        let reply = try await engine.callAside(
            "speech_listen", try EngineArgs.speechListen(a, line: line))
        return try EngineJSON.decode(MadeFile?.self, from: reply).map { URL(fileURLWithPath: $0.path) }
    }

    static func playFile(_ url: URL) async throws {
        let player = try AVAudioPlayer(contentsOf: url)
        if LaunchArguments.current.quiet { player.volume = 0 }
        player.play()
        defer { player.stop() }
        try await Task.sleep(for: .seconds(player.duration))
    }
}
