import Foundation
import Testing
@testable import FitnessTracker

@Suite("LiveWorkoutViewModel")
@MainActor
struct LiveWorkoutViewModelTests {
    // MARK: - Fixtures

    private func makeTemplateSet(_ id: String, setNumber: Int = 1) -> ExerciseSetDTO {
        ExerciseSetDTO(
            id: id, programExerciseId: "pe1", setNumber: setNumber,
            reps: 5, weight: 100, rpe: nil, notes: nil, effortTarget: nil
        )
    }

    private func makeProgramDay() -> ProgramDayDTO {
        let exercise = ProgramExerciseDTO(
            id: "pe1", exerciseGroupId: "g1", exerciseId: "ex1", order: 0,
            exercise: ExerciseDTO(id: "ex1", name: "Bench", description: nil),
            sets: [makeTemplateSet("es1", setNumber: 1), makeTemplateSet("es2", setNumber: 2)]
        )
        let group = ExerciseGroupDTO(
            id: "g1", programDayId: "d1", order: 0,
            type: .standard, restSeconds: 90, exercises: [exercise]
        )
        return ProgramDayDTO(
            id: "d1", programWeekId: "w1", dayNumber: 1,
            name: "Day 1", warmUp: nil, exerciseGroups: [group]
        )
    }

    private func makeCompletedSet(
        id: String,
        exerciseSetId: String? = nil,
        programExerciseId: String? = nil,
        adhocExerciseName: String? = nil,
        reps: Int = 5,
        weight: Double = 100,
        rpe: Double? = nil,
        completedAt: Date = .now
    ) -> CompletedSetDTO {
        CompletedSetDTO(
            id: id, workoutSessionId: "ws1",
            exerciseSetId: exerciseSetId, programExerciseId: programExerciseId,
            adhocExerciseName: adhocExerciseName,
            reps: reps, weight: weight, rpe: rpe, notes: nil,
            completedAt: completedAt
        )
    }

    private func makeActiveResponse(
        completedSets: [CompletedSetDTO] = [],
        coreWorkout: CoreWorkoutDTO? = nil
    ) -> ActiveWorkoutResponseDTO {
        let session = ActiveWorkoutResponseDTO.ActiveWorkoutSession(
            id: "ws1", userId: "u1", userProgramId: "up1",
            weekNumber: 1, dayNumber: 1, status: .inProgress,
            startedAt: .now, completedAt: nil, notes: nil,
            completedSets: completedSets,
            userProgram: UserProgramDTO(
                id: "up1", userId: "u1", programId: "p1", isActive: true,
                currentWeek: 1, currentDay: 1, startedAt: .now
            ),
            workoutExerciseSwaps: [],
            coreWorkout: coreWorkout
        )
        return ActiveWorkoutResponseDTO(session: session, day: makeProgramDay())
    }

    private func makeExercise(_ id: String, name: String) -> ExerciseDTO {
        ExerciseDTO(id: id, name: name, description: nil)
    }

    private func makeCoreWorkout(
        timeSeconds: Int = 45,
        restSeconds: Int = 15,
        completedAt: Date? = nil,
        exercises: [ExerciseDTO]
    ) -> CoreWorkoutDTO {
        CoreWorkoutDTO(
            id: "cw1", workoutSessionId: "ws1",
            timeSeconds: timeSeconds, restSeconds: restSeconds,
            completedAt: completedAt, createdAt: .now, updatedAt: .now,
            exercises: exercises.enumerated().map { index, ex in
                CoreWorkoutExerciseDTO(id: "cwe\(index)", order: index + 1, exercise: ex)
            }
        )
    }

    private func makeCircuit(id: String = "sw1") -> StandaloneWorkoutSummaryDTO {
        StandaloneWorkoutSummaryDTO(
            id: id, category: "Core", order: 3, name: "6-Min Core: Classic",
            description: nil, createdAt: .now, count: .init(groups: 1),
            origin: .curated, slug: "6-min-core-classic",
            intervalTimeSeconds: 45, intervalRestSeconds: 15
        )
    }

