import SwiftUI

/// Sound effects to hear and add at the playhead (desktop EffectSheet.svelte, ADR-131).
struct SoundEffectSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss

    private var store: EffectStore { .of(model) }

    var body: some View {
        NavigationStack {
            List(store.lists.sounds) { s in
                HStack(spacing: 12) {
                    Button {
                        Task { await store.play(s.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: store.playing == s.id ? "stop.circle.fill" : "play.circle")
                                .font(.title2)
                                .foregroundStyle(.tint)
                            Text(s.name)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(store.playing == s.id ? "Stop \(s.name)" : "Play \(s.name)")
                    .accessibilityIdentifier("effect-play-\(s.id)")
                    Button("Add") {
                        dismiss()
                        Task { await model.addEffect(s.id) }
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Add \(s.name)")
                    .accessibilityIdentifier("effect-add-\(s.id)")
                }
            }
            .overlay {
                if store.lists.sounds.isEmpty {
                    if let error = store.error { Text(error).padding() } else { ProgressView() }
                }
            }
            .navigationTitle("Add a Sound Effect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("effects-cancel")
                }
            }
        }
        .launchStyle(model.app.launch)
        .task { await store.loadLists() }
        .onDisappear { store.stopSound() }
    }
}
