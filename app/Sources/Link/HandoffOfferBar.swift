import SwiftUI

/// Under the editor's top bar when the project was continued from a device whose copy has changes
/// this one lacks (desktop ADR-114).
struct HandoffOfferBar: View {
    let app: AppModel
    let offer: Handoff.Offer

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(offer.text, systemImage: "clock.badge.exclamationmark")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("handoff-offer")
            AdaptiveStack(spacing: 12) {
                Button {
                    Task { await app.takeHandoffOffer() }
                } label: {
                    Text(app.takingOffer ? "Copying…" : "Copy It Here").frame(minHeight: 30)
                }
                .disabled(app.takingOffer)
                .buttonStyle(.borderedProminent).tint(.accentFill)
                .accessibilityHint("Adds the other copy to your Library and opens it. This one stays.")
                .accessibilityIdentifier("handoff-offer-copy")
                Button {
                    app.dropHandoffOffer()
                } label: {
                    Text("Dismiss").frame(minHeight: 30)
                }
                .disabled(app.takingOffer)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("handoff-offer-dismiss")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Larger text would push the editor's own bars off the screen.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer()
        .background(Color(.secondarySystemBackground))
    }
}
