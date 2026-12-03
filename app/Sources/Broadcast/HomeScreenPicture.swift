import SwiftUI
import UIKit

/// A drawing of a Home Screen in the device's shape (wallpaper, app icons and the dock), behind
/// the Record screen's preview and the Selection editor, so you can see what part of the screen
/// will be kept. iOS gives apps no picture of the real Home Screen or wallpaper.
struct HomeScreenPicture: View {
    var cornerRadius: CGFloat = 16

    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        GeometryReader { geo in
            let s = geo.size
            let landscape = s.width > s.height
            let columns = pad ? (landscape ? 8 : 6) : (landscape ? 7 : 4)
            let rows = pad ? (landscape ? 4 : 5) : (landscape ? 3 : 5)
            let icon = min(s.width / CGFloat(columns) * 0.62, s.height / CGFloat(rows + 2) * 0.62)
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.36, green: 0.52, blue: 0.86), Color(red: 0.58, green: 0.36, blue: 0.74),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 0) {
                    Grid(horizontalSpacing: 0, verticalSpacing: icon * 0.45) {
                        ForEach(0..<rows, id: \.self) { r in
                            GridRow {
                                ForEach(0..<columns, id: \.self) { c in
                                    Self.icon(index: r * columns + c)
                                        .frame(width: icon, height: icon)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                    .padding(.top, s.height * 0.08)
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        ForEach(0..<4, id: \.self) { i in
                            Self.icon(index: 40 + i)
                                .frame(width: icon, height: icon)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, icon * 0.28)
                    .background(.white.opacity(0.25), in: RoundedRectangle(cornerRadius: icon * 0.5))
                    .padding(icon * 0.18)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        }
        .accessibilityHidden(true)
    }

    private static let palette: [Color] = [
        .white.opacity(0.85), Color(red: 0.98, green: 0.78, blue: 0.3),
        Color(red: 0.35, green: 0.8, blue: 0.5),
        Color(red: 0.95, green: 0.45, blue: 0.4), Color(red: 0.4, green: 0.7, blue: 0.98),
        Color(red: 0.2, green: 0.2, blue: 0.25),
    ]

    private static func icon(index: Int) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(palette[(index * 7 + 3) % palette.count])
    }
}

/// Greys out everything outside `kept` inside `screen` (both in the view's coordinates).
struct OutsideDimming: View {
    let screen: CGRect
    let kept: CGRect
    var cornerRadius: CGFloat = 16

    var body: some View {
        Path { p in
            p.addRoundedRect(in: screen, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
            p.addRect(kept)
        }
        .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
