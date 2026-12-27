import SwiftUI

/// Volume and mute per audio track (docs/PLAN.md M4.3), the desktop inspector's Audio tab
/// (engine/ui/src/components/editor/Inspector.svelte): an on switch and a −30 to +12 dB slider
/// for each of the microphone, system audio and device sound, sent as `set_track_mix`.
struct AudioPanel: View {
    let model: EditorModel
    @State private var stream: EditStream
    @State private var fixing: Fix?
    @State private var choosingMusic = false
    @State private var choosingEffect = false

    private enum Fix { case evenLoudness, lessNoise }

    init(model: EditorModel) {
        self.model = model
        _stream = State(initialValue: EditStream(model: model))
    }

    var body: some View {
        let tracks = AudioMixEdits.tracks(model.state?.tracks ?? [], in: model.doc)
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 8) {
                AdaptiveStack { addButtons }
                Button {
                    choosingEffect = true
                } label: {
                    Label("Add Sound Effect\u{2026}", systemImage: "speaker.wave.2.bubble")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Adds a short sound at the playhead.")
                .accessibilityIdentifier("audio-add-effect")
                Button {
                    model.askForSpeech()
                } label: {
                    Label("Add Text to Speech\u{2026}", systemImage: "text.bubble")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Says what you type, from the playhead.")
                .accessibilityIdentifier("audio-add-speech")
            }
            .disabled(model.phase != .ready || model.adding != nil)
            if let adding = model.adding, [.music, .effect, .speech].contains(adding) {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(model.addingStatus ?? "").foregroundStyle(.secondary)
                    if adding == .speech {
                        Spacer(minLength: 0)
                        Button("Stop", action: model.cancelAdding)
                            .buttonStyle(.bordered)
                            .frame(minHeight: 44)
                            .accessibilityLabel("Stop Making the Speech")
                            .accessibilityIdentifier("speech-panel-stop")
                    }
                }
            }
            if let sound = model.selectedSound {
                SoundInspector(model: model, stream: stream, sound: sound).id(sound.id)
                Divider()
            }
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
        .fileImporter(isPresented: $choosingMusic, allowedContentTypes: [.audio]) { result in
            guard case .success(let url) = result else { return }
            Task { await model.addMusic(url) }
        }
        .sheet(isPresented: $choosingEffect) { SoundEffectSheet(model: model) }
        .task { await EffectStore.of(model).loadLists() }
    }

