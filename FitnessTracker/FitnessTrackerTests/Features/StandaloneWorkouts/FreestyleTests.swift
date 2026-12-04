import Foundation
import Testing
@testable import FitnessTracker

@Suite("Freestyle sessions")
@MainActor
struct FreestyleTests {
    // MARK: - Fixtures

    private func makeSession(id: String = "ss1") -> StandaloneWorkoutSessionDTO {
        StandaloneWorkoutSessionDTO(
            id: id, userId: "u1", standaloneWorkoutId: "sw1",
            status: .inProgress, startedAt: .now, completedAt: nil, notes: nil
        )
    }

    private func makeListItem(id: String, isDraft: Bool?) -> StandaloneSessionListItemDTO {
        StandaloneSessionListItemDTO(
            id: id, userId: "u1", standaloneWorkoutId: "sw-\(id)",
            status: .inProgress, startedAt: .now, completedAt: nil, notes: nil,
            count: StandaloneSessionListItemDTO.Count(completedSets: 0),
            standaloneWorkout: StandaloneSessionListItemDTO.WorkoutRef(
                id: "sw-\(id)", category: nil, order: nil, name: "Freestyle · Dec 3, 2026",
                isDraft: isDraft
            )
        )
    }

    /// A draft workout with one exercise per group, `setCounts[n]` sets each.
    private func makeDetail(
        setCounts: [Int],
        completedSets: [StandaloneCompletedSetDTO] = []
    ) -> StandaloneSessionDetailResponseDTO {
        let groups = setCounts.enumerated().map { index, count in
            let exerciseId = "swe\(index + 1)"
            return StandaloneWorkoutGroupDTO(
                id: "g\(index + 1)", standaloneWorkoutId: "sw1", order: index + 1,
                type: .standard, label: nil, restSeconds: nil,
                exercises: [StandaloneWorkoutExerciseDTO(
                    id: exerciseId, groupId: "g\(index + 1)", exerciseId: "ex\(index + 1)", order: 1,
                    exercise: ExerciseDTO(id: "ex\(index + 1)", name: "Exercise \(index + 1)", description: nil),
                    sets: (1...count).map { n in
                        StandaloneWorkoutSetDTO(
                            id: "\(exerciseId)-s\(n)", standaloneWorkoutExerciseId: exerciseId, setNumber: n,
                            reps: nil, weight: nil, rpe: nil, notes: nil, effortTarget: nil
                        )
                    }
                )]
            )
        }
        return StandaloneSessionDetailResponseDTO(
            session: StandaloneSessionDetailResponseDTO.SessionWithSets(
                id: "ss1", userId: "u1", standaloneWorkoutId: "sw1",
                status: .inProgress, startedAt: .now, completedAt: nil, notes: nil,
                completedSets: completedSets
            ),
            workout: StandaloneWorkoutDetailDTO(
                id: "sw1", category: nil, order: nil, name: "Freestyle · Dec 3, 2026",
                description: nil, createdAt: .now, groups: groups,
                origin: .user, isDraft: true
            )
        )
    }

    private func stubNoProgramWorkout(_ client: MockAPIClient) {
        client.handlers["GET /api/workouts/active"] = { _ in
            throw APIError.httpError(statusCode: 404, message: nil, data: Data())
        }
    }

    private func makeSessionManager() -> SessionManager {
        SessionManager(keychain: KeychainService(), tokenStore: TokenStore())
    }

    private func makeStore() -> MarkedCompleteStore {
        MarkedCompleteStore(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!)
    }

    private func makeStartViewModel(client: MockAPIClient) -> FreestyleStartViewModel {
        FreestyleStartViewModel(
            repository: StandaloneWorkoutRepository(apiClient: client),
            workoutRepository: WorkoutRepository(apiClient: client),
            sessionManager: makeSessionManager(),
            markedCompleteStore: makeStore()
        )
    }

    private func makeLiveViewModel(client: MockAPIClient) -> StandaloneLiveWorkoutViewModel {
        StandaloneLiveWorkoutViewModel(
            sessionId: "ss1",
            repository: StandaloneWorkoutRepository(apiClient: client),
            sessionManager: makeSessionManager(),
            markedCompleteStore: makeStore()
        )
    }

