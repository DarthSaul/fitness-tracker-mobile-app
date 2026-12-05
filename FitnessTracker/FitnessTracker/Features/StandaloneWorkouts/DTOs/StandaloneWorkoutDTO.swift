import Foundation

/// A standalone workout row. Returned as a **raw array** (not wrapped) by:
/// - `GET /api/catalog` (On Demand, docs/API_CONTRACT_ON_DEMAND_CATALOG.md):
///   every curated workout, ordered by collection, then category and order.
///   Carries `slug`, `collection` (null when in none) and the interval pair.
/// - `GET /api/standalone-workouts`: Strength on the Go only (Schedule sheet).
/// - `GET /api/standalone-workouts/mine`: the caller's custom workouts ("My
///   Workouts"), where `category`/`order` are absent and `origin`/`updatedAt`
///   are present.
/// `_count.groups` backs the "N groups" label on the browse list.
nonisolated struct StandaloneWorkoutSummaryDTO: Codable, Sendable, Equatable, Identifiable {
    let id: String
    /// Null for custom (`origin: USER`) workouts.
    let category: String?
    /// Null for custom (`origin: USER`) workouts.
    let order: Int?
    let name: String?
    let description: String?
    let createdAt: Date
    let count: Count
    var origin: StandaloneWorkoutOrigin? = nil
    var updatedAt: Date? = nil
    var slug: String? = nil
    /// The curated collection it belongs to; null when in none (and on custom
    /// workouts). Tell curated from custom by `origin`, never by this.
    var collection: StandaloneCollectionRefDTO? = nil
    /// Set (both) only on an interval workout, a timed circuit such as Core
    /// Strength (docs/API_CONTRACT_CORE_STRENGTH.md). The list carries no
    /// interval count, so a row can't show the circuit's total duration.
    var intervalTimeSeconds: Int? = nil
    var intervalRestSeconds: Int? = nil

    nonisolated struct Count: Codable, Sendable, Equatable {
        let groups: Int
    }

    enum CodingKeys: String, CodingKey {
        case id, category, order, name, description, createdAt, origin, updatedAt
        case slug, collection, intervalTimeSeconds, intervalRestSeconds
        case count = "_count"
    }
}

/// `collection: { slug, name }` on a curated workout.
nonisolated struct StandaloneCollectionRefDTO: Codable, Sendable, Equatable, Hashable {
    let slug: String
    let name: String
}

/// GET /api/standalone-workouts/:id returns the workout object directly (not
/// wrapped), with the full template nesting. Also embedded as `workout` in the
/// session detail response — note that there the nested `exercise` only carries
/// `{ id, name, description }` (no media fields), which `ExerciseDTO` matches.
/// The POST/PUT custom-workout routes respond with this shape too.
nonisolated struct StandaloneWorkoutDetailDTO: Codable, Sendable, Equatable, Identifiable {
    let id: String
    /// Null for custom (`origin: USER`) workouts.
    let category: String?
    /// Null for custom (`origin: USER`) workouts.
    let order: Int?
    let name: String?
    let description: String?
    let createdAt: Date
    let groups: [StandaloneWorkoutGroupDTO]
    var origin: StandaloneWorkoutOrigin? = nil
    /// True while a freestyle workout is being built (and after it's finished
    /// with `keep: false`). Absent on curated and older payloads.
    var isDraft: Bool? = nil
    /// Set (both) only on an interval workout, a timed circuit such as Core
    /// Strength. Its one group lists each work interval as an exercise entry,
    /// in order; the entries' sets are ignored (docs/API_CONTRACT_CORE_STRENGTH.md).
    var intervalTimeSeconds: Int? = nil
    var intervalRestSeconds: Int? = nil
}

/// Who authored a standalone workout: `CURATED` is the shared catalog, `USER`
/// a caller-owned custom workout. `AI` is reserved by the server. Any value
/// this build doesn't know decodes as `.unknown` instead of failing the row.
nonisolated enum StandaloneWorkoutOrigin: String, Codable, Sendable, Equatable {
    case curated = "CURATED"
    case user = "USER"
    case ai = "AI"
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = StandaloneWorkoutOrigin(rawValue: raw) ?? .unknown
    }
}

nonisolated struct StandaloneWorkoutGroupDTO: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let standaloneWorkoutId: String
    let order: Int
    let type: ExerciseGroupType
    let label: String?
    let restSeconds: Int?
    let exercises: [StandaloneWorkoutExerciseDTO]
}

nonisolated struct StandaloneWorkoutExerciseDTO: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let groupId: String
    let exerciseId: String
    let order: Int
    let exercise: ExerciseDTO
    let sets: [StandaloneWorkoutSetDTO]
}

nonisolated struct StandaloneWorkoutSetDTO: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let standaloneWorkoutExerciseId: String
    let setNumber: Int
    let reps: Int?
    let weight: Double?
    let rpe: Double?
    let notes: String?
    let effortTarget: String?
}

/// DELETE /api/standalone-workouts/:id. `archived` is true when the workout
/// had logged sessions: it leaves My Workouts but its history stays intact.
nonisolated struct DeleteStandaloneWorkoutResponseDTO: Codable, Sendable, Equatable {
    let success: Bool
    let archived: Bool
}

// MARK: - Display name fallback

/// `name` is nullable on the catalog — fall back to "{category} #{order}".
/// Custom workouts always carry a name but no category/order; if everything is
/// missing, fall back to a generic "Workout".
/// Shared by every surface that titles a standalone workout (browse rows,
/// detail header, live session toolbar, history rows, resume banner).
/// Nonisolated so the nonisolated DTO extensions below can call it.
nonisolated func standaloneWorkoutDisplayName(name: String?, category: String?, order: Int?) -> String {
    if let name, !name.isEmpty { return name }
    if let category, let order { return "\(category) #\(order)" }
    return category ?? "Workout"
}

extension StandaloneWorkoutSummaryDTO {
    var displayName: String { standaloneWorkoutDisplayName(name: name, category: category, order: order) }
    var isCustom: Bool { origin == .user }
    var isIntervalWorkout: Bool { intervalTimeSeconds != nil && intervalRestSeconds != nil }
}

extension StandaloneWorkoutDetailDTO {
    var displayName: String { standaloneWorkoutDisplayName(name: name, category: category, order: order) }
    var isCustom: Bool { origin == .user }
    /// A freestyle draft: built through the freestyle routes, not PUT.
    var isFreestyleDraft: Bool { isDraft == true }
    var isIntervalWorkout: Bool { intervalTimeSeconds != nil && intervalRestSeconds != nil }

    /// An interval workout's work intervals, in order: every exercise entry
    /// across its groups. An exercise may repeat ("x2" circuits).
    var intervalExerciseNames: [String] {
        groups.sorted { $0.order < $1.order }
            .flatMap { $0.exercises.sorted { $0.order < $1.order } }
            .map(\.exercise.name)
    }
}
