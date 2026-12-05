import Foundation
import Testing
@testable import FitnessTracker

@Suite("Exercise catalog metadata and filters")
struct ExerciseCatalogTests {
    private func decode(_ json: String) throws -> ExerciseDTO {
        try JSONCoding.decoder.decode(ExerciseDTO.self, from: Data(json.utf8))
    }

    // MARK: - Decoding

    @Test("catalog fields decode")
    func decodesFields() throws {
        let exercise = try decode(#"""
        {
          "id": "e1", "name": "DB Seated Overhead Press", "description": "Press.",
          "muscleFocus": ["SHOULDERS", "TRICEPS"],
          "equipment": ["DUMBBELL", "BENCH"],
          "movementPattern": "VERTICAL_PUSH",
          "measuredBy": "REPS", "loadType": "EXTERNAL"
        }
        """#)
        #expect(exercise.muscleFocus == [.shoulders, .triceps])
        #expect(exercise.equipment == [.dumbbell, .bench])
        #expect(exercise.movementPattern == .verticalPush)
    }

    @Test("unknown values are dropped without failing the exercise")
    func unknownValues() throws {
        let exercise = try decode(#"""
        { "id": "e1", "name": "Sled Push",
          "muscleFocus": ["NECK", "QUADS"], "equipment": ["SLED"], "movementPattern": "PUSH_SLED" }
        """#)
        #expect(exercise.muscleFocus == [.quads])
        #expect(exercise.equipment.isEmpty)
        #expect(exercise.movementPattern == nil)
    }

    @Test("missing or null fields (older server, core-circuit embed) decode as empty")
    func missingFields() throws {
        let exercise = try decode(#"{ "id": "e1", "name": "Plank", "movementPattern": null }"#)
        #expect(exercise.muscleFocus.isEmpty)
        #expect(exercise.equipment.isEmpty)
        #expect(exercise.movementPattern == nil)
    }

    @Test("an encoded exercise decodes back unchanged")
    func roundTrip() throws {
        let original = ExerciseDTO(
            id: "e1", name: "Chin-Up", description: nil, loadType: .bodyweight,
            muscleFocus: [.lats, .biceps], equipment: [.pullUpBar], movementPattern: .verticalPull
        )
        let data = try JSONEncoder().encode(original)
        #expect(try JSONCoding.decoder.decode(ExerciseDTO.self, from: data) == original)
    }

    @Test("labels", arguments: [
        (MuscleGroup.upperBack.label, "Upper Back"),
        (Equipment.ezBar.label, "EZ Bar"),
        (Equipment.pullUpBar.label, "Pull-Up Bar"),
        (Equipment.hyperextensionBench.label, "Hyperextension Bench"),
        (MovementPattern.horizontalPush.label, "Horizontal Push"),
    ])
    func labels(actual: String, expected: String) {
        #expect(actual == expected)
    }

    // MARK: - Query

    @Test("an empty query sends no query items")
    func emptyQuery() {
        let endpoint = APIEndpoint.getExercises(ExerciseQuery(search: "   "))
        #expect(endpoint.path == "/api/exercises")
        #expect(endpoint.method == .get)
        #expect(endpoint.queryItems == nil)
    }

    @Test("filters send comma lists in catalog order alongside the trimmed search")
    func filterItems() {
        let query = ExerciseQuery(
            search: " press ",
            muscles: [.triceps, .chest],
            equipment: [.dumbbell],
            patterns: [.verticalPush, .horizontalPush]
        )
        #expect(APIEndpoint.getExercises(query).queryItems == [
            URLQueryItem(name: "search", value: "press"),
            URLQueryItem(name: "muscle", value: "CHEST,TRICEPS"),
            URLQueryItem(name: "equipment", value: "DUMBBELL"),
            URLQueryItem(name: "pattern", value: "HORIZONTAL_PUSH,VERTICAL_PUSH"),
        ])
    }

    @Test("clearFilters keeps the search text")
    func clearFilters() {
        var query = ExerciseQuery(search: "row", muscles: [.lats], equipment: [.cable], patterns: [.horizontalPull])
        #expect(query.hasFilters)
        query.clearFilters()
        #expect(!query.hasFilters)
        #expect(query.search == "row")
    }

    // MARK: - Row caption

    @Test("row caption prefers muscles, falls back to description")
    func caption() {
        let tagged = ExerciseDTO(id: "a", name: "A", description: "Desc", muscleFocus: [.shoulders, .triceps])
        let untagged = ExerciseDTO(id: "b", name: "B", description: "Desc")
        let bare = ExerciseDTO(id: "c", name: "C", description: "")
        #expect(ExerciseSearchList.caption(for: tagged) == "Shoulders · Triceps")
        #expect(ExerciseSearchList.caption(for: untagged) == "Desc")
        #expect(ExerciseSearchList.caption(for: bare) == nil)
    }
}
