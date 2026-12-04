import Foundation
import Testing
@testable import FitnessTracker

@Suite("WorkoutDraft")
struct WorkoutDraftTests {
    private let bench = ExerciseDTO(id: "ex1", name: "Bench Press", description: nil)
    private let row = ExerciseDTO(id: "ex2", name: "Row", description: nil)

    private func validDraft() -> WorkoutDraft {
        var draft = WorkoutDraft()
        draft.name = "  Push Day  "
        draft.addGroup(with: bench)
        return draft
    }

    @Test("a new exercise lands in its own standard block with default sets")
    func addGroup() {
        let draft = validDraft()

        #expect(draft.groups.count == 1)
        #expect(draft.groups[0].type == .standard)
        #expect(draft.groups[0].exercises[0].sets.count == WorkoutDraft.Limits.defaultSetCount)
    }

    @Test("adding a second exercise to a block makes it a superset; removing it reverts")
    func supersetDerivation() throws {
        var draft = validDraft()
        let groupId = draft.groups[0].id

        draft.addExercise(row, toGroup: groupId)
        #expect(draft.groups[0].type == .superset)
        #expect(draft.body().groups[0].type == .superset)

        let rowId = try #require(draft.groups[0].exercises.last?.id)
        draft.removeExercise(rowId, fromGroup: groupId)
        #expect(draft.groups[0].type == .standard)
    }

