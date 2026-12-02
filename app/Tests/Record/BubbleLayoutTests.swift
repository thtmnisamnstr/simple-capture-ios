import SwiftUI
import Testing

@testable import SimpleCapture

/// The front-camera bubble stays clear of the safe area and the controls in every corner, and a
/// drag snaps to the nearest corner.
@MainActor
struct BubbleLayoutTests {
    let area = CGSize(width: 402, height: 874)
    let reserved = EdgeInsets(top: 62 + 16 + 60, leading: 0, bottom: 34 + 16 + 200, trailing: 0)

    @Test func everyCornerKeepsClearOfTheReservedEdges() {
        let d = DraggableBubble<EmptyView>.diameter(for: area)
        for corner in BubbleCorner.allCases {
            let c = DraggableBubble<EmptyView>.center(of: corner, area: area, insets: reserved, diameter: d)
            #expect(c.y - d / 2 >= reserved.top, "\(corner) is below the top controls")
            #expect(c.y + d / 2 <= area.height - reserved.bottom, "\(corner) is above the bottom controls")
            #expect(c.x - d / 2 >= reserved.leading)
            #expect(c.x + d / 2 <= area.width - reserved.trailing)
        }
    }

    @Test func aDragSnapsToTheNearestCorner() {
        let d = DraggableBubble<EmptyView>.diameter(for: area)
        let nearBottomLeft = CGPoint(x: 30, y: area.height - 300)
        #expect(
            DraggableBubble<EmptyView>.nearest(to: nearBottomLeft, area: area, insets: reserved, diameter: d)
                == .bottomLeading)
        #expect(BubbleCorner.topLeading.next == .topTrailing, "VoiceOver's action cycles the corners")
    }
}
