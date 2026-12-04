import Foundation

/// Thumbs up / thumbs down. Uppercase on the wire.
nonisolated enum WorkoutRatingValue: String, Codable, Sendable, CaseIterable {
    case liked = "LIKED"
    case disliked = "DISLIKED"
}

/// The owner's private rating of one finished session (server contract:
/// `docs/API_CONTRACT_WORKOUT_RATINGS.md`). Ratings never appear in posts,
/// the feed, notifications or profiles (ADR 001), only in the owner's own
/// session and history reads, as `session.rating` (null when unrated).
nonisolated struct WorkoutRatingDTO: Codable, Sendable, Equatable {
    let value: WorkoutRatingValue
    /// Trimmed, 1–500 code points, or nil.
    let comment: String?
    let updatedAt: Date
}

/// `PUT …/rating` returns `{ rating }`; `DELETE …/rating` returns `{ rating: null }`.
nonisolated struct WorkoutRatingResponseDTO: Codable, Sendable, Equatable {
    let rating: WorkoutRatingDTO?
}
