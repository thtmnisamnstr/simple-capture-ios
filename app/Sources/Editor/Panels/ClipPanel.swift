import SwiftUI

/// Speed and mute for the selected clips (the desktop inspector's Clip tab,
/// engine/ui/src/components/editor/Inspector.svelte).
struct ClipPanel: View {
    let model: EditorModel
    @State private var stream: EditStream

    init(model: EditorModel) {
        self.model = model
        _stream = State(initialValue: EditStream(model: model))
    }

    private var store: EffectStore { .of(model) }
    private var chosen: [Clip] { model.selectedClips.filter { !$0.hidden } }
    private var held: Clip? {
        chosen.count == 1 ? chosen.first.flatMap { EditorTimelineMapping.clip($0).isHold ? $0 : nil } : nil
    }
    private var gaps: Int { model.selectedClips.filter(\.hidden).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if chosen.isEmpty && gaps > 0 {
                Text(
                    gaps == 1
                        ? "A gap: nothing shows or plays here. Delete closes it up."
                        : "\(gaps) gaps: nothing shows or plays here. Delete closes them up."
                )
                .foregroundStyle(.secondary)
                Button(role: .destructive) {
                    Task { await model.deleteSelection() }
                } label: {
                    Text("Close Gap").foregroundStyle(Color.destructiveLabel)
                }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                .accessibilityIdentifier("clip-close-gap")
            } else if chosen.isEmpty {
                Text(
                    "Select a clip on the timeline to change its speed or mute it. Split at the playhead with Split."
                )
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                row("Clips", "\(model.doc?.edl.clips.count ?? 0)")
                row("Length", TimelineMath.formatTime(model.durationNs))
            } else if let held {
                Text("Held frame")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                holdLength(held)
                PanelNote("The picture stays still here with no sound. You can also drag its right edge.")
            } else {
                Text(heading)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                speed
                Toggle(
                    "Play Backwards",
                    isOn: Binding(
                        get: { playable.allSatisfy(\.reversed) },
                        set: { on in
                            Task { await model.send(.setReversed(ids: playable.map(\.id), reversed: on)) }
                        })
                )
                .frame(minHeight: 44)
                .accessibilityIdentifier("clip-reversed")
                Toggle(
                    isOn: Binding(
                        get: { chosen.allSatisfy(\.muted) },
                        set: { on in Task { await model.setMuted(on) } })
                ) {
                    Text("Mute Clip")
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("clip-mute")
                if chosen.count == 1, let c = chosen.first {
                    let len = TimelineMath.tlLen(EditorTimelineMapping.clip(c))
                    let at = c.speed.num != c.speed.den ? " at \(label(c.speed))" : ""
                    row("Length", TimelineMath.formatTime(len) + at)
                    let part = c.source == nil ? joined(at: c.src_in_rec_ns) : nil
                    let from = part?.start_rec_ns ?? 0
                    row(
                        part.map { "From “\($0.title)”" } ?? "From the recording",
                        "\(TimelineMath.formatTime(c.src_in_rec_ns - from)) – \(TimelineMath.formatTime(c.src_out_rec_ns - from))"
                    )
                }
                if let first = playable.first { ramp(first) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await store.loadLists() }
    }

    /// The chosen clips that have a speed; a held frame has none.
    private var playable: [Clip] { chosen.filter { !EditorTimelineMapping.clip($0).isHold } }

    private func ramp(_ first: Clip) -> some View {
        let presets = store.lists.ramps
        let ids = playable.map(\.id)
        return PanelSection(
            title: "Speed Curve", summary: RampRows.name(first.ramp, in: presets), id: "clip-ramp"
        ) {
            RampRows(
                ramp: first.ramp, speed: first.speed.rate, at: model.effectClips.at, presets: presets,
                id: "clip-ramp",
                onChange: { key, ramp in
                    stream.push(.setRamp(ids: ids, ramp: ramp), coalesce: key.map { "\($0)-\(first.id)" })
                }, onEnd: stream.end)
        }
    }

    /// The recording joined to this one that plays at `rec` (desktop `joinedAt`).
    private func joined(at rec: Int64) -> JoinedRecording? {
        model.state?.joined?.last { $0.start_rec_ns <= rec }
    }

    private func holdLength(_ c: Clip) -> some View {
        let len = TimelineMath.tlLen(EditorTimelineMapping.clip(c))
        let seconds = Double(len) / Double(TimelineMath.ns)
        return Stepper(
            value: Binding(
                get: { seconds },
                set: { s in
                    let range = TimelineMath.holdRangeNs
                    let ns = min(max(Int64((s * 1e9).rounded()), range.lowerBound), range.upperBound)
                    Task { await model.send(.setHoldLength(id: c.id, len_ns: ns), coalesce: "hold-\(c.id)") }
                }),
            in: 0.1...600, step: 0.5
        ) {
            Text("Length: \(TimelineMath.formatTime(len))").monospacedDigit()
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("clip-hold-length")
    }

    private var heading: String {
        guard chosen.count == 1, let c = chosen.first, let doc = model.doc else {
            return "\(chosen.count) clips"
        }
        if EditorEdits.track(of: c.id, in: doc) == .camera { return "Camera clip" }
        return doc.camera_edl != nil ? "Screen clip" : "Clip"
    }

    private var speed: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Speed").font(.subheadline.weight(.semibold))
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], alignment: .leading, spacing: 8
            ) {
                ForEach(EditorEdits.speeds, id: \.label) { s in
                    let on = chosen.allSatisfy { $0.ramp == nil && SpeedGrid.same($0.speed, s.speed) }
                    Button {
                        Task { await model.setSpeed(s.speed) }
                    } label: {
                        Text(s.label)
                            .font(.body.monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(on ? AnyButtonStyle(.borderedProminent) : AnyButtonStyle(.bordered))
                    .tint(on ? Color.accentFill : Color.accentColor)
                    .accessibilityLabel("Speed \(s.label)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("clip-speed-\(s.speed.num)-\(s.speed.den)")
                }
            }
            Text("Pitch stays the same at every speed.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        // By text size, not ViewThatFits: the audit reads the unused alternative as text that
        // does not grow.
        SizeSwitch {
            HStack {
                Text(title)
                Spacer()
                Text(value).monospacedDigit().foregroundStyle(.secondary)
            }
        } narrow: {
            VStack(alignment: .leading) {
                Text(title)
                Text(value).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func label(_ s: Speed) -> String {
        TimelineMath.speedLabel(TimelineSpeed(num: Int64(s.num), den: Int64(s.den)))
    }
}

/// A button style chosen at run time.
struct AnyButtonStyle: PrimitiveButtonStyle {
    private let make: (Configuration) -> AnyView

    init<S: PrimitiveButtonStyle>(_ style: S) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
