import SwiftUI
import UIKit

/// SwiftUI wrapper for `TimelineView`. It sizes itself to the timeline's height.
struct EditorTimeline: UIViewRepresentable {
    var model: TimelineModel
    /// nil follows the horizontal size class (regular width shows every lane).
    var layoutStyle: TimelineLayoutStyle?
    var thumbnail: ((TimelineItemKind, String?, Int) -> UIImage?)?
    var actions: TimelineView.Actions

    func makeUIView(context: Context) -> TimelineView {
        let view = TimelineView(frame: .zero)
        view.setContentHuggingPriority(.required, for: .vertical)
        view.setContentCompressionResistancePriority(.required, for: .vertical)
        update(view)
        return view
    }

    func updateUIView(_ view: TimelineView, context: Context) {
        update(view)
    }

    private func update(_ view: TimelineView) {
        view.actions = actions
        view.thumbnail = thumbnail
        view.layoutStyle = layoutStyle
        if view.model != model { view.model = model }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TimelineView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 375, height: uiView.geometry.totalHeight)
    }
}