    @ViewBuilder private var addButtons: some View {
        Button {
            model.takeRequested = .voice
        } label: {
            Label("Record Voice\u{2026}", systemImage: "mic.badge.plus")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityHint("Records your voice from the playhead while the video plays.")
        .accessibilityIdentifier("audio-record-voice")
        Button {
            choosingMusic = true
        } label: {
            Label("Add Music\u{2026}", systemImage: "music.note")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityHint("Plays a sound file from Files under the video, from the playhead.")
        .accessibilityIdentifier("audio-add-music")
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

    private func voice(_ track: EditorTrack, _ m: AudioMixEntry, _ name: String) -> some View {
        let voices = EffectStore.of(model).lists.voices
        let known = m.effect == nil || voices.contains { $0.id == m.effect }
        return MenuRow(
            title: "Voice", selection: m.effect ?? "",
            choices: [("", "As Recorded")] + voices.map { ($0.id, $0.name) }
                + (known ? [] : [(m.effect ?? "", "From a Newer Version")]),
            id: "audio-voice-\(track.id)"
        ) { id in
            stream.push(.setVoiceEffect(track_id: track.id, effect: id.isEmpty ? nil : id))
        }
        .accessibilityHint("Changes how the voice on \(name) sounds")
    }

    private func row(_ track: EditorTrack, _ m: AudioMixEntry) -> some View {
        let name =
            track.kind == .voiceOver || track.kind == .music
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
            if AudioMixEdits.hasVoice(track, in: model.doc) { voice(track, m, name) }
        }
    }
}

/// The selected voice-over, music or sound effect (desktop SoundInspector.svelte).
private struct SoundInspector: View {
    let model: EditorModel
    let stream: EditStream
    let sound: Sound

    private var tracks: [EditorTrack] { model.state?.tracks ?? [] }

    var body: some View {
        let effect = VoiceEdits.isEffect(tracks, sound)
        let music = !effect && VoiceEdits.isMusic(tracks, sound)
        let speech = SpeechText.of(tracks, sound)
        VStack(alignment: .leading, spacing: 10) {
            PanelHeading(VoiceEdits.name(tracks, sound.track_id)).lineLimit(2)
            if let speech {
                SpeechRows(model: model, stream: stream, sound: sound, speech: speech)
            }
            ShowsRow(title: "Plays", span: (sound.start_tl_ns, sound.endTlNs))
            SpeedGrid(speed: sound.speed, id: "sound") { speed in change { $0.speed = speed } }
            fade("Fade in", \.fade_in_ns, id: "in")
            fade("Fade out", \.fade_out_ns, id: "out")
            if music {
                Toggle(
                    "Quieter while someone speaks",
                    isOn: Binding(
                        get: { sound.duck_db > 0 },
                        set: { on in change { $0.duck_db = on ? VoiceEdits.duckDB : 0 } })
                )
                .frame(minHeight: 44)
                .accessibilityIdentifier("sound-duck")
            }
            AdaptiveStack {
                button("Split at Playhead", "scissors", id: "split") { Task { await model.split() } }
                    .disabled(model.playheadNs <= sound.start_tl_ns || model.playheadNs >= sound.endTlNs)
                if music {
                    button("Repeat to the End", "repeat", id: "repeat") {
                        stream.push(.repeatSound(id: sound.id))
                    }
                    .disabled(model.durationNs - sound.endTlNs < 100_000_000)
                    .accessibilityHint("Plays it again and again until the video ends")
                }
            }
            Button(role: .destructive) {
                Task { await model.deleteKey() }
            } label: {
                Label(
                    effect
                        ? "Delete Sound Effect"
                        : music ? "Delete Music" : speech == nil ? "Delete Voice-Over" : "Delete Sentence",
                    systemImage: "trash"
                )
                .foregroundStyle(Color.destructiveLabel)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("audio-delete-voice")
        }
    }

    /// Changes the sound as it is when the edit is sent.
    private func change(_ coalesce: String? = nil, _ f: @escaping (inout Sound) -> Void) {
        stream.push(coalesce: coalesce.map { "sound-\($0)-\(sound.id)" }) { [model, id = sound.id] in
            guard var next = model.doc?.sounds.first(where: { $0.id == id }) else { return nil }
            f(&next)
            return .upsertSound(item: next)
        }
    }

    private func fade(_ title: String, _ key: WritableKeyPath<Sound, Int64> & Sendable, id: String)
        -> some View
    {
        EditSlider(
            title: title, value: Double(sound[keyPath: key]) / 1e9,
            range: 0...Double(VoiceEdits.fadeMaxNs) / 1e9, step: 0.1, format: TransitionEdits.fade,
            id: "sound-fade-\(id)",
            onChange: { v in change("fade-\(id)") { $0[keyPath: key] = TransitionEdits.ns(v) } },
            onEnd: stream.end)
    }

    private func button(_ title: String, _ symbol: String, id: String, _ action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("sound-\(id)")
    }
}

/// The Sound panel's edits (desktop Audio tab), as pure functions.
nonisolated enum AudioMixEdits {
    /// The slider's range in dB (Rust allows −60 to +12).
    static let range: ClosedRange<Double> = -30...12

    /// The tracks with sound, in the session's order.
    static func tracks(_ tracks: [EditorTrack], in doc: Doc?) -> [EditorTrack] {
        tracks.filter { t in
            t.kind.isAudio
                || (t.kind == .voiceOver || t.kind == .music)
                    && ((doc?.sounds ?? []).contains { $0.track_id == t.id } || VoiceEdits.isFilms(doc, t.id))
        }
    }

    /// Whether someone may speak on it, so that a voice effect makes sense (desktop `hasVoice`).
    static func hasVoice(_ t: EditorTrack, in doc: Doc?) -> Bool {
        t.effect == nil && t.kind != .systemAudio && t.kind != .deviceAudio
            && (t.kind != .music || VoiceEdits.isFilms(doc, t.id))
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
        case .music: "Music"
        }
    }

    static func dB(_ v: Double) -> String {
        let n = Int(v.rounded())
        return "\(n > 0 ? "+" : "")\(n) dB"
    }

    static func label(_ m: AudioMixEntry) -> String { m.muted ? "Muted" : dB(m.gain_db) }
}
