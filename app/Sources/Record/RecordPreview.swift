import AVFoundation
import SwiftUI
import UIKit

/// A camera preview: an `AVCaptureVideoPreviewLayer` on the capture session, rotated for the
/// interface by an `AVCaptureDevice.RotationCoordinator`.
final class CapturePreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // swift-format-ignore: NeverForceUnwrap
        layer as! AVCaptureVideoPreviewLayer
    }

    private var coordinator: AVCaptureDevice.RotationCoordinator?
    private var observation: NSKeyValueObservation?

    /// The point of the sensor (0…1) shown at `p` of this view.
    func sensorPoint(_ p: CGPoint) -> CGPoint { previewLayer.captureDevicePointConverted(fromLayerPoint: p) }

    func connect(to source: CameraCaptureSource, branch: CameraCaptureSource.PreviewBranch) {
        previewLayer.videoGravity = .resizeAspectFill
        let handle = PreviewLayerHandle(layer: previewLayer)
        Task { [weak self] in
            do {
                try await source.attachPreview(handle, branch: branch)
            } catch {
                return
            }
            guard let self,
                let device = branch == .main ? source.mainDevice : source.cameraDevice
            else { return }
            let c = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
            coordinator = c
            applyAngle(c.videoRotationAngleForHorizonLevelPreview)
            observation = c.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) {
                @Sendable [weak self] coordinator, _ in
                let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                Task { @MainActor in self?.applyAngle(angle) }
            }
        }
    }

    private func applyAngle(_ angle: CGFloat) {
        guard let conn = previewLayer.connection, conn.isVideoRotationAngleSupported(angle) else { return }
        conn.videoRotationAngle = angle
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let coordinator { applyAngle(coordinator.videoRotationAngleForHorizonLevelPreview) }
    }
}

struct CameraPreview: UIViewRepresentable {
    let source: CameraCaptureSource
    let branch: CameraCaptureSource.PreviewBranch
    /// Learns which point of the sensor shows where in the preview.
    var camera: CameraPanelModel?

    func makeUIView(context: Context) -> CapturePreviewUIView {
        let v = CapturePreviewUIView()
        v.backgroundColor = .black
        v.connect(to: source, branch: branch)
        if branch == .main { camera?.sensorPoint = { [weak v] p in v?.sensorPoint(p) ?? p } }
        return v
    }

    func updateUIView(_ uiView: CapturePreviewUIView, context: Context) {}
}

/// Synthetic frames from the `PreviewFeed` (the simulator has no camera).
final class FrameLayerUIView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    var displayLayer: AVSampleBufferDisplayLayer {
        // swift-format-ignore: NeverForceUnwrap
        layer as! AVSampleBufferDisplayLayer
    }
}

struct SyntheticPreview: UIViewRepresentable {
    let feed: PreviewFeed
    let trackID: String

    final class Coordinator {
        var feed: PreviewFeed?
        var trackID = ""
        var display: FrameDisplay?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> FrameLayerUIView {
        let v = FrameLayerUIView()
        v.backgroundColor = .black
        v.displayLayer.videoGravity = .resizeAspectFill
        let d = FrameDisplay(layer: v.displayLayer)
        context.coordinator.display = d
        context.coordinator.feed = feed
        context.coordinator.trackID = trackID
        feed.setDisplay(d, trackID: trackID)
        return v
    }

    func updateUIView(_ uiView: FrameLayerUIView, context: Context) {}

