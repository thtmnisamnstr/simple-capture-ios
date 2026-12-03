import SwiftUI

/// Copy to Mac (docs/PLAN.md M9.3, D.8 Settings row): the switch, live status, the paired Macs,
/// pairing by QR code and Forget All Macs. Pushed from Settings; `-scScreen link` shows it as a
/// sheet (`CopyToMacSheet`).
struct CopyToMacScreen: View {
    let link: LinkService

    @State private var scanning = false
    @State private var codeError: String?
    @State private var confirmForget = false
    #if DEBUG
        @State private var pasted = ""
    #endif

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { link.enabled }, set: { link.setEnabled($0) })) {
                    Label("Copy to Mac", systemImage: "laptopcomputer.and.iphone")
                }
                .accessibilityIdentifier("link-enabled")
            } footer: {
                Text(
                    "Copy projects and exported videos between this device and simple-capture on your own "
                        + "Mac, either way, over your Wi-Fi network. Nothing goes to the internet. The first time you turn this on, iOS asks whether simple-capture may find "
                        + "devices on your local network.")
            }

            if link.enabled {
                statusSection
                macsSection
                #if DEBUG
                    debugSection
                #endif
            }
        }
        .navigationTitle("Copy to Mac")
        .accessibilityIdentifier("link-screen")
        .sheet(isPresented: $scanning) {
            PairingScannerSheet { text in
                scanning = false
                startPairing(text)
            }
        }
        .confirmationDialog(
            "Forget all Macs?", isPresented: $confirmForget, titleVisibility: .visible
        ) {
            Button("Forget All Macs", role: .destructive) {
                do {
                    try link.forgetAllMacs()
                } catch {
                    codeError = "The Macs could not be forgotten. Try again."
                }
            }
            .accessibilityIdentifier("link-forget-confirm")
        } message: {
            Text("Every Mac will need to scan a new code before it can copy recordings again.")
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

    // MARK: Status

    private var statusSection: some View {
        Section("Status") {
            Label {
                Text(link.status.text)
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
            if link.connected {
                Label("The screen stays on while your Mac is connected.", systemImage: "sun.max")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("link-awake")
            }
        }
    }

    // MARK: Macs

    private var macsSection: some View {
        Section {
            if link.macs.isEmpty {
                Text("No Macs yet.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("link-no-macs")
            }
            ForEach(link.macs) { mac in
                LabeledContent {
                    Text(mac.paired_at, format: .dateTime.day().month().year())
                } label: {
                    Label(mac.mac_name, systemImage: "laptopcomputer")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("link-mac")
            }
            Button {
                scanning = true
            } label: {
                Label("Pair a Mac", systemImage: "qrcode.viewfinder")
            }
            .disabled(link.isPairing)
            .accessibilityHint("Scan the code simple-capture shows on your Mac")
            .accessibilityIdentifier("link-pair")
            if !link.macs.isEmpty {
                Button(role: .destructive) {
                    confirmForget = true
                } label: {
                    Label("Forget All Macs", systemImage: "trash")
                }
                .accessibilityIdentifier("link-forget-all")
            }
        } header: {
            Text("Paired Macs")
        } footer: {
            Text(
                "On your Mac, open simple-capture and choose Copy with iPhone or iPad; then tap Pair a Mac and "
                    + "scan the code it shows. Keep simple-capture open on this device while copying. Projects "
                    + "your Mac sends appear in the Library, and videos in Exports.")
        }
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
                "That is not a simple-capture pairing code. On your Mac, show a new code and scan it again."
        }
    }
}

/// `-scScreen link`: the Copy to Mac screen on its own, as a sheet with a Done button.
struct CopyToMacSheet: View {
    let link: LinkService?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let link {
                    CopyToMacScreen(link: link)
                } else {
                    ContentUnavailableView("Copy to Mac is unavailable", systemImage: "laptopcomputer.slash")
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