    /// Each VM gets its own UserDefaults suite so the persisted marked-complete
    /// flags don't leak between tests (or into `.standard`).
    private func makeIsolatedStore() -> MarkedCompleteStore {
        let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
        return MarkedCompleteStore(defaults: defaults)
    }

    private func makeViewModel(
        client: MockAPIClient = MockAPIClient(),
        store: MarkedCompleteStore? = nil
    ) -> LiveWorkoutViewModel {
        let repo = WorkoutRepository(apiClient: client)
        let session = SessionManager(keychain: KeychainService(), tokenStore: TokenStore())
        return LiveWorkoutViewModel(
            repository: repo,
            sessionManager: session,
            markedCompleteStore: store ?? makeIsolatedStore()
        )
    }

    // MARK: - Load + bucketing

    @Test("load splits completedSets into template / extra / ad-hoc buckets")
    func loadBuckets() async {
        let client = MockAPIClient()
        let template = makeCompletedSet(id: "cs1", exerciseSetId: "es1")
        let extra = makeCompletedSet(id: "cs2", programExerciseId: "pe1")
        let adhoc = makeCompletedSet(id: "cs3", adhocExerciseName: "Pull-up")
        client.stub(.getActiveWorkout, response: makeActiveResponse(completedSets: [template, extra, adhoc]))

        let vm = makeViewModel(client: client)
        await vm.load()

        #expect(vm.completedByExerciseSetId["es1"]?.id == "cs1")
        #expect(vm.extraSets(forProgramExerciseId: "pe1").count == 1)
        #expect(vm.extraSets(forProgramExerciseId: "pe1")[0].id == "cs2")
        #expect(vm.adhocSets.count == 1)
        #expect(vm.adhocSets[0].adhocExerciseName == "Pull-up")
    }

    @Test("load with no active session leaves session/day nil and no error")
    func loadNoActive() async {
        let client = MockAPIClient()
        client.handlers["GET /api/workouts/active"] = { _ in
            throw APIError.httpError(statusCode: 404, message: nil, data: Data())
        }

        let vm = makeViewModel(client: client)
        await vm.load()

        #expect(vm.session == nil)
        #expect(vm.day == nil)
        #expect(vm.loadError == nil)
    }

    // MARK: - Set logging routing

