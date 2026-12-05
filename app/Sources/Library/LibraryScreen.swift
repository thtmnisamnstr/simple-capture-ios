import SwiftUI
import UIKit

/// The Library, the app's root (docs/PLAN.md D.8): a grid of the projects, newest first, with
/// Record and Import at the bottom and Settings in the toolbar. Two columns at compact width
/// (one at accessibility text sizes, so titles never clip), an adaptive grid at regular width.
struct LibraryScreen: View {
    let app: AppModel
    @State private var model: LibraryModel
    @State private var renaming: ProjectSummary?
    @State private var savingNotice: String?
    @State private var draft = ""
    @State private var deleting: ProjectSummary?
    @State private var explaining: ProjectSummary?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    init(app: AppModel) {
        self.app = app
        _model = State(initialValue: LibraryModel(backend: app.libraryBackend))
    }

    private var router: AppRouter { app.router }

    @State private var query = ""
    @AppStorage("library.sort") private var sort: LibrarySort = .newest

    private var shown: [ProjectSummary] { sort.apply(model.items, query: query) }

    // The body is split in two so the type checker stays fast on slower machines (CI).
    var body: some View {
        withDialogs(page)
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                notices
                if model.loaded && model.items.isEmpty {
                    emptyState
                } else if !query.isEmpty && shown.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    grid
                }
                if model.deletedCount > 0 && query.isEmpty { recentlyDeletedRow }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .refreshable { await model.load() }
        .onChange(of: model.items) { _, items in ProjectIndex.update(items) }
        .dropDestination(for: DroppedItem.self) { items, _ in
            for item in items { drop(item) }
            return !items.isEmpty
        }
        .navigationTitle("Library")
        .searchable(text: $query, prompt: "Search projects")
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .task {
            // Runs on every appearance, so returning from the editor refreshes the list.
            await model.load()
            for await event in app.hub.events() {
                switch event {
                case .libraryChanged:
                    await model.load()
                case .projectRenamed(let r):
                    router.projectMoved(from: r.from, to: r.to)
                    await model.load()
                default:
                    break
                }
            }
        }
        .onChange(of: app.demo) { _, _ in Task { await model.load() } }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .alert(
                "Rename Project",
                isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                presenting: renaming
            ) { item in
                TextField("Name", text: $draft)
                    .accessibilityIdentifier("library.rename.field")
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Rename") {
                    let text = draft
                    renaming = nil
                    Task { await model.rename(item, to: text) }
                }
                .accessibilityIdentifier("library.rename.confirm")
            } message: { _ in
                Text("Type a new name for this project.")
            }
            .alert(
                explaining.map { "Can’t Open “\($0.title)”" } ?? "Can’t Open",
                isPresented: Binding(get: { explaining != nil }, set: { if !$0 { explaining = nil } }),
                presenting: explaining
            ) { _ in
                Button("OK", role: .cancel) { explaining = nil }
            } message: { item in
                Text(item.unreadable ?? "")
            }
            .confirmationDialog(
                deleting.map { "Delete “\($0.title)”?" } ?? "Delete?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting
            ) { item in
                Button("Delete", role: .destructive) {
                    deleting = nil
                    Task { await model.delete(item) }
                }
                .accessibilityIdentifier("library.delete.confirm")
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: { _ in
                Text(
                    "It moves to Recently Deleted at the end of the Library for 30 days. Videos you exported are kept."
                )
            }
    }

    // MARK: content

    @ViewBuilder private var notices: some View {
        if app.demo == .making {
            HStack(spacing: 12) {
                ProgressView()
                Text("Making the demo project…")
                    .font(.callout)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("library.demo.making")
        }
        if case .failed(let text) = app.demo {
            Notice(text: "The demo project could not be made: \(text)")
        }
        if let error = model.error {
            Notice(text: error)
                .accessibilityIdentifier("library.error")
        }
        if let savingNotice {
            Notice(text: savingNotice)
                .onTapGesture { self.savingNotice = nil }
                .task {
                    try? await Task.sleep(for: .seconds(4))
                    self.savingNotice = nil
                }
                .accessibilityIdentifier("library.saving")
        }
        if let recordings = app.screenRecordings {
            ScreenRecordingStatus(recordings: recordings) { router.present(.record) }
        }
    }

    private var columns: [GridItem] {
        if sizeClass == .regular {
            let minimum: CGFloat = typeSize.isAccessibilitySize ? 320 : 220
            return [GridItem(.adaptive(minimum: minimum), spacing: 16, alignment: .top)]
        }
        if typeSize.isAccessibilitySize { return [GridItem(.flexible(), alignment: .top)] }
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2)
    }

    private var grid: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
            ForEach(shown) { item in
                // A Button, not a tap gesture: with `contextMenu` a tap gesture can also fire at
                // the end of the long press and open the editor under the menu.
                Button {
                    open(item)
                } label: {
                    LibraryCard(item: item, backend: model.backend)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .hoverEffect(.lift)
                .contextMenu { menu(for: item) }
                .draggable(ProjectPackage(url: URL(fileURLWithPath: item.dir)))
                .accessibilityLabel(LibraryFormat.accessibilityLabel(item))
                .accessibilityHint(hint(for: item))
                .accessibilityIdentifier("library.item.\(item.title)")
                .accessibilityActions { accessibilityActions(for: item) }
            }
        }
        .accessibilityIdentifier("library.grid")
    }

    /// Recently Deleted (ADR-067), at the end of the Library as in Photos and Notes.
    private var recentlyDeletedRow: some View {
        Button {
            router.present(.recentlyDeleted)
        } label: {
            HStack {
                Label("Recently Deleted", systemImage: "trash")
                Spacer()
                Text("\(model.deletedCount)").foregroundStyle(.secondary)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(14)
            .frame(minHeight: 44)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Recently Deleted, \(model.deletedCount)")
        .accessibilityHint("Deleted projects you can restore for 30 days.")
        .accessibilityIdentifier("library.recently-deleted")
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No recordings yet", systemImage: "film.stack")
        } description: {
            Text(
                "Tap Record to record your screen, your camera, or both. Tap Import to bring in a screen recording or a video from Photos."
            )
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
        .accessibilityIdentifier("library.empty")
    }

    // MARK: actions

    private func open(_ item: ProjectSummary) {
        switch LibraryActions.tap(item) {
        case .open(let dir): router.openEditor(dir)
        case .explain: explaining = item
        case .nothing:
            savingNotice = "\u{201C}\(item.title)\u{201D} is still being saved. It opens when it is ready."
        }
    }

    private func hint(for item: ProjectSummary) -> String {
        switch LibraryActions.tap(item) {
        case .open: "Opens the editor."
        case .explain: "Says why it can’t be opened."
        case .nothing: "Still being saved."
        }
    }

    /// iPad drag and drop (ADR-063): a dropped video becomes a project, a dropped project is added.
    private func drop(_ item: DroppedItem) {
        switch item.kind {
        case .video:
            router.present(.importFile(path: item.url.path))
        case .project:
            Task {
                await app.openIncoming(item.url)
                try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent())
            }
        }
    }

    private func startRename(_ item: ProjectSummary) {
        draft = item.title
        renaming = item
    }

    @ViewBuilder private func menu(for item: ProjectSummary) -> some View {
        let editable = LibraryActions.canEdit(item)
        if item.unreadable == nil {
            editMenu(for: item, editable: editable)
            Divider()
        }
        Button(role: .destructive) {
            deleting = item
        } label: {
            Label("Delete", systemImage: "trash")
        }
        .disabled(!LibraryActions.canDelete(item))
    }

    @ViewBuilder private func editMenu(for item: ProjectSummary, editable: Bool) -> some View {
        Button {
            open(item)
        } label: {
            Label("Edit", systemImage: "slider.horizontal.3")
        }
        .disabled(!editable)
        Button {
            router.present(.export(projectDir: item.dir))
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }
        .disabled(!editable)
        ShareLink(
            item: URL(fileURLWithPath: item.dir), preview: SharePreview(item.title)
        ) {
            Label("Share…", systemImage: "square.and.arrow.up.on.square")
        }
        .disabled(!editable)
        Button {
            router.present(.send(.project(dir: item.dir, title: item.title)))
        } label: {
            Label("Send to Device…", systemImage: "paperplane")
        }
        .disabled(!editable)
        Button {
            startRename(item)
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        .disabled(!editable)
        Button {
            router.present(.addYourself(projectDir: item.dir))
        } label: {
            Label("Add Yourself", systemImage: "person.crop.square.badge.camera")
        }
        .disabled(!LibraryActions.canAddYourself(item))
    }

    @ViewBuilder private func accessibilityActions(for item: ProjectSummary) -> some View {
        if LibraryActions.canEdit(item) {
            Button("Export") { router.present(.export(projectDir: item.dir)) }
            Button("Send to Device\u{2026}") {
                router.present(.send(.project(dir: item.dir, title: item.title)))
            }
            Button("Rename") { startRename(item) }
            if LibraryActions.canAddYourself(item) {
                Button("Add Yourself") { router.present(.addYourself(projectDir: item.dir)) }
            }
        }
        if LibraryActions.canDelete(item) {
            Button("Delete") { deleting = item }
        }
    }

    // MARK: bars

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Sort", selection: $sort) {
                    ForEach(LibrarySort.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Sort")
            .accessibilityValue(sort.title)
            .accessibilityIdentifier("library.sort")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                router.present(.link)
            } label: {
                Image(systemName: "laptopcomputer.and.iphone")
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Your Devices")
            .accessibilityHint("Copy projects and videos with your other iPhones, iPads and Macs.")
            .accessibilityIdentifier("library.devices")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                router.present(.exports)
            } label: {
                Image(systemName: "tray.full")
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Exports")
            .accessibilityHint("Videos kept on this device for your Mac, and videos your Mac sent.")
            .accessibilityIdentifier("library.exports")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                router.present(.settings)
            } label: {
                // Its own 44 x 44 pt glass button: iOS 26's shared toolbar glass took taps only
                // over a 36 pt frame (STATUS question 5).
                Image(systemName: "gearshape")
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("library.settings")
        }
        .sharedBackgroundVisibility(.hidden)
        #if DEBUG
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    router.present(.lab)
                } label: {
                    Image(systemName: "flask")
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Lab")
                .accessibilityIdentifier("library.lab")
            }
        #endif
    }

    private var bottomBar: some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button {
                router.present(.importer)
            } label: {
                // Outlined, primary text: the red accent on a light fill is under 4.5:1, and a
                // light fill on the bar fails the contrast audit.
                Label("Import", systemImage: "square.and.arrow.down")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 20)
                    .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil, minHeight: 52)
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.4), lineWidth: 1.5))
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Brings in a screen recording or a video from Photos.")
            .hoverEffect()
            .accessibilityIdentifier("library.import")

            Button {
                router.present(.record)
            } label: {
                Label("Record", systemImage: "record.circle")
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .accessibilityHint("Records the screen, a camera, or both.")
            .accessibilityIdentifier("library.record")
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

/// One project in the grid: poster with its length, title, date and badges.
private struct LibraryCard: View {
    let item: ProjectSummary
    let backend: any LibraryBackend
    @State private var poster: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            posterView
            Text(item.title)
                .font(.headline)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
            // Not `.secondary`: grey subheadline text on white is under 4.5:1.
            Text(LibraryFormat.detail(item))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Color(uiColor: .label).opacity(0.72))
            if let reason = item.unreadable {
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(Color(uiColor: .label).opacity(0.72))
                    .multilineTextAlignment(.leading)
            }
            let badges = LibraryBadge.badges(for: item)
            if !badges.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(badges) { BadgeView(badge: $0) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: PosterCache.key(for: item)) {
            poster = PosterCache.shared.cached(item)
            if poster == nil {
                poster = await PosterCache.shared.poster(for: item, backend: backend)
            }
        }
    }

    private var posterView: some View {
        Color.black
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                if let poster {
                    Image(uiImage: poster)
                        .resizable()
                        .scaledToFit()
                        .accessibilityIdentifier("library.poster")
                } else {
                    Image(systemName: placeholderSymbol)
                        .font(.title)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if item.unreadable == nil {
                    Text(LibraryFormat.length(ns: item.length_ns))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.65), in: .capsule)
                        .padding(6)
                }
            }
            .clipShape(.rect(cornerRadius: 10))
            .opacity(item.unreadable == nil ? 1 : 0.45)
    }

    private var placeholderSymbol: String {
        if item.unreadable != nil { return "exclamationmark.triangle" }
        return item.state == .recording ? "record.circle" : "film"
    }
}

private struct BadgeView: View {
    let badge: LibraryBadge

    var body: some View {
        Label {
            Text(badge.label).foregroundStyle(.primary)
        } icon: {
            Image(systemName: badge.symbol).foregroundStyle(tint)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.15), in: .capsule)
    }

    private var tint: Color {
        switch badge {
        case .recording: .red
        case .recovered: .orange
        case .damaged: .red
        case .unreadable: .gray
        case .onMac: .accentColor
        }
    }
}

/// An error or warning line above the grid.
private struct Notice: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(.primary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.15), in: .rect(cornerRadius: 10))
    }
}
