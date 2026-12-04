import Foundation

/// Which session a rating belongs to. A rating is per session, not per
/// workout: redoing a workout gives a new session and a separate rating.
nonisolated enum RatedSession: Equatable, Sendable {
    case program(sessionId: String)
    case standalone(sessionId: String)
}

/// Wraps `PUT` / `DELETE …/rating` for both session kinds.
@MainActor
final class WorkoutRatingRepository {
    private let apiClient: any APIClientProtocol

    init(apiClient: any APIClientProtocol) {
        self.apiClient = apiClient
    }

    /// Creates or replaces the rating (both fields). 409 unless the session is COMPLETED.
    func rate(_ session: RatedSession, value: WorkoutRatingValue, comment: String?) async throws -> WorkoutRatingDTO? {
        let body = WorkoutRatingBody(value: value, comment: comment)
        let endpoint: APIEndpoint = switch session {
        case .program(let id): .rateWorkout(sessionId: id, body: body)
        case .standalone(let id): .rateStandaloneSession(sessionId: id, body: body)
        }
        let response: WorkoutRatingResponseDTO = try await apiClient.send(endpoint)
        return response.rating
    }

    /// Idempotent: clearing an unrated session also succeeds. Works in any status.
    func clear(_ session: RatedSession) async throws {
        let endpoint: APIEndpoint = switch session {
        case .program(let id): .clearWorkoutRating(sessionId: id)
        case .standalone(let id): .clearStandaloneSessionRating(sessionId: id)
        }
        try await apiClient.send(endpoint)
    }
}

extension WorkoutRepository {
    var ratingRepository: WorkoutRatingRepository { WorkoutRatingRepository(apiClient: apiClient) }
}

extension StandaloneWorkoutRepository {
    var ratingRepository: WorkoutRatingRepository { WorkoutRatingRepository(apiClient: apiClient) }
}
