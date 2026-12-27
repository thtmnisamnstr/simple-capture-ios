import SwiftUI

/// What of another recording goes in (sc_core::join::Part).
nonisolated enum JoinPart: String, Codable, CaseIterable, Sendable {
    case all
    case screen
    case camera
    case sound

    var title: String {
        switch self {
        case .all: "Everything"
        case .screen: "Only the Screen"
        case .camera: "Only the Camera"
        case .sound: "Only the Sound"
        }
    }

    var hint: String {
        switch self {
        case .all: "Its screen, camera and sound go in with your edits, and this video gets longer."
        case .screen: "Its screen goes in without its camera and sound, and this video gets longer."
        case .camera: "Its camera and microphone go over this video, which keeps its length."
        case .sound: "Its sound goes over this video, which keeps its length."
        }
    }

    /// It lies over what is there, so it can't start where the video ends.
    var over: Bool { self == .camera || self == .sound }

    func isIn(_ item: ProjectSummary) -> Bool {
        switch self {
        case .all, .screen: true
        case .camera: item.has_camera || item.camera_main == true
        case .sound: item.has_sound != false
        }
    }
}

nonisolated enum JoinPlace: String, CaseIterable, Sendable {
    case start
    case playhead
    case end

    var title: String {
        switch self {
        case .start: "At the Beginning"
        case .playhead: "At the Playhead"
        case .end: "At the End"
        }
    }
}

/// Which recordings can be joined, and where (desktop JoinSheet.svelte).
nonisolated enum JoinRules {
    static func items(_ all: [ProjectSummary], open: String) -> [ProjectSummary] {
        all.filter {
            $0.folderName != (open as NSString).lastPathComponent && $0.unreadable == nil
                && $0.state != .recording && ($0.duration_ns ?? 0) > 0
        }
    }

    static func places(_ part: JoinPart, playheadNs: Int64, durationNs: Int64) -> [JoinPlace] {
        guard part.over else { return JoinPlace.allCases }
        return durationNs - playheadNs < 1_000_000_000 ? [.start] : [.start, .playhead]
    }

    /// The chosen place, or the nearest one that is left.
    static func place(_ want: JoinPlace, among places: [JoinPlace]) -> JoinPlace {
        places.contains(want) ? want : places.last ?? .start
    }

    static func time(_ place: JoinPlace, playheadNs: Int64, durationNs: Int64) -> Int64 {
        switch place {
        case .start: 0
        case .playhead: playheadNs
        case .end: durationNs
        }
    }
}

/// Joins another recording, or one track of it, to the open one (desktop ADR-124).
struct JoinSheet: View {
    let model: EditorModel
    @State private var items: [ProjectSummary]?
    @State private var chosen: String?
    @State private var wantedPart = JoinPart.all
    @State private var wantedPlace = JoinPlace.end
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    private var item: ProjectSummary? { items?.first { $0.dir == chosen } }
    private var busy: Bool { model.adding != nil }
    private var part: JoinPart { item.map { wantedPart.isIn($0) } ?? true ? wantedPart : .all }
    private var places: [JoinPlace] {
        JoinRules.places(part, playheadNs: model.playheadNs, durationNs: model.durationNs)
    }
    private var place: JoinPlace { JoinRules.place(wantedPlace, among: places) }

    var body: some View {
        NavigationStack {
            List {
                recordings
                if item != nil { options }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("join-error")
                }
            }
            .navigationTitle("Join a Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(busy).accessibilityIdentifier("join-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView().accessibilityLabel("Joining…")
                    } else {
                        Button("Join", action: join).disabled(item == nil).accessibilityIdentifier("join-add")
                    }
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .task { await load() }
    }

    private var recordings: some View {
        Section {
            if let items, items.isEmpty {
                Text("There is no other recording in your Library.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("join-none")
            }
            ForEach(items ?? []) { i in
                Button {
                    chosen = i.dir
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(i.title).foregroundStyle(.primary)
                            Text(
                                "\(LibraryFormat.when(i.created_at)) · \(TimelineMath.formatTime(i.duration_ns ?? 0))\(i.has_camera ? " · camera" : "")"
                            )
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if chosen == i.dir { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityAddTraits(chosen == i.dir ? .isSelected : [])
                .accessibilityIdentifier("join-item-\(i.folderName)")
            }
        } header: {
            Text("Recording")
        }
    }

    private var options: some View {
        Section {
            Picker("Add", selection: Binding(get: { part }, set: { wantedPart = $0 })) {
                ForEach(JoinPart.allCases.filter { p in item.map(p.isIn) ?? true }, id: \.self) {
                    Text($0.title).tag($0)
                }
            }
            .accessibilityIdentifier("join-part")
            Picker("Where", selection: Binding(get: { place }, set: { wantedPlace = $0 })) {
                ForEach(places, id: \.self) { p in
                    Text(
                        p == .playhead ? "\(p.title) (\(TimelineMath.formatTime(model.playheadNs)))" : p.title
                    )
                    .tag(p)
                }
            }
            .accessibilityIdentifier("join-where")
        } footer: {
            Text("\(part.hint) The other recording stays as it is.")
        }
        .disabled(busy)
    }

    private func load() async {
        guard items == nil, let client = model.client else { return }
        do {
            let library = try await client.appDecoded("library", as: Library.self)
            items = JoinRules.items(library.items, open: model.projectDir)
        } catch {
            self.error = EngineErrorText.of(error)
        }
    }

    private func join() {
        guard let item else { return }
        error = nil
        let at = JoinRules.time(place, playheadNs: model.playheadNs, durationNs: model.durationNs)
        Task {
            if await model.join(item, part, at: at) {
                Announce.say("The recording was joined.")
                dismiss()
            } else {
                error = model.errorMessage
            }
        }
    }
}
