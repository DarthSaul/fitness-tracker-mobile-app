import SwiftUI

/// Home-page entry card for the user's own custom workouts ("My Workouts").
/// Pushes `MyWorkoutsView` within the Home tab's NavigationStack. Same layout
/// metrics as `OnDemandCard` (16pt padding around a 40pt icon tile) so the two
/// cards share a height; the leading gold → amber bar echoes the today card's
/// brand bar and the superset labels in the paged live workout.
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

                VStack(alignment: .leading, spacing: 2) {
                    Text("Start a workout")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("Browse saved, create, or freestyle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Leading accent bar like the today card's, in gold → amber.
            .background(alignment: .leading) {
                LinearGradient(
                    colors: [.goldAccent, .amberAccent],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(width: 5)
            }
            .background(Color(uiColor: .secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
            .contentShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
        }
        .buttonStyle(.plain)
    }
}
