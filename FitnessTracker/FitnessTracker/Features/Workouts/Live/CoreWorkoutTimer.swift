import Foundation
import Observation

/// Drives the "Start" core workout: an interval timer that steps through a
/// schedule of work / rest phases built from the Core setup (Sets · Time · Rest).
///
/// For sets = 6, time = 45, rest = 15 the schedule is 6 × (45s work + 15s rest) =
/// 360s. Each set's work phase shows a core exercise (cycling through the added
/// list); each rest phase shows "Rest".
///
/// Like `RestStopwatch`, elapsed time is derived from a start `Date` plus paused
/// accumulation, so the current phase / countdown stay accurate even if the tick
/// is throttled. The phase and remaining-seconds derivations are pure functions
/// of an elapsed value so they can be unit-tested without waiting on the ticker.
@Observable
@MainActor
final class CoreWorkoutTimer: Identifiable {
    struct Phase: Equatable {
        enum Kind { case work, rest }
        let kind: Kind
        let label: String
        let duration: Int   // seconds
        let setNumber: Int  // 1-based
    }

    let id = UUID()
    let phases: [Phase]
    let totalSets: Int
    let totalDuration: Int

    /// Cumulative end offset (seconds) of each phase — `phases[i]` occupies
    /// `[ends[i] - duration, ends[i])`.
    private let ends: [Int]

    private(set) var elapsed: TimeInterval = 0
    private(set) var isRunning = false

    private var startDate: Date?
    private var accumulated: TimeInterval = 0
    private var ticker: Task<Void, Never>?

    init(phases: [Phase], totalSets: Int) {
        self.phases = phases
        self.totalSets = totalSets
        var running = 0
        var ends: [Int] = []
        for phase in phases {
            running += phase.duration
            ends.append(running)
        }
        self.ends = ends
        self.totalDuration = running
    }

    /// Builds the schedule from the Core setup: per set, a work phase (cycling
    /// through `exercises`, or "Work" if none) then a rest phase. Zero-length
    /// work / rest phases are omitted.
    convenience init(sets: Int, workSeconds: Int, restSeconds: Int, exercises: [String]) {
        var built: [Phase] = []
        for setIndex in 0..<max(0, sets) {
            let setNumber = setIndex + 1
            if workSeconds > 0 {
                let label = exercises.isEmpty ? "Work" : exercises[setIndex % exercises.count]
                built.append(Phase(kind: .work, label: label, duration: workSeconds, setNumber: setNumber))
            }
            if restSeconds > 0 {
                built.append(Phase(kind: .rest, label: "Rest", duration: restSeconds, setNumber: setNumber))
            }
        }
        self.init(phases: built, totalSets: max(0, sets))
    }

    /// Builds the schedule for a curated interval workout (Core Strength): one
    /// work interval per exercise entry, in order, each followed by its rest.
    /// Nil for a workout that isn't an interval workout or has no intervals.
    convenience init?(intervalWorkout workout: StandaloneWorkoutDetailDTO) {
        guard let work = workout.intervalTimeSeconds,
              let rest = workout.intervalRestSeconds else { return nil }
        let names = workout.intervalExerciseNames
        guard !names.isEmpty, work > 0 else { return nil }
        self.init(sets: names.count, workSeconds: work, restSeconds: rest, exercises: names)
    }

    // MARK: - Pure derivations (also exercised by tests)

    /// Index of the phase active at `seconds` elapsed, or nil once finished.
    func phaseIndex(atElapsed seconds: Int) -> Int? {
        guard !phases.isEmpty, seconds < totalDuration else { return nil }
        for (index, end) in ends.enumerated() where seconds < end {
            return index
        }
        return nil
    }

    /// Whole seconds left in the phase active at `seconds` elapsed.
    func remaining(atElapsed seconds: Int) -> Int {
        guard let index = phaseIndex(atElapsed: seconds) else { return 0 }
        return max(0, ends[index] - seconds)
    }

    // MARK: - Live state

    private var elapsedSeconds: Int { Int(elapsed) }

    var isFinished: Bool { phases.isEmpty || elapsedSeconds >= totalDuration }

    var currentPhase: Phase? {
        guard let index = phaseIndex(atElapsed: elapsedSeconds) else { return nil }
        return phases[index]
    }

    var remaining: Int { remaining(atElapsed: elapsedSeconds) }

