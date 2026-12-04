import SCLink
import SCLinkProtocol
import SwiftUI

/// "Show a Code" (ADR-076, ADR-061): a short code for another iPhone, iPad or Mac to type (no QR
/// code, at the owner's request). This device then finds that device and pairs with it, both
/// ways.
struct ShowCodeSheet: View {
    let links: DeviceLinks
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    switch links.showing {
                    case .idle:
                        ProgressView()
                    case .waiting(let code, let until):
                        waiting(code, until)
                    case .paired(let name):
                        Label("Paired with \(name)", systemImage: "checkmark.circle.fill")
                            .font(.title3.bold())
                            .accessibilityIdentifier("show-code-paired")
                        Text("Each of you can now copy projects and videos with the other.")
                            .multilineTextAlignment(.center)
                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle")
                            .accessibilityIdentifier("show-code-failed")
                        Button("Show a New Code") { links.showCode() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding(24)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Show a Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        links.cancelShowing()
                        dismiss()
                    }
                    .accessibilityIdentifier("show-code-done")
                }
            }
        }
        .onAppear { if links.showing == .idle { links.showCode() } }
    }

    @ViewBuilder
    private func waiting(_ code: PairingCode, _ until: Date) -> some View {
        Text(
            "On the other device, open simple-capture's Your Devices, choose Enter a Code and type this code."
        )
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        if let typed = code.typed {
            Text(typed)
                .font(.system(.largeTitle, design: .monospaced).bold())
                .textSelection(.enabled)
                .accessibilityLabel("Code \(typed.map(String.init).joined(separator: " "))")
                .accessibilityIdentifier("show-code-text")
        }
        SwiftUI.TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = max(Int(until.timeIntervalSince(ctx.date).rounded()), 0)
            Text("Works for \(left) more seconds. Keep this screen open.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        ProgressView()
            .accessibilityLabel("Waiting for the other device")
    }
}

/// One paired device: its projects and videos to copy here, and Send.
struct PeerScreen: View {
    let links: DeviceLinks
    let mac: PairedMac
    let app: AppModel?

    @State private var session: PeerSession?
    @State private var error: String?
    @State private var sendingProject = false
    @State private var sendingVideo = false

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .accessibilityIdentifier("peer-error")
            } else if let session {
                activity(session)
                Section("Projects on \(mac.mac_name)") {
                    if session.loaded && session.projects.isEmpty {
                        Text("No projects.").foregroundStyle(.secondary)
                    }
                    ForEach(session.projects, id: \.id) { p in
                        row(
                            title: p.title,
                            detail: Self.duration(p.durationNs) + " · " + Self.bytes(p.bytes),
                            symbol: "film", id: "peer-project"
                        ) { Task { await session.get(p) } }
                    }
                }
                Section("Videos on \(mac.mac_name)") {
                    if session.loaded && session.exports.isEmpty {
                        Text("No videos.").foregroundStyle(.secondary)
                    }
                    ForEach(session.exports, id: \.id) { e in
                        row(
                            title: e.name, detail: Self.bytes(e.bytes), symbol: "play.rectangle",
                            id: "peer-video"
                        ) {
                            Task { await session.get(e) }
                        }
                    }
                }
            } else {
                ProgressView("Connecting to \(mac.mac_name)…")
            }
        }
        .navigationTitle(mac.mac_name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Send a Project…", systemImage: "film") { sendingProject = true }
                    Button("Send a Video…", systemImage: "play.rectangle") { sendingVideo = true }
                } label: {
                    Label("Send", systemImage: "square.and.arrow.up")
                }
                .disabled(session == nil)
                .accessibilityIdentifier("peer-send")
            }
        }
        .refreshable { await session?.reload() }
        .task {
            do {
                let s = try await links.connect(to: mac)
                session = s
                await s.reload()
            } catch {
                self.error = PeerSession.describe(error)
            }
        }
        .onDisappear {
            let s = session
            Task { await s?.close() }
        }
        .sheet(isPresented: $sendingProject) {
            SendPickerSheet(title: "Send a Project", items: projectChoices) { url, name in
                Task { await session?.send(project: url, title: name) }
            }
        }
        .sheet(isPresented: $sendingVideo) {
            SendPickerSheet(title: "Send a Video", items: videoChoices) { url, _ in
                Task { await session?.send(video: url) }
            }
        }
        .accessibilityIdentifier("peer-screen")
    }

    private var projectChoices: () async -> [(URL, String)] {
        { [app] in
            guard let items = try? await app?.library().items else { return [] }
            return items.filter { LibraryActions.canEdit($0) }.map {
                (URL(fileURLWithPath: $0.dir), $0.title)
            }
        }
    }

    private var videoChoices: () async -> [(URL, String)] {
        { [links] in links.service.exportsFolder.items().map { ($0.url, $0.name) } }
    }

    @ViewBuilder
    private func activity(_ s: PeerSession) -> some View {
        switch s.activity {
        case .idle:
            EmptyView()
        case .working(let text, let fraction):
            VStack(alignment: .leading) {
                Text(text)
                if let fraction { ProgressView(value: fraction) } else { ProgressView() }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("peer-activity")
        case .done(let text):
            Label(text, systemImage: "checkmark.circle").accessibilityIdentifier("peer-activity")
        case .failed(let text):
            Label(text, systemImage: "exclamationmark.triangle").accessibilityIdentifier("peer-activity")
        }
    }

    private func row(title: String, detail: String, symbol: String, id: String, get: @escaping () -> Void)
        -> some View
    {
        HStack {
            Label {
                VStack(alignment: .leading) {
                    Text(title)
                    Text(detail).font(.subheadline).foregroundStyle(Color(uiColor: .label).opacity(0.72))
                }
            } icon: {
                Image(systemName: symbol)
            }
            Spacer(minLength: 8)
            Button("Copy Here", action: get)
                .buttonStyle(.bordered)
                .accessibilityHint("Copies it to this device.")
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Copy Here", get)
        .accessibilityIdentifier(id)
    }

    static func duration(_ ns: Int64) -> String {
        let s = Int(ns / 1_000_000_000)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func bytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }
}

/// Picks what to send: a project from the Library or a video from Exports.
struct SendPickerSheet: View {
    let title: String
    let items: () async -> [(URL, String)]
    let send: (URL, String) -> Void
    @State private var loaded: [(URL, String)]?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let loaded {
                    if loaded.isEmpty { Text("Nothing to send yet.").foregroundStyle(.secondary) }
                    ForEach(loaded, id: \.0) { item in
                        Button(item.1) {
                            send(item.0, item.1)
                            dismiss()
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task { loaded = await items() }
        }
    }
}
