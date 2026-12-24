import SwiftUI

/// What "Send to Device…" sends: a Library project or a video from Exports.
enum SendItem: Hashable, Identifiable {
    case project(dir: String, title: String)
    case video(path: String)
    /// Several Library projects at once (Select mode, ADR-082), sent one after another.
    case projects([SendProject])

    var id: String {
        switch self {
        case .project(let dir, _): "p:\(dir)"
        case .video(let path): "v:\(path)"
        case .projects(let list): "ps:" + list.map(\.dir).joined(separator: "|")
        }
    }

    var title: String {
        switch self {
        case .project(_, let title): title
        case .video(let path): (path as NSString).lastPathComponent
        case .projects(let list): list.count == 1 ? list[0].title : "\(list.count) projects"
        }
    }

    /// The list's header: "Send “Walk” to", or "Send 3 projects to".
    var heading: String {
        if case .projects(let list) = self, list.count != 1 { return "Send \(title) to" }
        return "Send \u{201C}\(title)\u{201D} to"
    }

    /// What Share and AirDrop hand over.
    var shareURLs: [URL] {
        switch self {
        case .project(let dir, _): [URL(fileURLWithPath: dir)]
        case .video(let path): [URL(fileURLWithPath: path)]
        case .projects(let list): list.map { URL(fileURLWithPath: $0.dir) }
        }
    }

    /// One project, or the projects in order.
    nonisolated struct SendProject: Hashable, Sendable {
        var dir: String
        var title: String
    }
}

/// Sends one project or video to a paired iPhone, iPad or Mac that is nearby (ADR-061): the
/// quickest way to move a recording to the Mac for editing, or an export to the phone to post.
struct SendToDeviceSheet: View {
    let app: AppModel
    let item: SendItem
    @State private var session: PeerSession?
    @State private var error: String?
    @State private var origin: CopyOrigin?
    @Environment(\.dismiss) private var dismiss

    private var link: LinkService? { app.link }
    private var links: DeviceLinks? { app.deviceLinks }

    var body: some View {
        NavigationStack {
            List {
                if let link, let links {
                    if !link.enabled {
                        Section {
                            Button("Turn On Your Devices") { link.setEnabled(true) }
                                .accessibilityIdentifier("send-turn-on")
                        } footer: {
                            Text("Copying is off on this \(UIDevice.current.model).")
                        }
                    }
                    if let session {
                        progress(session)
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .accessibilityIdentifier("send-error")
                    }
                    if links.localNetworkDenied {
                        LocalNetworkDeniedRow()
                    }
                    if let mac = link.macs.first(where: {
                        $0.device_id != nil && $0.device_id == origin?.deviceID
                    }) {
                        sendBackSection(mac, nearby: links.online(mac) != nil, links)
                    }
                    Section {
                        let devices = link.macs.filter(\.bothWays)
                        if devices.isEmpty {
                            Text("No devices yet. Pair one in Settings › Your Devices.")
                                .accessibilityIdentifier("send-no-devices")
                        }
                        ForEach(devices) { mac in
                            let nearby = links.online(mac) != nil
                            Button {
                                Task { await send(to: mac, links) }
                            } label: {
                                Label {
                                    VStack(alignment: .leading) {
                                        Text(mac.mac_name)
                                        Text(nearby ? "Nearby" : "Not nearby")
                                            .font(.footnote)
                                            .foregroundStyle(Color(uiColor: .label).opacity(0.72))
                                    }
                                } icon: {
                                    Image(systemName: mac.symbol)
                                }
                            }
                            .disabled(!nearby || isBusy)
                            .accessibilityIdentifier("send-device")
                        }
                    } header: {
                        Text(item.heading)
                    } footer: {
                        Text(
                            "A device appears here when simple-capture is open on it. On an iPhone or iPad, Let Other "
                                + "Devices Copy must be on in Your Devices; a Mac has it on unless it was turned off."
                        )
                    }
                    Section {
                        ShareLink(items: item.shareURLs) { url in
                            SharePreview(item.shareURLs.count == 1 ? item.title : url.lastPathComponent)
                        } label: {
                            Label("AirDrop, Messages and More…", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("send-share")
                    } footer: {
                        Text(
                            "AirDrop needs no pairing. A project opens in simple-capture on the other device."
                        )
                    }
                } else {
                    Text("Copying with your devices is unavailable.")
                }
            }
            .navigationTitle("Send to Device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("send-done")
                }
            }
        }
        .onAppear {
            links?.startBrowsing()
            if case .project(let dir, _) = item { origin = CopyOrigin(of: URL(fileURLWithPath: dir)) }
        }
        .onDisappear {
            if let s = session { links?.release(s) }
            links?.stopBrowsing()
        }
        .onChange(of: link?.enabled) { _, _ in links?.refreshBrowsing() }
        .accessibilityIdentifier("send-sheet")
    }

    private var isBusy: Bool {
        if case .working = session?.activity { return true }
        return false
    }

    @ViewBuilder
    private func progress(_ s: PeerSession) -> some View {
        switch s.activity {
        case .idle: EmptyView()
        case .working(let text, let f):
            VStack(alignment: .leading) {
                Text(text)
                if let f { ProgressView(value: f) } else { ProgressView() }
            }
            .accessibilityElement(children: .combine)
        case .done(let text): Label(text, systemImage: "checkmark.circle")
        case .failed(let text): Label(text, systemImage: "exclamationmark.triangle")
        }
    }

    /// Desktop ADR-096: this project was copied from `mac`, so the edited version can replace it.
    private func sendBackSection(_ mac: PairedMac, nearby: Bool, _ links: DeviceLinks) -> some View {
        Section {
            Button {
                Task { await send(to: mac, links, back: true) }
            } label: {
                Label {
                    VStack(alignment: .leading) {
                        Text("Send Back to \(mac.mac_name)")
                        Text(nearby ? "Replaces the original" : "Not nearby")
                            .font(.footnote)
                            .foregroundStyle(Color(uiColor: .label).opacity(0.72))
                    }
                } icon: {
                    Image(systemName: "arrow.uturn.backward")
                }
            }
            .disabled(!nearby || isBusy)
            .accessibilityIdentifier("send-back")
        } footer: {
            Text(
                "This project was copied from \(mac.mac_name). Your version takes the original's place there, and "
                    + "the original goes to \(mac.isMac ? "the Trash" : "Recently Deleted"). If the original has "
                    + "changed since, both are kept.")
        }
    }

    private func send(to mac: PairedMac, _ links: DeviceLinks, back: Bool = false) async {
        error = nil
        do {
            if let old = session { links.release(old) }
            let s = try await links.connect(to: mac)
            session = s
            switch item {
            case .project(let dir, let title):
                if back, let origin {
                    await s.sendBack(project: URL(fileURLWithPath: dir), title: title, to: origin)
                    return
                }
                await s.send(project: URL(fileURLWithPath: dir), title: title)
            case .video(let path): await s.send(video: URL(fileURLWithPath: path))
            case .projects(let list):
                await s.batch {
                    for p in list {
                        await s.send(project: URL(fileURLWithPath: p.dir), title: p.title)
                        if case .failed = s.activity { break }
                    }
                }
            }
        } catch {
            self.error = PeerSession.describe(error)
        }
    }
}

/// A short notice anywhere in the app when another device sent something (ADR-061), with Save
/// to Photos for a video, the usual next step for an export made on the Mac.
struct ReceivedBanner: View {
    let app: AppModel
    @State private var saved: String?

