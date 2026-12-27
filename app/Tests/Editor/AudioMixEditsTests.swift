import Foundation
import Testing

@testable import SimpleCapture

/// The Sound panel sends the desktop's mix ops (Inspector.svelte Audio tab).
@Suite struct AudioMixEditsTests {
    @Test func onlyAudioTracksInOrder() {
        let tracks = [
            EditorTrack(id: "screen-000", kind: .screen), EditorTrack(id: "mic", kind: .mic),
            EditorTrack(id: "camera", kind: .camera), EditorTrack(id: "system_audio", kind: .systemAudio),
            EditorTrack(id: "device_audio", kind: .deviceAudio),
        ]
        #expect(AudioMixEdits.tracks(tracks, in: nil).map(\.id) == ["mic", "system_audio", "device_audio"])
        #expect(
            AudioMixEdits.tracks(tracks, in: nil).map { AudioMixEdits.trackName($0.kind) } == [
                "Microphone", "System audio", "Device sound",
            ])
    }

    /// A voice-over deleted from the timeline has no volume row, though its file stays for undo.
    @Test func voiceOversOnTheTimelineAreListedAndNumbered() throws {
        let tracks = [
            EditorTrack(id: "mic", kind: .mic), EditorTrack(id: "voice-1", kind: .voiceOver),
            EditorTrack(id: "voice-2", kind: .voiceOver),
        ]
        var d = try EditorEditsTests.doc()
        d.sounds = [Sound(id: "s", track_id: "voice-2", start_tl_ns: 0, src_in_ns: 0, src_out_ns: 1)]
        #expect(AudioMixEdits.tracks(tracks, in: d).map(\.id) == ["mic", "voice-2"])
        #expect(VoiceEdits.name(tracks, "voice-2") == "Voice-over 2")
        #expect(VoiceEdits.name(Array(tracks.prefix(2)), "voice-1") == "Voice-over")
    }

    @Test func mixDefaultsToZeroAndOn() throws {
        let d = try EditorEditsTests.doc()
        #expect(AudioMixEdits.mix(d, "mic") == AudioMixEntry(gain_db: -3, muted: false, effect: "echo"))
        #expect(AudioMixEdits.mix(d, "system_audio") == AudioMixEntry(gain_db: 0, muted: false))
        #expect(AudioMixEdits.mix(nil, "mic") == AudioMixEntry(gain_db: 0, muted: false))
    }

    @Test func volumeTurnsTheTrackOnAndRoundsToWholeDecibels() throws {
        try EditorEditsTests.expectEdit(
            AudioMixEdits.setGain("mic", -6.4),
            #"{"op":"set_track_mix","track_id":"mic","gain_db":-6,"muted":false}"#)
    }

    @Test func onSwitchKeepsTheVolume() throws {
        try EditorEditsTests.expectEdit(
            AudioMixEdits.setOn("mic", false, AudioMixEntry(gain_db: -3, muted: false)),
            #"{"op":"set_track_mix","track_id":"mic","gain_db":-3,"muted":true}"#)
        try EditorEditsTests.expectEdit(
            AudioMixEdits.setOn("mic", true, AudioMixEntry(gain_db: 4, muted: true)),
            #"{"op":"set_track_mix","track_id":"mic","gain_db":4,"muted":false}"#)
    }

    @Test func labels() {
        #expect(AudioMixEdits.label(AudioMixEntry(gain_db: 3, muted: false)) == "+3 dB")
        #expect(AudioMixEdits.label(AudioMixEntry(gain_db: -12, muted: false)) == "-12 dB")
        #expect(AudioMixEdits.label(AudioMixEntry(gain_db: 0, muted: false)) == "0 dB")
        #expect(AudioMixEdits.label(AudioMixEntry(gain_db: 3, muted: true)) == "Muted")
        #expect(AudioMixEdits.range == -30...12)
    }
}