    static func dismantleUIView(_ uiView: FrameLayerUIView, coordinator: Coordinator) {
        if let d = coordinator.display { coordinator.feed?.removeDisplay(d, trackID: coordinator.trackID) }
    }
}

/// The main preview and, with two cameras, the draggable front-camera bubble.
struct RecordPreviewArea: View {
    let model: RecordModel
    @Binding var corner: BubbleCorner
    /// Room the safe area and the controls take at each edge, kept clear of the bubble.
    var reserved: EdgeInsets

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                preview(branch: .main)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .accessibilityElement()
                    .accessibilityLabel(mainLabel)
                    .accessibilityAddTraits(.isImage)
                    .modifier(PreviewActions(camera: model.camera, size: geo.size))
                    .accessibilityIdentifier("record.preview")
                PreviewTouch(model: model, size: geo.size)
                if hasBubble {
                    DraggableBubble(
                        corner: $corner, area: geo.size,
                        insets: reserved
                    ) {
                        preview(branch: .camera)
                    }
                }
            }
        }
        .background(Color.black)
    }

    private var mainLabel: String {
        switch model.mode {
        case .both, .back: "Back camera preview"
        case .front: "Front camera preview"
        }
    }

    private var hasBubble: Bool {
        guard model.mode == .both, let source = model.source else { return false }
        if let cam = source as? CameraCaptureSource { return cam.cameraVideoPort != nil }
        if let syn = source as? SyntheticCaptureSource { return syn.options.cameraSize != nil }
        return false
    }

    @ViewBuilder
    private func preview(branch: CameraCaptureSource.PreviewBranch) -> some View {
        if let cam = model.source as? CameraCaptureSource {
            CameraPreview(source: cam, branch: branch, camera: model.camera).id(model.sourceGeneration)
        } else if model.source is SyntheticCaptureSource {
            SyntheticPreview(
                feed: model.feed, trackID: branch == .main ? RecordingTrackID.main : RecordingTrackID.camera
            )
            .id(model.sourceGeneration)
        } else {
            Color.black
        }
    }
}

enum BubbleCorner: CaseIterable {
    case topTrailing, bottomTrailing, bottomLeading, topLeading

    var next: BubbleCorner {
        let all = Self.allCases
        // swift-format-ignore: NeverForceUnwrap
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    var spoken: String {
        switch self {
        case .topTrailing: "top right"
        case .bottomTrailing: "bottom right"
        case .bottomLeading: "bottom left"
        case .topLeading: "top left"
        }
    }
}

/// The front camera as a circle the user drags to any corner; it snaps to the nearest one.
struct DraggableBubble<Content: View>: View {
    @Binding var corner: BubbleCorner
    let area: CGSize
    let insets: EdgeInsets
    @ViewBuilder var content: Content
    @GestureState private var drag: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func diameter(for area: CGSize) -> CGFloat {
        min(max(min(area.width, area.height) * 0.3, 96), 200)
    }

    static func center(of corner: BubbleCorner, area: CGSize, insets: EdgeInsets, diameter d: CGFloat)
        -> CGPoint
    {
        let margin: CGFloat = 16
        let left = insets.leading + margin + d / 2
        let right = area.width - insets.trailing - margin - d / 2
        let top = insets.top + margin + d / 2
        let bottom = area.height - insets.bottom - margin - d / 2
        switch corner {
        case .topLeading: return CGPoint(x: left, y: top)
        case .topTrailing: return CGPoint(x: right, y: top)
        case .bottomLeading: return CGPoint(x: left, y: max(top, bottom))
        case .bottomTrailing: return CGPoint(x: right, y: max(top, bottom))
        }
    }

    static func nearest(to p: CGPoint, area: CGSize, insets: EdgeInsets, diameter d: CGFloat) -> BubbleCorner
    {
        BubbleCorner.allCases.min { a, b in
            let pa = center(of: a, area: area, insets: insets, diameter: d)
            let pb = center(of: b, area: area, insets: insets, diameter: d)
            return hypot(pa.x - p.x, pa.y - p.y) < hypot(pb.x - p.x, pb.y - p.y)
        } ?? .topTrailing
    }

    var body: some View {
        let d = Self.diameter(for: area)
        let c = Self.center(of: corner, area: area, insets: insets, diameter: d)
        content
            .frame(width: d, height: d)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 3))
            .shadow(radius: 6)
            .position(x: c.x + drag.width, y: c.y + drag.height)
            .gesture(
                DragGesture()
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        let end = CGPoint(x: c.x + value.translation.width, y: c.y + value.translation.height)
                        corner = Self.nearest(to: end, area: area, insets: insets, diameter: d)
                    }
            )
            .animation(Motion.animation(.spring(duration: 0.3), reduce: reduceMotion), value: corner)
            .accessibilityElement()
            .accessibilityLabel("Front camera bubble")
            .accessibilityValue(corner.spoken)
            .accessibilityHint("Drag to move it to another corner.")
            .accessibilityAddTraits(.isImage)
            .accessibilityAction(named: "Move to next corner") { corner = corner.next }
            .accessibilityIdentifier("record.bubble")
    }
}
