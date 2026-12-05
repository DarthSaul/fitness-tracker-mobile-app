import Foundation

nonisolated struct ExerciseDTO: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let description: String?
    /// `.external` when the server omits it (core-circuit embeds, older servers).
    let loadType: LoadType

    init(id: String, name: String, description: String?, loadType: LoadType = .external) {
        self.id = id
        self.name = name
        self.description = description
        self.loadType = loadType
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        loadType = try container.decodeLoadType(forKey: .loadType)
    }
}