    /// The body of the last PATCH /complete sent.
    private func lastCompleteBody(_ client: MockAPIClient) -> CompleteStandaloneSessionBody?? {
        for endpoint in client.sentEndpoints.reversed() {
            if case .completeStandaloneSession(_, let body) = endpoint { return .some(body) }
        }
        return .none
    }

    // MARK: - Repository

    @Test("startFreestyleSession returns the new session's id")
    func startReturnsId() async throws {
        let client = MockAPIClient()
        client.stub(.startFreestyleSession(StartFreestyleSessionBody()), response: makeDetail(setCounts: [1]))
        let repo = StandaloneWorkoutRepository(apiClient: client)

        let id = try await repo.startFreestyleSession()

        #expect(id == "ss1")
    }

    @Test("a 409 on start resolves to the in-progress session from data.sessionId")
    func startConflictResumes() async throws {
        let client = MockAPIClient()
        client.stubHTTPError(
            .startFreestyleSession(StartFreestyleSessionBody()), status: 409,
            body: #"{"statusMessage":"A freestyle session is already in progress","data":{"sessionId":"ss-existing"}}"#
        )
        let repo = StandaloneWorkoutRepository(apiClient: client)

        let id = try await repo.startFreestyleSession()

        #expect(id == "ss-existing")
    }

    @Test("a 409 on start without a session id still throws")
    func startConflictWithoutIdThrows() async {
        let client = MockAPIClient()
        client.stubHTTPError(.startFreestyleSession(StartFreestyleSessionBody()), status: 409, body: "{}")
        let repo = StandaloneWorkoutRepository(apiClient: client)

        await #expect(throws: APIError.self) { _ = try await repo.startFreestyleSession() }
    }

    @Test("completeSession with no arguments sends no body")
    func completeSendsNoBody() async throws {
        let client = MockAPIClient()
        client.stub(.completeStandaloneSession(id: "ss1", body: nil), response: StandaloneSessionResponseDTO(session: makeSession()))
        let repo = StandaloneWorkoutRepository(apiClient: client)

        try await repo.completeSession(id: "ss1")

        #expect(lastCompleteBody(client) == .some(nil))
    }

    @Test("finishFreestyle sends keep and name")
    func finishSendsKeepAndName() async throws {
        let client = MockAPIClient()
        client.stub(.completeStandaloneSession(id: "ss1", body: nil), response: StandaloneSessionResponseDTO(session: makeSession()))
        let repo = StandaloneWorkoutRepository(apiClient: client)

        try await repo.finishFreestyle(sessionId: "ss1", keep: true, name: "Hotel gym")

        #expect(lastCompleteBody(client) == .some(CompleteStandaloneSessionBody(keep: true, name: "Hotel gym")))
    }

    // MARK: - Start (My Workouts button)

    @Test("start posts a freestyle session when nothing is in progress")
    func startClean() async {
        let client = MockAPIClient()
        stubNoProgramWorkout(client)
        client.stub(.getActiveStandaloneSessions, response: StandaloneSessionListResponseDTO(sessions: []))
        client.stub(.startFreestyleSession(StartFreestyleSessionBody()), response: makeDetail(setCounts: [1]))
        let vm = makeStartViewModel(client: client)

        let id = await vm.start()

        #expect(id == "ss1")
        #expect(vm.blocker == nil)
    }

    @Test("start resumes an in-progress freestyle session instead of starting another")
    func startResumesDraft() async {
        let client = MockAPIClient()
        stubNoProgramWorkout(client)
        client.stub(.getActiveStandaloneSessions, response: StandaloneSessionListResponseDTO(sessions: [
            makeListItem(id: "ss-draft", isDraft: true)
        ]))
        let vm = makeStartViewModel(client: client)

        let id = await vm.start()

        #expect(id == "ss-draft")
        #expect(client.callCount(for: .startFreestyleSession(StartFreestyleSessionBody())) == 0)
    }

    @Test("start is blocked by another in-progress standalone workout")
    func startBlockedByStandalone() async {
        let client = MockAPIClient()
        stubNoProgramWorkout(client)
        client.stub(.getActiveStandaloneSessions, response: StandaloneSessionListResponseDTO(sessions: [
            makeListItem(id: "ss-fixed", isDraft: nil)
        ]))
        let vm = makeStartViewModel(client: client)

        let id = await vm.start()

        #expect(id == nil)
        guard case .standalone(let session)? = vm.blocker else {
            Issue.record("expected a standalone blocker")
            return
        }
        #expect(session.id == "ss-fixed")
    }

