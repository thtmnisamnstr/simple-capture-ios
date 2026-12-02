import QuartzCore
import SwiftUI
import UIKit

/// A `UIView` whose layer is a `CAMetalLayer` that the engine renders into (docs/PLAN.md G.2
/// "Metal layer"). On the main thread it sets `contentsScale` and `drawableSize`, then reports
/// the first size through `onAttach` and later sizes through `onResize`. The owner calls
/// `EditorSession.attach_layer` / `resize` / `detach_layer`; the layer stays alive at least until
/// `onDetach` has returned (the owner calls `detach_layer` synchronously there).
final class MetalLayerView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    var onAttach: ((CAMetalLayer, UInt32, UInt32) -> Void)?
    var onResize: ((UInt32, UInt32) -> Void)?
    var onDetach: (() -> Void)?

    private(set) var attached = false
    private var lastSize: (UInt32, UInt32) = (0, 0)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        backgroundColor = .black
        metalLayer.framebufferOnly = false
        metalLayer.isOpaque = true
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityLabel = "Preview"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The layer pointer in the form `attach_layer` takes.
    var layerPointer: UInt64 {
        UInt64(UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque()))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        update()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            detach()
        } else {
            update()
        }
    }

    func update() {
        guard window != nil else { return }
        let scale = window?.screen.scale ?? traitCollection.displayScale
        metalLayer.contentsScale = scale
        let w = UInt32(max(1, (bounds.width * scale).rounded()))
        let h = UInt32(max(1, (bounds.height * scale).rounded()))
        guard bounds.width > 0, bounds.height > 0 else { return }
        metalLayer.drawableSize = CGSize(width: Double(w), height: Double(h))
        if !attached {
            attached = true
            lastSize = (w, h)
            onAttach?(metalLayer, w, h)
        } else if lastSize != (w, h) {
            lastSize = (w, h)
            onResize?(w, h)
        }
    }

    /// Called when the view leaves the window, and by the owner before it drops the session.
    func detach() {
        guard attached else { return }
        attached = false
        onDetach?()
    }

    /// Forces the next layout to attach again (after `set_active(true)` or a failed attach).
    func reattach() {
        attached = false
        lastSize = (0, 0)
        update()
    }
}

/// SwiftUI wrapper for `MetalLayerView`.
struct MetalPreview: UIViewRepresentable {
    var onAttach: (CAMetalLayer, UInt32, UInt32) -> Void
    var onResize: (UInt32, UInt32) -> Void
    var onDetach: () -> Void
    var onMake: ((MetalLayerView) -> Void)? = nil

    func makeUIView(context: Context) -> MetalLayerView {
        let v = MetalLayerView(frame: .zero)
        v.onAttach = onAttach
        v.onResize = onResize
        v.onDetach = onDetach
        onMake?(v)
        return v
    }

    func updateUIView(_ v: MetalLayerView, context: Context) {
        v.onAttach = onAttach
        v.onResize = onResize
        v.onDetach = onDetach
    }

    static func dismantleUIView(_ v: MetalLayerView, coordinator: ()) {
        v.detach()
    }
}
