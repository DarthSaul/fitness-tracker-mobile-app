import Foundation
import Observation
import OSLog

/// Starts (or resumes) a freestyle session from My Workouts' floating button.
///
/// Follows the app's one-active-workout rule, like the standalone detail
/// screen: an in-progress freestyle session is resumed, while any other
/// in-progress workout (program or standalone) sets `blocker` so the view can
/// offer to complete or discard it first.
@Observable
@MainActor
final class FreestyleStartViewModel {
    typealias Blocker = StandaloneWorkoutDetailViewModel.Blocker

    // MARK: - State
    private(set) var isStarting = false
    /// Non-nil when another in-progress workout prevents a start.
    var blocker: Blocker?
    /// A failed start, shown as an error alert.
    var actionError: String?

    // MARK: - Dependencies
    private let repository: StandaloneWorkoutRepository
    private let workoutRepository: WorkoutRepository
    private let sessionManager: SessionManager
    private let markedCompleteStore: MarkedCompleteStore

    init(
        repository: StandaloneWorkoutRepository,
        workoutRepository: WorkoutRepository,
        sessionManager: SessionManager,
        markedCompleteStore: MarkedCompleteStore = MarkedCompleteStore()
    ) {
        self.repository = repository
        self.workoutRepository = workoutRepository
        self.sessionManager = sessionManager
        self.markedCompleteStore = markedCompleteStore
    }

    // MARK: - Start

    /// Returns the session id to present, or nil when blocked (`blocker` set)
    /// or on error (`actionError` set).
    func start() async -> String? {
        guard !isStarting else { return nil }
        isStarting = true
        blocker = nil
        actionError = nil
        defer { isStarting = false }
        do {
            if let program = try await workoutRepository.getActiveWorkout() {
                blocker = .program(program.session)
                return nil
            }
            let actives = try await repository.fetchActiveSessions()
            if let freestyle = actives.first(where: { $0.standaloneWorkout.isFreestyleDraft }) {
                return freestyle.id
            }
            if let other = actives.first {
                blocker = .standalone(other)
                return nil
            }
            // A 409 (one started elsewhere since the check) resolves to that
            // session's id inside the repository.
            return try await repository.startFreestyleSession()
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("FreestyleStartViewModel.start failed: \(error)")
            actionError = APIFailure(error).message
        }
        return nil
    }

    /// Completes or discards the blocking workout per the alert choice, then
    /// starts. The blocker is passed in because SwiftUI clears `blocker`
    /// (through the alert binding) before the button's Task runs.
    func resolveBlockerAndStart(_ blocker: Blocker, discard: Bool) async -> String? {
        guard !isStarting else { return nil }
        isStarting = true
        actionError = nil
        do {
            try await blocker.resolve(
                discard: discard,
                repository: repository,
                workoutRepository: workoutRepository,
                markedCompleteStore: markedCompleteStore
            )
            self.blocker = nil
            isStarting = false
            return await start()
        } catch let apiError as APIError where apiError == .unauthorized {
            isStarting = false
            await sessionManager.signOut()
        } catch {
            isStarting = false
            Logger.data.error("FreestyleStartViewModel.resolveBlockerAndStart failed: \(error)")
            actionError = APIFailure(error).message
        }
        return nil
    }
}
