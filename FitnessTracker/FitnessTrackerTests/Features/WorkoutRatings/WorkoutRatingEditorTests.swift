import Foundation
import Testing
@testable import FitnessTracker

@Suite("Workout ratings")
@MainActor
struct WorkoutRatingEditorTests {
    private let client = MockAPIClient()

    private func makeEditor(
        _ session: RatedSession = .program(sessionId: "ws-1"),
        rating: WorkoutRatingDTO? = nil,
        onUnauthorized: @escaping @MainActor () async -> Void = {}
    ) -> WorkoutRatingEditor {
        WorkoutRatingEditor(
            session: session,
            rating: rating,
            repository: WorkoutRatingRepository(apiClient: client),
            onUnauthorized: onUnauthorized
        )
    }

    nonisolated private static let putProgram = APIEndpoint.rateWorkout(sessionId: "ws-1", body: .init(value: .liked, comment: nil))
    nonisolated private static let deleteProgram = APIEndpoint.clearWorkoutRating(sessionId: "ws-1")

    /// Echoes the PUT body back as the saved rating, like the server.
    private func stubEchoingPut(_ endpoint: APIEndpoint = putProgram) {
        client.handlers[MockAPIClient.key(for: endpoint)] = { sent in
            let body: WorkoutRatingBody
            switch sent {
            case .rateWorkout(_, let b), .rateStandaloneSession(_, let b): body = b
            default: throw APIError.missingHandler(path: "unexpected")
            }
            return try JSONCoding.encoder.encode(WorkoutRatingResponseDTO(rating: WorkoutRatingDTO(
                value: body.value, comment: body.comment, updatedAt: .now
            )))
        }
    }

    private var putBodies: [WorkoutRatingBody] {
        client.sentEndpoints.compactMap {
            switch $0 {
            case .rateWorkout(_, let b), .rateStandaloneSession(_, let b): b
            default: nil
            }
        }
    }

    // MARK: - Wire

    @Test("endpoints hit the per-kind rating paths with PUT and DELETE")
    func endpoints() {
        let body = WorkoutRatingBody(value: .liked, comment: nil)
        #expect(APIEndpoint.rateWorkout(sessionId: "a", body: body).path == "/api/workouts/a/rating")
        #expect(APIEndpoint.rateWorkout(sessionId: "a", body: body).method == .put)
        #expect(APIEndpoint.clearWorkoutRating(sessionId: "a").method == .delete)
        #expect(APIEndpoint.rateStandaloneSession(sessionId: "b", body: body).path == "/api/standalone-workout-sessions/b/rating")
        #expect(APIEndpoint.clearStandaloneSessionRating(sessionId: "b").path == "/api/standalone-workout-sessions/b/rating")
        #expect(APIEndpoint.clearStandaloneSessionRating(sessionId: "b").method == .delete)
    }