    /// Index of the active phase, or nil once finished.
    var currentPhaseIndex: Int? { phaseIndex(atElapsed: elapsedSeconds) }

    /// The phase after the current one, or nil on the last phase.
    var nextPhase: Phase? {
        guard let index = currentPhaseIndex, index + 1 < phases.count else { return nil }
        return phases[index + 1]
    }

    /// Fraction (0...1) of the current phase already elapsed; 1 once finished.
    var phaseProgress: Double { phaseProgress(atElapsed: elapsed) }

    /// Fraction (0...1) of the whole circuit already elapsed.
    var overallProgress: Double {
        guard totalDuration > 0 else { return 1 }
        return min(1, elapsed / Double(totalDuration))
    }

    /// Whole seconds left in the whole circuit.
    var totalRemaining: Int { max(0, totalDuration - elapsedSeconds) }

    /// Fractional progress through the phase active at `seconds` elapsed. Takes a
    /// `TimeInterval` so the ring can sweep smoothly between whole seconds.
    func phaseProgress(atElapsed seconds: TimeInterval) -> Double {
        guard let index = phaseIndex(atElapsed: Int(seconds)) else { return 1 }
        let duration = Double(phases[index].duration)
        let start = Double(ends[index]) - duration
        return min(1, max(0, (seconds - start) / duration))
    }

    /// Start offset of the phase to jump to on skip-forward: the next phase, or
    /// the end of the circuit from the last one.
    func skipForwardTarget(fromElapsed seconds: Int) -> Int {
        guard let index = phaseIndex(atElapsed: seconds) else { return totalDuration }
        return ends[index]
    }

    /// Start offset to jump to on skip-back. Like a music player: more than
    /// `restartThreshold` seconds into a phase restarts it; otherwise it goes
    /// back to the previous phase's start.
    func skipBackTarget(fromElapsed seconds: Int, restartThreshold: Int = 2) -> Int {
        guard let index = phaseIndex(atElapsed: seconds) ?? (phases.isEmpty ? nil : phases.count - 1)
        else { return 0 }
        let start = ends[index] - phases[index].duration
        if seconds - start > restartThreshold || index == 0 { return start }
        return ends[index - 1] - phases[index - 1].duration
    }

    // MARK: - Controls

    func start() {
        guard !isRunning, !isFinished else { return }
        isRunning = true
        startDate = Date()
        // The class is @MainActor, so this Task inherits main-actor isolation.
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self else { return }
                self.tick()
                if !self.isRunning { return }
            }
        }
    }

    func pause() {
        guard isRunning else { return }
        if let startDate {
            accumulated += Date().timeIntervalSince(startDate)
        }
        elapsed = accumulated
        startDate = nil
        isRunning = false
        ticker?.cancel()
        ticker = nil
    }

    func toggle() { isRunning ? pause() : start() }

    /// Jump to the next phase (or the end). Keeps running if it was running.
    func skipForward() { seek(to: skipForwardTarget(fromElapsed: elapsedSeconds)) }

    /// Restart the current phase, or go back to the previous one if it only just
    /// began. Keeps running if it was running.
    func skipBack() { seek(to: skipBackTarget(fromElapsed: elapsedSeconds)) }

    /// Move the clock to `seconds` elapsed, preserving the running state.
    private func seek(to seconds: Int) {
        let clamped = Double(min(max(0, seconds), totalDuration))
        accumulated = clamped
        elapsed = clamped
        guard isRunning else { return }
        if clamped >= Double(totalDuration) {
            startDate = nil   // already accounted for in `accumulated`
            end()
        } else {
            startDate = Date()
        }
    }

    /// End early — freeze wherever we are and stop ticking. The presenter
    /// dismisses the timer on tap.
    func end() {
        if isRunning, let startDate {
            accumulated += Date().timeIntervalSince(startDate)
            elapsed = accumulated
        }
        startDate = nil
        isRunning = false
        ticker?.cancel()
        ticker = nil
    }

    private func tick() {
        guard let startDate else { return }
        elapsed = accumulated + Date().timeIntervalSince(startDate)
        if elapsedSeconds >= totalDuration {
            // Clamp to the end and stop.
            elapsed = Double(totalDuration)
            accumulated = Double(totalDuration)
            self.startDate = nil
            isRunning = false
            ticker?.cancel()
            ticker = nil
        }
    }
}
