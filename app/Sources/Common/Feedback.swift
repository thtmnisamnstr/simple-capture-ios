import SwiftUI

/// Spoken announcements for moments a VoiceOver user can't see (ADR-063): a recording started or
/// was saved, an export or import finished.
enum Announce {
    static func say(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

/// What a finished or failed long task feels like: a success or error haptic, and an
/// announcement. `outcome` is nil while nothing has finished.
struct OutcomeFeedback: ViewModifier {
    enum Outcome: Equatable {
        case success(String)
        case failure(String)
    }

    let outcome: Outcome?

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(trigger: outcome) { _, new in
                switch new {
                case .success?: .success
                case .failure?: .error
                case nil: nil
                }
            }
            .onChange(of: outcome) { _, new in
                switch new {
                case .success(let text)?: Announce.say(text)
                case .failure(let text)?: Announce.say(text)
                case nil: break
                }
            }
    }
}

extension View {
    func outcomeFeedback(_ outcome: OutcomeFeedback.Outcome?) -> some View {
        modifier(OutcomeFeedback(outcome: outcome))
    }
}

extension Color {
    /// The accent as a fill under white text (desktop `--accent`, ADR-072): the same green as
    /// `Color.accentColor` in light mode, darker in dark mode so white labels stay readable.
    static let accentFill = Color("AccentFill")
}
