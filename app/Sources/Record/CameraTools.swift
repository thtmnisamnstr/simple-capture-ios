import SwiftUI

/// Over the main preview: tap to focus, hold to lock focus and exposure, pinch to zoom, the last
/// clip's outline and the bright edge that lights a face (iOS ADR-113).
struct PreviewTouch: View {
    let model: RecordModel
    let size: CGSize

    private var camera: CameraPanelModel { model.camera }
    private var ready: Bool {
        model.phase == .ready || model.phase == .recording || model.phase == .paused
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .gesture(tap)
                .simultaneousGesture(hold)
                .simultaneousGesture(pinch)
                .allowsHitTesting(ready)
            if let data = model.lineUp, let picture = UIImage(data: data) {
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .scaleEffect(x: mirrored ? -1 : 1)
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel("Outline of the last clip")
                    .accessibilityIdentifier("record.lineup")
            }
            if camera.lightsWithScreen {
                Rectangle()
                    .strokeBorder(.white, lineWidth: min(size.width, size.height) * 0.09)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if let mark = camera.mark {
                FocusMark(camera: camera, mark: mark, size: size)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// The preview of the front camera shows a mirror image; its recording doesn't.
    private var mirrored: Bool {
        (model.source as? CameraCaptureSource)?.mainDevice?.position == .front
    }

    private var tap: some Gesture {
        SpatialTapGesture().onEnded { camera.focus(at: $0.location, in: size) }
    }

    private var hold: some Gesture {
        LongPressGesture(minimumDuration: 0.6)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onEnded { value in
                guard case .second(true, let drag?) = value else { return }
                camera.focus(at: drag.startLocation, in: size, locked: true)
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { camera.pinch($0.magnification) }
            .onEnded { _ in camera.endPinch() }
    }
}

/// VoiceOver's way to the gestures on the preview.
struct PreviewActions: ViewModifier {
    let camera: CameraPanelModel
    let size: CGSize

    private var middle: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    func body(content: Content) -> some View {
        content
            .accessibilityValue(
                camera.abilities.zoomStops.isEmpty ? "" : CameraPanelModel.zoomText(camera.zoom)
            )
            .accessibilityAdjustableAction { direction in
                camera.setZoom(camera.zoom * (direction == .increment ? 1.25 : 0.8))
            }
            .accessibilityActions {
                if camera.abilities.focuses {
                    Button("Focus in the Middle") { camera.focus(at: middle, in: size) }
                    Button("Lock Focus and Exposure") { camera.focus(at: middle, in: size, locked: true) }
                    Button("Focus Automatically") { camera.focusAutomatically() }
                    Button("Brighter") { camera.setExposure(camera.exposure + 0.5) }
                    Button("Darker") { camera.setExposure(camera.exposure - 0.5) }
                }
            }
    }
}

/// The square where the camera focuses, with the sun to drag for a brighter or darker picture.
struct FocusMark: View {
    let camera: CameraPanelModel
    let mark: CameraPanelModel.Mark
    let size: CGSize
    @GestureState private var from: Double?

    private static let side: CGFloat = 76
    private static let track: CGFloat = 132

    private var range: ClosedRange<Double> { camera.abilities.exposure }
    private var span: Double { range.upperBound - range.lowerBound }

    var body: some View {
        let rightSide = mark.point.x < size.width - 96
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(.yellow, lineWidth: 2)
                .frame(width: Self.side, height: Self.side)
                .shadow(color: .black.opacity(0.5), radius: 2)
                .allowsHitTesting(false)
            if mark.locked {
                Button {
                    camera.focusAutomatically()
                } label: {
                    Label("Locked", systemImage: "lock.fill")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .foregroundStyle(.black)
                        .background(.yellow, in: Capsule())
                }
                .fixedSize()
                .offset(y: -(Self.side / 2 + 30))
                .accessibilityLabel("Focus and exposure locked")
                .accessibilityHint("Lets the camera focus by itself again.")
                .accessibilityIdentifier("record.focus.unlock")
            }
            if span > 0 {
                sun.offset(x: (rightSide ? 1 : -1) * (Self.side / 2 + 26))
            }
        }
        .position(mark.point)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("record.focus")
    }

    private var sun: some View {
        ZStack {
            Capsule().fill(.yellow.opacity(0.7)).frame(width: 2, height: Self.track)
            Image(systemName: "sun.max.fill")
                .foregroundStyle(.yellow)
                .shadow(color: .black.opacity(0.5), radius: 2)
                .offset(y: -Self.track * (camera.exposure - (range.lowerBound + span / 2)) / span)
        }
        .frame(width: 44, height: Self.track + 24)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .updating($from) { _, start, _ in start = start ?? camera.exposure }
                .onChanged { value in
                    camera.setExposure(
                        (from ?? camera.exposure) - value.translation.height / Self.track * span)
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Exposure")
        .accessibilityValue(CameraPanelModel.exposureText(camera.exposure))
        .accessibilityAdjustableAction { direction in
            camera.setExposure(camera.exposure + (direction == .increment ? 0.5 : -0.5))
        }
        .accessibilityIdentifier("record.exposure")
    }
}

/// 0.5×, 1×, 2×: the chosen one shows the zoom it is at.
struct ZoomButtons: View {
    let camera: CameraPanelModel

    var body: some View {
        HStack(spacing: 4) {
            ForEach(camera.abilities.zoomStops, id: \.self) { stop in
                let on = camera.currentStop == stop
                Button {
                    camera.setZoom(stop)
                } label: {
                    Text(CameraPanelModel.zoomText(on ? camera.zoom : stop))
                        .font(.footnote.weight(on ? .bold : .medium).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.3)
                        .frame(width: 44, height: 44)
                        .background(on ? AnyShapeStyle(.thickMaterial) : AnyShapeStyle(.clear), in: Circle())
                }
                .foregroundStyle(.primary)
                .accessibilityShowsLargeContentViewer()
                .accessibilityLabel("Zoom \(CameraPanelModel.zoomText(stop))")
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("record.zoom.\(CameraPanelModel.zoomText(stop).dropLast())")
            }
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom")
    }
}

/// Light, speed, length, steadying and line-up: what applies now, in a column beside the
/// preview, or in a row where a column doesn't fit.
struct CameraRail: View {
    let model: RecordModel
    var inRow = false

    static let width: CGFloat = 52

    private var camera: CameraPanelModel { model.camera }

    static func shows(_ model: RecordModel) -> Bool {
        model.phase == .ready || model.phase == .recording || model.phase == .paused
    }

    var body: some View {
        if inRow {
            row
        } else {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 8) { tools }
                row
            }
        }
    }

    private var row: some View {
        ScrollView(.horizontal) { HStack(spacing: 8) { tools } }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private var tools: some View {
        if camera.abilities.light != .none {
            Button {
                Task { await camera.setLight(!camera.lightOn) }
            } label: {
                RailIcon(on: camera.lightOn) {
                    Image(systemName: camera.lightOn ? "bolt.fill" : "bolt.slash.fill")
                }
            }
            .accessibilityLabel("Light")
            .accessibilityValue(camera.lightOn ? "On" : "Off")
            .accessibilityHint(
                camera.abilities.light == .screen
                    ? "Lights your face with the screen." : "Lights the scene with the flash."
            )
            .accessibilityIdentifier("record.light")
        }
        if model.phase != .recording {
            Menu {
                Picker("Speed", selection: speed) {
                    ForEach(TakeSpeed.all, id: \.self) { Text($0.name).tag($0) }
                }
            } label: {
                RailIcon(on: model.speed != .normal) {
                    if model.speed == .normal {
                        Image(systemName: "gauge.with.dots.needle.50percent")
                    } else {
                        RailText(model.speed.title)
                    }
                }
            }
            .accessibilityLabel("Speed")
            .accessibilityValue(model.speed.name)
            .accessibilityHint("How fast the next clip plays.")
            .accessibilityIdentifier("record.speed")
        }
        if model.phase == .ready {
            Menu {
                Picker("Length", selection: limit) {
                    ForEach(TakeLimit.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } label: {
                RailIcon(on: model.limit != .none) {
                    if model.limit == .none {
                        Image(systemName: "timer")
                    } else {
                        RailText(model.limit.short)
                    }
                }
            }
            .accessibilityLabel("Length")
            .accessibilityValue(model.limit.title)
            .accessibilityHint("Recording stops by itself when it is this long.")
            .accessibilityIdentifier("record.limit")
            if camera.abilities.steadiness.count > 1 {
                Menu {
                    Picker("Steady the Picture", selection: steadiness) {
                        ForEach(camera.abilities.steadiness, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    RailIcon(on: camera.appliedSteadiness != .off) {
                        Image(systemName: "figure.walk.motion")
                    }
                }
                .accessibilityLabel("Steady the picture")
                .accessibilityValue(camera.appliedSteadiness.title)
                .accessibilityHint("Evens out shaking and crops the edges a little.")
                .accessibilityIdentifier("record.steady")
            }
        }
        if model.phase == .paused {
            Button {
                model.linesUp.toggle()
            } label: {
                RailIcon(on: model.linesUp) { Image(systemName: "person.and.background.dotted") }
            }
            .accessibilityLabel("Line up")
            .accessibilityValue(model.linesUp ? "On" : "Off")
            .accessibilityHint("Shows an outline of the last clip’s last frame.")
            .accessibilityIdentifier("record.lineup.toggle")
        }
    }

    private var speed: Binding<TakeSpeed> {
        Binding(get: { model.speed }, set: { s in Task { await model.setSpeed(s) } })
    }

    private var limit: Binding<TakeLimit> {
        Binding(get: { model.limit }, set: { model.setLimit($0) })
    }

    private var steadiness: Binding<Steadiness> {
        Binding(get: { camera.appliedSteadiness }, set: { s in Task { await model.setSteadiness(s) } })
    }
}

/// A tool that is on is filled, so it doesn't depend on colour alone.
private struct RailIcon<Content: View>: View {
    let on: Bool
    @ViewBuilder var content: Content

    var body: some View {
        content
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(on ? Color.black : Color.primary)
            .frame(width: 44, height: 44)
            .background(on ? AnyShapeStyle(.yellow) : AnyShapeStyle(.regularMaterial), in: Circle())
            .contentShape(Circle())
            .accessibilityShowsLargeContentViewer()
    }
}

private struct RailText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote.weight(.bold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.3)
            .padding(.horizontal, 4)
    }
}

/// The clips so far as pieces of a bar, filling up towards the limit when there is one.
struct ClipBar: View {
    let model: RecordModel

    static func shows(_ model: RecordModel) -> Bool {
        model.isTakeActive && (model.limit != .none || model.clips.clips.count > 1)
    }

    /// Each clip's share of the bar. `playing` is how long all of them play, the open one included.
    nonisolated static func shares(_ clips: TakeClips, playing: Int64) -> [Double] {
        let closed = clips.clips.map { $0.endNs == nil ? 0 : $0.playsNs(atRecNs: 0) }
        let open = max(0, playing - closed.reduce(0, +))
        let lengths = clips.clips.indices.map { clips.clips[$0].endNs == nil ? open : closed[$0] }
        let whole = Double(max(clips.limitNs ?? playing, 1))
        return lengths.map { min(1, Double($0) / whole) }
    }

    var body: some View {
        GeometryReader { geo in
            let shares = Self.shares(model.clips, playing: model.elapsedNs)
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.35))
                HStack(spacing: 2) {
                    ForEach(shares.indices, id: \.self) { i in
                        Rectangle().fill(.white)
                            .frame(width: max(2, geo.size.width * shares[i] - 2))
                    }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .accessibilityElement()
        .contentShape(.accessibility, Rectangle().inset(by: -19))
        .accessibilityLabel("Clips")
        .accessibilityValue("\(model.clips.clips.count)")
        .accessibilityIdentifier("record.clips")
    }
}

/// Takes the last clip off a paused take, asked first.
struct DeleteClipButton: View {
    let model: RecordModel
    @State private var asking = false

    var body: some View {
        Button {
            asking = true
        } label: {
            Image(systemName: "delete.backward")
                .font(.system(size: 20))
                .frame(width: 56, height: 56)
                .background(.thinMaterial, in: Circle())
        }
        .foregroundStyle(.primary)
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel("Delete last clip")
        .accessibilityIdentifier("record.clip.delete")
        .confirmationDialog(
            "Delete the last clip?", isPresented: $asking, titleVisibility: .visible
        ) {
            Button("Delete Clip", role: .destructive) { Task { await model.deleteLastClip() } }
                .accessibilityIdentifier("record.clip.delete.confirm")
            Button("Keep", role: .cancel) {}
        }
    }
}