    @Test("logSet POSTs recordSet for unrecorded template sets")
    func logSetRecord() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())
        client.stub(
            .recordSet(workoutId: "ws1", body: RecordSetBody(exerciseSetId: "es1", reps: 6, weight: 110, rpe: nil, notes: nil)),
            response: makeCompletedSet(id: "cs-new", exerciseSetId: "es1", reps: 6, weight: 110)
        )

        let vm = makeViewModel(client: client)
        await vm.load()
        await vm.logSet(exerciseSetId: "es1", reps: 6, weight: 110, rpe: nil, notes: nil)

        #expect(vm.completedByExerciseSetId["es1"]?.id == "cs-new")
    }

    @Test("logSet PATCHes updateSet when a CompletedSet already exists")
    func logSetUpdate() async {
        let client = MockAPIClient()
        let existing = makeCompletedSet(id: "cs1", exerciseSetId: "es1", reps: 5, weight: 100)
        client.stub(.getActiveWorkout, response: makeActiveResponse(completedSets: [existing]))
        client.stub(
            .updateSet(workoutId: "ws1", setId: "cs1", body: UpdateSetBody(reps: 8, weight: 120, rpe: nil, notes: nil)),
            response: makeCompletedSet(id: "cs1", exerciseSetId: "es1", reps: 8, weight: 120)
        )

        let vm = makeViewModel(client: client)
        await vm.load()
        await vm.logSet(exerciseSetId: "es1", reps: 8, weight: 120, rpe: nil, notes: nil)

        #expect(vm.completedByExerciseSetId["es1"]?.reps == 8)
    }

    // MARK: - Extra / ad-hoc

    @Test("addExtraSet appends to the extra-sets bucket for the programExercise")
    func addExtraAppends() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())
        client.stub(
            .addExtraSet(workoutId: "ws1", programExerciseId: "pe1", body: AddExtraSetBody(reps: 6, weight: 80, rpe: nil, notes: nil)),
            response: makeCompletedSet(id: "cs-extra", programExerciseId: "pe1", reps: 6, weight: 80)
        )

        let vm = makeViewModel(client: client)
        await vm.load()
        await vm.addExtraSet(programExerciseId: "pe1", reps: 6, weight: 80, rpe: nil, notes: nil)

        #expect(vm.extraSets(forProgramExerciseId: "pe1").count == 1)
        #expect(vm.extraSets(forProgramExerciseId: "pe1")[0].id == "cs-extra")
    }

    @Test("addAdHocExercise appends to the ad-hoc list")
    func addAdHocAppends() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())
        client.stub(
            .addAdHocSet(workoutId: "ws1", body: AddAdHocSetBody(exerciseName: "Pull-up")),
            response: makeCompletedSet(id: "cs-adhoc", adhocExerciseName: "Pull-up", reps: 0, weight: 0)
        )

        let vm = makeViewModel(client: client)
        await vm.load()
        await vm.addAdHocExercise(name: "Pull-up")

        #expect(vm.adhocSets.count == 1)
        #expect(vm.adhocSets[0].adhocExerciseName == "Pull-up")
    }

    // MARK: - Complete / abandon

    @Test("completeWorkout returns true on success")
    func completeReturnsTrue() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())
        // Path-keyed stub so we don't have to construct an exact body match.
        client.handlers["PATCH /api/workouts/ws1/complete"] = { _ in
            try JSONCoding.encoder.encode(CompleteWorkoutResponseDTO(
                session: WorkoutSessionDTO(
                    id: "ws1", userId: "u1", userProgramId: "up1",
                    weekNumber: 1, dayNumber: 1, status: .completed,
                    startedAt: .now, completedAt: .now, notes: nil
                ),
                userProgram: UserProgramDTO(
                    id: "up1", userId: "u1", programId: "p1", isActive: true,
                    currentWeek: 1, currentDay: 2, startedAt: .now
                ),
                programCompleted: false
            ))
        }

        let vm = makeViewModel(client: client)
        await vm.load()
        let ok = await vm.completeWorkout()
        #expect(ok == true)
    }

    @Test("abandonWorkout clears session/day and returns true")
    func abandonClears() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())
        client.stub(.abandonWorkout(id: "ws1"), response: ["deleted": true])

        let vm = makeViewModel(client: client)
        await vm.load()
        #expect(vm.session != nil)
        let ok = await vm.abandonWorkout()

        #expect(ok == true)
        #expect(vm.session == nil)
        #expect(vm.day == nil)
    }

    // MARK: - Mark complete

    @Test("toggleMarkedComplete flips the per-exercise marked-complete flag")
    func toggleMarkedComplete() async throws {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())

        let vm = makeViewModel(client: client)
        await vm.load()

        #expect(vm.isMarkedComplete(programExerciseId: "pe1") == false)
        vm.toggleMarkedComplete(programExerciseId: "pe1")
        #expect(vm.isMarkedComplete(programExerciseId: "pe1") == true)
        vm.toggleMarkedComplete(programExerciseId: "pe1")
        #expect(vm.isMarkedComplete(programExerciseId: "pe1") == false)
    }

    @Test("marked-complete flag persists across a reload via the store")
    func markedCompletePersists() async {
        let store = makeIsolatedStore()
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())

        // First VM marks pe1 complete, persisting to the shared store.
        let vm1 = makeViewModel(client: client, store: store)
        await vm1.load()
        vm1.toggleMarkedComplete(programExerciseId: "pe1")

        // A fresh VM backed by the same store should reload the flag on load().
        let vm2 = makeViewModel(client: client, store: store)
        await vm2.load()
        #expect(vm2.isMarkedComplete(programExerciseId: "pe1") == true)
    }

    @Test("completing a workout clears its persisted marked-complete flags")
    func completeClearsMarkedComplete() async {
        let store = makeIsolatedStore()
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())
        client.handlers["PATCH /api/workouts/ws1/complete"] = { _ in
            try JSONCoding.encoder.encode(CompleteWorkoutResponseDTO(
                session: WorkoutSessionDTO(
                    id: "ws1", userId: "u1", userProgramId: "up1",
                    weekNumber: 1, dayNumber: 1, status: .completed,
                    startedAt: .now, completedAt: .now, notes: nil
                ),
                userProgram: UserProgramDTO(
                    id: "up1", userId: "u1", programId: "p1", isActive: true,
                    currentWeek: 1, currentDay: 2, startedAt: .now
                ),
                programCompleted: false
            ))
        }

        let vm = makeViewModel(client: client, store: store)
        await vm.load()
        vm.toggleMarkedComplete(programExerciseId: "pe1")
        #expect(store.load(sessionId: "ws1").isEmpty == false)

        _ = await vm.completeWorkout()
        #expect(store.load(sessionId: "ws1").isEmpty == true)
    }

    // MARK: - Most recent logged set ("Copy Previous Weight")

    @Test("mostRecentLoggedSet picks the latest by completedAt across template + extra")
    func mostRecentLoggedSet() async {
        let client = MockAPIClient()
        let early = Date(timeIntervalSince1970: 1_000)
        let late = Date(timeIntervalSince1970: 2_000)
        // Template set logged earlier; extra set logged later.
        let template = makeCompletedSet(id: "cs1", exerciseSetId: "es1", reps: 5, weight: 100, completedAt: early)
        let extra = makeCompletedSet(id: "cs2", programExerciseId: "pe1", reps: 8, weight: 120, completedAt: late)
        client.stub(.getActiveWorkout, response: makeActiveResponse(completedSets: [template, extra]))

        let vm = makeViewModel(client: client)
        await vm.load()

        let recent = vm.mostRecentLoggedSet(programExerciseId: "pe1", templateSetIds: ["es1", "es2"])
        #expect(recent?.id == "cs2")
        // Weight is what "Copy Previous Weight" pulls from this set.
        #expect(recent?.weight == 120)

        // Excluding the latest falls back to the next most recent.
        let prior = vm.mostRecentLoggedSet(
            programExerciseId: "pe1", templateSetIds: ["es1", "es2"], excludingCompletedSetId: "cs2"
        )
        #expect(prior?.id == "cs1")
    }

    @Test("mostRecentLoggedSet returns nil when nothing is logged for the exercise")
    func mostRecentLoggedSetEmpty() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())

        let vm = makeViewModel(client: client)
        await vm.load()

        #expect(vm.mostRecentLoggedSet(programExerciseId: "pe1", templateSetIds: ["es1", "es2"]) == nil)
    }

    // MARK: - Core workout

    @Test("addCoreExercise appends by catalog exercise and is idempotent")
    func addCoreExerciseIdempotent() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())

        let vm = makeViewModel(client: client)
        await vm.load()
        #expect(vm.coreSelectedExercises.isEmpty)

        let plank = makeExercise("ex1", name: "Plank")
        vm.addCoreExercise(plank)
        vm.addCoreExercise(plank)  // same id → no-op

        #expect(vm.coreSelectedExercises.map(\.id) == ["ex1"])
    }

    @Test("removeCoreExercise drops the exercise locally")
    func removeCoreExercise() async {
        let vm = makeViewModel()
        vm.addCoreExercise(makeExercise("ex1", name: "Plank"))
        vm.addCoreExercise(makeExercise("ex2", name: "Dead Bug"))

        vm.removeCoreExercise(makeExercise("ex1", name: "Plank"))

        #expect(vm.coreSelectedExercises.map(\.id) == ["ex2"])
    }

    @Test("removeCoreExercise(at:) drops only that entry of a repeated exercise")
    func removeRepeatedCoreExerciseByPosition() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())
        let plank = makeExercise("ex1", name: "Plank")
        let saved = makeCoreWorkout(exercises: [plank, makeExercise("ex2", name: "Dead Bug"), plank])
        client.stub(.copyCoreCircuit(sessionId: "ws1", body: CopyCoreCircuitBody(standaloneWorkoutId: "sw1")), response: saved)
        let vm = makeViewModel(client: client)
        await vm.load()
        await vm.applyCoreCircuit(makeCircuit())

        vm.removeCoreExercise(at: 2)

        #expect(vm.coreSelectedExercises.map(\.id) == ["ex1", "ex2"])
    }

    @Test("applyCoreCircuit PUTs the circuit id, then adopts + locks the copy")
    func applyCoreCircuitAdoptsCopy() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())
        var saved = makeCoreWorkout(
            timeSeconds: 45, restSeconds: 15,
            exercises: [makeExercise("ex1", name: "Plank"), makeExercise("ex2", name: "Dead Bug")]
        )
        saved.sourceStandaloneWorkout = CoreCircuitSourceDTO(id: "sw1", slug: "6-min-core-classic", name: "6-Min Core: Classic")
        client.stub(.copyCoreCircuit(sessionId: "ws1", body: CopyCoreCircuitBody(standaloneWorkoutId: "sw1")), response: saved)

        let vm = makeViewModel(client: client)
        await vm.load()
        let ok = await vm.applyCoreCircuit(makeCircuit())

        #expect(ok == true)
        #expect(vm.isCoreWorkoutLocked == true)
        #expect(vm.coreTimeSeconds == 45)
        #expect(vm.coreRestSeconds == 15)
        #expect(vm.coreSelectedExercises.map(\.id) == ["ex1", "ex2"])
        #expect(vm.coreSourceName == "6-Min Core: Classic")
        #expect(vm.session?.coreWorkout?.sourceStandaloneWorkout?.slug == "6-min-core-classic")

        // Unlocking to edit means the next save is hand-built: drop the title.
        vm.isCoreWorkoutLocked = false
        #expect(vm.coreSourceName == nil)
    }

    @Test("applyCoreCircuit surfaces a server error and leaves the plan unlocked")
    func applyCoreCircuitError() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())
        client.stubHTTPError(
            .copyCoreCircuit(sessionId: "ws1", body: CopyCoreCircuitBody(standaloneWorkoutId: "sw1")),
            status: 400, message: "Not an interval workout"
        )
        let vm = makeViewModel(client: client)
        await vm.load()

        let ok = await vm.applyCoreCircuit(makeCircuit())

        #expect(ok == false)
        #expect(vm.isCoreWorkoutLocked == false)
        #expect(vm.actionError != nil)
    }

    @Test("loadCoreCircuits keeps only interval workouts from the catalog")
    func loadCoreCircuitsFiltersIntervals() async {
        let client = MockAPIClient()
        client.stubJSON(.getCatalog(collection: "core-strength"), """
        [
          {"id":"sw1","slug":"6-min-core-classic","name":"6-Min Core: Classic","description":null,
           "category":"Core","order":3,"createdAt":"2026-12-03T10:00:00.000Z",
           "intervalTimeSeconds":45,"intervalRestSeconds":15,"_count":{"groups":1},
           "collection":{"slug":"core-strength","name":"Core Strength"}},
          {"id":"sw2","slug":"not-timed","name":"Not timed","description":null,
           "category":"Core","order":4,"createdAt":"2026-12-03T10:00:00.000Z",
           "intervalTimeSeconds":null,"intervalRestSeconds":null,"_count":{"groups":1},
           "collection":null}
        ]
        """)
        let vm = makeViewModel(client: client)

        await vm.loadCoreCircuits()

        #expect(vm.coreCircuits.map(\.id) == ["sw1"])
        #expect(vm.coreCircuits.first?.intervalTimeSeconds == 45)
        #expect(vm.coreCircuits.first?.displayName == "6-Min Core: Classic")
    }

    @Test("coreEstimatedSeconds computes exerciseCount × (time + rest)")
    func coreEstimate() {
        let vm = makeViewModel()
        vm.addCoreExercise(makeExercise("ex1", name: "Plank"))
        vm.addCoreExercise(makeExercise("ex2", name: "Dead Bug"))
        vm.addCoreExercise(makeExercise("ex3", name: "Cable Crunch"))  // 3 → 3 sets
        vm.coreSetupTimeText = "45"
        vm.coreSetupRestText = "15"
        #expect(vm.coreEstimatedSeconds == 180)  // 3 * (45 + 15)
    }

    @Test("coreEstimatedSeconds needs an exercise and a positive time/rest total")
    func coreEstimateEdges() {
        let vm = makeViewModel()
        vm.coreSetupTimeText = "45"
        vm.coreSetupRestText = "15"
        #expect(vm.coreEstimatedSeconds == nil)   // no exercises yet

        vm.addCoreExercise(makeExercise("ex1", name: "Plank"))
        #expect(vm.coreEstimatedSeconds == 60)    // 1 * (45 + 15)

        vm.coreSetupTimeText = ""                  // blank time/rest → total 0 → nil
        vm.coreSetupRestText = ""
        #expect(vm.coreEstimatedSeconds == nil)
    }

    @Test("load restores a saved core circuit into Setup + selected list, locked")
    func loadRestoresCoreWorkout() async {
        let client = MockAPIClient()
        let cw = makeCoreWorkout(
            timeSeconds: 40, restSeconds: 20,
            exercises: [makeExercise("ex1", name: "Plank"), makeExercise("ex2", name: "Dead Bug")]
        )
        client.stub(.getActiveWorkout, response: makeActiveResponse(coreWorkout: cw))

        let vm = makeViewModel(client: client)
        await vm.load()

        #expect(vm.coreSelectedExercises.map(\.id) == ["ex1", "ex2"])
        #expect(vm.coreSetupTimeText == "40")
        #expect(vm.coreSetupRestText == "20")
        #expect(vm.isCoreWorkoutLocked == true)
        #expect(vm.coreEstimatedSeconds == 120)  // 2 * (40 + 20)
    }

    @Test("saveCoreWorkout PUTs the circuit, then adopts + locks it")
    func saveCoreWorkoutPersistsAndLocks() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())
        let saved = makeCoreWorkout(
            timeSeconds: 45, restSeconds: 15,
            exercises: [makeExercise("ex1", name: "Plank")]
        )
        // Path-keyed: PUT /api/workouts/ws1/core-workout (body not matched).
        client.stub(.saveCoreWorkout(sessionId: "ws1", body: SaveCoreWorkoutBody(timeSeconds: 45, restSeconds: 15, exerciseIds: ["ex1"])), response: saved)

        let vm = makeViewModel(client: client)
        await vm.load()
        vm.addCoreExercise(makeExercise("ex1", name: "Plank"))
        vm.coreSetupTimeText = "45"
        vm.coreSetupRestText = "15"

        let ok = await vm.saveCoreWorkout()

        #expect(ok == true)
        #expect(vm.isCoreWorkoutLocked == true)
        #expect(vm.coreWorkout?.id == "cw1")
        #expect(vm.session?.coreWorkout?.id == "cw1")  // mirrored onto the session
    }

    @Test("saveCoreWorkout refuses an empty circuit without hitting the network")
    func saveCoreWorkoutRequiresExerciseAndTime() async {
        let client = MockAPIClient()
        client.stub(.getActiveWorkout, response: makeActiveResponse())

        let vm = makeViewModel(client: client)
        await vm.load()
        // No exercises / no time → guard fails; no stub needed for the PUT.
        let ok = await vm.saveCoreWorkout()

        #expect(ok == false)
        #expect(vm.isCoreWorkoutLocked == false)
        #expect(vm.actionError != nil)
    }
}
