import Foundation
import Testing
@testable import FitnessTracker

/// Repository + view models behind "Start a workout" (My Workouts, the
/// builder, and Edit/Delete on the detail screen).
@Suite("Custom workouts")
@MainActor
struct CustomWorkoutViewModelTests {
    // MARK: - Fixtures

    private let bench = ExerciseDTO(id: "ex1", name: "Bench Press", description: nil)

    private func makeSessionManager() -> SessionManager {
        SessionManager(keychain: KeychainService(), tokenStore: TokenStore())
    }

    private func makeSummary(id: String, name: String, createdAt: Date = .now) -> StandaloneWorkoutSummaryDTO {
        StandaloneWorkoutSummaryDTO(
            id: id, category: nil, order: nil, name: name, description: nil,
            createdAt: createdAt, count: StandaloneWorkoutSummaryDTO.Count(groups: 1),
            origin: .user, updatedAt: .now
        )
    }

    private func makeDetail(id: String, name: String = "Push Day") -> StandaloneWorkoutDetailDTO {
        StandaloneWorkoutDetailDTO(
            id: id, category: nil, order: nil, name: name, description: nil,
            createdAt: .now, groups: [], origin: .user
        )
    }

    private var sampleBody: CustomWorkoutBody {
        var draft = WorkoutDraft()
        draft.name = "Push Day"
        draft.addGroup(with: bench)
        return draft.body()
    }

    // MARK: - Repository

    @Test("fetchMyWorkouts GETs /mine")
    func fetchMine() async throws {
        let client = MockAPIClient()
        client.stub(.getMyStandaloneWorkouts, response: [makeSummary(id: "cw1", name: "Push Day")])
        let repo = StandaloneWorkoutRepository(apiClient: client)

        let workouts = try await repo.fetchMyWorkouts()

        #expect(workouts.map(\.id) == ["cw1"])
        #expect(client.callCount(for: .getMyStandaloneWorkouts) == 1)
    }

    @Test("replaceWorkout PUTs the body and returns the workout under its new id")
    func replaceReturnsNewId() async throws {
        let client = MockAPIClient()
        client.stub(.replaceStandaloneWorkout(id: "cw1", body: sampleBody), response: makeDetail(id: "cw2"))
        let repo = StandaloneWorkoutRepository(apiClient: client)

        let saved = try await repo.replaceWorkout(id: "cw1", sampleBody)

        #expect(saved.id == "cw2")
        guard case .replaceStandaloneWorkout(let id, let body)? = client.sentEndpoints.last else {
            Issue.record("expected a PUT"); return
        }
        #expect(id == "cw1")
        #expect(body == sampleBody)
    }

    @Test("deleteWorkout reports whether the workout was archived")
    func deleteReportsArchived() async throws {
        let client = MockAPIClient()
        client.stub(
            .deleteStandaloneWorkout(id: "cw1"),
            response: DeleteStandaloneWorkoutResponseDTO(success: true, archived: true)
        )
        let repo = StandaloneWorkoutRepository(apiClient: client)

        #expect(try await repo.deleteWorkout(id: "cw1"))
    }

    // MARK: - MyWorkoutsViewModel

    @Test("load fills the list in server order")
    func myWorkoutsLoad() async {
        let client = MockAPIClient()
        client.stub(.getMyStandaloneWorkouts, response: [
            makeSummary(id: "cw2", name: "Newest"), makeSummary(id: "cw1", name: "Older")
        ])
        let vm = MyWorkoutsViewModel(repository: StandaloneWorkoutRepository(apiClient: client), sessionManager: makeSessionManager())

        await vm.load()

        #expect(vm.workouts.map(\.id) == ["cw2", "cw1"])
        #expect(vm.hasLoadedOnce)
        #expect(vm.loadError == nil)
    }

