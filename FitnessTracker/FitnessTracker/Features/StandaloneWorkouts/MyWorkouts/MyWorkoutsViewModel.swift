import Foundation
import Observation
import OSLog

/// Drives the "Start a workout" screen: the caller's own custom workouts
/// (GET /api/standalone-workouts/mine, most recently changed first) plus
/// delete. Create and edit run through `WorkoutBuilderViewModel`; this screen
/// just reloads afterwards.
@Observable
@MainActor
final class MyWorkoutsViewModel {
    // MARK: - State
    private(set) var workouts: [StandaloneWorkoutSummaryDTO] = []
    private(set) var isLoading = false
    private(set) var hasLoadedOnce = false
    private(set) var loadError: Error?
    /// A failed delete, shown as an error alert.
    var actionError: String?

    // MARK: - Dependencies
    private let repository: StandaloneWorkoutRepository
    private let sessionManager: SessionManager

    init(repository: StandaloneWorkoutRepository, sessionManager: SessionManager) {
        self.repository = repository
        self.sessionManager = sessionManager
    }

    // MARK: - Load

    func load() async {
        isLoading = true
        loadError = nil
        defer {
            isLoading = false
            hasLoadedOnce = true
        }
        do {
            workouts = try await repository.fetchMyWorkouts()
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("MyWorkoutsViewModel.load failed: \(error)")
            loadError = error
        }
    }

    // MARK: - Delete

    /// Deletes (or, if it has history, archives) a workout. Either way it
    /// leaves this list. Returns whether it succeeded.
    @discardableResult
    func delete(id: String) async -> Bool {
        do {
            try await repository.deleteWorkout(id: id)
            workouts.removeAll { $0.id == id }
            return true
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("MyWorkoutsViewModel.delete failed: \(error)")
            actionError = Self.deleteErrorMessage(for: error)
        }
        return false
    }

    /// 409 means a session for this workout is in progress; 404 means it's
    /// already gone (deleted elsewhere), which we treat as a stale list.
    nonisolated static func deleteErrorMessage(for error: any Error) -> String {
        switch APIFailure(error) {
        case .conflict:
            return "This workout is in progress. Finish or discard it before deleting."
        case .notFound:
            return "This workout no longer exists. Pull to refresh."
        case let failure:
            return failure.message
        }
    }
}
