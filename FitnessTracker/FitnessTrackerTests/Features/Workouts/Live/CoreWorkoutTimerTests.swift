import Foundation
import Testing
@testable import FitnessTracker

@Suite("CoreWorkoutTimer")
@MainActor
struct CoreWorkoutTimerTests {
    @Test("builds work+rest phases per set, cycling exercises")
    func schedule() {
        let timer = CoreWorkoutTimer(sets: 3, workSeconds: 45, restSeconds: 15, exercises: ["A", "B"])

        #expect(timer.phases.count == 6)                       // 3 sets × (work + rest)
        #expect(timer.totalDuration == 3 * (45 + 15))          // 180 → matches "6:00"-style estimate
        #expect(timer.phases.map(\.kind) == [.work, .rest, .work, .rest, .work, .rest])
        // Exercises cycle A, B, A across the three work phases.
        #expect(timer.phases.filter { $0.kind == .work }.map(\.label) == ["A", "B", "A"])
        #expect(timer.phases.map(\.setNumber) == [1, 1, 2, 2, 3, 3])
    }

    @Test("omits zero-length rest phases")
    func noRest() {
        let timer = CoreWorkoutTimer(sets: 2, workSeconds: 30, restSeconds: 0, exercises: ["A"])

        #expect(timer.phases.count == 2)
        #expect(timer.phases.allSatisfy { $0.kind == .work })
        #expect(timer.totalDuration == 60)
    }

    @Test("labels work phases \"Work\" when no exercises are added")
    func genericWork() {
        let timer = CoreWorkoutTimer(sets: 1, workSeconds: 20, restSeconds: 10, exercises: [])
        #expect(timer.phases.first?.label == "Work")
    }

    @Test("phase index + remaining track elapsed across boundaries")
    func phaseAtElapsed() {
        // 0..45 work (set 1), 45..60 rest, 60..105 work (set 2), 105..120 rest.
        let timer = CoreWorkoutTimer(sets: 2, workSeconds: 45, restSeconds: 15, exercises: ["A"])

        #expect(timer.phaseIndex(atElapsed: 0) == 0)
        #expect(timer.remaining(atElapsed: 0) == 45)
        #expect(timer.remaining(atElapsed: 44) == 1)
        #expect(timer.phaseIndex(atElapsed: 45) == 1)                 // rest starts
        #expect(timer.phases[timer.phaseIndex(atElapsed: 45)!].kind == .rest)
        #expect(timer.remaining(atElapsed: 45) == 15)
        #expect(timer.phaseIndex(atElapsed: 60) == 2)                 // set 2 work
        #expect(timer.phaseIndex(atElapsed: 119) == 3)                // last rest
        #expect(timer.phaseIndex(atElapsed: 120) == nil)             // finished
    }

    @Test("empty schedule is finished immediately")
    func emptyFinished() {
        let timer = CoreWorkoutTimer(sets: 0, workSeconds: 45, restSeconds: 15, exercises: [])
        #expect(timer.phases.isEmpty)
        #expect(timer.isFinished)
    }

    // Schedule for the tests below (2 sets, 45/15):
    // 0..45 work, 45..60 rest, 60..105 work, 105..120 rest.

    @Test("phase progress is fractional within a phase and 1 once finished")
    func phaseProgress() {
        let timer = CoreWorkoutTimer(sets: 2, workSeconds: 45, restSeconds: 15, exercises: ["A"])

        #expect(timer.phaseProgress(atElapsed: 0) == 0)
        #expect(abs(timer.phaseProgress(atElapsed: 22.5) - 0.5) < 0.0001)
        #expect(timer.phaseProgress(atElapsed: 45) == 0)              // rest just began
        #expect(abs(timer.phaseProgress(atElapsed: 52.5) - 0.5) < 0.0001)
        #expect(timer.phaseProgress(atElapsed: 120) == 1)
    }

    @Test("skip forward jumps to the next phase's start, or the end")
    func skipForward() {
        let timer = CoreWorkoutTimer(sets: 2, workSeconds: 45, restSeconds: 15, exercises: ["A"])

        #expect(timer.skipForwardTarget(fromElapsed: 0) == 45)
        #expect(timer.skipForwardTarget(fromElapsed: 50) == 60)
        #expect(timer.skipForwardTarget(fromElapsed: 110) == 120)     // last phase → finish
        #expect(timer.skipForwardTarget(fromElapsed: 120) == 120)     // already finished
    }

