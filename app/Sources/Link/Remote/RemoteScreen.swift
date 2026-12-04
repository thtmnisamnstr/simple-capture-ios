import SCLinkProtocol
import SwiftUI

/// Your Devices › a Mac › Remote (desktop ADR-085, ADR-069): drive the Mac's recorder from the
/// phone, and keep notes to read while recording.
struct RemoteScreen: View {
    @State var model: RemoteModel
    let notesKey: String
    @State private var tab = Tab.control

    enum Tab: String, CaseIterable, Identifiable {
        case control = "Control"
        case notes = "Notes"
        var id: Self { self }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding()
            .accessibilityIdentifier("remote.tab")
            switch tab {
            case .control: RemoteControlView(model: model)
            case .notes: RemoteNotesView(key: notesKey)
            }
        }
        .navigationTitle("Remote")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            ScreenAwake.shared.set("remote", true)
            model.start()
        }
        .onDisappear {
            ScreenAwake.shared.set("remote", false)
            Task { await model.stop() }
        }
        .accessibilityIdentifier("remote.screen")
    }
}

private struct RemoteControlView: View {
    let model: RemoteModel
    @State private var labeling = false
    @State private var label = ""

    private var state: RemoteState? { model.state }
    private var active: Bool { state?.phase == .recording || state?.phase == .paused }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                status
                if let notice = model.notice {
                    Label(notice, systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("remote.notice")
                }
                if case .connected = model.connection, state != nil { controls }
            }
            .padding()
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .alert("Add a Marker", isPresented: $labeling) {
            TextField("Label (optional)", text: $label)
            Button("Cancel", role: .cancel) {}
            Button("Add") { Task { await model.mark(label: label) } }
        }
    }

    @ViewBuilder private var status: some View {
        switch model.connection {
        case .connecting:
            ProgressView("Connecting to \(model.macName)\u{2026}")
        case .offline(let text), .refused(let text):
            ContentUnavailableView(
                "\(model.macName) isn\u{2019}t available", systemImage: "laptopcomputer.slash",
                description: Text(text)
            )
            .accessibilityIdentifier("remote.offline")
        case .connected:
            if let state {
                VStack(spacing: 6) {
                    Text(RemoteModel.phaseText(state))
                        .font(.headline)
                        .foregroundStyle(state.phase == .recording ? .red : .primary)
                        .accessibilityIdentifier("remote.phase")
                    SwiftUI.TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                        Text(TimelineMath.formatTime(model.elapsedNs(at: ctx.date)))
                            .font(.system(size: 56, weight: .semibold, design: .rounded).monospacedDigit())
                            .accessibilityLabel(
                                "Recorded \(TimelineMath.formatTime(model.elapsedNs(at: ctx.date)))")
                    }
                    if let name = state.sourceName {
                        Label(name, systemImage: "display").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if state.markers > 0 {
                        Text(state.markers == 1 ? "1 marker" : "\(state.markers) markers")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private var controls: some View {
        Button {
            Task { await model.toggleRecord() }
        } label: {
            ZStack {
                Circle().strokeBorder(.primary, lineWidth: 5).frame(width: 120, height: 120)
                if active {
                    RoundedRectangle(cornerRadius: 10).fill(.red).frame(width: 48, height: 48)
                } else {
                    Circle().fill(.red).frame(width: 100, height: 100)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(model.acting || !(active || (state?.can.record ?? false)))
        .accessibilityLabel(active ? "Stop recording on \(model.macName)" : "Record on \(model.macName)")
        .accessibilityIdentifier("remote.record")

        HStack(spacing: 16) {
            big(
                state?.phase == .paused ? "Resume" : "Pause",
                symbol: state?.phase == .paused ? "play.fill" : "pause.fill", id: "remote.pause",
                enabled: state?.can.pause ?? false
            ) { Task { await model.togglePause() } }
            big("Mark", symbol: "flag.fill", id: "remote.mark", enabled: state?.can.mark ?? false) {
                Task { await model.mark() }
            }
            .simultaneousGesture(
                LongPressGesture().onEnded { _ in
                    label = ""
                    labeling = true
                }
            )
            .accessibilityAction(named: "Add a Marker with a Label") {
                label = ""
                labeling = true
            }
        }
        HStack(spacing: 16) {
            big(
                state?.camera.visible == true ? "Hide Camera" : "Show Camera",
                symbol: state?.camera.visible == true ? "video.slash.fill" : "video.fill",
                id: "remote.camera",
                enabled: (state?.can.camera ?? false) && (state?.camera.present ?? false)
            ) { Task { await model.toggleCamera() } }
            if state?.can.switch == true {
                Menu {
                    ForEach(model.sources, id: \.id) { s in
                        Button(s.name, systemImage: s.current ? "checkmark" : "display") {
                            Task { await model.switchSource(s.id) }
                        }
                    }
                    if model.pickOnMac {
                        Button("Pick on \(model.macName)", systemImage: "cursorarrow.rays") {
                            Task { await model.switchSource(nil) }
                        }
                    }
                } label: {
                    tile("Switch Source", symbol: "rectangle.2.swap")
                }
                .onAppear { Task { await model.loadSources() } }
                .accessibilityIdentifier("remote.switch")
            }
        }
    }

    private func big(
        _ title: String, symbol: String, id: String, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { tile(title, symbol: symbol) }
            .buttonStyle(.plain)
            .disabled(!enabled || model.acting)
            .opacity(enabled ? 1 : 0.4)
            .accessibilityIdentifier(id)
    }

    private func tile(_ title: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title2)
            Text(title).font(.callout)
        }
        .frame(maxWidth: .infinity, minHeight: 80)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(.rect)
    }
}

/// Notes to read while recording, kept on this device per Mac; the Mac never sees them.
struct RemoteNotesView: View {
    let key: String
    @State private var text = ""
    @State private var loaded = false

    static func url(for key: String) -> URL {
        let safe = key.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return URL.applicationSupportDirectory.appendingPathComponent("notes", isDirectory: true)
            .appendingPathComponent("\(safe.isEmpty ? "notes" : safe).txt")
    }

    var body: some View {
        TextEditor(text: $text)
            .font(.title2)
            .padding(.horizontal)
            .overlay(alignment: .topLeading) {
                if loaded && text.isEmpty {
                    Text("Notes to read while you record. They stay on this device.")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel("Notes")
            .accessibilityIdentifier("remote.notes")
            .task {
                text = (try? String(contentsOf: Self.url(for: key), encoding: .utf8)) ?? ""
                loaded = true
            }
            .onChange(of: text) { _, new in
                guard loaded else { return }
                let url = Self.url(for: key)
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? new.write(to: url, atomically: true, encoding: .utf8)
            }
    }
}
