import Foundation
import OSLog

/// Wraps the workout-session endpoints used by the active-program flow.
/// GET /api/workouts/:id has the same `{ session, day }` shape as
/// /api/workouts/active, so we reuse `ActiveWorkoutResponseDTO` rather than
/// minting a near-identical second type.
@MainActor
final class WorkoutRepository {
    /// Internal (not private) so `ratingRepository` can share the client.
    let apiClient: any APIClientProtocol

    init(apiClient: any APIClientProtocol) {
        self.apiClient = apiClient
    }

    // MARK: - Create / fetch

    /// POST /api/workouts with explicit week/day → server creates an EDITING session.
    @discardableResult
    func createRetroactiveWorkout(weekNumber: Int, dayNumber: Int) async throws -> StartWorkoutResponseDTO {
        try await apiClient.send(.createWorkout(CreateWorkoutBody(weekNumber: weekNumber, dayNumber: dayNumber)))
    }

    func getWorkout(id: String) async throws -> ActiveWorkoutResponseDTO {
        try await apiClient.send(.getWorkout(id: id))
    }

    /// GET /api/workouts/active. Returns nil on 404 (no in-progress session).
    func getActiveWorkout() async throws -> ActiveWorkoutResponseDTO? {
        do {
            let dto: ActiveWorkoutResponseDTO = try await apiClient.send(.getActiveWorkout)
            return dto
        } catch let error where Self.isNotFound(error) {
            return nil
        }
    }

    // MARK: - Set logging

    @discardableResult
    func recordSet(workoutId: String, body: RecordSetBody) async throws -> CompletedSetDTO {
        try await apiClient.send(.recordSet(workoutId: workoutId, body: body))
    }

    @discardableResult
    func updateSet(workoutId: String, setId: String, body: UpdateSetBody) async throws -> CompletedSetDTO {
        try await apiClient.send(.updateSet(workoutId: workoutId, setId: setId, body: body))
    }

    func deleteSet(workoutId: String, setId: String) async throws {
        try await apiClient.send(.deleteSet(workoutId: workoutId, setId: setId))
    }

    // MARK: - Extra sets / ad-hoc / swap (live-workout only)

    @discardableResult
    func addExtraSet(workoutId: String, programExerciseId: String, body: AddExtraSetBody) async throws -> CompletedSetDTO {
        try await apiClient.send(.addExtraSet(workoutId: workoutId, programExerciseId: programExerciseId, body: body))
    }

    func deleteExtraSet(workoutId: String, completedSetId: String) async throws {
        try await apiClient.send(.deleteExtraSet(workoutId: workoutId, completedSetId: completedSetId))
    }

    @discardableResult
    func swapExercise(workoutId: String, programExerciseId: String, replacementExerciseId: String) async throws -> SwapExerciseResponseDTO {
        let body = SwapExerciseBody(replacementExerciseId: replacementExerciseId)
        return try await apiClient.send(.swapExercise(workoutId: workoutId, programExerciseId: programExerciseId, body: body))
    }

    @discardableResult
    func addAdHocSet(workoutId: String, exerciseName: String) async throws -> CompletedSetDTO {
        let body = AddAdHocSetBody(exerciseName: exerciseName)
        return try await apiClient.send(.addAdHocSet(workoutId: workoutId, body: body))
    }

    // MARK: - Core workout

    /// GET /api/exercises/core — the fixed core-exercise catalog (sorted by name).
    func getCoreExercises() async throws -> [ExerciseDTO] {
        try await apiClient.send(.getCoreExercises)
    }

    /// GET /api/catalog?collection=core-strength — the curated interval
    /// circuits, in display order. Filtered to interval workouts defensively.
    func getCoreStrengthCircuits() async throws -> [StandaloneWorkoutSummaryDTO] {
        let rows: [StandaloneWorkoutSummaryDTO] = try await apiClient.send(.getCatalog(collection: "core-strength"))
        return rows.filter(\.isIntervalWorkout)
    }

    /// PUT /api/workouts/:sessionId/core-workout { standaloneWorkoutId } —
    /// replace the circuit with a copy of a curated one.
    @discardableResult
    func copyCoreCircuit(sessionId: String, standaloneWorkoutId: String) async throws -> CoreWorkoutDTO {
        try await apiClient.send(.copyCoreCircuit(
            sessionId: sessionId,
            body: CopyCoreCircuitBody(standaloneWorkoutId: standaloneWorkoutId)
        ))
    }

    /// PUT /api/workouts/:sessionId/core-workout — create or replace the circuit.
    @discardableResult
    func saveCoreWorkout(sessionId: String, timeSeconds: Int, restSeconds: Int, exerciseIds: [String]) async throws -> CoreWorkoutDTO {
        let body = SaveCoreWorkoutBody(timeSeconds: timeSeconds, restSeconds: restSeconds, exerciseIds: exerciseIds)
        return try await apiClient.send(.saveCoreWorkout(sessionId: sessionId, body: body))
    }

    /// PATCH /api/workouts/:sessionId/core-workout/complete. Passing nil defers
    /// the timestamp to the server ("now").
    @discardableResult
    func completeCoreWorkout(sessionId: String, completedAt: Date? = nil) async throws -> CoreWorkoutDTO {
        let body = completedAt.map { CompleteCoreWorkoutBody(completedAt: $0) }
        return try await apiClient.send(.completeCoreWorkout(sessionId: sessionId, body: body))
    }

    func deleteCoreWorkout(sessionId: String) async throws {
        try await apiClient.send(.deleteCoreWorkout(sessionId: sessionId))
    }

    @discardableResult
    func updateNotes(workoutId: String, notes: String) async throws -> UpdateWorkoutResponseDTO {
        let body = UpdateWorkoutNotesBody(notes: notes)
        return try await apiClient.send(.updateWorkoutNotes(id: workoutId, body: body))
    }

    /// PATCH /api/workouts/:id with `{ completedAt }`. Use this to edit the
    /// date of a session that's already COMPLETED — `/complete` 409s in that
    /// case because it's a one-way state transition, not a field-patch endpoint.
    @discardableResult
    func updateWorkoutDate(id: String, completedAt: Date) async throws -> UpdateWorkoutResponseDTO {
        let body = UpdateWorkoutDateBody(completedAt: completedAt)
        return try await apiClient.send(.updateWorkoutDate(id: id, body: body))
    }

    // MARK: - Finalize / discard

    @discardableResult
    func completeWorkout(id: String, completedAt: Date?) async throws -> CompleteWorkoutResponseDTO {
        let body = CompleteWorkoutBody(completedAt: completedAt)
        return try await apiClient.send(.completeWorkout(id: id, body: body))
    }

    func abandonWorkout(id: String) async throws {
        try await apiClient.send(.abandonWorkout(id: id))
    }

    // MARK: - Helpers
    private static func isNotFound(_ error: any Error) -> Bool {
        guard let apiError = error as? APIError else { return false }
        if case .httpError(let statusCode, _, _) = apiError, statusCode == 404 {
            return true
        }
        return false
    }
}
