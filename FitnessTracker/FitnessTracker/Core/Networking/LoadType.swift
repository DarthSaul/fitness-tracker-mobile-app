import Foundation

/// Whether a set of an exercise records a weight (server contract:
/// `docs/API_CONTRACT_BODYWEIGHT_EXERCISES.md`). Only `EXTERNAL` does;
/// `BODYWEIGHT` and `BAND` log reps only and trend on most reps per session.
///
/// Branch on `logsWeight`, never on `.bodyweight` / `.band`, so any value
/// added later stays reps-only once this client learns it. An unknown or
/// missing value decodes as `.external`: the weight field then shows and the
/// user can leave it empty.
nonisolated enum LoadType: String, Codable, Sendable {
    case external = "EXTERNAL"
    case bodyweight = "BODYWEIGHT"
    case band = "BAND"

    var logsWeight: Bool { self == .external }

    /// Shown in place of a weight for reps-only exercises.
    var label: String {
        switch self {
        case .external: "Weight"
        case .bodyweight: "Bodyweight"
        case .band: "Band"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LoadType(rawValue: raw) ?? .external
    }
}

nonisolated extension KeyedDecodingContainer {
    /// `loadType` is absent from older servers and from core-circuit embeds;
    /// both read as `.external`.
    func decodeLoadType(forKey key: Key) throws -> LoadType {
        try decodeIfPresent(LoadType.self, forKey: key) ?? .external
    }
}
