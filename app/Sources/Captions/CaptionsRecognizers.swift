import Foundation
import SCSpeech

/// Which recognizer captions use: Apple's on-device `SpeechAnalyzer`, or in debug builds the fake
/// that `SC_CAPTIONS_FAKE=<transcript.json or the JSON itself>` names (G.7). With
/// `SC_CAPTIONS_FAKE_MODEL=missing` the fake's model has to be downloaded first.
enum CaptionsRecognizers {
    static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> Transcriber? {
        #if DEBUG
            if let spec = environment["SC_CAPTIONS_FAKE"], !spec.isEmpty {
                let installed = environment["SC_CAPTIONS_FAKE_MODEL"] != "missing"
                if let fake = try? FakeRecognizer.from(spec: spec, modelInstalled: installed) {
                    return Transcriber(recognizer: fake)
                }
            }
        #endif
        return Transcriber.system()
    }
}
