import Foundation
import Observation
import OSLog

/// Drives the live (in-progress) standalone workout screen. Mirrors
/// `LiveWorkoutViewModel`, minus the program-only machinery (swaps, extra-set
/// endpoint, core circuit, workout notes — none exist for standalone sessions).
///
/// Two flavors of completed set share `StandaloneCompletedSetDTO`:
///   1. **Prescribed** sets — `standaloneWorkoutSetId` non-nil → keyed by that id
///   2. **Ad-hoc** sets — `adhocExerciseName` non-nil → bucketed by name
///
/// "Add set" on an exercise card logs an ad-hoc set carrying that exercise's
/// name (the standalone API has no per-exercise extra-set endpoint), so ad-hoc
/// sets whose name matches a template exercise render as extra rows under it;
/// the rest render in the trailing Ad-hoc section.
///
/// **Freestyle** sessions (`workout.isDraft`) build the workout as it's
/// logged: exercises and sets are added and removed through the freestyle
/// routes, each of which returns the whole `{ session, workout }` to redraw
/// from, and finishing asks whether to keep the workout in My Workouts.
@Observable
@MainActor
final class StandaloneLiveWorkoutViewModel {
    // MARK: - State
    let sessionId: String
    var session: StandaloneSessionDetailResponseDTO.SessionWithSets?
    var workout: StandaloneWorkoutDetailDTO?

    private(set) var completedByTemplateSetId: [String: StandaloneCompletedSetDTO] = [:]
    private(set) var adhocSets: [StandaloneCompletedSetDTO] = []
    /// Per-exercise "user pressed Complete" flag, persisted device-locally via
    /// `MarkedCompleteStore` (keyed by session id) — same as the program flow.
    private(set) var markedCompleteExerciseIds: Set<String> = []

    /// Starts true so the cover's first frame renders the spinner instead of
    /// flashing the "no active workout" empty state before `.task` runs load().
    var isLoading = true
    var isCompleting = false
    var isAbandoning = false
    /// In-flight guard for `addAdhocExercise` — rapid taps on a search-sheet
    /// row would otherwise fire concurrent POSTs and create duplicate ad-hoc
    /// sets (the server allows any number of same-named logs).
    private(set) var isAddingAdhocExercise = false
    /// In-flight guard for the freestyle building routes, so rapid taps don't
    /// add the same exercise or set twice.
    private(set) var isEditingFreestyle = false
    /// Prescribed-set logs/un-logs in flight, and a counter bumped as each
    /// starts. A freestyle edit's `{ session, workout }` snapshot may predate
    /// a set logged meanwhile, so `editFreestyle` keeps the local buckets
    /// whenever either moved during its request.
    private var setMutationsInFlight = 0
    private var setMutationRevision = 0
    /// Bumped whenever a freestyle edit's response is applied, so `load()`
    /// can tell its own response may predate it.
    private var freestyleEditRevision = 0
    var loadError: String?
    var actionError: String?

    // MARK: - Dependencies
    private let repository: StandaloneWorkoutRepository
    private let sessionManager: SessionManager
    private let markedCompleteStore: MarkedCompleteStore

    init(
        sessionId: String,
        repository: StandaloneWorkoutRepository,
        sessionManager: SessionManager,
        markedCompleteStore: MarkedCompleteStore = MarkedCompleteStore()
    ) {
        self.sessionId = sessionId
        self.repository = repository
        self.sessionManager = sessionManager
        self.markedCompleteStore = markedCompleteStore
    }

    // MARK: - Derived

    var workoutDisplayName: String {
        workout?.displayName ?? "Workout"
    }

    /// A freestyle session still being built.
    var isFreestyle: Bool { workout?.isFreestyleDraft ?? false }

    /// The server rejects finishing a freestyle session with nothing logged
    /// (400): it should be discarded instead.
    var hasLoggedSets: Bool { !completedByTemplateSetId.isEmpty || !adhocSets.isEmpty }

    var totalTemplateSets: Int {
        guard let workout else { return 0 }
        return workout.groups.reduce(0) { $0 + $1.exercises.reduce(0) { $0 + $1.sets.count } }
    }

    var loggedTemplateSetCount: Int {
        completedByTemplateSetId.count
    }

    /// Every set logged in this session, from the live buckets (kept current
    /// as sets are logged, unlike `session.completedSets`).
    var allCompletedSets: [StandaloneCompletedSetDTO] {
        Array(completedByTemplateSetId.values) + adhocSets
    }

    /// The post-workout share prompt's highlights, as of now.
    var completionSummary: WorkoutCompletionSummary? {
        guard session != nil else { return nil }
        return .standalone(sessionId: sessionId, workoutName: workoutDisplayName, completedSets: allCompletedSets)
    }

