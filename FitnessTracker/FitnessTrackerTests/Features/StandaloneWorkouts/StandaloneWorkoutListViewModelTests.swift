import Foundation
import Testing
@testable import FitnessTracker

@Suite("StandaloneWorkoutListViewModel")
@MainActor
struct StandaloneWorkoutListViewModelTests {
    // MARK: - Fixtures

    private static let strength = StandaloneCollectionRefDTO(slug: "strength-on-the-go", name: "Strength on the Go")
    private static let core = StandaloneCollectionRefDTO(slug: "core-strength", name: "Core Strength")

    private func makeSummary(
        id: String, category: String, order: Int, name: String? = nil,
        collection: StandaloneCollectionRefDTO? = nil
    ) -> StandaloneWorkoutSummaryDTO {
        StandaloneWorkoutSummaryDTO(
            id: id, category: category, order: order, name: name, description: nil,
            createdAt: .now, count: StandaloneWorkoutSummaryDTO.Count(groups: 3),
            collection: collection
        )
    }

    private func makeListItem(id: String, workoutId: String) -> StandaloneSessionListItemDTO {
        StandaloneSessionListItemDTO(
            id: id, userId: "u1", standaloneWorkoutId: workoutId,
            status: .inProgress, startedAt: .now, completedAt: nil, notes: nil,
            count: StandaloneSessionListItemDTO.Count(completedSets: 0),
            standaloneWorkout: StandaloneSessionListItemDTO.WorkoutRef(
                id: workoutId, category: "Arms Only", order: 1, name: nil
            )
        )
    }

    private func makeViewModel(client: MockAPIClient) -> StandaloneWorkoutListViewModel {
        StandaloneWorkoutListViewModel(
            repository: StandaloneWorkoutRepository(apiClient: client),
            sessionManager: SessionManager(keychain: KeychainService(), tokenStore: TokenStore())
        )
    }

    // MARK: - Tests

    @Test("groupedByCategory preserves the server's category and order sequence")
    func grouping() async throws {
        let client = MockAPIClient()
        client.stub(.getCatalog(collection: nil), response: [
            makeSummary(id: "a1", category: "Arms Only", order: 1),
            makeSummary(id: "a2", category: "Arms Only", order: 2),
            makeSummary(id: "d1", category: "DB Only", order: 1)
        ])
        client.stub(.getActiveStandaloneSessions, response: StandaloneSessionListResponseDTO(sessions: []))
        let vm = makeViewModel(client: client)

        await vm.load()

        let groups = vm.groupedByCategory
        #expect(groups.map(\.category) == ["Arms Only", "DB Only"])
        #expect(groups[0].workouts.map(\.id) == ["a1", "a2"])
        #expect(groups[1].workouts.map(\.id) == ["d1"])
    }

    @Test("activeSession(forWorkoutId:) matches sessions to catalog rows")
    func activeBadges() async throws {
        let client = MockAPIClient()
        client.stub(.getCatalog(collection: nil), response: [
            makeSummary(id: "a1", category: "Arms Only", order: 1),
            makeSummary(id: "a2", category: "Arms Only", order: 2)
        ])
        client.stub(
            .getActiveStandaloneSessions,
            response: StandaloneSessionListResponseDTO(sessions: [makeListItem(id: "ss1", workoutId: "a2")])
        )
        let vm = makeViewModel(client: client)

        await vm.load()

        #expect(vm.activeSession(forWorkoutId: "a1") == nil)
        #expect(vm.activeSession(forWorkoutId: "a2")?.id == "ss1")
    }

    @Test("a failed active-sessions fetch still shows the catalog")
    func activeFailureNonFatal() async throws {
        let client = MockAPIClient()
        client.stub(.getCatalog(collection: nil), response: [
            makeSummary(id: "a1", category: "Arms Only", order: 1)
        ])
        client.handlers["GET /api/standalone-workout-sessions/active"] = { _ in
            throw APIError.httpError(statusCode: 500, message: nil, data: Data())
        }
        let vm = makeViewModel(client: client)

        await vm.load()

        #expect(vm.workouts.count == 1)
        #expect(vm.loadError == nil)
        #expect(vm.activeSessions.isEmpty)
    }

    // MARK: - Collection filter