    @Test("removing a block's last exercise removes the block")
    func removeLastExercise() throws {
        var draft = validDraft()
        let group = draft.groups[0]

        draft.removeExercise(try #require(group.exercises.first?.id), fromGroup: group.id)

        #expect(draft.groups.isEmpty)
    }

    @Test("moveGroup swaps neighbours and ignores moves off either end")
    func moveGroup() {
        var draft = validDraft()
        draft.addGroup(with: row)
        let first = draft.groups[0].id

        draft.moveGroup(first, by: -1)
        #expect(draft.groups[0].id == first)

        draft.moveGroup(first, by: 1)
        #expect(draft.groups[1].id == first)
    }

    @Test("body trims the name, drops a blank description and keeps array order")
    func body() {
        var draft = validDraft()
        draft.description = "   "
        draft.addGroup(with: row)
        draft.groups[0].exercises[0].sets[0].reps = 10
        draft.groups[0].exercises[0].sets[0].weight = 135

        let body = draft.body()

        #expect(body.name == "Push Day")
        #expect(body.description == nil)
        #expect(body.groups.map { $0.exercises[0].exerciseId } == ["ex1", "ex2"])
        #expect(body.groups[0].exercises[0].sets[0] == CustomWorkoutBody.WorkoutSet(
            reps: 10, weight: 135, rpe: nil, effortTarget: nil, notes: nil
        ))
    }

    @Test("validation: name required, at least one exercise, reps and weight in range")
    func validation() {
        var draft = WorkoutDraft()
        #expect(draft.validationError != nil)

        draft.name = "Push Day"
        #expect(draft.validationError == "Add at least one exercise.")

        draft.addGroup(with: bench)
        #expect(draft.isValid)

        draft.groups[0].exercises[0].sets[0].reps = 0
        #expect(!draft.isValid)
        draft.groups[0].exercises[0].sets[0].reps = 12
        draft.groups[0].exercises[0].sets[0].weight = 2500
        #expect(!draft.isValid)
        draft.groups[0].exercises[0].sets[0].weight = 2000
        #expect(draft.isValid)

        draft.name = String(repeating: "a", count: WorkoutDraft.Limits.nameMax + 1)
        #expect(!draft.isValid)
    }

    @Test("a block accepts at most 10 exercises")
    func exerciseLimit() {
        var draft = validDraft()
        let groupId = draft.groups[0].id
        for _ in 0..<20 { draft.addExercise(row, toGroup: groupId) }

        #expect(draft.groups[0].exercises.count == WorkoutDraft.Limits.exercisesPerGroupMax)
        #expect(!draft.canAddExercise(toGroup: groupId))
    }

    @Test("a saved workout round-trips into a draft in order, keeping fields the builder doesn't edit")
    func initFromWorkout() {
        let workout = StandaloneWorkoutDetailDTO(
            id: "cw1", category: nil, order: nil, name: "Push Day", description: "Chest",
            createdAt: .now,
            groups: [
                StandaloneWorkoutGroupDTO(
                    id: "g2", standaloneWorkoutId: "cw1", order: 2, type: .standard, label: nil, restSeconds: nil,
                    exercises: [StandaloneWorkoutExerciseDTO(
                        id: "e2", groupId: "g2", exerciseId: "ex2", order: 1, exercise: row,
                        sets: [StandaloneWorkoutSetDTO(
                            id: "s3", standaloneWorkoutExerciseId: "e2", setNumber: 1,
                            reps: 8, weight: nil, rpe: nil, notes: nil, effortTarget: nil
                        )]
                    )]
                ),
                StandaloneWorkoutGroupDTO(
                    id: "g1", standaloneWorkoutId: "cw1", order: 1, type: .standard, label: "Main", restSeconds: 90,
                    exercises: [StandaloneWorkoutExerciseDTO(
                        id: "e1", groupId: "g1", exerciseId: "ex1", order: 1, exercise: bench,
                        sets: [
                            StandaloneWorkoutSetDTO(
                                id: "s2", standaloneWorkoutExerciseId: "e1", setNumber: 2,
                                reps: 6, weight: 155, rpe: nil, notes: nil, effortTarget: nil
                            ),
                            StandaloneWorkoutSetDTO(
                                id: "s1", standaloneWorkoutExerciseId: "e1", setNumber: 1,
                                reps: 10, weight: 135, rpe: 8, notes: "slow", effortTarget: "RPE 8"
                            )
                        ]
                    )]
                )
            ],
            origin: .user
        )

        let body = WorkoutDraft(workout: workout).body()

        #expect(body.name == "Push Day")
        #expect(body.description == "Chest")
        #expect(body.groups.map { $0.exercises[0].exerciseId } == ["ex1", "ex2"])
        #expect(body.groups[0].label == "Main")
        #expect(body.groups[0].restSeconds == 90)
        #expect(body.groups[0].exercises[0].sets.map(\.reps) == [10, 6])
        #expect(body.groups[0].exercises[0].sets[0].rpe == 8)
        #expect(body.groups[0].exercises[0].sets[0].effortTarget == "RPE 8")
        #expect(body.groups[0].exercises[0].sets[0].notes == "slow")
    }

    @Test("effortPercent reads a leading percentage and nothing else")
    func effortPercentReads() {
        #expect(WorkoutDraft.SetEntry(effortTarget: "80%").effortPercent == 80)
        #expect(WorkoutDraft.SetEntry(effortTarget: "72.5% of Bench 1RM").effortPercent == 72.5)
        #expect(WorkoutDraft.SetEntry(effortTarget: "RPE 8").effortPercent == nil)
        #expect(WorkoutDraft.SetEntry(effortTarget: "AMRAP").effortPercent == nil)
        #expect(WorkoutDraft.SetEntry().effortPercent == nil)
    }

    @Test("setting effortPercent keeps a suffix, replaces other targets; clearing spares them")
    func effortPercentWrites() {
        var set = WorkoutDraft.SetEntry()
        set.effortPercent = 80
        #expect(set.effortTarget == "80%")

        set.effortTarget = "80% of Bench 1RM"
        set.effortPercent = 75
        #expect(set.effortTarget == "75% of Bench 1RM")

        set.effortPercent = nil
        #expect(set.effortTarget == nil)

        set.effortTarget = "RPE 8"
        set.effortPercent = nil
        #expect(set.effortTarget == "RPE 8")
        set.effortPercent = 70
        #expect(set.effortTarget == "70%")
    }

    @Test("Add set copies reps, weight and effort; effort is validated 1–100%")
    func effortDuplicateAndValidation() {
        let copy = WorkoutDraft.SetEntry(reps: 5, weight: 100, rpe: 8, effortTarget: "80%", notes: "n").duplicated()
        #expect(copy.reps == 5 && copy.weight == 100 && copy.effortTarget == "80%")
        #expect(copy.rpe == nil && copy.notes == nil)

        var draft = validDraft()
        draft.groups[0].exercises[0].sets[0].effortPercent = 120
        #expect(draft.validationError == "Effort must be between 1% and 100%.")
        draft.groups[0].exercises[0].sets[0].effortPercent = 100
        #expect(draft.isValid)
    }

    @Test("a negative percentage reads as a number and fails validation; RPE stays text")
    func negativeEffort() {
        #expect(WorkoutDraft.SetEntry(effortTarget: "-5%").effortPercent == -5)
        #expect(WorkoutDraft.SetEntry(effortTarget: "RPE 8").effortPercent == nil)

        var draft = validDraft()
        draft.groups[0].exercises[0].sets[0].effortTarget = "-5%"
        #expect(draft.validationError == "Effort must be between 1% and 100%.")
        draft.groups[0].exercises[0].sets[0].effortTarget = "RPE 8"
        #expect(draft.isValid)
    }

    @Test("an effort target over 50 characters fails validation; clearing the percentage fixes it")
    func effortTargetLength() {
        var draft = validDraft()
        // 47-char suffix: "5%" + suffix is 49, "100%" + suffix is 51.
        let suffix = " of " + String(repeating: "x", count: 43)
        draft.groups[0].exercises[0].sets[0].effortTarget = "5%" + suffix
        #expect(draft.isValid)

        draft.groups[0].exercises[0].sets[0].effortPercent = 100
        #expect(draft.validationError?.hasPrefix("Effort targets can be up to 50 characters") == true)

        draft.groups[0].exercises[0].sets[0].effortPercent = nil
        #expect(draft.groups[0].exercises[0].sets[0].effortTarget == nil)
        #expect(draft.isValid)
    }

    @Test("format writes whole numbers without a decimal and never traps on huge ones")
    func formatNumbers() {
        #expect(WorkoutDraft.format(80) == "80")
        #expect(WorkoutDraft.format(72.5) == "72.5")
        #expect(WorkoutDraft.format(1e20) == String(1e20))
    }
}