    @Test("completing a freestyle blocker sends keep: false")
    func blockerCompletesDraftWithoutKeeping() async throws {
        let client = MockAPIClient()
        client.stub(.completeStandaloneSession(id: "ss-draft", body: nil), response: StandaloneSessionResponseDTO(session: makeSession(id: "ss-draft")))
        let blocker = StandaloneWorkoutDetailViewModel.Blocker.standalone(makeListItem(id: "ss-draft", isDraft: true))

        try await blocker.resolve(
            discard: false,
            repository: StandaloneWorkoutRepository(apiClient: client),
            workoutRepository: WorkoutRepository(apiClient: client),
            markedCompleteStore: makeStore()
        )

        #expect(lastCompleteBody(client) == .some(CompleteStandaloneSessionBody(keep: false)))
    }

    // MARK: - Live building

    @Test("a draft workout puts the live screen in freestyle mode")
    func loadDraftIsFreestyle() async {
        let client = MockAPIClient()
        client.stub(.getStandaloneSession(id: "ss1"), response: makeDetail(setCounts: [1]))
        let vm = makeLiveViewModel(client: client)

        await vm.load()

        #expect(vm.isFreestyle)
        #expect(!vm.hasLoggedSets)
    }

    @Test("adding an exercise redraws from the response")
    func addExerciseApplies() async {
        let client = MockAPIClient()
        client.stub(.getStandaloneSession(id: "ss1"), response: makeDetail(setCounts: [3]))
        let added = AddFreestyleExerciseBody(exerciseId: "ex2", setCount: StandaloneLiveWorkoutViewModel.freestyleStartingSetCount)
        client.stub(.addFreestyleExercise(sessionId: "ss1", body: added), response: makeDetail(setCounts: [3, 3]))
        let vm = makeLiveViewModel(client: client)
        await vm.load()

        await vm.addFreestyleExercise(exerciseId: "ex2")

        #expect(vm.workout?.groups.count == 2)
        #expect(vm.totalTemplateSets == 6)
        #expect(vm.actionError == nil)
        let sent = client.sentEndpoints.compactMap { endpoint -> AddFreestyleExerciseBody? in
            if case .addFreestyleExercise(_, let body) = endpoint { return body }
            return nil
        }
        #expect(sent == [added])
    }

    @Test("a 409 while building surfaces the server's reason")
    func addSetConflict() async {
        let client = MockAPIClient()
        client.stub(.getStandaloneSession(id: "ss1"), response: makeDetail(setCounts: [20]))
        client.stubHTTPError(
            .addFreestyleSet(sessionId: "ss1", exerciseId: "swe1"), status: 409,
            message: "An exercise can have at most 20 sets"
        )
        let vm = makeLiveViewModel(client: client)
        await vm.load()

        await vm.addFreestyleSet(exerciseId: "swe1")

        #expect(vm.actionError != nil)
        #expect(vm.totalTemplateSets == 20)
    }

    @Test("removing an exercise redraws without it")
    func removeExerciseApplies() async {
        let client = MockAPIClient()
        client.stub(.getStandaloneSession(id: "ss1"), response: makeDetail(setCounts: [2, 2]))
        client.stub(.removeFreestyleExercise(sessionId: "ss1", exerciseId: "swe2"), response: makeDetail(setCounts: [2]))
        let vm = makeLiveViewModel(client: client)
        await vm.load()

        await vm.removeFreestyleExercise(exerciseId: "swe2")

        #expect(vm.workout?.groups.count == 1)
    }

    @Test("a failed removal keeps the exercise's completed mark")
    func failedRemovalKeepsMark() async {
        let client = MockAPIClient()
        client.stub(.getStandaloneSession(id: "ss1"), response: makeDetail(setCounts: [2]))
        client.stubHTTPError(.removeFreestyleExercise(sessionId: "ss1", exerciseId: "swe1"), status: 500)
        let vm = makeLiveViewModel(client: client)
        await vm.load()
        vm.toggleMarkedComplete(exerciseId: "swe1")

        await vm.removeFreestyleExercise(exerciseId: "swe1")

        #expect(vm.isMarkedComplete(exerciseId: "swe1"))
        #expect(vm.actionError != nil)
    }

