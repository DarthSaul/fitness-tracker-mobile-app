import Foundation
import Testing
@testable import FitnessTracker

/// Wire shapes from docs/API_CONTRACT_CUSTOM_WORKOUTS.md: custom workouts have
/// null `category`, `order` and `collection` wherever they're embedded.
@Suite("Custom workout DTOs")
struct CustomWorkoutDTOTests {
    private let decoder = JSONCoding.decoder

    @Test("/mine rows decode without category or order")
    func mineDecodes() throws {
        let json = #"""
        [{ "id": "cw1", "origin": "USER", "name": "Push Day", "description": null,
           "createdAt": "2026-12-01T10:00:00.000Z", "updatedAt": "2026-12-01T10:05:00.000Z",
           "_count": { "groups": 3 } }]
        """#.data(using: .utf8)!

        let workouts = try decoder.decode([StandaloneWorkoutSummaryDTO].self, from: json)

        #expect(workouts[0].category == nil)
        #expect(workouts[0].order == nil)
        #expect(workouts[0].isCustom)
        #expect(workouts[0].updatedAt != nil)
        #expect(workouts[0].displayName == "Push Day")
        #expect(workouts[0].count.groups == 3)
    }

    @Test("detail decodes a custom workout with null category, order and collection")
    func detailDecodes() throws {
        let json = #"""
        { "id": "cw1", "category": null, "order": null, "collection": null,
          "ownerId": "u1", "origin": "USER", "archivedAt": null,
          "name": "Push Day", "description": null,
          "createdAt": "2026-12-01T10:00:00.000Z", "updatedAt": "2026-12-01T10:05:00.000Z",
          "groups": [] }
        """#.data(using: .utf8)!

        let workout = try decoder.decode(StandaloneWorkoutDetailDTO.self, from: json)

        #expect(workout.isCustom)
        #expect(workout.displayName == "Push Day")
    }

    @Test("a curated workout is not custom, and an unknown origin doesn't fail decoding")
    func originValues() throws {
        let curated = #"""
        { "id": "sw1", "category": "DB Only", "order": 2, "origin": "CURATED", "name": null,
          "description": null, "createdAt": "2026-07-01T12:00:00Z", "groups": [] }
        """#.data(using: .utf8)!
        let future = #"""
        { "id": "sw2", "category": null, "order": null, "origin": "SOMETHING_NEW", "name": "X",
          "description": null, "createdAt": "2026-07-01T12:00:00Z", "groups": [] }
        """#.data(using: .utf8)!

        #expect(try !decoder.decode(StandaloneWorkoutDetailDTO.self, from: curated).isCustom)
        #expect(try decoder.decode(StandaloneWorkoutDetailDTO.self, from: future).origin == .unknown)
    }

    @Test("session list item decodes a custom workout ref")
    func workoutRefDecodes() throws {
        let json = #"""
        { "sessions": [{ "id": "ss1", "userId": "u1", "standaloneWorkoutId": "cw1",
          "status": "COMPLETED", "startedAt": "2026-12-01T10:00:00Z",
          "completedAt": "2026-12-01T11:00:00Z", "notes": null,
          "_count": { "completedSets": 9 },
          "standaloneWorkout": { "id": "cw1", "origin": "USER", "category": null,
                                 "order": null, "name": "Push Day" } }] }
        """#.data(using: .utf8)!

        let response = try decoder.decode(StandaloneSessionListResponseDTO.self, from: json)

        #expect(response.sessions[0].standaloneWorkout.category == nil)
        #expect(response.sessions[0].standaloneWorkout.displayName == "Push Day")
    }

    @Test("display name falls back to category #order, then to Workout")
    func displayNameFallback() {
        #expect(standaloneWorkoutDisplayName(name: "Mine", category: nil, order: nil) == "Mine")
        #expect(standaloneWorkoutDisplayName(name: nil, category: "KB Only", order: 3) == "KB Only #3")
        #expect(standaloneWorkoutDisplayName(name: "", category: nil, order: nil) == "Workout")
    }

    @Test("the create body omits nil fields and never sends order or setNumber")
    func bodyEncoding() throws {
        let body = CustomWorkoutBody(
            name: "Push Day", description: nil,
            groups: [CustomWorkoutBody.Group(
                type: .standard, label: nil, restSeconds: nil,
                exercises: [CustomWorkoutBody.Exercise(
                    exerciseId: "ex1",
                    sets: [CustomWorkoutBody.WorkoutSet(reps: 10, weight: nil, rpe: nil, effortTarget: nil, notes: nil)]
                )]
            )]
        )

        let json = try #require(String(data: JSONCoding.encoder.encode(body), encoding: .utf8))

        #expect(json.contains(#""reps":10"#))
        #expect(!json.contains("weight"))
        #expect(!json.contains("description"))
        #expect(!json.contains("order"))
        #expect(!json.contains("setNumber"))
        #expect(json.contains(#""type":"STANDARD""#))
    }

    // MARK: - Sharing

    @Test("a share names its program or collection, and a custom one names nothing")
    func shareLine() throws {
        let program = SharedWorkoutDTO(programName: "Brick House")
        let curated = SharedWorkoutDTO(programName: nil, collectionName: "Strength on the Go")
        let custom = try decoder.decode(
            SharedWorkoutDTO.self,
            from: Data(#"{ "programName": null, "collectionName": null }"#.utf8)
        )

        #expect(program.line(authorName: "Sam") == "Sam completed a workout from Brick House")
        #expect(curated.line(authorName: "Sam") == "Sam completed a workout from Strength on the Go")
        #expect(custom.sourceName == nil)
        #expect(custom.line(authorName: "Sam") == "Sam completed a workout")
    }
}