    @Test("the filter row orders by recent change (server order), name or creation date")
    func myWorkoutsSort() async {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let client = MockAPIClient()
        // Server order is most recently changed first.
        client.stub(.getMyStandaloneWorkouts, response: [
            makeSummary(id: "a", name: "legs", createdAt: base),
            makeSummary(id: "b", name: "Arms", createdAt: base.addingTimeInterval(200)),
            makeSummary(id: "c", name: "Push 10", createdAt: base.addingTimeInterval(100)),
            makeSummary(id: "d", name: "Push 9", createdAt: base.addingTimeInterval(100))
        ])
        let vm = MyWorkoutsViewModel(repository: StandaloneWorkoutRepository(apiClient: client), sessionManager: makeSessionManager())
        await vm.load()

        #expect(vm.sortOrder == .recent)
        #expect(vm.displayedWorkouts.map(\.id) == ["a", "b", "c", "d"])

        vm.sortOrder = .name
        // Case-insensitive, and numbers compare as numbers.
        #expect(vm.displayedWorkouts.map(\.id) == ["b", "a", "d", "c"])

        vm.sortOrder = .newest
        // Equal creation dates keep server order.
        #expect(vm.displayedWorkouts.map(\.id) == ["b", "c", "d", "a"])
    }

    @Test("delete removes the row on success")
    func myWorkoutsDelete() async {
        let client = MockAPIClient()
        client.stub(.getMyStandaloneWorkouts, response: [makeSummary(id: "cw1", name: "Push Day")])
        client.stub(.deleteStandaloneWorkout(id: "cw1"), response: DeleteStandaloneWorkoutResponseDTO(success: true, archived: false))
        let vm = MyWorkoutsViewModel(repository: StandaloneWorkoutRepository(apiClient: client), sessionManager: makeSessionManager())
        await vm.load()

        let deleted = await vm.delete(id: "cw1")

        #expect(deleted)
        #expect(vm.workouts.isEmpty)
        #expect(vm.actionError == nil)
    }

    @Test("a 409 on delete keeps the row and explains the in-progress session")
    func myWorkoutsDeleteConflict() async {
        let client = MockAPIClient()
        client.stub(.getMyStandaloneWorkouts, response: [makeSummary(id: "cw1", name: "Push Day")])
        client.stubHTTPError(.deleteStandaloneWorkout(id: "cw1"), status: 409)
        let vm = MyWorkoutsViewModel(repository: StandaloneWorkoutRepository(apiClient: client), sessionManager: makeSessionManager())
        await vm.load()

        let deleted = await vm.delete(id: "cw1")

        #expect(!deleted)
        #expect(vm.workouts.count == 1)
        #expect(vm.actionError?.contains("in progress") == true)
    }

    // MARK: - WorkoutBuilderViewModel

    @Test("creating POSTs the draft and returns the created workout")
    func builderCreates() async {
        let client = MockAPIClient()
        client.stub(.createStandaloneWorkout(sampleBody), response: makeDetail(id: "cw1"))
        let vm = WorkoutBuilderViewModel(repository: StandaloneWorkoutRepository(apiClient: client), sessionManager: makeSessionManager())
        vm.draft.name = "Push Day"
        vm.draft.addGroup(with: bench)

        let saved = await vm.save()

        #expect(saved?.id == "cw1")
        #expect(vm.saveError == nil)
    }

    @Test("an invalid draft never hits the network")
    func builderValidatesFirst() async {
        let client = MockAPIClient()
        let vm = WorkoutBuilderViewModel(repository: StandaloneWorkoutRepository(apiClient: client), sessionManager: makeSessionManager())

        let saved = await vm.save()

        #expect(saved == nil)
        #expect(vm.saveError != nil)
        #expect(client.sentEndpoints.isEmpty)
        #expect(!vm.canSave)
    }

