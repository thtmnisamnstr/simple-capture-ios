import SwiftUI

/// Your Devices (docs/PLAN.md M9.3, D.8 Settings row; ADR-076): the switch that lets paired
/// devices copy with this one, live status, the paired iPhones, iPads and Macs (open one to copy
/// with it), pairing (show a code, scan one, or type one) and Forget All Devices. Pushed from
/// Settings; `-scScreen link` shows it as a sheet (`CopyToMacSheet`).
struct CopyToMacScreen: View {
    let link: LinkService
    var app: AppModel? = nil

    @State private var links: DeviceLinks?
    @State private var showingCode = false
    @State private var entering = false
    @State private var codeError: String?
    @State private var confirmForget = false
    @State private var name = ""
    @FocusState private var editingName: Bool
    #if DEBUG
        @State private var pasted = ""
    #endif

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { link.enabled }, set: { link.setEnabled($0) })) {
                    Label(
                        "Let Other Devices Copy with This \(UIDevice.current.model)",
                        systemImage: "laptopcomputer.and.iphone")
                }
                .accessibilityIdentifier("link-enabled")
            } footer: {
                Text(
                    "Copy projects and exported videos between this \(UIDevice.current.model) and your other "
                        + "iPhones, iPads and Macs with simple-capture, either way, over your Wi-Fi network. "
                        + "Nothing goes to the internet. The first time you turn this on, iOS asks about "
                        + "finding devices on your local network.")
            }

            if link.enabled {
                nameSection
                statusSection
                #if DEBUG
                    debugSection
                #endif
                macsSection
                if let auto = app?.autoSend, !auto.choices.isEmpty { AutoSendSection(auto: auto) }
            }
        }
        .navigationTitle("Your Devices")
        .accessibilityIdentifier("link-screen")
        .onAppear {
            if !editingName { name = link.deviceName }
            if links == nil { links = app?.deviceLinks ?? DeviceLinks(service: link) }
            links?.startBrowsing()
        }
        .onDisappear { links?.stopBrowsing() }
        .onChange(of: link.enabled) { _, _ in links?.refreshBrowsing() }
        .sheet(isPresented: $showingCode) {
            if let links { ShowCodeSheet(links: links) }
        }
        .sheet(isPresented: $entering) {
            EnterCodeSheet { startPairing($0) }
        }
        .confirmationDialog(
            "Forget all devices?", isPresented: $confirmForget, titleVisibility: .visible
        ) {
            Button("Forget All Devices", role: .destructive) {
                do {
                    try link.forgetAllMacs()
                } catch {
                    codeError = "The devices could not be forgotten. Try again."
                }
            }
            .accessibilityIdentifier("link-forget-confirm")
        } message: {
            Text("Every device will need to pair again before it can copy with this one.")
        }
        .alert(
            "Could not pair",
            isPresented: Binding(get: { codeError != nil }, set: { if !$0 { codeError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(codeError ?? "")
        }
    }

    // MARK: Name (ADR-081)

    private var nameSection: some View {
        Section {
            TextField("Name", text: $name, prompt: Text(LinkDeviceDescription.defaultName()))
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($editingName)
                .onSubmit { saveName() }
                .onChange(of: editingName) { _, editing in
                    if !editing { saveName() }
                }
                .accessibilityLabel("Name")
                .accessibilityIdentifier("link-name")
        } header: {
            Text("Name")
        } footer: {
            Text(
                "How this \(UIDevice.current.model) appears on your other devices. They show it the next "
                    + "time they connect; one with an earlier version of simple-capture shows it after you "
                    + "pair again.")
        }
    }

    private func saveName() {
        link.rename(to: name)
        name = link.deviceName
    }

    // MARK: Status

    private var statusSection: some View {
        Section("Status") {
            Label {
                Text(link.statusText)
            } icon: {
                Image(systemName: link.status.symbol)
                    .foregroundStyle(link.status.isFailure ? Color.orange : Color.accentColor)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("link-status")
            if link.isPairing {
                ProgressView()
                    .accessibilityLabel("Pairing")
                Button("Cancel Pairing", role: .cancel) { link.cancelPairing() }
                    .accessibilityIdentifier("link-cancel-pairing")
            }
            if links?.localNetworkDenied == true {
                LocalNetworkDeniedRow()
            }
            ForEach(link.served.items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.text)
                        .font(.footnote)
                    ProgressView(value: item.fraction)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue("\(Int((item.fraction * 100).rounded())) percent")
                .accessibilityIdentifier("link-served")
            }
            if link.connected {
                Label(
                    "Connected to \(link.connectedPeerName ?? "another device"). The screen stays on meanwhile.",
                    systemImage: "sun.max"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("link-awake")
            }
        }
    }

    // MARK: Devices

    private var macsSection: some View {
        Section {
            if link.macs.isEmpty {
                Text("No devices yet.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("link-no-macs")
            }
            ForEach(link.macs) { mac in
                deviceRow(mac)
                    .swipeActions {
                        Button("Forget", role: .destructive) { try? link.forget(mac) }
                    }
                    .contextMenu {
                        Button("Forget This Device", systemImage: "trash", role: .destructive) {
                            try? link.forget(mac)
                        }
                    }
            }
            Button {
                showingCode = true
            } label: {
                Label("Show a Code", systemImage: "number")
            }
            .disabled(link.isPairing)
            .accessibilityHint("Another device types it to pair with this one.")
            .accessibilityIdentifier("link-show-code")
            Button {
                entering = true
            } label: {
                Label("Enter a Code", systemImage: "keyboard")
            }
            .disabled(link.isPairing)
            .accessibilityHint("Type the code another device shows.")
            .accessibilityIdentifier("link-enter-code")
            if !link.macs.isEmpty {
                Button(role: .destructive) {
                    confirmForget = true
                } label: {
                    Label("Forget All Devices", systemImage: "trash")
                }
                .accessibilityIdentifier("link-forget-all")
            }
        } header: {
            Text("Your Devices")
        } footer: {
            Text(
                "To pair, show a code on one device and type it on the other. On a Mac, use simple-capture's "
                    + "Your Devices. Keep simple-capture open on both while copying. What other devices "
                    + "send appears in the Library (projects) and in Exports (videos). To send one thing without "
                    + "pairing, use Share and AirDrop.")
        }
    }

    @ViewBuilder
    private func deviceRow(_ mac: PairedMac) -> some View {
        let online = links?.online(mac) != nil
        let label = Label {
            VStack(alignment: .leading) {
                Text(mac.mac_name)
                Text(
                    !mac.bothWays
                        ? "It can copy with you. To open it from here, pair again."
                        : online ? "Nearby" : "Not nearby"
                )
                .font(.footnote)
                .foregroundStyle(Color(uiColor: .label).opacity(0.72))
                if mac.usesLinkKey {
                    Text(Self.oldPairing)
                        .font(.footnote)
                        .foregroundStyle(Color(uiColor: .label).opacity(0.72))
                }
            }
        } icon: {
            Image(systemName: mac.symbol)
        }
        if let links, mac.bothWays, online {
            NavigationLink {
                PeerScreen(links: links, mac: mac, app: app)
            } label: {
                label
            }
            .accessibilityIdentifier("link-mac")
        } else {
            label
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("link-mac")
        }
    }

    /// Desktop ADR-091, in the Mac's words (`OLD_PAIRING`): a device paired the earlier way holds
    /// this device's link key, so forgetting it alone may not lock it out.
    static var oldPairing: String {
        "Paired by an earlier version of simple-capture: forgetting it here may not stop it reaching this "
            + "\(UIDevice.current.model). To fix that, update simple-capture on it and pair again."
    }

    #if DEBUG
        /// Simulator tests pair by pasting the code text, since the simulator has no camera.
        private var debugSection: some View {
            Section("Developer") {
                TextField("Pairing code", text: $pasted)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("link-paste-code")
                Button("Pair with Pasted Code") {
                    startPairing(pasted)
                    pasted = ""
                }
                .disabled(pasted.isEmpty || link.isPairing)
                .accessibilityIdentifier("link-paste-pair")
            }
        }
    #endif

    private func startPairing(_ text: String) {
        do {
            try link.pair(codeText: text)
        } catch {
            codeError =
                "That is not a simple-capture pairing code. Show a new code on the other device and try again."
        }
    }
}

/// `-scScreen link`: the Copy to Mac screen on its own, as a sheet with a Done button.
struct CopyToMacSheet: View {
    let link: LinkService?
    var app: AppModel? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let link {
                    CopyToMacScreen(link: link, app: app)
                } else {
                    ContentUnavailableView(
                        "Copying with your devices is unavailable", systemImage: "laptopcomputer.slash")
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("link-done")
                }
            }
        }
    }
}
