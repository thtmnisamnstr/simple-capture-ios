import SwiftUI

/// What TikTok, Reels and Shorts put over a vertical video, marked on the preview only (desktop
/// ADR-120, SocialGuide.svelte).
nonisolated enum SocialGuide {
    static let key = "sc.editor.guide"
    static let all = "all"

    static func fits(_ canvas: SizePx) -> Bool {
        canvas.h > 0 && abs(Double(canvas.w) / Double(canvas.h) - 9.0 / 16) < 0.01
    }

    static func shown(_ apps: [SocialApp], _ choice: String, on canvas: SizePx) -> [SocialApp] {
        fits(canvas) ? apps.filter { choice == all || $0.id == choice } : []
    }
}

struct SocialGuideView: View {
    let apps: [SocialApp]

    var body: some View {
        GeometryReader { g in
            Path { path in
                for r in apps.flatMap(\.covered) {
                    path.addRect(
                        CGRect(
                            x: r.x * g.size.width, y: r.y * g.size.height, width: r.w * g.size.width,
                            height: r.h * g.size.height))
                }
            }
            .fill(
                Color(red: 1, green: 0.176, blue: 0.333).opacity(0.42), style: FillStyle(antialiased: false))
        }
        .overlay(alignment: .top) {
            if apps.count == 1, let app = apps.first {
                Text("\(app.name) covers this")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.7), radius: 2, y: 1)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .padding(.top, 8)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
