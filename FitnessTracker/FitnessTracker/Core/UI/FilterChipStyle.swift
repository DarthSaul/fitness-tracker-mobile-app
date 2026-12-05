import SwiftUI

extension View {
    /// Capsule chip for a list's sort/filter row (My workouts' sort order,
    /// the exercise picker's filters): accent-filled when selected, otherwise
    /// a card-coloured capsule on the grouped background. No bar behind it.
    func filterChipStyle(isSelected: Bool) -> some View {
        self
            .font(.subheadline.weight(.medium))
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                isSelected ? Color.accentColor : Color(uiColor: .secondarySystemGroupedBackground),
                in: Capsule()
            )
    }
}
