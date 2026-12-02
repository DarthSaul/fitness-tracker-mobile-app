import SwiftUI

extension Color {
    /// Gold/amber accent, first used for superset labels in the paged live
    /// workout and now for the Home "Start a workout" card's outline. A touch
    /// deeper in light mode so it holds contrast on white.
    static let amberAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.76, blue: 0.28, alpha: 1)
            : UIColor(red: 0.78, green: 0.53, blue: 0.0, alpha: 1)
    })
}