    @Test("the freestyle share summary uses the name being saved")
    func summaryUsesChosenName() async {
        let client = MockAPIClient()
        client.stub(.getStandaloneSession(id: "ss1"), response: makeDetail(setCounts: [1]))
        let vm = makeLiveViewModel(client: client)
        await vm.load()

        #expect(vm.freestyleCompletionSummary(name: "  Hotel gym ")?.title == "Hotel gym")
        #expect(vm.freestyleCompletionSummary(name: "   ")?.title == "Freestyle · Dec 3, 2026")
    }

    @Test("a set logged while an edit is in flight survives the edit's older snapshot")
    func setLoggedDuringEditSurvives() async {
        let client = MockAPIClient()
        client.stub(.getStandaloneSession(id: "ss1"), response: makeDetail(setCounts: [1]))
        let addSet = APIEndpoint.addFreestyleSet(sessionId: "ss1", exerciseId: "swe1")
        // The edit's snapshot is taken before the set below is logged.
        client.stub(addSet, response: makeDetail(setCounts: [2]))
        client.stub(
            .recordStandaloneSet(sessionId: "ss1", body: .prescribed(standaloneWorkoutSetId: "swe1-s1", reps: 10, weight: 45, rpe: nil, notes: nil)),
            response: StandaloneCompletedSetDTO(
                id: "cs1", standaloneWorkoutSessionId: "ss1", standaloneWorkoutSetId: "swe1-s1",
                adhocExerciseName: nil, reps: 10, weight: 45, rpe: nil, notes: nil, completedAt: .now
            )
        )
        let vm = makeLiveViewModel(client: client)
        await vm.load()

        client.holdNextResponse(for: addSet)
        let edit = Task { await vm.addFreestyleSet(exerciseId: "swe1") }
        for _ in 0..<200 where !client.isHolding(addSet) { await Task.yield() }
        #expect(client.isHolding(addSet))

        #expect(await vm.logSet(templateSetId: "swe1-s1", reps: 10, weight: 45, rpe: nil, notes: nil))
        client.release(addSet)
        await edit.value

        #expect(vm.totalTemplateSets == 2)
        #expect(vm.completedSet(forTemplateSetId: "swe1-s1")?.id == "cs1")
    }

    @Test("finishing is refused while an edit is in flight")
    func finishRefusedDuringEdit() async {
        let client = MockAPIClient()
        client.stub(.getStandaloneSession(id: "ss1"), response: makeDetail(setCounts: [1]))
        let addSet = APIEndpoint.addFreestyleSet(sessionId: "ss1", exerciseId: "swe1")
        client.stub(addSet, response: makeDetail(setCounts: [2]))
        client.stub(.completeStandaloneSession(id: "ss1", body: nil), response: StandaloneSessionResponseDTO(session: makeSession()))
        let vm = makeLiveViewModel(client: client)
        await vm.load()

        client.holdNextResponse(for: addSet)
        let edit = Task { await vm.addFreestyleSet(exerciseId: "swe1") }
        for _ in 0..<200 where !client.isHolding(addSet) { await Task.yield() }

        #expect(await vm.finishFreestyle(keep: true, name: nil) == false)
        #expect(client.callCount(for: .completeStandaloneSession(id: "ss1", body: nil)) == 0)

        client.release(addSet)
        await edit.value
    }

    @Test("a log that lands after its exercise was removed isn't kept")
    func lateLogForRemovedSetIsDropped() async {
        let client = MockAPIClient()
        client.stub(.getStandaloneSession(id: "ss1"), response: makeDetail(setCounts: [1, 1]))
        let record = APIEndpoint.recordStandaloneSet(
            sessionId: "ss1",
            body: .prescribed(standaloneWorkoutSetId: "swe2-s1", reps: 10, weight: 45, rpe: nil, notes: nil)
        )
        client.stub(record, response: StandaloneCompletedSetDTO(
            id: "cs1", standaloneWorkoutSessionId: "ss1", standaloneWorkoutSetId: "swe2-s1",
            adhocExerciseName: nil, reps: 10, weight: 45, rpe: nil, notes: nil, completedAt: .now
        ))
        client.stub(.removeFreestyleExercise(sessionId: "ss1", exerciseId: "swe2"), response: makeDetail(setCounts: [1]))
        let vm = makeLiveViewModel(client: client)
        await vm.load()

        // The log is in flight when the exercise is removed.
        client.holdNextResponse(for: record)
        let log = Task { await vm.logSet(templateSetId: "swe2-s1", reps: 10, weight: 45, rpe: nil, notes: nil) }
        for _ in 0..<200 where !client.isHolding(record) { await Task.yield() }
        #expect(client.isHolding(record))

        await vm.removeFreestyleExercise(exerciseId: "swe2")
        client.release(record)
        _ = await log.value

        #expect(vm.completedSet(forTemplateSetId: "swe2-s1") == nil)
        #expect(!vm.hasLoggedSets)
    }

