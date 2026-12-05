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
