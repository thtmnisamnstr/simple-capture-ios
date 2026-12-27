import SwiftUI

/// What the Speech sheet was opened for: new speech, or the track whose text changes.
struct SpeechRequest: Identifiable, Equatable {
    var track: String?
    var id: String { track ?? "" }
}

/// Type a text, hear it and put it on the timeline (desktop SpeechSheet.svelte).
struct SpeechSheet: View {
    let editor: EditorModel
    let request: SpeechRequest
    @State private var speech: SpeechModel
    @State private var atMarkers = false
    @State private var captions = false
    /// Set by Add. The speech is made once the sheet is gone, because what it adds opens a panel.
    @State private var adding = false
    @FocusState private var writing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    init(editor: EditorModel, request: SpeechRequest) {
        self.editor = editor
        self.request = request
        _speech = State(
            initialValue: SpeechModel(engine: editor, draft: editor.speechDraft(request.track)))
    }

    private var changing: Bool { request.track != nil }
    /// How many markers there are from the playhead on.
    private var markers: Int { editor.markers.count { $0.tl_ns >= editor.playheadNs } }

    var body: some View {
        NavigationStack {
            Form {
                if !speech.ready {
                    Text(SpeechText.notBuilt).accessibilityIdentifier("speech-not-built")
                }
                text
                voice
                words
                if let error = speech.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("speech-error")
                }
            }
            .navigationTitle(changing ? "Change the Speech" : "Text to Speech")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("speech-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(changing ? "Change" : "Add", action: add)
                        .disabled(!speech.canAdd)
                        .accessibilityHint(changing ? "" : "Puts the speech at the playhead")
                        .accessibilityIdentifier("speech-add")
                }
            }
        }
        .task { await speech.load() }
        .onAppear { writing = speech.asked.text.isEmpty }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { speech.stop() }
        }
        .onDisappear {
            speech.close()
            let asked = SpeechText.clean(speech.asked)
            guard adding else { return editor.closeSpeech(request.track, asked) }
            let how = (markers: atMarkers && markers > 0 && !changing, captions: captions && !changing)
            Task {
                await editor.addSpeech(
                    asked, track: request.track, atMarkers: how.markers, captions: how.captions)
            }
        }
    }

    private var text: some View {
        Section {
            TextField(
                "Type what to say, in English. Each sentence gets a place of its own on the timeline. An empty line makes a longer pause.",
                text: $speech.asked.text, axis: .vertical
            )
            .lineLimit(5...)
            .focused($writing)
            .accessibilityLabel("Text to say")
            .accessibilityIdentifier("speech-text")
            Button {
                writing = false
                speech.listen()
            } label: {
                Label(
                    speech.isListening ? "Stop" : "Listen",
                    systemImage: speech.isListening ? "stop.circle.fill" : "play.circle"
                )
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .disabled(!speech.canAdd)
            .accessibilityIdentifier("speech-listen")
        } footer: {
            Text(speech.status).accessibilityIdentifier("speech-status")
        }
    }

    private var voice: some View {
        Section {
            // UIKit aborts on a menu with nothing to choose.
            if !speech.voices.isEmpty {
                FormMenuRow(title: "Voice", value: speech.voiceName, selection: $speech.asked.voice) {
                    ForEach(speech.voices) { v in Text(SpeechText.voice(v)).tag(v.id) }
                }
                .accessibilityIdentifier("speech-voice")
            }
            EditSlider(
                title: "Speed", value: speech.asked.speed, range: SpeechText.speeds,
                step: SpeechText.speedStep, format: SpeechText.speed, id: "speech-speed",
                onChange: { speech.asked.speed = $0 })
            if !changing {
                if markers > 0 {
                    Toggle("Start each sentence at a marker", isOn: $atMarkers)
                        .accessibilityIdentifier("speech-at-markers")
                }
                Toggle("Make captions from the text", isOn: $captions)
                    .accessibilityIdentifier("speech-captions")
            }
        }
    }

    private var words: some View {
        Section {
            if !speech.unsure.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    PanelNote(SpeechText.guessed)
                    WordFlow(spacing: 8) {
                        ForEach(speech.unsure, id: \.self) { w in
                            Button(w) { speech.asked.say_as.append(SayAs(word: w, say: "")) }
                                .buttonStyle(.bordered)
                                .frame(minHeight: 44)
                                .accessibilityHint("Lets you write it the way it sounds")
                                .accessibilityIdentifier("speech-unsure-\(w)")
                        }
                    }
                }
            }
            if let left = speech.look?.left_out, !left.isEmpty {
                Text(SpeechText.leftOut(left)).accessibilityIdentifier("speech-left-out")
            }
            ForEach(speech.asked.say_as.indices, id: \.self) { i in sayAs(i) }
                .onDelete { speech.asked.say_as.remove(atOffsets: $0) }
            Button("Say a Word Another Way…") {
                speech.asked.say_as.append(SayAs(word: "", say: ""))
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("speech-say-as")
        }
    }

    private func sayAs(_ i: Int) -> some View {
        HStack {
            AdaptiveStack {
                TextField("Word", text: part(i, \.word))
                    .accessibilityIdentifier("speech-word-\(i)")
                Text("is said").foregroundStyle(.secondary)
                TextField("the way it sounds", text: part(i, \.say))
                    .accessibilityLabel("How it is said")
                    .accessibilityIdentifier("speech-says-\(i)")
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            Button {
                speech.asked.say_as.remove(at: i)
            } label: {
                Label("Remove", systemImage: "trash")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("speech-remove-\(i)")
        }
    }

    /// A row that is being removed asks once more for its text.
    private func part(_ i: Int, _ key: WritableKeyPath<SayAs, String>) -> Binding<String> {
        Binding(
            get: { speech.asked.say_as.indices.contains(i) ? speech.asked.say_as[i][keyPath: key] : "" },
            set: { if speech.asked.say_as.indices.contains(i) { speech.asked.say_as[i][keyPath: key] = $0 } })
    }

    private func add() {
        adding = true
        speech.remember()
        dismiss()
    }
}
