import SwiftUI

/// Stickers and emoji to lay over the video (desktop StickerSheet.svelte, ADR-134).
struct StickerSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var store: EffectStore { .of(model) }

    var body: some View {
        let found = EffectStore.found(store.stickers, text)
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 8)], spacing: 8) {
                    ForEach(found) { g in
                        Section {
                            ForEach(g.items) { s in
                                Button {
                                    dismiss()
                                    Task { await model.addSticker(s.id) }
                                } label: {
                                    StickerPicture(store: store, id: s.id)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(s.name)
                                .accessibilityIdentifier("sticker-\(s.id)")
                            }
                        } header: {
                            Text(g.group)
                                .font(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 8)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                }
                .padding(16)
                if found.isEmpty {
                    if let error = store.error {
                        PanelNote(error).padding()
                    } else if store.stickers.isEmpty {
                        ProgressView().padding()
                    } else {
                        ContentUnavailableView.search(text: text)
                    }
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Add a Sticker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("stickers-cancel")
                }
            }
        }
        .launchStyle(model.app.launch)
        .task { await store.loadStickers() }
    }
}

private struct StickerPicture: View {
    let store: EffectStore
    let id: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(width: 48, height: 48)
        .frame(minWidth: 56, minHeight: 56)
        .contentShape(Rectangle())
        .task { image = await store.sticker(id) }
    }
}