    private func loadMixedCatalog() async -> StandaloneWorkoutListViewModel {
        let client = MockAPIClient()
        client.stub(.getCatalog(collection: nil), response: [
            makeSummary(id: "a1", category: "Arms Only", order: 1, collection: Self.strength),
            makeSummary(id: "c1", category: "Core", order: 1, collection: Self.core),
            makeSummary(id: "c2", category: "Core", order: 2, collection: Self.core),
            makeSummary(id: "m1", category: "Mobility", order: 1, collection: nil)
        ])
        client.stub(.getActiveStandaloneSessions, response: StandaloneSessionListResponseDTO(sessions: []))
        let vm = makeViewModel(client: client)
        await vm.load()
        return vm
    }

    @Test("collections lists each collection once, in catalog order")
    func collectionsInOrder() async {
        let vm = await loadMixedCatalog()
        #expect(vm.collections == [Self.strength, Self.core])
    }

    @Test("no selection shows every workout, including those in no collection")
    func allCollections() async {
        let vm = await loadMixedCatalog()
        #expect(vm.groupedByCategory.map(\.category) == ["Arms Only", "Core", "Mobility"])
    }

    @Test("selecting a collection narrows the category groups to it")
    func filterByCollection() async {
        let vm = await loadMixedCatalog()

        vm.selectedCollection = Self.core

        #expect(vm.groupedByCategory.map(\.category) == ["Core"])
        #expect(vm.groupedByCategory.first?.workouts.map(\.id) == ["c1", "c2"])
    }

    @Test("a refresh keeps a renamed collection's filter, and drops a removed one")
    func filterSurvivesRename() async {
        let renamed = StandaloneCollectionRefDTO(slug: Self.core.slug, name: "Core Circuits")
        let client = MockAPIClient()
        client.stub(.getCatalog(collection: nil), response: [
            makeSummary(id: "c1", category: "Core", order: 1, collection: renamed),
            makeSummary(id: "m1", category: "Mobility", order: 1, collection: nil)
        ])
        client.stub(.getActiveStandaloneSessions, response: StandaloneSessionListResponseDTO(sessions: []))
        let vm = makeViewModel(client: client)
        vm.selectedCollection = Self.core

        await vm.load()

        #expect(vm.selectedCollection == renamed)
        #expect(vm.visibleWorkouts.map(\.id) == ["c1"])

        vm.selectedCollection = Self.strength
        await vm.load()

        #expect(vm.selectedCollection == nil)
    }

    @Test("a category split across collections is still one section")
    func categoryAcrossCollections() async {
        let client = MockAPIClient()
        client.stub(.getCatalog(collection: nil), response: [
            makeSummary(id: "s1", category: "Core", order: 1, collection: Self.strength),
            makeSummary(id: "a1", category: "Arms Only", order: 1, collection: Self.strength),
            makeSummary(id: "c1", category: "Core", order: 1, collection: Self.core)
        ])
        client.stub(.getActiveStandaloneSessions, response: StandaloneSessionListResponseDTO(sessions: []))
        let vm = makeViewModel(client: client)
        await vm.load()

        #expect(vm.groupedByCategory.map(\.category) == ["Core", "Arms Only"])
        #expect(vm.groupedByCategory[0].workouts.map(\.id) == ["s1", "c1"])
    }

    @Test("decodes a /api/catalog row with slug, collection and interval timing")
    func decodesCatalogRow() async {
        let client = MockAPIClient()
        client.stubJSON(.getCatalog(collection: nil), """
        [{"id":"sw1","slug":"6-min-core-classic","name":"6-Min Core: Classic","description":null,
          "category":"Core","order":3,"createdAt":"2026-12-03T10:00:00.000Z",
          "intervalTimeSeconds":45,"intervalRestSeconds":15,"_count":{"groups":1},
          "collection":{"slug":"core-strength","name":"Core Strength"}},
         {"id":"m1","slug":"mobility-flow-1","name":"Mobility Flow #1","description":null,
          "category":"Mobility Flow","order":1,"createdAt":"2026-12-03T10:00:00.000Z",
          "intervalTimeSeconds":null,"intervalRestSeconds":null,"_count":{"groups":3},
          "collection":null}]
        """)
        client.stub(.getActiveStandaloneSessions, response: StandaloneSessionListResponseDTO(sessions: []))
        let vm = makeViewModel(client: client)

        await vm.load()

        #expect(vm.loadError == nil)
        #expect(vm.workouts.first?.slug == "6-min-core-classic")
        #expect(vm.workouts.first?.collection == Self.core)
        #expect(vm.workouts.first?.isIntervalWorkout == true)
        #expect(vm.workouts.last?.collection == nil)
        #expect(vm.workouts.last?.isIntervalWorkout == false)
    }
}
