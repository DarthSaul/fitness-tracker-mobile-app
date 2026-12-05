import Foundation
import Testing
@testable import FitnessTracker

@Suite("LoadType")
struct LoadTypeTests {
    private func decodeExercise(_ json: String) throws -> ExerciseDTO {
        try JSONCoding.decoder.decode(ExerciseDTO.self, from: Data(json.utf8))
    }

    @Test("known values decode", arguments: [
        ("EXTERNAL", LoadType.external),
        ("BODYWEIGHT", LoadType.bodyweight),
        ("BAND", LoadType.band),
    ])
    func knownValues(raw: String, expected: LoadType) throws {
        let exercise = try decodeExercise(#"{ "id": "e1", "name": "Pushups", "loadType": "\#(raw)" }"#)
        #expect(exercise.loadType == expected)
    }

    @Test("an unknown value decodes as EXTERNAL")
    func unknownValue() throws {
        let exercise = try decodeExercise(#"{ "id": "e1", "name": "Sled Push", "loadType": "SLED" }"#)
        #expect(exercise.loadType == .external)
    }

    @Test("a missing loadType (older server, core-circuit embed) decodes as EXTERNAL")
    func missingValue() throws {
        let exercise = try decodeExercise(#"{ "id": "e1", "name": "Plank", "description": null }"#)
        #expect(exercise.loadType == .external)
        #expect(exercise.description == nil)
    }

    @Test("only EXTERNAL logs a weight")
    func logsWeight() {
        #expect(LoadType.external.logsWeight)
        #expect(!LoadType.bodyweight.logsWeight)
        #expect(!LoadType.band.logsWeight)
    }

    @Test("a day exercise embed carries its loadType")
    func programExerciseEmbed() throws {
        let json = #"""
        { "id": "pe1", "exercise": { "id": "e1", "name": "Band Pull Aparts", "loadType": "BAND" } }
        """#
        struct Slot: Decodable { let exercise: ExerciseDTO }
        let slot = try JSONCoding.decoder.decode(Slot.self, from: Data(json.utf8))
        #expect(slot.exercise.loadType == .band)
    }
}

@Suite("SetLogSheet weight")
struct SetLogSheetWeightTests {
    @Test("a weighted exercise saves the typed weight")
    func external() {
        #expect(SetLogSheet.weightToSave(logsWeight: true, typed: 135, stored: 95) == 135)
        #expect(SetLogSheet.weightToSave(logsWeight: true, typed: nil, stored: 95) == nil)
    }

    @Test("a reps-only exercise sends null for a new set")
    func repsOnlyNewSet() {
        #expect(SetLogSheet.weightToSave(logsWeight: false, typed: 25, stored: nil) == nil)
    }

    @Test("a reps-only exercise sends a legacy stored weight back unchanged")
    func repsOnlyEdit() {
        #expect(SetLogSheet.weightToSave(logsWeight: false, typed: nil, stored: 25) == 25)
    }
}