    @Test("skip back restarts the phase, or goes to the previous one near its start")
    func skipBack() {
        let timer = CoreWorkoutTimer(sets: 2, workSeconds: 45, restSeconds: 15, exercises: ["A"])

        #expect(timer.skipBackTarget(fromElapsed: 70) == 60)          // 10s in → restart
        #expect(timer.skipBackTarget(fromElapsed: 61) == 45)          // 1s in → previous (rest)
        #expect(timer.skipBackTarget(fromElapsed: 1) == 0)            // first phase can't go back further
        #expect(timer.skipBackTarget(fromElapsed: 120) == 105)        // from finished → last phase
    }

    @Test("skipping forward through every phase finishes the circuit")
    func skipToFinish() {
        let timer = CoreWorkoutTimer(sets: 1, workSeconds: 30, restSeconds: 10, exercises: ["A"])

        #expect(timer.nextPhase?.kind == .rest)
        timer.skipForward()
        #expect(timer.currentPhase?.kind == .rest)
        #expect(timer.nextPhase == nil)
        timer.skipForward()
        #expect(timer.isFinished)
        #expect(timer.totalRemaining == 0)
        #expect(timer.overallProgress == 1)
    }
}

// MARK: - Curated interval workouts (Core Strength)

@Suite("CoreWorkoutTimer from an interval workout")
@MainActor
struct CoreWorkoutTimerIntervalWorkoutTests {
    /// A standalone workout in the GET /api/standalone-workout-sessions/:id
    /// `workout` shape: one group, each entry one interval, sets ignored.
    private func decodeWorkout(time: String, rest: String, entries: [(order: Int, name: String)]) throws -> StandaloneWorkoutDetailDTO {
        let exercises = entries.map { entry in
            """
            {"id":"swe\(entry.order)","groupId":"g1","exerciseId":"ex-\(entry.name)","order":\(entry.order),
             "exercise":{"id":"ex-\(entry.name)","name":"\(entry.name)","description":null},
             "sets":[{"id":"s\(entry.order)","standaloneWorkoutExerciseId":"swe\(entry.order)","setNumber":1,
                      "reps":null,"weight":null,"rpe":null,"notes":null,"effortTarget":null}]}
            """
        }.joined(separator: ",")
        let json = """
        {"id":"sw1","category":"Core","order":3,"name":"6-Min Core: Classic","description":null,
         "createdAt":"2026-12-03T10:00:00.000Z","origin":"CURATED",
         "intervalTimeSeconds":\(time),"intervalRestSeconds":\(rest),
         "groups":[{"id":"g1","standaloneWorkoutId":"sw1","order":1,"type":"STANDARD","label":null,
                    "restSeconds":null,"exercises":[\(exercises)]}]}
        """
        return try JSONCoding.decoder.decode(StandaloneWorkoutDetailDTO.self, from: Data(json.utf8))
    }

    @Test("one interval per entry, in entry order, repeats kept")
    func buildsFromEntries() throws {
        // Out of order on the wire, with a repeat ("x2"-style).
        let workout = try decodeWorkout(time: "45", rest: "15", entries: [
            (2, "Dead Bug"), (1, "Plank"), (3, "Plank")
        ])

        let timer = try #require(CoreWorkoutTimer(intervalWorkout: workout))

        #expect(timer.totalSets == 3)
        #expect(timer.totalDuration == 3 * (45 + 15))
        #expect(timer.phases.filter { $0.kind == .work }.map(\.label) == ["Plank", "Dead Bug", "Plank"])
    }

    @Test("zero rest makes work-only phases")
    func zeroRest() throws {
        let workout = try decodeWorkout(time: "30", rest: "0", entries: [(1, "Plank"), (2, "Dead Bug")])
        let timer = try #require(CoreWorkoutTimer(intervalWorkout: workout))
        #expect(timer.phases.allSatisfy { $0.kind == .work })
        #expect(timer.totalDuration == 60)
    }

    @Test("a workout without interval timing builds no timer")
    func notAnIntervalWorkout() throws {
        let workout = try decodeWorkout(time: "null", rest: "null", entries: [(1, "Plank")])
        #expect(workout.isIntervalWorkout == false)
        #expect(CoreWorkoutTimer(intervalWorkout: workout) == nil)
    }
}
