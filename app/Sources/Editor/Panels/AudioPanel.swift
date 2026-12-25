import SwiftUI

/// Volume and mute per audio track (docs/PLAN.md M4.3), the desktop inspector's Audio tab
/// (engine/ui/src/components/editor/Inspector.svelte): an on switch and a −30 to +12 dB slider
/// for each of the microphone, system audio and device sound, sent as `set_track_mix`.
struct AudioPanel: View {
    let model: EditorModel
    @State private var stream: EditStream
    @State private var fixing: Fix?

    private enum Fix { case evenLoudness, lessNoise }

    init(model: EditorModel) {
        self.model = model
        _stream = State(initialValue: EditStream(model: model))
    }

    var body: some View {
        let tracks = AudioMixEdits.tracks(model.state?.tracks ?? [], sounds: model.doc?.sounds ?? [])
        VStack(alignment: .leading, spacing: 16) {
            Button {
                model.takeRequested = .voice
            } label: {
                Label("Record Voice\u{2026}", systemImage: "mic.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Records your voice from the playhead while the video plays.")
            .accessibilityIdentifier("audio-record-voice")
            if let voice = model.selectedVoice { selected(voice) }
            if tracks.isEmpty {
                Text("This recording has no audio.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("audio-none")
            } else {
                ForEach(tracks) { track in
                    row(track, AudioMixEdits.mix(model.doc, track.id))
                }
                fixes
                Text("Cuts get short fades so they never click.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Sheets do not inherit the debug `-scTextSize xxxl` argument (screenshots).
        .launchStyle(model.app.launch)
    }

    private func selected(_ voice: Sound) -> some View {
        AdaptiveStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(VoiceEdits.name(model.state?.tracks ?? [], voice.track_id)).font(.headline)
                Text(
                    "\(TimelineMath.formatTime(voice.start_tl_ns)) to \(TimelineMath.formatTime(voice.endTlNs))"
                )
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(role: .destructive) {
                Task { await model.deleteKey() }
            } label: {
                Text("Delete Voice-Over").foregroundStyle(Color.destructiveLabel).frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("audio-delete-voice")
        }
    }

    @ViewBuilder private var fixes: some View {
        let fix = model.doc?.sound_fix ?? SoundFix()
        fixRow(
            .evenLoudness, "Even Loudness", "Quiet and loud speech play equally loud.", on: fix.even_loudness
        ) { await model.setSoundFix(evenLoudness: $0, lessNoise: fix.less_noise) }
        fixRow(.lessNoise, "Less Noise", "Turns down a steady hum, hiss or fan.", on: fix.less_noise) {
            await model.setSoundFix(evenLoudness: fix.even_loudness, lessNoise: $0)
        }
    }

    private func fixRow(
        _ which: Fix, _ title: String, _ what: String, on: Bool, set: @escaping (Bool) async -> Void
    ) -> some View {
        Toggle(
            isOn: Binding(
                get: { fixing == which ? !on : on },
                set: { want in
                    fixing = which
                    Task {
                        await set(want)
                        fixing = nil
                    }
                })
        ) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.headline)
                Text(fixing == which ? "Listening…" : what)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: 44)
        .disabled(fixing != nil)
        .accessibilityLabel(title)
        .accessibilityHint(what)
        .accessibilityIdentifier(which == .evenLoudness ? "audio-even-loudness" : "audio-less-noise")
    }

    private func row(_ track: EditorTrack, _ m: AudioMixEntry) -> some View {
        let name =
            track.kind == .voiceOver
            ? VoiceEdits.name(model.state?.tracks ?? [], track.id) : AudioMixEdits.trackName(track.kind)
        return VStack(alignment: .leading, spacing: 4) {
            Toggle(
                isOn: Binding(
                    get: { !m.muted },
                    set: { on in
                        stream.push { [model] in
                            AudioMixEdits.setOn(track.id, on, AudioMixEdits.mix(model.doc, track.id))
                        }
                    })
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.headline)
                    Text(AudioMixEdits.label(m)).font(.subheadline.monospacedDigit()).foregroundStyle(
                        .secondary)
                }
            }
            .frame(minHeight: 44)
            .accessibilityLabel("\(name) on")
            .accessibilityValue(m.muted ? "Off, muted" : "On")
            .accessibilityIdentifier("audio-on-\(track.id)")
            EditSlider(
                title: "\(name) volume", value: m.gain_db, range: AudioMixEdits.range, step: 1,
                format: AudioMixEdits.dB, id: "audio-gain-\(track.id)",
                onChange: { v in stream.push(AudioMixEdits.setGain(track.id, v), coalesce: "gain-\(track.id)")
                },
                onEnd: stream.end
            )
            .disabled(m.muted)
            Button("Reset to 0 dB") { stream.push(AudioMixEdits.setGain(track.id, 0)) }
                .frame(minHeight: 44)
                .disabled(m.muted || m.gain_db == 0)
                .accessibilityLabel("Reset \(name) volume to 0 dB")
                .accessibilityIdentifier("audio-reset-\(track.id)")
        }
    }
}

/// The Sound panel's edits (desktop Audio tab), as pure functions.
nonisolated enum AudioMixEdits {
    /// The slider's range in dB (Rust allows −60 to +12).
    static let range: ClosedRange<Double> = -30...12

    /// The tracks with sound, in the session's order.
    static func tracks(_ tracks: [EditorTrack], sounds: [Sound] = []) -> [EditorTrack] {
        tracks.filter { t in
            t.kind.isAudio || t.kind == .voiceOver && sounds.contains { $0.track_id == t.id }
        }
    }

    /// A track's mix, or the default (0 dB, on).
    static func mix(_ doc: Doc?, _ id: String) -> AudioMixEntry {
        doc?.audio_mix[id] ?? AudioMixEntry(gain_db: 0, muted: false)
    }

    /// Moving the slider turns the track on (desktop: `muted: false`).
    static func setGain(_ id: String, _ gain: Double) -> EditOp {
        .setTrackMix(track_id: id, gain_db: gain.rounded(), muted: false)
    }

    static func setOn(_ id: String, _ on: Bool, _ m: AudioMixEntry) -> EditOp {
        .setTrackMix(track_id: id, gain_db: m.gain_db, muted: !on)
    }

    static func trackName(_ kind: TrackKind) -> String {
        switch kind {
        case .screen: "Screen"
        case .camera: "Camera"
        case .mic: "Microphone"
        case .systemAudio: "System audio"
        case .deviceAudio: "Device sound"
        case .voiceOver: "Voice-over"
        }
    }

    static func dB(_ v: Double) -> String {
        let n = Int(v.rounded())
        return "\(n > 0 ? "+" : "")\(n) dB"
    }

    static func label(_ m: AudioMixEntry) -> String { m.muted ? "Muted" : dB(m.gain_db) }
}