    @Test("editing starts unchanged and surfaces a 409 as the in-progress message")
    func builderEditConflict() async {
        let client = MockAPIClient()
        let workout = StandaloneWorkoutDetailDTO(
            id: "cw1", category: nil, order: nil, name: "Push Day", description: nil, createdAt: .now,
            groups: [StandaloneWorkoutGroupDTO(
                id: "g1", standaloneWorkoutId: "cw1", order: 1, type: .standard, label: nil, restSeconds: nil,
                exercises: [StandaloneWorkoutExerciseDTO(
                    id: "e1", groupId: "g1", exerciseId: "ex1", order: 1, exercise: bench,
                    sets: [StandaloneWorkoutSetDTO(
                        id: "s1", standaloneWorkoutExerciseId: "e1", setNumber: 1,
                        reps: 10, weight: nil, rpe: nil, notes: nil, effortTarget: nil
                    )]
                )]
            )],
            origin: .user
        )
        client.stubHTTPError(.replaceStandaloneWorkout(id: "cw1", body: sampleBody), status: 409)
        let vm = WorkoutBuilderViewModel(editing: workout, repository: StandaloneWorkoutRepository(apiClient: client), sessionManager: makeSessionManager())

        #expect(vm.isEditing)
        #expect(!vm.hasChanges)
        #expect(!vm.canSave)

        vm.draft.name = "Push Day 2"
        #expect(vm.canSave)
        let saved = await vm.save()

        #expect(saved == nil)
        #expect(vm.saveError?.contains("in progress") == true)
    }

    // MARK: - Detail

    @Test("applyEdited follows the new id the PUT returned")
    func detailFollowsNewId() async {
        let client = MockAPIClient()
        client.stub(.getActiveStandaloneSessions, response: StandaloneSessionListResponseDTO(sessions: []))
        let vm = StandaloneWorkoutDetailViewModel(
            workoutId: "cw1",
            repository: StandaloneWorkoutRepository(apiClient: client),
            workoutRepository: WorkoutRepository(apiClient: client),
            sessionManager: makeSessionManager()
        )

        await vm.applyEdited(makeDetail(id: "cw2", name: "Push Day v2"))

        #expect(vm.workoutId == "cw2")
        #expect(vm.workout?.displayName == "Push Day v2")
        #expect(vm.isCustom)
    }

    @Test("an edit to a new id drops the old version's cached session, even if the refresh fails")
    func detailDropsStaleSession() async {
        let client = MockAPIClient()
        let oldSession = StandaloneSessionListItemDTO(
            id: "ss1", userId: "u1", standaloneWorkoutId: "cw1",
            status: .inProgress, startedAt: .now, completedAt: nil, notes: nil,
            count: StandaloneSessionListItemDTO.Count(completedSets: 0),
            standaloneWorkout: StandaloneSessionListItemDTO.WorkoutRef(id: "cw1", category: nil, order: nil, name: "Push Day")
        )
        client.stub(.getStandaloneWorkout(id: "cw1"), response: makeDetail(id: "cw1"))
        client.stub(.getActiveStandaloneSessions, response: StandaloneSessionListResponseDTO(sessions: [oldSession]))
        let vm = StandaloneWorkoutDetailViewModel(
            workoutId: "cw1",
            repository: StandaloneWorkoutRepository(apiClient: client),
            workoutRepository: WorkoutRepository(apiClient: client),
            sessionManager: makeSessionManager()
        )
        await vm.load()
        #expect(vm.activeSessionForThisWorkout?.id == "ss1")

        client.stubHTTPError(.getActiveStandaloneSessions, status: 500)
        await vm.applyEdited(makeDetail(id: "cw2"))

        #expect(vm.activeSessionForThisWorkout == nil)
    }

    @Test("deleting a workout that's already gone (404) counts as deleted")
    func detailDeleteNotFound() async {
        let client = MockAPIClient()
        client.stubHTTPError(.deleteStandaloneWorkout(id: "cw1"), status: 404)
        let vm = StandaloneWorkoutDetailViewModel(
            workoutId: "cw1",
            repository: StandaloneWorkoutRepository(apiClient: client),
            workoutRepository: WorkoutRepository(apiClient: client),
            sessionManager: makeSessionManager()
        )

        #expect(await vm.delete())
        #expect(vm.deleteError == nil)
    }