    var body: some View {
        if let link = app.link, let notice = app.receivedNotice {
            let name = notice.name
            let project = notice.project
            VStack(alignment: .leading, spacing: 8) {
                Label(
                    project
                        ? "\u{201C}\(name)\u{201D} arrived. It is in your Library."
                        : "\u{201C}\(name)\u{201D} arrived in Exports.",
                    systemImage: "tray.and.arrow.down")
                if let saved {
                    Text(saved).font(.footnote)
                }
                HStack {
                    if !project {
                        Button("Save to Photos") {
                            Task {
                                let url = link.exportsFolder.url.appendingPathComponent(name)
                                do {
                                    try await PhotosExportDestination.save(url)
                                    saved = "Saved to Photos."
                                } catch {
                                    saved = error.localizedDescription
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent).tint(.accentFill)
                        .accessibilityIdentifier("received-save")
                    }
                    Button("Dismiss") { app.dismissReceivedNotice() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("received-dismiss")
                }
            }
            .padding(14)
            .frame(maxWidth: 520, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .padding()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("received-banner")
            .onChange(of: name) { _, _ in saved = nil }
        }
    }
}

/// "Your screen recording is saved · Open" while the user is busy elsewhere (ADR-063).
struct ArrivalBanner: View {
    let router: AppRouter

    var body: some View {
        if let a = router.pendingArrival {
            VStack(alignment: .leading, spacing: 8) {
                Label(a.message, systemImage: "checkmark.circle")
                HStack {
                    Button("Open") { router.openPendingArrival() }
                        .buttonStyle(.borderedProminent).tint(.accentFill)
                        .accessibilityIdentifier("arrival-open")
                    Button("Later") { router.dismissPendingArrival() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("arrival-later")
                }
            }
            .padding(14)
            .frame(maxWidth: 520, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .padding()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("arrival-banner")
        }
    }
}

/// Copies running with other devices, wherever you are in the app, with Cancel (ADR-063).
struct TransferBanner: View {
    let links: DeviceLinks?

    var body: some View {
        if let links, let s = links.busySessions.first, let text = s.workingText {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(text).font(.callout)
                    if let f = s.workingFraction { ProgressView(value: f) } else { ProgressView() }
                }
                Button("Cancel") { Task { await s.cancel() } }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("transfer-cancel")
            }
            .padding(14)
            .frame(maxWidth: 520)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .padding()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("transfer-banner")
        } else if let links, let r = links.service.served.receiving {
            // Desktop ADR-091: another device is sending to this one; it can cancel there.
            VStack(alignment: .leading, spacing: 4) {
                Text(r.text).font(.callout)
                ProgressView(value: r.fraction)
            }
            .padding(14)
            .frame(maxWidth: 520, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .padding()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("served-banner")
        }
    }
}
