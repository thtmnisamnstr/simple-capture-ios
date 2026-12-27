import Foundation

/// What the Speech sheet and a sentence's controls say and work out (engine/ui/src/lib/speech.ts).
nonisolated enum SpeechText {
    static let notBuilt = "Text to speech isn’t part of this copy of simple-capture."
    static let speeds: ClosedRange<Double> = 0.5...2
    static let speedStep = 0.05
    static let firstVoice = "af_heart"

    static func asked(of s: Speech) -> SpeechAsked {
        SpeechAsked(text: s.text, voice: s.voice, speed: s.speed, say_as: s.say_as ?? [])
    }

    static func clean(_ a: SpeechAsked) -> SpeechAsked {
        func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        var out = a
        out.say_as = a.say_as.map { SayAs(word: trim($0.word), say: trim($0.say)) }
            .filter { !$0.word.isEmpty && !$0.say.isEmpty }
        return out
    }

    static func speed(_ v: Double) -> String { String(format: "%.2f×", v) }

    static func look(_ l: SpeechLook) -> String {
        guard !l.lines.isEmpty else { return "Nothing to say yet." }
        let s = max(1, Int(l.seconds.rounded()))
        let long = s < 60 ? "\(s) s" : "\(s / 60) min \(s % 60) s"
        return "\(l.lines.count == 1 ? "1 sentence" : "\(l.lines.count) sentences"), about \(long)"
    }

    static func leftOut(_ words: [String]) -> String {
        let list = words.map { "“\($0)”" }.joined(separator: ", ")
        return "\(list) \(words.count == 1 ? "isn’t" : "aren’t") in English letters and will be left out."
    }

    static let guessed =
        "Not in the dictionary, so listen first. Tap one to write it the way it sounds:"

    static func voice(_ v: SpeechVoice) -> String {
        "\(v.name) (\(v.accent.rawValue.capitalized) \(v.woman ? "woman" : "man"))"
    }

    static func of(_ tracks: [EditorTrack], _ s: Sound) -> Speech? {
        tracks.first { $0.id == s.track_id }?.speech
    }

    struct HeardWord: Hashable {
        var word: SpeechWord
        /// Where the file can be cut before it.
        var cutNs: Int64
    }

    static func words(_ speech: Speech, in s: Sound) -> [HeardWord] {
        speech.lines.flatMap { line in
            line.words.indices.compactMap { i in
                let w = line.words[i]
                let middle = w.start_ns + (w.end_ns - w.start_ns) / 2
                guard middle >= s.src_in_ns, middle < s.src_out_ns else { return nil }
                let before = i > 0 ? line.words[i - 1].end_ns : nil
                let cut = before.map { $0 + max(0, w.start_ns - $0) / 2 } ?? line.start_ns
                return HeardWord(word: w, cutNs: max(cut, s.src_in_ns))
            }
        }
    }

    static func bare(_ word: String) -> String {
        let bare = word.trimmingCharacters(in: .punctuationCharacters)
        return bare.isEmpty ? word : bare
    }

    static func said(_ speech: Speech, by s: Sound) -> String {
        words(speech, in: s).map(\.word.text).joined(separator: " ")
    }

    /// When the sound plays `src`, a time of its file.
    static func heardAt(_ s: Sound, _ src: Int64) -> Int64 {
        s.start_tl_ns + s.speed.shorten(src - s.src_in_ns)
    }

    static func overrun(end: Int64, total: Int64) -> String? {
        let over = Double(end - total) / 1e9
        guard over >= 0.05 else { return nil }
        let long = over < 10 ? String(format: "%.1f", over) : "\(Int(over.rounded()))"
        return
            "The speech goes on for \(long) s after the video ends, and that part isn’t heard. Speak faster, shorten the text, or hold the last frame."
    }

    static func captions(_ st: SpeechStatus) -> String {
        if st.count == 0 { return "No captions from the text yet." }
        if st.stale { return "The speech changed since its captions were made." }
        return st.count == 1 ? "1 caption from the text." : "\(st.count) captions from the text."
    }
}
