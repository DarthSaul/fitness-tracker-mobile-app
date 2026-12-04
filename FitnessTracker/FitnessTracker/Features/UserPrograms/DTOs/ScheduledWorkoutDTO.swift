import Foundation

/// One workout on a date (server docs/API_CONTRACT_SCHEDULED_WORKOUTS.md).
/// Either a program day (`userProgramId`, `weekNumber`, `dayNumber` set) or a
/// standalone workout (`standaloneWorkoutId` set, the other three null). A
/// program day and a standalone workout can share a date.
nonisolated struct ScheduledWorkoutDTO: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let userProgramId: String?
    let weekNumber: Int?
    let dayNumber: Int?
    /// A calendar day, not a moment: see `CalendarDay`.
    let scheduledDate: CalendarDay
    let createdAt: Date
    var standaloneWorkoutId: String? = nil
    /// Label for a standalone row. Sent only by the calendar form of the list
    /// (no `userProgramId` query); null on a program day.
    var standaloneWorkout: StandaloneRef? = nil

    nonisolated struct StandaloneRef: Codable, Sendable, Equatable {
        let id: String
        /// Null on some curated workouts; always set on a custom one.
        let name: String?
        let category: String?
        var origin: StandaloneWorkoutOrigin? = nil
        var collection: Collection? = nil

        nonisolated struct Collection: Codable, Sendable, Equatable {
            let slug: String
            let name: String
        }

        var displayName: String { standaloneWorkoutDisplayName(name: name, category: category, order: nil) }
    }

    /// The contract's discriminator: `standaloneWorkoutId != null`.
    var isStandalone: Bool { standaloneWorkoutId != nil }
}

/// GET /api/scheduled-workouts wraps the list under "scheduledWorkouts".
nonisolated struct ScheduledWorkoutsResponseDTO: Codable, Sendable, Equatable {
    let scheduledWorkouts: [ScheduledWorkoutDTO]
}

/// POST /api/scheduled-workouts wraps the created record under "scheduledWorkout".
nonisolated struct ScheduleWorkoutResponseDTO: Codable, Sendable, Equatable {
    let scheduledWorkout: ScheduledWorkoutDTO
}
