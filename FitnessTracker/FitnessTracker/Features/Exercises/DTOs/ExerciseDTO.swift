import Foundation

nonisolated struct ExerciseDTO: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let description: String?
    /// `.external` when the server omits it (core-circuit embeds, older servers).
    let loadType: LoadType
    /// Primary muscles, most-targeted first. Empty when the server omits it.
    let muscleFocus: [MuscleGroup]
    let equipment: [Equipment]
    let movementPattern: MovementPattern?

    init(
        id: String,
        name: String,
        description: String?,
        loadType: LoadType = .external,
        muscleFocus: [MuscleGroup] = [],
        equipment: [Equipment] = [],
        movementPattern: MovementPattern? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.loadType = loadType
        self.muscleFocus = muscleFocus
        self.equipment = equipment
        self.movementPattern = movementPattern
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        loadType = try container.decodeLoadType(forKey: .loadType)
        muscleFocus = try container.decodeLenient([MuscleGroup].self, forKey: .muscleFocus)
        equipment = try container.decodeLenient([Equipment].self, forKey: .equipment)
        movementPattern = try container.decodeLenient(MovementPattern.self, forKey: .movementPattern)
    }
}