    /// The share prompt's highlights for a freestyle finish, titled with the
    /// name being sent (a blank one keeps the current name, as the server does).
    func freestyleCompletionSummary(name: String?) -> WorkoutCompletionSummary? {
        guard session != nil else { return nil }
        return .standalone(
            sessionId: sessionId,
            workoutName: Self.freestyleName(name) ?? workoutDisplayName,
            completedSets: allCompletedSets
        )
    }

    /// The trimmed name, or nil when blank (the server then keeps the name).
    nonisolated static func freestyleName(_ name: String?) -> String? {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    func completedSet(forTemplateSetId id: String) -> StandaloneCompletedSetDTO? {
        completedByTemplateSetId[id]
    }

    /// Ad-hoc sets logged under a template exercise's name — the standalone
    /// analog of the program flow's "extra sets", ordered by log time.
    func extraSets(forExerciseName name: String) -> [StandaloneCompletedSetDTO] {
        adhocSets
            .filter { $0.adhocExerciseName == name }
            .sorted { $0.completedAt < $1.completedAt }
    }

    /// Ad-hoc sets whose name doesn't match any template exercise — rendered
    /// in the standalone "Ad-hoc" section like the program screen's.
    var unmatchedAdhocSets: [StandaloneCompletedSetDTO] {
        adhocSets.filter { set in
            guard let name = set.adhocExerciseName else { return false }
            return !templateExerciseNames.contains(name)
        }
    }

    private var templateExerciseNames: Set<String> {
        guard let workout else { return [] }
        return Set(workout.groups.flatMap { $0.exercises.map(\.exercise.name) })
    }

    /// Most recently logged set for one exercise — across its prescribed sets
    /// and any same-named ad-hoc sets — picked by `completedAt`. Drives the
    /// "Copy previous set" button in the shared SetLogSheet.
    func mostRecentLoggedSet(
        exerciseName: String,
        templateSetIds: [String],
        excludingCompletedSetId: String? = nil
    ) -> StandaloneCompletedSetDTO? {
        let templateLogged = templateSetIds.compactMap { completedByTemplateSetId[$0] }
        let extras = extraSets(forExerciseName: exerciseName)
        return (templateLogged + extras)
            .filter { $0.id != excludingCompletedSetId }
            .max { $0.completedAt < $1.completedAt }
    }

    // MARK: - Mark complete (device-local)

    func isMarkedComplete(exerciseId: String) -> Bool {
        markedCompleteExerciseIds.contains(exerciseId)
    }

    func toggleMarkedComplete(exerciseId: String) {
        if markedCompleteExerciseIds.contains(exerciseId) {
            markedCompleteExerciseIds.remove(exerciseId)
        } else {
            markedCompleteExerciseIds.insert(exerciseId)
        }
        markedCompleteStore.save(markedCompleteExerciseIds, sessionId: sessionId)
    }

    // MARK: - Load

    func load() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            // A freestyle edit that lands while this request is out makes its
            // response possibly older than the screen: fetch again rather
            // than roll the edit back. Bounded; the last response wins.
            var response = try await fetchSessionNotingEdits()
            for _ in 0..<2 where response.isStale {
                response = try await fetchSessionNotingEdits()
            }
            apply(response.detail)
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("StandaloneLiveWorkoutViewModel.load failed: \(error)")
            loadError = error.localizedDescription
        }
    }

    private func fetchSessionNotingEdits() async throws -> (detail: StandaloneSessionDetailResponseDTO, isStale: Bool) {
        let revision = freestyleEditRevision
        let detail = try await repository.fetchSession(id: sessionId)
        return (detail, freestyleEditRevision != revision)
    }

    private func apply(_ response: StandaloneSessionDetailResponseDTO) {
        self.session = response.session
        self.workout = response.workout
        self.markedCompleteExerciseIds = markedCompleteStore.load(sessionId: sessionId)
        rebuildCompletedSetBuckets(from: response.session.completedSets)
    }

    private func rebuildCompletedSetBuckets(from sets: [StandaloneCompletedSetDTO]) {
        var template: [String: StandaloneCompletedSetDTO] = [:]
        var adhoc: [StandaloneCompletedSetDTO] = []

        for set in sets {
            if let id = set.standaloneWorkoutSetId {
                template[id] = set
            } else if set.adhocExerciseName != nil {
                adhoc.append(set)
            }
        }

        self.completedByTemplateSetId = template
        self.adhocSets = adhoc
    }

    // MARK: - Set logging (prescribed)

    /// Routes between record (POST) and update (PATCH) based on whether a
    /// completed set already exists for this template set id. A 409 on record
    /// means the set was already logged (e.g. from another device) — reload so
    /// the local buckets pick it up, and treat it as success.
    @discardableResult
    func logSet(
        templateSetId: String,
        reps: Int?, weight: Double?, rpe: Double?, notes: String?
    ) async -> Bool {
        actionError = nil
        beginSetMutation()
        defer { setMutationsInFlight -= 1 }
        do {
            if let existing = completedByTemplateSetId[templateSetId] {
                let updated = try await repository.updateSet(
                    sessionId: sessionId, setId: existing.id,
                    body: UpdateSetBody(reps: reps, weight: weight, rpe: rpe, notes: notes)
                )
                storeLoggedSet(updated, forTemplateSetId: templateSetId)
            } else {
                let created = try await repository.recordSet(
                    sessionId: sessionId,
                    standaloneWorkoutSetId: templateSetId,
                    reps: reps, weight: weight, rpe: rpe, notes: notes
                )
                storeLoggedSet(created, forTemplateSetId: templateSetId)
            }
            return true
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
            return false
        } catch APIError.httpError(let statusCode, _, _) where statusCode == 409 {
            await load()
            return true
        } catch {
            Logger.data.error("logSet failed: \(error)")
            actionError = error.localizedDescription
            return false
        }
    }

    /// Un-logs a prescribed set. 404 = already gone — treat as success so the
    /// row can be logged again either way.
    @discardableResult
    func deleteLoggedSet(templateSetId: String) async -> Bool {
        guard let existing = completedByTemplateSetId[templateSetId] else { return false }
        actionError = nil
        beginSetMutation()
        defer { setMutationsInFlight -= 1 }
        do {
            try await repository.deleteSet(sessionId: sessionId, setId: existing.id)
            completedByTemplateSetId.removeValue(forKey: templateSetId)
            return true
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
            return false
        } catch APIError.httpError(let statusCode, _, _) where statusCode == 404 {
            completedByTemplateSetId.removeValue(forKey: templateSetId)
            return true
        } catch {
            Logger.data.error("deleteLoggedSet failed: \(error)")
            actionError = error.localizedDescription
            return false
        }
    }

    // MARK: - Ad-hoc sets

    /// "Add set" under a template exercise — an ad-hoc set carrying the
    /// exercise's name so it buckets back under that card.
    @discardableResult
    func addExtraSet(exerciseName: String, reps: Int?, weight: Double?, rpe: Double?, notes: String?) async -> Bool {
        actionError = nil
        do {
            let created = try await repository.recordAdhocSet(
                sessionId: sessionId, exerciseName: exerciseName,
                reps: reps, weight: weight, rpe: rpe, notes: notes
            )
            adhocSets.append(created)
            return true
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
            return false
        } catch {
            Logger.data.error("addExtraSet failed: \(error)")
            actionError = error.localizedDescription
            return false
        }
    }

    /// "Add exercise" — a bare ad-hoc set for an off-plan exercise name.
    func addAdhocExercise(name: String) async {
        guard !isAddingAdhocExercise else { return }
        isAddingAdhocExercise = true
        defer { isAddingAdhocExercise = false }
        actionError = nil
        do {
            let created = try await repository.recordAdhocSet(sessionId: sessionId, exerciseName: name)
            adhocSets.append(created)
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("addAdhocExercise failed: \(error)")
            actionError = error.localizedDescription
        }
    }

    func deleteAdhocSet(id: String) async {
        actionError = nil
        do {
            try await repository.deleteSet(sessionId: sessionId, setId: id)
            adhocSets.removeAll { $0.id == id }
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch APIError.httpError(let statusCode, _, _) where statusCode == 404 {
            adhocSets.removeAll { $0.id == id }
        } catch {
            Logger.data.error("deleteAdhocSet failed: \(error)")
            actionError = error.localizedDescription
        }
    }

    // MARK: - Freestyle building

    /// Sets a new freestyle exercise starts with: enough for a typical
    /// working block, with Add set / remove for the rest.
    static let freestyleStartingSetCount = 3

    /// Appends a catalog exercise as its own group.
    func addFreestyleExercise(exerciseId: String) async {
        await editFreestyle("addFreestyleExercise") { repository, sessionId in
            try await repository.addFreestyleExercise(
                sessionId: sessionId, exerciseId: exerciseId,
                setCount: Self.freestyleStartingSetCount
            )
        }
    }

    /// Appends one blank set to a freestyle exercise.
    func addFreestyleSet(exerciseId: String) async {
        await editFreestyle("addFreestyleSet") { repository, sessionId in
            try await repository.addFreestyleSet(sessionId: sessionId, exerciseId: exerciseId)
        }
    }

    /// Removes an exercise along with every set logged against it.
    func removeFreestyleExercise(exerciseId: String) async {
        let removed = await editFreestyle("removeFreestyleExercise") { repository, sessionId in
            try await repository.removeFreestyleExercise(sessionId: sessionId, exerciseId: exerciseId)
        }
        // A failed or skipped removal leaves the exercise, and its mark, in place.
        guard removed else { return }
        markedCompleteExerciseIds.remove(exerciseId)
        markedCompleteStore.save(markedCompleteExerciseIds, sessionId: sessionId)
    }

    /// Runs one building route and redraws from its `{ session, workout }`.
    /// Returns false when skipped (another edit in flight) or failed.
    @discardableResult
    private func editFreestyle(
        _ label: String,
        _ request: (StandaloneWorkoutRepository, String) async throws -> StandaloneSessionDetailResponseDTO
    ) async -> Bool {
        // Not during a finish either: the edit would race the completion. A
        // failed finish clears `isCompleting`, so editing comes back.
        guard !isEditingFreestyle, !isCompleting else { return false }
        isEditingFreestyle = true
        actionError = nil
        defer { isEditingFreestyle = false }
        let revision = setMutationRevision
        let setMutationWasInFlight = setMutationsInFlight > 0
        do {
            let response = try await request(repository, sessionId)
            if setMutationWasInFlight || setMutationRevision != revision {
                applyKeepingLoggedSets(response)
            } else {
                apply(response)
            }
            freestyleEditRevision += 1
            return true
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("\(label) failed: \(error)")
            // 409 carries the reason (20-exercise / 20-set limit, or the
            // session was finished elsewhere).
            actionError = APIFailure(error).message
        }
        return false
    }

    /// Records a logged set, unless a freestyle edit removed its template set
    /// while the request was in flight (the server deleted the log with it).
    private func storeLoggedSet(_ set: StandaloneCompletedSetDTO, forTemplateSetId id: String) {
        if let workout {
            let exists = workout.groups.contains { group in
                group.exercises.contains { $0.sets.contains { $0.id == id } }
            }
            guard exists else { return }
        }
        completedByTemplateSetId[id] = set
    }

    private func beginSetMutation() {
        setMutationsInFlight += 1
        setMutationRevision += 1
    }

    /// Adopts an edit's workout but not its logged sets, which may predate a
    /// set logged during the request. Sets on template sets the edit removed
    /// are dropped, as the server dropped them.
    private func applyKeepingLoggedSets(_ response: StandaloneSessionDetailResponseDTO) {
        session = response.session
        workout = response.workout
        let liveSetIds = Set(response.workout.groups.flatMap { $0.exercises.flatMap { $0.sets.map(\.id) } })
        completedByTemplateSetId = completedByTemplateSetId.filter { liveSetIds.contains($0.key) }
    }

    /// Finishes a freestyle session. `keep` saves it to My Workouts; a
    /// non-blank `name` renames it either way. Returns true on success.
    /// Refused while an edit is in flight, so the finish can't overtake it.
    func finishFreestyle(keep: Bool, name: String?) async -> Bool {
        guard !isCompleting, !isEditingFreestyle else { return false }
        isCompleting = true
        actionError = nil
        defer { isCompleting = false }
        do {
            try await repository.finishFreestyle(
                sessionId: sessionId, keep: keep, name: Self.freestyleName(name)
            )
            markedCompleteStore.clear(sessionId: sessionId)
            return true
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("finishFreestyle failed: \(error)")
            actionError = APIFailure(error).message
        }
        return false
    }

    // MARK: - Finalize / discard

    /// Completes the session (partial is fine — unlogged sets aren't required).
    /// 409 = already completed — treat as success.
    func completeWorkout() async -> Bool {
        guard !isCompleting else { return false }
        isCompleting = true
        actionError = nil
        defer { isCompleting = false }
        do {
            _ = try await repository.completeSession(id: sessionId)
            markedCompleteStore.clear(sessionId: sessionId)
            return true
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
            return false
        } catch APIError.httpError(let statusCode, _, _) where statusCode == 409 {
            markedCompleteStore.clear(sessionId: sessionId)
            return true
        } catch {
            Logger.data.error("completeWorkout failed: \(error)")
            actionError = error.localizedDescription
            return false
        }
    }

    /// Abandons the session — the server deletes it and all logged sets.
    /// 404 = already gone — treat as success.
    func abandonWorkout() async -> Bool {
        guard !isAbandoning else { return false }
        isAbandoning = true
        actionError = nil
        defer { isAbandoning = false }
        do {
            try await repository.abandonSession(id: sessionId)
            markedCompleteStore.clear(sessionId: sessionId)
            return true
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
            return false
        } catch APIError.httpError(let statusCode, _, _) where statusCode == 404 {
            markedCompleteStore.clear(sessionId: sessionId)
            return true
        } catch {
            Logger.data.error("abandonWorkout failed: \(error)")
            actionError = error.localizedDescription
            return false
        }
    }
}
