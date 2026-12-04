import Foundation
import Observation
import OSLog

/// Drives the "My workouts" screen: the caller's own custom workouts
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
    /// The filter row's choice; `displayedWorkouts` applies it.
    var sortOrder: SortOrder = .recent

    /// How the list is ordered, from the filter row above it.
    enum SortOrder: String, CaseIterable, Identifiable {
        /// Most recently changed first: the server's order.
        case recent = "Recent"
        case name = "A–Z"
        /// Most recently created first.
        case newest = "Newest"

        var id: Self { self }
    }

    /// `workouts` in the chosen order. Ties keep the server's order.
    var displayedWorkouts: [StandaloneWorkoutSummaryDTO] {
        switch sortOrder {
        case .recent:
            return workouts
        case .name:
            return workouts.enumerated().sorted { a, b in
                switch a.element.displayName.localizedStandardCompare(b.element.displayName) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return a.offset < b.offset
                }
            }.map(\.element)
        case .newest:
            return workouts.enumerated().sorted { a, b in
                a.element.createdAt != b.element.createdAt
                    ? a.element.createdAt > b.element.createdAt
                    : a.offset < b.offset
            }.map(\.element)
        }
    }

    /// Ids deleted (or archived) here. A load that started before a delete
    /// would otherwise bring the row back; such ids never return from /mine,
    /// so filtering them out for good is safe.
    private var deletedIds: Set<String> = []

    // MARK: - Dependencies
    private let repository: StandaloneWorkoutRepository
    private let sessionManager: SessionManager

    init(repository: StandaloneWorkoutRepository, sessionManager: SessionManager) {
        self.repository = repository
        self.sessionManager = sessionManager
    }

    // MARK: - Load

    /// Bumped by every `load()`. Loads overlap (reappear, pull-to-refresh,
    /// after create), and an older one finishing last must not publish.
    private var loadGeneration = 0

    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        var isCurrent: Bool { generation == loadGeneration }

        isLoading = true
        loadError = nil
        defer {
            // A superseded load leaves the spinner to the newer one.
            if isCurrent { isLoading = false }
            hasLoadedOnce = true
        }
        do {
            let fetched = try await repository.fetchMyWorkouts()
            guard isCurrent else { return }
            workouts = fetched.filter { !deletedIds.contains($0.id) }
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("MyWorkoutsViewModel.load failed: \(error)")
            guard isCurrent else { return }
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
            deletedIds.insert(id)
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
