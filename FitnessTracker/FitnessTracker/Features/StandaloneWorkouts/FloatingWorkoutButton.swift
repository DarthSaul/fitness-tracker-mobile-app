import SwiftUI

/// The green + black pill CTA that floats over a list's bottom edge (My
/// workouts' "Start a workout", the workout preview's Start / Resume). No
/// backdrop: just a soft shadow over the scrolling content. Inset 22pt a side
/// so it matches the floating tab bar's width, like `ResumeWorkoutBanner`.
/// Attach with `.safeAreaInset(edge: .bottom)` so the last rows scroll clear.
struct FloatingWorkoutButton: View {
    let title: String
    var systemImage: String? = nil
    /// Dims and disables the button while a start is in flight.
    var isBusy: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PrimaryWorkoutButtonLabel(title: title, systemImage: systemImage, isPill: true)
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .opacity(isBusy ? 0.6 : 1)
        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
        .padding(.horizontal, 22)
        .padding(.bottom, 8)
    }
}
