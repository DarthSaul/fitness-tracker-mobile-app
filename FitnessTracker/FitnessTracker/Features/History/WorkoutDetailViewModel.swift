import Foundation
import Observation
import OSLog

@Observable
@MainActor
final class WorkoutDetailViewModel {
    let workoutId: String

    var workout: ActiveWorkoutResponseDTO?
    /// Created on the first load, from the session's rating. Kept across
    /// reloads (after an edit) so in-flight rating edits aren't dropped.
    private(set) var ratingEditor: WorkoutRatingEditor?
    var isLoading = false
    var loadError: Error?

    /// Internal so WorkoutDetailView can hand it to the pushed edit view.
    let repository: WorkoutRepository
    private let sessionManager: SessionManager

    init(workoutId: String, repository: WorkoutRepository, sessionManager: SessionManager) {
        self.workoutId = workoutId
        self.repository = repository
        self.sessionManager = sessionManager
    }

    func load() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let loaded = try await repository.getWorkout(id: workoutId)
            workout = loaded
            if ratingEditor == nil {
                ratingEditor = WorkoutRatingEditor(
                    session: .program(sessionId: loaded.session.id),
                    rating: loaded.session.rating,
                    repository: repository.ratingRepository,
                    onUnauthorized: { [sessionManager] in await sessionManager.signOut() }
                )
            }
        } catch {
            Logger.data.error("WorkoutDetailViewModel.load failed: \(error)")
            loadError = error
        }
    }
}
