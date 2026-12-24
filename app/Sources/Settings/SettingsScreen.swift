import SwiftUI

/// Settings (docs/PLAN.md D.8, M8.5): recording defaults (what to record, cameras, microphone,
/// frame rate), Copy to Mac, storage per project, and About (version, licences, privacy policy). It brings its
/// own `NavigationStack`; presented as a sheet it is a form sheet on iPad and has a Done button.
struct SettingsScreen: View {
    let app: AppModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented
    @AppStorage(ScreenRecordingDefaults.Keys.source) private var source: RecordSource = .screen
    @AppStorage(RecordingDefaults.Keys.mode) private var mode: CameraCaptureSource.Mode = .both
    @AppStorage(RecordingDefaults.Keys.microphone) private var microphone = true
    @AppStorage(RecordingDefaults.Keys.fps) private var fps = 30
    @AppStorage(RecordingDefaults.Keys.countdown) private var countdown = 3
    @State private var storage = StorageModel()
    @State private var showLab = false

    var body: some View {
        NavigationStack {
            Form {
                recording
                if let auto = app.autoCaptions, auto.supported {
                    Section {
                        AutoCaptionsRows(auto: auto, showsAbout: false)
                            .pickerStyle(.navigationLink)
                    } footer: {
                        Text(AutoCaptions.about)
                    }
                }
                CopyToMacSettingsSection(link: app.link, app: app)
                if let cloud = app.cloud { CloudSettingsSection(cloud: cloud) }
                storageSection
                about
                #if DEBUG
                    Section("Developer") {
                        Button {
                            showLab = true
                        } label: {
                            Label("Lab", systemImage: "testtube.2")
                        }
                        .accessibilityHint("Self-tests for the engine, cameras and export")
                        .accessibilityIdentifier("settings-lab")
                    }
                #endif
            }
            .navigationTitle("Settings")
            .toolbar {
                if isPresented {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("settings-done")
                    }
                }
            }
            .task { await storage.load(app: app) }
            .refreshable { await storage.load(app: app) }
        }
        .presentationSizing(.form)
        .accessibilityIdentifier("settings-screen")
        #if DEBUG
            .fullScreenCover(isPresented: $showLab) {
                LabScreen(app: app)
            }
        #endif
    }

    // MARK: Recording

    private var recording: some View {
        Section {
            Picker(selection: $source) {
                ForEach(RecordSource.allCases, id: \.self) { s in
                    Text(s.title).tag(s)
                }
            } label: {
                Label("Record", systemImage: "record.circle")
            }
            .pickerStyle(.navigationLink)
            .accessibilityIdentifier("settings-source")
            Picker(selection: $mode) {
                ForEach(CameraCaptureSource.Mode.allCases, id: \.self) { m in
                    Text(RecordingDefaults.modeTitle(m)).tag(m)
                }
            } label: {
                Label("Cameras", systemImage: "video")
            }
            .pickerStyle(.navigationLink)
            .accessibilityIdentifier("settings-cameras")
            Toggle(isOn: $microphone) {
                Label("Microphone", systemImage: microphone ? "mic" : "mic.slash")
            }
            .accessibilityIdentifier("settings-microphone")
            Picker(selection: $fps) {
                ForEach(RecordingDefaults.frameRates, id: \.self) { r in
                    Text("\(r) fps").tag(r)
                }
            } label: {
                Label("Frame rate", systemImage: "speedometer")
            }
            .pickerStyle(.navigationLink)
            .accessibilityIdentifier("settings-frame-rate")
            LabeledContent {
                Text("Camera 1080p HD")
            } label: {
                Label("Resolution", systemImage: "rectangle.on.rectangle")
            }
            .accessibilityIdentifier("settings-resolution")
            Picker(selection: $countdown) {
                ForEach(RecordingDefaults.countdowns, id: \.self) { c in
                    Text(c == 0 ? "Off" : "\(c) seconds").tag(c)
                }
            } label: {
                Label("Countdown", systemImage: "timer")
            }
            .pickerStyle(.navigationLink)
            .accessibilityIdentifier("settings-countdown")
        } header: {
            Text("Recording")
        } footer: {
            Text(
                "New recordings start with these settings. Screen recordings use the screen's own "
                    + "resolution. With both cameras, some devices record the front camera at 720p, and at "
                    + "60 fps some record one camera at a time."
            )
        }
    }

    // MARK: Storage

    private var storageSection: some View {
        Section {
            if let s = storage.summary {
                if s.rows.isEmpty {
                    Text("No projects yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(s.rows) { row in
                    LabeledContent(row.title, value: StorageSummary.format(row.bytes))
                }
                LabeledContent {
                    Text(StorageSummary.format(s.totalBytes))
                } label: {
                    Text("Total").bold()
                }
                .accessibilityIdentifier("settings-storage-total")
                LabeledContent("Available", value: s.freeBytes.map(StorageSummary.format) ?? "Unknown")
                    .accessibilityIdentifier("settings-storage-free")
            } else if let error = storage.error {
                Label(error, systemImage: "exclamationmark.triangle")
            } else {
                ProgressView()
                    .accessibilityLabel("Measuring storage")
            }
        } header: {
            Text("Storage")
                .accessibilityIdentifier("settings-storage")
        } footer: {
            Text("Projects are in the Files app, in On My \(UIDevice.current.model) › simple-capture.")
        }
    }

    // MARK: About

    private var about: some View {
        Section {
            LabeledContent("Version", value: Self.versionText)
                .accessibilityIdentifier("settings-version")
            NavigationLink {
                LicensesScreen()
            } label: {
                Label("Licenses", systemImage: "doc.text")
            }
            .accessibilityIdentifier("settings-licenses-link")
            NavigationLink {
                PrivacyPolicyView(offersCloud: app.cloud != nil)
            } label: {
                Label("Privacy Policy", systemImage: "hand.raised")
            }
            .accessibilityIdentifier("settings-privacy-link")
            LabeledContent("Support") {
                Text(Self.supportAddress)
                    .textSelection(.enabled)
            }
            .accessibilityIdentifier("settings-support")
        } header: {
            Text("About")
                .accessibilityIdentifier("settings-about")
        } footer: {
            Text(
                "Record your screen, your cameras and your microphone, edit, and export. No account and "
                    + "no internet: what you record stays on your own devices."
            )
        }
    }

    /// The App Store support page (appstore/ios support_url.txt) as text: the app itself never
    /// opens an internet address (`just netcheck`).
    static let supportAddress = "github.com/thtmnisamnstr/simple-capture-ios/issues"
    static let privacyAddress = "github.com/thtmnisamnstr/simple-capture-ios/blob/main/docs/PRIVACY.md"

    static var versionText: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return build.map { "\(AppModel.appVersion) (\($0))" } ?? AppModel.appVersion
    }
}
