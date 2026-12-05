import Foundation

/// Wraps the standalone-workout catalog and session endpoints. Standalone
/// sessions are fully isolated from the active program — starting or
/// completing one never touches program position or program sessions.
@MainActor
final class StandaloneWorkoutRepository {
    /// Internal (not private) so `ratingRepository` can share the client.
    let apiClient: any APIClientProtocol

    init(apiClient: any APIClientProtocol) {
        self.apiClient = apiClient
    }

    // MARK: - Catalog

    /// GET /api/standalone-workouts — raw array, ordered by category then order.
    /// Strength on the Go only (the server's default collection).
    func fetchCatalog(category: String? = nil) async throws -> [StandaloneWorkoutSummaryDTO] {
        try await apiClient.send(.getStandaloneWorkouts(category: category))
    }

    /// GET /api/catalog — every curated workout across collections (and those
    /// in none), in the server's display order: collection, category, order.
    func fetchOnDemandCatalog() async throws -> [StandaloneWorkoutSummaryDTO] {
        try await apiClient.send(.getCatalog(collection: nil))
    }

    /// GET /api/standalone-workouts/:id — the full nested template.
    func fetchWorkout(id: String) async throws -> StandaloneWorkoutDetailDTO {
        try await apiClient.send(.getStandaloneWorkout(id: id))
    }

    // MARK: - Custom workouts ("My Workouts")

    /// GET /api/standalone-workouts/mine — the caller's unarchived custom
    /// workouts, most recently changed first.
    func fetchMyWorkouts() async throws -> [StandaloneWorkoutSummaryDTO] {
        try await apiClient.send(.getMyStandaloneWorkouts)
    }

    /// POST /api/standalone-workouts. 409 when the caller already has 100.
    func createWorkout(_ body: CustomWorkoutBody) async throws -> StandaloneWorkoutDetailDTO {
        try await apiClient.send(.createStandaloneWorkout(body))
    }

    /// PUT /api/standalone-workouts/:id. **Always use the returned id**: a
    /// workout with logged sessions is archived and replaced by a new one.
    /// 409 while a session for it is in progress.
    func replaceWorkout(id: String, _ body: CustomWorkoutBody) async throws -> StandaloneWorkoutDetailDTO {
        try await apiClient.send(.replaceStandaloneWorkout(id: id, body: body))
    }

    /// DELETE /api/standalone-workouts/:id. Returns `true` when the workout
    /// was archived (it had history) rather than deleted. 409 while a session
    /// for it is in progress.
    @discardableResult
    func deleteWorkout(id: String) async throws -> Bool {
        let response: DeleteStandaloneWorkoutResponseDTO = try await apiClient.send(.deleteStandaloneWorkout(id: id))
        return response.archived
    }

    // MARK: - Sessions

    /// POST /api/standalone-workout-sessions. Throws `.httpError(409, ...)`
    /// when a session for this workout is already in progress — callers fetch
    /// the active session and offer resume instead of surfacing an error.
    @discardableResult
    func startSession(standaloneWorkoutId: String) async throws -> StandaloneWorkoutSessionDTO {
        let response: StandaloneSessionResponseDTO = try await apiClient.send(
            .createStandaloneSession(CreateStandaloneSessionBody(standaloneWorkoutId: standaloneWorkoutId))
        )
        return response.session
    }

    /// GET /api/standalone-workout-sessions/active — in-progress sessions, newest first.
    func fetchActiveSessions() async throws -> [StandaloneSessionListItemDTO] {
        let response: StandaloneSessionListResponseDTO = try await apiClient.send(.getActiveStandaloneSessions)
        return response.sessions
    }

    /// GET /api/standalone-workout-sessions/:id — session (with completed sets)
    /// plus the full workout template. Works for in-progress and completed sessions.
    func fetchSession(id: String) async throws -> StandaloneSessionDetailResponseDTO {
        try await apiClient.send(.getStandaloneSession(id: id))
    }

    /// GET /api/history?type=standalone — completed standalone sessions,
    /// `completedAt DESC, id DESC`, cursor pair passed together or not at all.
    /// Uses the unified history endpoint; with the type filter every row is
    /// standalone, so non-standalone rows (impossible today) are dropped.
    func fetchHistory(limit: Int? = nil, before: Date? = nil, beforeId: String? = nil) async throws -> [StandaloneSessionListItemDTO] {
        let response: HistoryResponseDTO = try await apiClient.send(
            .getHistory(type: .standalone, limit: limit, before: before, beforeId: beforeId)
        )
        return response.sessions.compactMap { entry in
            if case .standalone(let session) = entry { return session }
            return nil
        }
    }

    // MARK: - Set logging

    /// Logs a prescribed template set. 409 means "already recorded" (or session
    /// completed) — the live VM treats already-recorded as idempotent success.
    @discardableResult
    func recordSet(
        sessionId: String,
        standaloneWorkoutSetId: String,
        reps: Int?, weight: Double?, rpe: Double?, notes: String?
    ) async throws -> StandaloneCompletedSetDTO {
        try await apiClient.send(.recordStandaloneSet(
            sessionId: sessionId,
            body: .prescribed(standaloneWorkoutSetId: standaloneWorkoutSetId, reps: reps, weight: weight, rpe: rpe, notes: notes)
        ))
    }