    @Test("body encodes uppercase value and the comment")
    func bodyEncoding() throws {
        let json = try #require(String(
            data: JSONCoding.encoder.encode(WorkoutRatingBody(value: .disliked, comment: "Too long")),
            encoding: .utf8
        ))
        #expect(json.contains(#""value":"DISLIKED""#))
        #expect(json.contains(#""comment":"Too long""#))
    }

    @Test("session reads decode rating, and tolerate it missing")
    func decodeSessionRating() throws {
        let base = #""id":"s1","userId":"u","standaloneWorkoutId":"w","status":"COMPLETED","startedAt":"2026-12-03T17:00:00.000Z","completedAt":"2026-12-03T18:00:00.000Z","notes":null,"completedSets":[]"#
        let rated = try JSONCoding.decoder.decode(
            StandaloneSessionDetailResponseDTO.SessionWithSets.self,
            from: Data("{\(base),\"rating\":{\"value\":\"LIKED\",\"comment\":\"Loved the finisher\",\"updatedAt\":\"2026-12-03T18:04:11.000Z\"}}".utf8)
        )
        #expect(rated.rating?.value == .liked)
        #expect(rated.rating?.comment == "Loved the finisher")

        let unrated = try JSONCoding.decoder.decode(
            StandaloneSessionDetailResponseDTO.SessionWithSets.self,
            from: Data("{\(base),\"rating\":null}".utf8)
        )
        #expect(unrated.rating == nil)

        let olderServer = try JSONCoding.decoder.decode(
            StandaloneSessionDetailResponseDTO.SessionWithSets.self,
            from: Data("{\(base)}".utf8)
        )
        #expect(olderServer.rating == nil)
    }

    // MARK: - Editing

    @Test("starts from the session's existing rating")
    func initialState() {
        let editor = makeEditor(rating: WorkoutRatingDTO(value: .disliked, comment: "Meh", updatedAt: .now))
        #expect(editor.value == .disliked)
        #expect(editor.comment == "Meh")
        #expect(!editor.hasUnsavedChanges)
    }

    @Test("tapping a thumb saves it right away with the trimmed comment")
    func toggleSaves() async {
        stubEchoingPut()
        let editor = makeEditor()
        editor.comment = "  Loved the finisher \n"
        editor.toggle(.liked)
        await editor.flush()

        #expect(putBodies == [WorkoutRatingBody(value: .liked, comment: "Loved the finisher")])
        #expect(editor.saved?.value == .liked)
        #expect(!editor.hasUnsavedChanges)
    }

    @Test("standalone sessions use the standalone route")
    func standaloneRoute() async {
        let put = APIEndpoint.rateStandaloneSession(sessionId: "ss-1", body: .init(value: .liked, comment: nil))
        stubEchoingPut(put)
        let editor = makeEditor(.standalone(sessionId: "ss-1"))
        editor.toggle(.disliked)
        await editor.flush()
        #expect(client.callCount(for: put) == 1)
        #expect(editor.saved?.value == .disliked)
    }

    @Test("tapping the picked thumb again clears the rating")
    func toggleOffClears() async {
        client.stubJSON(Self.deleteProgram, #"{"rating":null}"#)
        let editor = makeEditor(rating: WorkoutRatingDTO(value: .liked, comment: "Good", updatedAt: .now))
        editor.toggle(.liked)
        await editor.flush()

        #expect(client.callCount(for: Self.deleteProgram) == 1)
        #expect(editor.value == nil)
        #expect(editor.saved == nil)
    }

    @Test("an edited comment resends the value too, since PUT replaces")
    func commentResendsValue() async {
        stubEchoingPut()
        let editor = makeEditor(rating: WorkoutRatingDTO(value: .disliked, comment: nil, updatedAt: .now))
        editor.comment = "Too much volume"
        #expect(editor.hasUnsavedComment)
        await editor.flush()
        #expect(putBodies == [WorkoutRatingBody(value: .disliked, comment: "Too much volume")])
    }

    @Test("whitespace-only comment saves as no comment")
    func blankComment() async {
        stubEchoingPut()
        let editor = makeEditor(rating: WorkoutRatingDTO(value: .liked, comment: "Old", updatedAt: .now))
        editor.comment = "   "
        await editor.flush()
        #expect(putBodies == [WorkoutRatingBody(value: .liked, comment: nil)])
    }

    @Test("nothing is sent when nothing changed, or with no thumb picked")
    func noOpSaves() async {
        let rated = makeEditor(rating: WorkoutRatingDTO(value: .liked, comment: "Same", updatedAt: .now))
        rated.comment = " Same "
        await rated.flush()

        let unrated = makeEditor()
        unrated.comment = "No thumb yet"
        await unrated.flush()

        #expect(client.sentEndpoints.isEmpty)
    }

    @Test("comment over 500 code points isn't sent; an emoji counts as one")
    func commentLimit() async {
        stubEchoingPut()
        let editor = makeEditor()
        editor.comment = String(repeating: "💪", count: 500)
        #expect(editor.commentLength == 500)
        #expect(!editor.isCommentTooLong)

        editor.comment += "x"
        #expect(editor.isCommentTooLong)
        editor.toggle(.liked)
        await editor.flush()
        #expect(client.sentEndpoints.isEmpty)
    }

    @Test("limit counts scalars, not graphemes: e + combining acute is two")
    func commentLimitCombiningMarks() {
        let editor = makeEditor()
        let accented = "e\u{0301}"
        editor.comment = String(repeating: accented, count: 250)
        #expect(editor.comment.count == 250)
        #expect(editor.commentLength == 500)
        #expect(!editor.isCommentTooLong)

        editor.comment = String(repeating: accented, count: 251)
        #expect(editor.commentLength == 502)
        #expect(editor.isCommentTooLong)
    }

    @Test("clearing works even with an overlong draft comment")
    func clearWithOverlongComment() async {
        client.stubJSON(Self.deleteProgram, #"{"rating":null}"#)
        let editor = makeEditor(rating: WorkoutRatingDTO(value: .liked, comment: nil, updatedAt: .now))
        editor.comment = String(repeating: "x", count: 501)
        editor.toggle(.liked)
        await editor.flush()
        #expect(client.callCount(for: Self.deleteProgram) == 1)
        #expect(editor.saved == nil)
    }

    @Test("saves run in order, so the last tap is what's kept")
    func serialSaves() async {
        stubEchoingPut()
        client.holdNextResponse(for: Self.putProgram)
        let editor = makeEditor()

        editor.toggle(.liked)
        while !client.isHolding(Self.putProgram) { await Task.yield() }
        editor.toggle(.disliked)
        #expect(client.callCount(for: Self.putProgram) == 1)

        client.release(Self.putProgram)
        await editor.flush()

        #expect(putBodies.map(\.value) == [.liked, .disliked])
        #expect(editor.saved?.value == .disliked)
    }

    @Test("a failed save shows the error and can be retried")
    func failureAndRetry() async {
        client.stubHTTPError(Self.putProgram, status: 409, message: "Only a completed workout can be rated")
        let editor = makeEditor()
        editor.toggle(.liked)
        await editor.flush()
        #expect(editor.errorMessage == "Only a completed workout can be rated")
        #expect(editor.hasUnsavedChanges)

        stubEchoingPut()
        editor.save()
        await editor.flush()
        #expect(editor.errorMessage == nil)
        #expect(editor.saved?.value == .liked)
    }

    @Test("401 runs the forced sign-out instead of showing an error")
    func unauthorized() async {
        client.stubUnauthorized(method: .put, path: "/api/workouts/ws-1/rating")
        var signedOut = false
        let editor = makeEditor(onUnauthorized: { signedOut = true })
        editor.toggle(.liked)
        await editor.flush()
        #expect(signedOut)
        #expect(editor.errorMessage == nil)
    }
}
