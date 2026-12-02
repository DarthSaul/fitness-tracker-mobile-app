import SwiftUI

/// Home-page entry card for the user's own custom workouts ("My Workouts").
/// Pushes `MyWorkoutsView` within the Home tab's NavigationStack. Same layout
/// metrics as `OnDemandCard` (16pt padding around a 40pt icon tile) so the two
/// cards share a height; the amber outline matches the superset labels in the
/// paged live workout.
struct StartWorkoutCard: View {
    let standaloneRepository: StandaloneWorkoutRepository
    let workoutRepository: WorkoutRepository
    @Environment(SessionManager.self) private var sessionManager

    private static let cornerRadius: CGFloat = 14

    var body: some View {
        NavigationLink {
            MyWorkoutsView(
                viewModel: MyWorkoutsViewModel(
                    repository: standaloneRepository,
                    sessionManager: sessionManager
                ),
                repository: standaloneRepository,
                workoutRepository: workoutRepository,
                sessionManager: sessionManager
            )
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "play.fill")
                    .font(.title3)
                    .foregroundStyle(Color.amberAccent)
                    .frame(width: 40, height: 40)
                    .background(Color.amberAccent.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))

                Text("Start a workout")
                    .font(.headline)
                    .foregroundStyle(.primary)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.amberAccent)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Self.cornerRadius)
                    .strokeBorder(Color.amberAccent, lineWidth: 1.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
        }
        .buttonStyle(.plain)
    }
}
