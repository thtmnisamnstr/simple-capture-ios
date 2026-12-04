#if DEBUG
    import Combine
    import SwiftUI
    import UIKit

    /// The Lab list: Run all, quick mode, the live test pattern while Render runs, and one row per
    /// item ending in a large PASS or FAIL with its numbers.
    struct LabListView: View {
        let app: AppModel
        @State private var model: LabModel
        @Environment(\.dismiss) private var dismiss
        @Environment(\.isPresented) private var isPresented

        init(app: AppModel) {
            self.app = app
            _model = State(initialValue: LabModel(app: app))
        }

        var body: some View {
            NavigationStack {
                List {
                    controls
                    if model.render.visible {
                        LabPatternSection(render: model.render, canHide: !model.isBusy)
                    }
                    if let item = model.running {
                        Section("Running") {
                            HStack(spacing: 12) {
                                ProgressView()
                                VStack(alignment: .leading) {
                                    Text(item.title).font(.headline)
                                    Text(model.status).font(.callout).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("lab-running")
                        }
                    }
                    Section("Tests") {
                        ForEach(LabItemID.allCases) { item in
                            LabItemRow(item: item, model: model)
                        }
                    }
                    logSection
                }
                .navigationTitle("Lab")
                .toolbar {
                    if isPresented {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                                .disabled(model.isBusy)
                                .accessibilityIdentifier("lab-done")
                        }
                    }
                }
                .task { await model.runFromLaunchArgument() }
            }
            .accessibilityIdentifier("lab-screen")
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification))
            {
                _ in
                model.render.appWillResignActive()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) {
                _ in
                model.render.appDidBecomeActive()
            }
        }

        private var controls: some View {
            Section {
                Button {
                    Task { await model.runAll() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text(model.runningAll ? "Running all tests" : "Run all")
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(.accentFill)
                .disabled(model.isBusy)
                .accessibilityIdentifier("lab-run-all")
                Toggle(isOn: $model.quick) {
                    VStack(alignment: .leading) {
                        Text("Quick mode")
                        Text(
                            "Audio clock and Two cameras run 10 s instead of 60 s, and Export uses a shorter demo."
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }
                .disabled(model.isBusy)
                .accessibilityIdentifier("lab-quick")
            } footer: {
                Text(
                    "Run these on a real device at a ★ gate. Each test ends with PASS or FAIL and the "
                        + "numbers it measured. Keep the app open while they run."
                )
            }
        }

        @ViewBuilder
        private var logSection: some View {
            if let url = model.lastLog {
                Section("Saved results") {
                    Label {
                        Text("Files › simple-capture › Lab › \(url.lastPathComponent)")
                            .textSelection(.enabled)
                    } icon: {
                        Image(systemName: "doc.text")
                    }
                    .accessibilityIdentifier("lab-log")
                }
            } else if let error = model.logError {
                Section("Saved results") {
                    Label(error, systemImage: "exclamationmark.triangle")
                }
            }
        }
    }

    /// The Render item's live test pattern with its frame counter.
    struct LabPatternSection: View {
        let render: LabRenderController
        let canHide: Bool

        var body: some View {
            Section {
                MetalPreview(
                    onAttach: { layer, w, h in
                        let ptr = UInt64(UInt(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
                        render.attach(layer: ptr, width: w, height: h)
                    },
                    onResize: { w, h in render.resize(width: w, height: h) },
                    onDetach: { render.detach() }
                )
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 8))
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                .accessibilityLabel("Render test pattern")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Frames: \(render.frames)")
                        .font(.title3.monospacedDigit().bold())
                        .accessibilityIdentifier("lab-render-frames")
                    Text("\(LabCriteria.f1(render.liveFps)) fps · left and came back \(render.cycles) times")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if let error = render.error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                    }
                }
                .accessibilityElement(children: .combine)
                if canHide {
                    Button("Hide test pattern") { render.hide() }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("lab-render-hide")
                }
            } header: {
                Text("Test pattern")
            } footer: {
                Text("Rotate the device, or leave the app and come back: the frame counter keeps going.")
            }
        }
    }

    /// One Lab item: what it does, a Run button, and its result.
    struct LabItemRow: View {
        let item: LabItemID
        let model: LabModel

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.headline)
                        Text(item.milestone).font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: item.symbol)
                }
                .accessibilityElement(children: .combine)
                Text(item.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        runButton
                        Spacer(minLength: 0)
                        status
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        runButton
                        status
                    }
                }
                if let result = model.results[item] {
                    LabResultDetails(result: result)
                }
            }
            .padding(.vertical, 6)
            // Keep the children's own identifiers (lab-run-<item>): an identifier on a plain
            // container would replace them.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("lab-item-\(item.rawValue)")
        }

        private var runButton: some View {
            Button {
                Task { await model.run(item) }
            } label: {
                Label("Run", systemImage: "play")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(model.isBusy)
            .accessibilityLabel("Run \(item.title)")
            .accessibilityIdentifier("lab-run-\(item.rawValue)")
        }

        @ViewBuilder
        private var status: some View {
            if model.running == item {
                ProgressView()
                    .accessibilityLabel("Running")
            } else if let result = model.results[item] {
                LabVerdictBadge(verdict: result.verdict)
                    .accessibilityIdentifier("lab-result-\(item.rawValue)")
            } else {
                Text("Not run")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// PASS, FAIL or NEEDS A DEVICE in large type, with a symbol so it never relies on colour.
    struct LabVerdictBadge: View {
        let verdict: LabVerdict

        var body: some View {
            Label {
                Text(verdict.rawValue)
                    .font(.largeTitle.bold())
            } icon: {
                Image(systemName: symbol)
                    .font(.title)
            }
            .foregroundStyle(color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(verdict.rawValue)
        }

        private var symbol: String {
            switch verdict {
            case .pass: "checkmark.seal.fill"
            case .fail: "xmark.octagon.fill"
            case .needsDevice: "iphone"
            }
        }

        private var color: Color {
            switch verdict {
            case .pass: .green
            case .fail: .red
            case .needsDevice: .orange
            }
        }
    }

    /// The summary and every measured number of one result.
    struct LabResultDetails: View {
        let result: LabResult

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(result.summary)
                    .font(.callout)
                ForEach(result.measurements) { m in
                    LabeledContent {
                        Text(m.value)
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Label(m.name, systemImage: symbol(m.passed))
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(m.name): \(m.value)\(suffix(m.passed))")
                }
                Text(
                    "\(LabCriteria.f1(result.seconds)) s\(result.quick ? ", quick mode" : "")"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }

        private func symbol(_ passed: Bool?) -> String {
            switch passed {
            case true: "checkmark.circle"
            case false: "xmark.circle"
            default: "info.circle"
            }
        }

        private func suffix(_ passed: Bool?) -> String {
            switch passed {
            case true: ", passed"
            case false: ", failed"
            default: ""
            }
        }
    }
#endif