    /// Logs an ad-hoc (off-plan) set by exercise name. Can be logged any number of times.
    @discardableResult
    func recordAdhocSet(
        sessionId: String,
        exerciseName: String,
        reps: Int? = nil, weight: Double? = nil, rpe: Double? = nil, notes: String? = nil
    ) async throws -> StandaloneCompletedSetDTO {
        try await apiClient.send(.recordStandaloneSet(
            sessionId: sessionId,
            body: .adhoc(exerciseName: exerciseName, reps: reps, weight: weight, rpe: rpe, notes: notes)
        ))
    }

    /// PATCH a logged set (`setId` is the completed-set id, not the template id).
    /// Works while in-progress and after completion.
    @discardableResult
    func updateSet(sessionId: String, setId: String, body: UpdateSetBody) async throws -> StandaloneCompletedSetDTO {
        try await apiClient.send(.updateStandaloneSet(sessionId: sessionId, setId: setId, body: body))
    }

    /// DELETE a logged set. 404 = already gone — callers treat that as success.
    func deleteSet(sessionId: String, setId: String) async throws {
        try await apiClient.send(.deleteStandaloneSet(sessionId: sessionId, setId: setId))
    }

    // MARK: - Finalize / discard

    /// PATCH /complete. `completedAt: nil` sends an empty body → server "now".
    /// 409 = already completed — callers treat that as success.
    /// `keep` is required for a freestyle session (400 without it) and
    /// ignored by every other session; see `finishFreestyle`.
    @discardableResult
    func completeSession(id: String, completedAt: Date? = nil, keep: Bool? = nil) async throws -> StandaloneWorkoutSessionDTO {
        let body: CompleteStandaloneSessionBody? = (completedAt == nil && keep == nil)
            ? nil
            : CompleteStandaloneSessionBody(completedAt: completedAt, keep: keep)
        let response: StandaloneSessionResponseDTO = try await apiClient.send(
            .completeStandaloneSession(id: id, body: body)
        )
        return response.session
    }

    /// DELETE the session and all its logged sets. 404 = already gone — success.
    func abandonSession(id: String) async throws {
        try await apiClient.send(.abandonStandaloneSession(id: id))
    }

    // MARK: - Freestyle

    /// POST /api/standalone-workout-sessions/freestyle. Starts an empty
    /// session on a new draft workout. When one is already in progress the
    /// server 409s with its id: this returns that session instead, so the
    /// caller resumes it.
    func startFreestyleSession(name: String? = nil) async throws -> String {
        do {
            // The 201 is `{ session, workout }`; only the session id is needed
            // (the live screen loads the detail itself).
            let response: StandaloneSessionResponseDTO = try await apiClient.send(
                .startFreestyleSession(StartFreestyleSessionBody(name: name))
            )
            return response.session.id
        } catch APIError.httpError(statusCode: 409, message: _, data: let data) {
            guard let existing = Self.inProgressFreestyleSessionId(from: data) else {
                throw APIError.httpError(statusCode: 409, message: APIError.decodeServerMessage(from: data), data: data)
            }
            return existing
        }
    }

    /// The `data.sessionId` of the freestyle-start 409.
    nonisolated static func inProgressFreestyleSessionId(from data: Data) -> String? {
        struct Envelope: Decodable {
            struct Details: Decodable { let sessionId: String? }
            let data: Details?
        }
        return (try? JSONDecoder().decode(Envelope.self, from: data))?.data?.sessionId
    }

    /// Appends an exercise (its own STANDARD group) with `setCount` blank sets.
    /// 409 once the workout has 20 exercises.
    func addFreestyleExercise(sessionId: String, exerciseId: String, setCount: Int? = nil) async throws -> StandaloneSessionDetailResponseDTO {
        try await apiClient.send(.addFreestyleExercise(
            sessionId: sessionId,
            body: AddFreestyleExerciseBody(exerciseId: exerciseId, setCount: setCount)
        ))
    }

    /// Appends one blank set to a freestyle exercise (`exerciseId` is the
    /// workout exercise id). 409 once it has 20 sets.
    func addFreestyleSet(sessionId: String, exerciseId: String) async throws -> StandaloneSessionDetailResponseDTO {
        try await apiClient.send(.addFreestyleSet(sessionId: sessionId, exerciseId: exerciseId))
    }

    /// Removes an exercise with its sets and every set logged against them.
    func removeFreestyleExercise(sessionId: String, exerciseId: String) async throws -> StandaloneSessionDetailResponseDTO {
        try await apiClient.send(.removeFreestyleExercise(sessionId: sessionId, exerciseId: exerciseId))
    }

    /// Removes a template set and anything logged against it. 409 for an
    /// exercise's last set (remove the exercise instead).
    func removeFreestyleSet(sessionId: String, exerciseId: String, setId: String) async throws -> StandaloneSessionDetailResponseDTO {
        try await apiClient.send(.removeFreestyleSet(sessionId: sessionId, exerciseId: exerciseId, setId: setId))
    }

    /// Finishes a freestyle session. `keep: true` moves the workout into My
    /// Workouts (same id); `keep: false` archives it. History is kept either
    /// way. A non-blank `name` renames it. 400 when nothing was logged; 409
    /// for `keep: true` at the 100-workout limit, or if already completed.
    @discardableResult
    func finishFreestyle(sessionId: String, keep: Bool, name: String? = nil) async throws -> StandaloneWorkoutSessionDTO {
        let response: StandaloneSessionResponseDTO = try await apiClient.send(
            .completeStandaloneSession(id: sessionId, body: CompleteStandaloneSessionBody(keep: keep, name: name))
        )
        return response.session
    }
}
