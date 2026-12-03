import SwiftUI

/// Top-to-bottom gradients for the 5pt bar down a Home card's leading edge.
enum AccentGradient {
    /// Brand purple → rose: the program cards and On Demand.
    static let brand: [Color] = [SocialStyle.brandPink, SocialStyle.brandRose]
    /// Lime → emerald: the Next Up and Scheduled cards, echoing the green
    /// Start button.
    static let green: [Color] = [
        Color(red: 0.55, green: 0.90, blue: 0.35),
        Color(red: 0.10, green: 0.70, blue: 0.45)
    ]
    /// Sky → system blue: the No active program card, matching its blue
    /// Explore button.
    static let blue: [Color] = [
        Color(red: 0.35, green: 0.78, blue: 1.0),
        Color(red: 0.0, green: 0.48, blue: 1.0)
    ]
    /// Gold → amber: My Workouts.
    static let gold: [Color] = [.goldAccent, .amberAccent]
}

extension View {
    /// Paints a gradient bar down the leading edge, behind the content. Apply
    /// it before the card's fill and clip shape so the corners round it off.
    func leadingAccentBar(_ colors: [Color], width: CGFloat = 5) -> some View {
        background(alignment: .leading) {
            LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
                .frame(width: width)
        }
    }
}