    @Test("a load that finishes after a delete doesn't bring the row back")
    func staleLoadAfterDelete() async {
        let client = MockAPIClient()
        client.stub(.getMyStandaloneWorkouts, response: [
            makeSummary(id: "cw1", name: "Push Day"), makeSummary(id: "cw2", name: "Legs")
        ])
        client.stub(.deleteStandaloneWorkout(id: "cw1"), response: DeleteStandaloneWorkoutResponseDTO(success: true, archived: false))
        let vm = MyWorkoutsViewModel(repository: StandaloneWorkoutRepository(apiClient: client), sessionManager: makeSessionManager())
        await vm.load()

        // The slow load's response is resolved when requested: before the delete.
        client.holdNextResponse(for: .getMyStandaloneWorkouts)
        let slowLoad = Task { await vm.load() }
        while !client.isHolding(.getMyStandaloneWorkouts) { await Task.yield() }

        #expect(await vm.delete(id: "cw1"))
        client.release(.getMyStandaloneWorkouts)
        await slowLoad.value

        #expect(vm.workouts.map(\.id) == ["cw2"])
        #expect(!vm.isLoading)
    }

    @Test("an older load finishing last doesn't overwrite a newer one")
    func supersededLoadIsDiscarded() async {
        let client = MockAPIClient()
        client.stub(.getMyStandaloneWorkouts, response: [makeSummary(id: "cw1", name: "Old")])
        let vm = MyWorkoutsViewModel(repository: StandaloneWorkoutRepository(apiClient: client), sessionManager: makeSessionManager())

        client.holdNextResponse(for: .getMyStandaloneWorkouts)
        let slowLoad = Task { await vm.load() }
        while !client.isHolding(.getMyStandaloneWorkouts) { await Task.yield() }

        client.stub(.getMyStandaloneWorkouts, response: [makeSummary(id: "cw2", name: "New")])
        await vm.load()
        #expect(vm.workouts.map(\.id) == ["cw2"])

        client.release(.getMyStandaloneWorkouts)
        await slowLoad.value

        #expect(vm.workouts.map(\.id) == ["cw2"])
        #expect(!vm.isLoading)
    }

    @Test("a workout deleted on the detail screen stays gone despite a stale list load")
    func detailDeleteBeatsStaleListLoad() async {
        let client = MockAPIClient()
        client.stub(.getMyStandaloneWorkouts, response: [
            makeSummary(id: "cw1", name: "Push Day"), makeSummary(id: "cw2", name: "Legs")
        ])
        client.stub(.deleteStandaloneWorkout(id: "cw1"), response: DeleteStandaloneWorkoutResponseDTO(success: true, archived: false))
        let list = MyWorkoutsViewModel(repository: StandaloneWorkoutRepository(apiClient: client), sessionManager: makeSessionManager())
        let detail = StandaloneWorkoutDetailViewModel(
            workoutId: "cw1",
            repository: StandaloneWorkoutRepository(apiClient: client),
            workoutRepository: WorkoutRepository(apiClient: client),
            sessionManager: makeSessionManager()
        )

        // A list load resolved before the delete, still in flight.
        client.holdNextResponse(for: .getMyStandaloneWorkouts)
        let staleLoad = Task { await list.load() }
        while !client.isHolding(.getMyStandaloneWorkouts) { await Task.yield() }

        #expect(await detail.delete())
        // Popping back to the list reloads it.
        client.stub(.getMyStandaloneWorkouts, response: [makeSummary(id: "cw2", name: "Legs")])
        await list.load()

        client.release(.getMyStandaloneWorkouts)
        await staleLoad.value

        #expect(list.workouts.map(\.id) == ["cw2"])
        #expect(!list.isLoading)
    }
}
