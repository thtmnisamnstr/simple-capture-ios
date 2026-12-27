import Foundation

// Text to speech (ADR-116): what a sound track says, and the arguments and replies of the
// `speech_*` editor actions, as in engine/ui/src/lib/speech.ts.

/// A word written the way it sounds.
nonisolated struct SayAs: Codable, Hashable, Sendable {
    var word: String
    var say: String
}

nonisolated struct SpeechWord: Codable, Hashable, Sendable {
    var start_ns: Int64
    var end_ns: Int64
    var text: String
}

nonisolated struct SpeechLine: Codable, Hashable, Sendable {
    var start_ns: Int64
    var end_ns: Int64
    var ends_paragraph: Bool? = nil
    var words: [SpeechWord]
}

/// What a sound track says and when, in the time of its file (sc_core::speech::Speech).
nonisolated struct Speech: Codable, Hashable, Sendable {
    var text: String
    var voice: String
    var speed: Double
    var say_as: [SayAs]? = nil
    var lines: [SpeechLine]
}

nonisolated struct SpeechAsked: Codable, Hashable, Sendable {
    var text = ""
    var voice: String
    var speed = 1.0
    var say_as: [SayAs] = []
}

nonisolated struct SpeechVoice: Codable, Hashable, Sendable, Identifiable {
    enum Accent: String, Codable, Sendable {
        case american
        case british
    }

    var id: String
    var name: String
    var accent: Accent
    var woman: Bool
}

/// Reply of `speech_voices`.
nonisolated struct SpeechVoices: Codable, Hashable, Sendable {
    var ready: Bool
    var voices: [SpeechVoice]
}

/// Reply of `speech_look`: what is known of a text before it is spoken.
nonisolated struct SpeechLook: Codable, Hashable, Sendable {
    struct Line: Codable, Hashable, Sendable {
        var text: String
        var ends_paragraph: Bool
    }

    var lines: [Line]
    /// Words that aren't in the dictionary.
    var guessed: [String]
    /// Words in letters the voice can't say.
    var left_out: [String]
    var seconds: Double
}

/// Reply of `speech_status`: the words on the timeline and the captions made from them.
nonisolated struct SpeechStatus: Codable, Hashable, Sendable {
    var words: Int
    var count: Int
    var stale: Bool
}