    @Test("edits are refused while a finish is in flight")
    func editRefusedDuringFinish() async {
        let client = MockAPIClient()
        client.stub(.getStandaloneSession(id: "ss1"), response: makeDetail(setCounts: [1]))
        let addSet = APIEndpoint.addFreestyleSet(sessionId: "ss1", exerciseId: "swe1")
        client.stub(addSet, response: makeDetail(setCounts: [2]))
        let complete = APIEndpoint.completeStandaloneSession(id: "ss1", body: nil)
        client.stub(complete, response: StandaloneSessionResponseDTO(session: makeSession()))
        let vm = makeLiveViewModel(client: client)
        await vm.load()

        client.holdNextResponse(for: complete)
        let finish = Task { await vm.finishFreestyle(keep: true, name: nil) }
        for _ in 0..<200 where !client.isHolding(complete) { await Task.yield() }
        #expect(client.isHolding(complete))

        await vm.addFreestyleSet(exerciseId: "swe1")
        #expect(client.callCount(for: addSet) == 0)

        client.release(complete)
        #expect(await finish.value)
    }

    @Test("editing comes back after a finish fails")
    func editAllowedAfterFailedFinish() async {
        let client = MockAPIClient()
        client.stub(.getStandaloneSession(id: "ss1"), response: makeDetail(setCounts: [1]))
        let addSet = APIEndpoint.addFreestyleSet(sessionId: "ss1", exerciseId: "swe1")
        client.stub(addSet, response: makeDetail(setCounts: [2]))
        client.stubHTTPError(.completeStandaloneSession(id: "ss1", body: nil), status: 500)
        let vm = makeLiveViewModel(client: client)
        await vm.load()

        #expect(await vm.finishFreestyle(keep: true, name: nil) == false)
        await vm.addFreestyleSet(exerciseId: "swe1")

        #expect(client.callCount(for: addSet) == 1)
        #expect(vm.totalTemplateSets == 2)
    }

    @Test("a load that started before an edit landed fetches again instead of rolling it back")
    func staleLoadRefetches() async {
        let client = MockAPIClient()
        let get = APIEndpoint.getStandaloneSession(id: "ss1")
        client.stub(get, response: makeDetail(setCounts: [1]))
        let addSet = APIEndpoint.addFreestyleSet(sessionId: "ss1", exerciseId: "swe1")
        client.stub(addSet, response: makeDetail(setCounts: [2]))
        let vm = makeLiveViewModel(client: client)
        await vm.load()

        // A reload is out (its snapshot has 1 set) when the edit lands.
        client.holdNextResponse(for: get)
        let reload = Task { await vm.load() }
        for _ in 0..<200 where !client.isHolding(get) { await Task.yield() }
        #expect(client.isHolding(get))

        await vm.addFreestyleSet(exerciseId: "swe1")
        client.stub(get, response: makeDetail(setCounts: [2]))
        client.release(get)
        await reload.value

        #expect(vm.totalTemplateSets == 2)
        #expect(client.callCount(for: get) == 3)
    }

    @Test("finishFreestyle trims the name and drops a blank one")
    func finishTrimsName() async {
        let client = MockAPIClient()
        client.stub(.completeStandaloneSession(id: "ss1", body: nil), response: StandaloneSessionResponseDTO(session: makeSession()))
        let vm = makeLiveViewModel(client: client)

        #expect(await vm.finishFreestyle(keep: true, name: "  Hotel gym  "))
        #expect(lastCompleteBody(client) == .some(CompleteStandaloneSessionBody(keep: true, name: "Hotel gym")))

        #expect(await vm.finishFreestyle(keep: false, name: "   "))
        #expect(lastCompleteBody(client) == .some(CompleteStandaloneSessionBody(keep: false)))
    }
}
