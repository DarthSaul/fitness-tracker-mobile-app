import Foundation

// Exercise catalog metadata (server contract: `docs/API_CONTRACT_EXERCISE_CATALOG.md`).
// The server may add values to any of these lists; an unknown value is
// dropped on decode (see `decodeLenient`) so the exercise itself still shows.

/// A catalog tag whose wire value is an uppercase snake-case string.
nonisolated protocol ExerciseCatalogTag: RawRepresentable, CaseIterable, Hashable, Sendable, Codable
where RawValue == String, AllCases: RandomAccessCollection {}

nonisolated extension ExerciseCatalogTag {
    /// "UPPER_BACK" → "Upper Back". Cases whose title-casing reads wrong
    /// override this with their own `label`.
    var defaultLabel: String {
        rawValue.split(separator: "_").map { $0.capitalized }.joined(separator: " ")
    }
}

nonisolated enum MuscleGroup: String, ExerciseCatalogTag {
    case chest = "CHEST"
    case shoulders = "SHOULDERS"
    case triceps = "TRICEPS"
    case biceps = "BICEPS"
    case forearms = "FOREARMS"
    case lats = "LATS"
    case upperBack = "UPPER_BACK"
    case traps = "TRAPS"
    case lowerBack = "LOWER_BACK"
    case abs = "ABS"
    case obliques = "OBLIQUES"
    case glutes = "GLUTES"
    case quads = "QUADS"
    case hamstrings = "HAMSTRINGS"
    case adductors = "ADDUCTORS"
    case calves = "CALVES"

    var label: String { defaultLabel }
}

nonisolated enum Equipment: String, ExerciseCatalogTag {
    case barbell = "BARBELL"
    case ezBar = "EZ_BAR"
    case dumbbell = "DUMBBELL"
    case kettlebell = "KETTLEBELL"
    case cable = "CABLE"
    case band = "BAND"
    case weightPlate = "WEIGHT_PLATE"
    case bodyweight = "BODYWEIGHT"
    case bench = "BENCH"
    case pullUpBar = "PULL_UP_BAR"
    case dipStation = "DIP_STATION"
    case hyperextensionBench = "HYPEREXTENSION_BENCH"
    case abWheel = "AB_WHEEL"

    var label: String {
        switch self {
        case .ezBar: "EZ Bar"
        case .pullUpBar: "Pull-Up Bar"
        default: defaultLabel
        }
    }
}

nonisolated enum MovementPattern: String, ExerciseCatalogTag {
    case squat = "SQUAT"
    case hinge = "HINGE"
    case lunge = "LUNGE"
    case horizontalPush = "HORIZONTAL_PUSH"
    case verticalPush = "VERTICAL_PUSH"
    case horizontalPull = "HORIZONTAL_PULL"
    case verticalPull = "VERTICAL_PULL"
    case carry = "CARRY"
    case core = "CORE"
    case isolation = "ISOLATION"

    var label: String { defaultLabel }
}

nonisolated extension KeyedDecodingContainer {
    /// A tag list, skipping values this build doesn't know. Missing or null
    /// (older servers, core-circuit embeds) decodes as empty.
    func decodeLenient<T: ExerciseCatalogTag>(_: [T].Type, forKey key: Key) throws -> [T] {
        (try decodeIfPresent([String].self, forKey: key) ?? []).compactMap(T.init(rawValue:))
    }

    /// A single tag; missing, null or unknown decodes as nil.
    func decodeLenient<T: ExerciseCatalogTag>(_: T.Type, forKey key: Key) throws -> T? {
        try decodeIfPresent(String.self, forKey: key).flatMap(T.init(rawValue:))
    }
}

/// Filters for `GET /api/exercises`. Values within one filter match **any**;
/// different filters combine with AND (server-side).
nonisolated struct ExerciseQuery: Equatable, Sendable {
    var search: String = ""
    var muscles: Set<MuscleGroup> = []
    var equipment: Set<Equipment> = []
    var patterns: Set<MovementPattern> = []

    var hasFilters: Bool { !muscles.isEmpty || !equipment.isEmpty || !patterns.isEmpty }

    /// Clears the tag filters; the search text stays.
    mutating func clearFilters() {
        muscles = []
        equipment = []
        patterns = []
    }

    /// Multi-value filters go as one comma list, in declaration order so the
    /// URL is deterministic.
    var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { items.append(URLQueryItem(name: "search", value: trimmed)) }
        func add<T: ExerciseCatalogTag>(_ name: String, _ selected: Set<T>) {
            let values = T.allCases.filter(selected.contains).map(\.rawValue)
            if !values.isEmpty { items.append(URLQueryItem(name: name, value: values.joined(separator: ","))) }
        }
        add("muscle", muscles)
        add("equipment", equipment)
        add("pattern", patterns)
        return items
    }
}
