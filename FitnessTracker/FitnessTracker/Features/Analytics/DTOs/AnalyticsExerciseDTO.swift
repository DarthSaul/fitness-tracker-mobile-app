import Foundation

nonisolated struct AnalyticsExerciseDTO: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let sessionCount: Int
    let lastCompletedAt: Date
}

/// GET /api/analytics/exercises/[exerciseId] returns `{ exercise, history }`.
nonisolated struct AnalyticsExerciseHistoryDTO: Codable, Sendable, Equatable {
    let exercise: ExerciseRef
    let history: [SessionEntry]

    nonisolated struct ExerciseRef: Codable, Sendable, Equatable {
        let id: String
        let name: String
        /// Picks the trend metric: e1RM when it logs weight, most reps otherwise.
        let loadType: LoadType

        init(id: String, name: String, loadType: LoadType = .external) {
            self.id = id
            self.name = name
            self.loadType = loadType
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            loadType = try container.decodeLoadType(forKey: .loadType)
        }
    }

    nonisolated struct SessionEntry: Codable, Sendable, Equatable, Identifiable {
        /// `type` discriminator values. Kept as a plain string (not an enum) so
        /// servers that predate the field — or add future values — never fail
        /// the whole trend payload.
        static let programType = "PROGRAM"
        static let standaloneType = "STANDALONE"

        let sessionId: String
        let completedAt: Date
        /// "PROGRAM" | "STANDALONE"; nil from servers that predate the field.
        let type: String?
        /// nil for standalone-session entries — they have no program position.
        let weekNumber: Int?
        let dayNumber: Int?
        /// Standalone workout name/category; nil for program entries.
        let workoutLabel: String?
        let sets: [SessionSet]
        let bestE1rm: Double?
        let totalVolume: Double?
        /// Most reps in any one set; nil when no set recorded reps, or from
        /// servers that predate the field. Charted for reps-only exercises.
        var bestReps: Int? = nil

        var id: String { sessionId }

        /// Program entries show their program position ("W1 · D2"); standalone
        /// entries show the workout's name/category instead. Nil hides the label.
        var contextLabel: String? {
            if let week = weekNumber, let day = dayNumber {
                return "W\(week) · D\(day)"
            }
            if type == Self.standaloneType {
                if let workoutLabel, !workoutLabel.isEmpty {
                    return workoutLabel
                }
                return "Standalone"
            }
            return workoutLabel
        }
    }

    nonisolated struct SessionSet: Codable, Sendable, Equatable {
        let reps: Int?
        let weight: Double?
        let e1rm: Double?
    }
}
