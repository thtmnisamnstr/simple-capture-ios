import SwiftUI

/// The person's script beside the front camera (ADR-102): read while recording, never recorded. It
/// scrolls steadily, like the Mac's speaker notes (desktop ADR-108), and is kept on this device.
@Observable
final class Script {
    nonisolated enum Keys {
        static let shown = "script.shown"
        static let size = "script.size"
        static let speed = "script.speed"
    }

    nonisolated static let sizes: ClosedRange<Double> = 18...64
    /// Lines a minute.
    nonisolated static let speeds: ClosedRange<Double> = 5...80
    nonisolated static let lineHeight = 1.45

    var shown: Bool { didSet { defaults.set(shown, forKey: Keys.shown) } }
    var size: Double { didSet { defaults.set(size, forKey: Keys.size) } }
    var speed: Double { didSet { defaults.set(speed, forKey: Keys.speed) } }
    var text: String

    private let defaults: UserDefaults
    private let file: URL

    init(
        defaults: UserDefaults = .standard,
        file: URL = .applicationSupportDirectory.appendingPathComponent("script.txt")
    ) {
        self.defaults = defaults
        self.file = file
        shown = defaults.bool(forKey: Keys.shown)
        func number(_ key: String, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            let v = defaults.double(forKey: key)
            return range.contains(v) ? v : fallback
        }
        size = number(Keys.size, Self.sizes, 28)
        speed = number(Keys.speed, Self.speeds, 24)
        text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }

    var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }

    func save() {
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: file, options: .atomic)
    }

    /// Where the text has scrolled to after `ms` (desktop `rollTo`). `seen` is where it really is:
    /// when somebody scrolled by hand in the meantime, reading goes on from there.
    nonisolated static func roll(from at: Double, seen: Double, ms: Double, size: Double, speed: Double)
        -> Double
    {
        let from = abs(seen - at) > 2 ? seen : at
        return from + speed / 60_000 * size * lineHeight * min(ms, 250)
    }
}

/// The script, scrolling while `rolling`; a tap or the button stops and starts it.
struct ScriptPanel: View {
    let script: Script
    /// The take is being recorded right now.
    let rolling: Bool
    /// A take is under way (recording or paused), so the script can't be edited.
    let takeActive: Bool
    @State private var playing = false
    @State private var editing = false
    @State private var position = ScrollPosition(edge: .top)
    @State private var seen = Double.zero
    @State private var end = Double.zero
    @State private var touched = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            if script.isEmpty { empty } else { text }
            controls
        }
        .padding(.leading, 14)
        .padding([.vertical, .trailing], 6)
        .frame(maxWidth: 560)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Script")
        .accessibilityIdentifier("script")
        .onChange(of: rolling, initial: true) { _, on in playing = on && !script.isEmpty }
        .onChange(of: takeActive) { _, active in
            if !active { position.scrollTo(edge: .top) }
        }
        .task(id: playing) { await roll() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, editing { script.save() }
        }
        .sheet(isPresented: $editing, onDismiss: script.save) { ScriptEditor(script: script) }
    }

    private var empty: some View {
        Button {
            editing = true
        } label: {
            Text("Write or paste what you want to say.")
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .foregroundStyle(.white)
        .disabled(takeActive)
        .accessibilityIdentifier("script.write")
    }

    private var text: some View {
        ScrollView {
            Text(script.text)
                .font(.system(size: script.size, weight: .medium))
                .lineSpacing(script.size * (Script.lineHeight - 1.19))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                // The last line can come up to the lens too.
                .padding(.bottom, 120)
                .contentShape(Rectangle())
                .onTapGesture { playing.toggle() }
                .accessibilityIdentifier("script.text")
        }
        .scrollPosition($position)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: [Double].self) { g in
            [g.contentOffset.y, max(0, g.contentSize.height - g.containerSize.height)]
        } action: { _, now in
            seen = now[0]
            end = now[1]
        }
        .onScrollPhaseChange { _, phase in
            touched = phase == .tracking || phase == .interacting || phase == .decelerating
        }
        .frame(minHeight: 72, maxHeight: 210)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            if !script.isEmpty {
                button(
                    playing ? "Stop Scrolling" : "Scroll", playing ? "pause.fill" : "play.fill", "script.play"
                ) { playing.toggle() }
            }
            if !takeActive {
                button("Edit Script", "square.and.pencil", "script.edit") { editing = true }
            }
        }
    }

    private func button(_ label: String, _ symbol: String, _ id: String, _ act: @escaping () -> Void)
        -> some View
    {
        Button(action: act) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .foregroundStyle(.white)
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func roll() async {
        guard playing else { return }
        if seen >= end { position.scrollTo(edge: .top) }
        var at = seen >= end ? 0 : seen
        var last = ContinuousClock.now
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(16))
            let now = ContinuousClock.now
            let ms = Double((now - last) / .milliseconds(1))
            last = now
            if touched {
                at = seen
                continue
            }
            at = Script.roll(from: at, seen: seen, ms: ms, size: script.size, speed: script.speed)
            if at >= end {
                position.scrollTo(y: end)
                playing = false
                return
            }
            position.scrollTo(y: at)
        }
    }
}

/// Shows or hides the script.
struct ScriptButton: View {
    let script: Script

    var body: some View {
        Button {
            script.shown.toggle()
        } label: {
            Image(systemName: script.shown ? "text.bubble.fill" : "text.bubble")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
        }
        .foregroundStyle(.primary)
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel("Script")
        .accessibilityValue(script.shown ? "Shown" : "Hidden")
        .accessibilityHint("Shows what you want to say next to the camera. It is never recorded.")
        .accessibilityIdentifier("script.toggle")
    }
}

struct ScriptEditor: View {
    @Bindable var script: Script
    @Environment(\.dismiss) private var dismiss
    @FocusState private var writing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What you want to say", text: $script.text, axis: .vertical)
                        .lineLimit(6...)
                        .focused($writing)
                        .accessibilityLabel("Script")
                        .accessibilityIdentifier("script.field")
                } footer: {
                    Text("It stays on this device and is never in the recording.")
                }
                Section {
                    slider("Text Size", "\(Int(script.size))", $script.size, Script.sizes, "script.size")
                    slider(
                        "Speed", "\(Int(script.speed)) lines a minute", $script.speed, Script.speeds,
                        "script.speed")
                } footer: {
                    Text(
                        "It scrolls while you record and stops when you pause. Tap it to stop or go on, or drag it."
                    )
                }
            }
            .navigationTitle("Script")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("script.done")
                }
            }
        }
        .onAppear { writing = script.isEmpty }
    }

    private func slider(
        _ title: String, _ value: String, _ binding: Binding<Double>, _ range: ClosedRange<Double>,
        _ id: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            AdaptiveStack(spacing: 8) {
                Text(title)
                Spacer(minLength: 0)
                Text(value).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(value: binding, in: range, step: 1)
                .accessibilityLabel(title)
                .accessibilityValue(value)
                .accessibilityIdentifier(id)
        }
    }
}
