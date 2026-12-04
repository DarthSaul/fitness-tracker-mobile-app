import SwiftUI

extension Color {
    /// Gold/amber accent, first used for superset labels in the paged live
    /// workout and now for the Home "Start a workout" card. A touch deeper in
    /// light mode so it holds contrast on white.
    static let amberAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.76, blue: 0.28, alpha: 1)
            : UIColor(red: 0.78, green: 0.53, blue: 0.0, alpha: 1)
    })

    /// Brighter gold partner to `amberAccent`, for the gold → amber gradient
    /// on the "Start a workout" card's accent bar.
    static let goldAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.88, blue: 0.42, alpha: 1)
            : UIColor(red: 0.95, green: 0.72, blue: 0.12, alpha: 1)
    })
}
