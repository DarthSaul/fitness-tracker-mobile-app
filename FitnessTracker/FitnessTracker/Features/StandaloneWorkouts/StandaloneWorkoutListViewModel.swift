import Foundation
import Observation
import OSLog

/// Drives the "On Demand" browse screen: the full curated catalog
/// (GET /api/catalog) grouped by category and filterable by collection, plus
/// the user's in-progress standalone sessions so rows can badge
/// "In progress" and offer resume.
@Observable
@MainActor
final class StandaloneWorkoutListViewModel {
    // MARK: - State
    private(set) var workouts: [StandaloneWorkoutSummaryDTO] = []
    private(set) var activeSessions: [StandaloneSessionListItemDTO] = []
    var isLoading = false
    private(set) var hasLoadedOnce = false
    var loadError: Error?
    /// The Collection chip's filter; nil shows every collection.
    var selectedCollection: StandaloneCollectionRefDTO?

    // MARK: - Dependencies
    private let repository: StandaloneWorkoutRepository
    private let sessionManager: SessionManager

    init(repository: StandaloneWorkoutRepository, sessionManager: SessionManager) {
        self.repository = repository
        self.sessionManager = sessionManager
    }

    // MARK: - Derived

    /// Collections present in the catalog, in the server's display order
    /// (first appearance). Workouts in no collection aren't represented: they
    /// show only when no collection is selected.
    var collections: [StandaloneCollectionRefDTO] {
        var seen = Set<StandaloneCollectionRefDTO>()
        return workouts.compactMap(\.collection).filter { seen.insert($0).inserted }
    }

    /// Workouts in the selected collection, or all of them.
    var visibleWorkouts: [StandaloneWorkoutSummaryDTO] {
        guard let selectedCollection else { return workouts }
        return workouts.filter { $0.collection == selectedCollection }
    }

    /// Visible workouts grouped by category, preserving the server's ordering
    /// (no client-side re-sort). A category is one section even if it shows
    /// up in two collections, so section ids stay unique. Curated rows always
    /// carry a category; only custom workouts (never listed here) lack one.
    var groupedByCategory: [(category: String, workouts: [StandaloneWorkoutSummaryDTO])] {
        var result: [(category: String, workouts: [StandaloneWorkoutSummaryDTO])] = []
        var indexByCategory: [String: Int] = [:]
        for workout in visibleWorkouts {
            let category = workout.category ?? ""
            if let index = indexByCategory[category] {
                result[index].workouts.append(workout)
            } else {
                indexByCategory[category] = result.count
                result.append((category: category, workouts: [workout]))
            }
        }
        return result
    }

    /// The in-progress session for a given workout, if any (server allows at
    /// most one per workout).
    func activeSession(forWorkoutId id: String) -> StandaloneSessionListItemDTO? {
        activeSessions.first { $0.standaloneWorkoutId == id }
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
            async let catalogTask = repository.fetchOnDemandCatalog()
            async let activeTask = repository.fetchActiveSessions()
            workouts = try await catalogTask
            // Keep the filter by slug (picking up a renamed collection's new
            // name); drop it only if the collection disappeared on refresh.
            if let selectedCollection {
                self.selectedCollection = collections.first { $0.slug == selectedCollection.slug }
            }
            // Active sessions only power the "In progress" badges — their
            // failure shouldn't blank the catalog.
            do {
                activeSessions = try await activeTask
            } catch {
                Logger.data.error("StandaloneWorkoutListViewModel active sessions failed: \(error)")
            }
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("StandaloneWorkoutListViewModel.load failed: \(error)")
            loadError = error
        }
    }

    /// Cheap re-check after the live-workout cover dismisses so badges track
    /// completes/abandons without refetching the whole catalog.
    func refreshActiveSessions() async {
        do {
            activeSessions = try await repository.fetchActiveSessions()
        } catch {
            Logger.data.error("StandaloneWorkoutListViewModel refreshActiveSessions failed: \(error)")
        }
    }
}
