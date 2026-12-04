import Foundation

/// The editable, client-side form of a custom workout. Pure value type, so
/// validation and the wire body are testable without any UI.
///
/// A group with more than one exercise is a superset; a group with one is a
/// standard block. The type is derived rather than stored so the two can't
/// disagree. The builder edits reps, weight and a percentage effort target;
/// a set's RPE, notes and any non-percentage effort target ride along.
nonisolated struct WorkoutDraft: Equatable, Sendable {
    var name: String = ""
    var description: String = ""
    var groups: [Group] = []

    nonisolated struct Group: Identifiable, Equatable, Sendable {
        let id: UUID
        var label: String?
        var restSeconds: Int?
        var exercises: [Exercise]

        init(id: UUID = UUID(), label: String? = nil, restSeconds: Int? = nil, exercises: [Exercise]) {
            self.id = id
            self.label = label
            self.restSeconds = restSeconds
            self.exercises = exercises
        }

        var type: ExerciseGroupType { exercises.count > 1 ? .superset : .standard }
    }

    nonisolated struct Exercise: Identifiable, Equatable, Sendable {
        let id: UUID
        var exercise: ExerciseDTO
        var sets: [SetEntry]

        init(id: UUID = UUID(), exercise: ExerciseDTO, sets: [SetEntry]) {
            self.id = id
            self.exercise = exercise
            self.sets = sets
        }
    }

    nonisolated struct SetEntry: Identifiable, Equatable, Sendable {
        let id: UUID
        var reps: Int?
        var weight: Double?
        var rpe: Double?
        var effortTarget: String?
        var notes: String?

        init(
            id: UUID = UUID(), reps: Int? = nil, weight: Double? = nil,
            rpe: Double? = nil, effortTarget: String? = nil, notes: String? = nil
        ) {
            self.id = id
            self.reps = reps
            self.weight = weight
            self.rpe = rpe
            self.effortTarget = effortTarget
            self.notes = notes
        }

        /// A new set seeded with this one's reps, weight and effort ("Add set").
        func duplicated() -> SetEntry { SetEntry(reps: reps, weight: weight, effortTarget: effortTarget) }

        /// The percentage at the start of `effortTarget` ("80%", "80% of
        /// Bench 1RM"), the form the live views display. Nil for any other
        /// target ("RPE 8", "AMRAP"). A sign is read ("-5%" → -5) so a
        /// negative percentage fails validation rather than passing as text.
        ///
        /// Setting a value rewrites only that leading number, keeping any
        /// suffix, and replaces a non-percentage target. Clearing it removes
        /// a percentage target but leaves a non-percentage one alone.
        var effortPercent: Double? {
            get {
                guard let match = effortTarget?.firstMatch(of: #/^\s*(-?\d+(?:\.\d+)?)\s*%/#) else { return nil }
                return Double(match.output.1)
            }
            set {
                let match = effortTarget?.firstMatch(of: #/^\s*(-?\d+(?:\.\d+)?)\s*%/#)
                guard let newValue else {
                    if match != nil { effortTarget = nil }
                    return
                }
                let percent = "\(WorkoutDraft.format(newValue))%"
                if let match, let target = effortTarget {
                    effortTarget = percent + target[match.range.upperBound...]
                } else {
                    effortTarget = percent
                }
            }
        }
    }

    // MARK: - Limits (docs/API_CONTRACT_CUSTOM_WORKOUTS.md)

    enum Limits {
        static let nameMax = 100
        static let descriptionMax = 500
        static let groupsMax = 20
        static let exercisesPerGroupMax = 10
        static let setsPerExerciseMax = 20
        static let repsRange = 1...1000
        static let weightRange = 0.0...2000.0
        /// Client-side bound; the server only caps the target at 50 characters.
        static let effortPercentRange = 1.0...100.0
        /// The server's cap on `effortTarget`, suffix included.
        static let effortTargetMax = 50
        /// Sets a newly added exercise starts with.
        static let defaultSetCount = 3
    }

    var canAddGroup: Bool { groups.count < Limits.groupsMax }

    func canAddExercise(toGroup groupId: UUID) -> Bool {
        guard let group = groups.first(where: { $0.id == groupId }) else { return false }
        return group.exercises.count < Limits.exercisesPerGroupMax
    }

    // MARK: - Init from a saved workout

    init() {}

    init(workout: StandaloneWorkoutDetailDTO) {
        name = workout.name ?? ""
        description = workout.description ?? ""
        groups = workout.groups.sorted { $0.order < $1.order }.map(Self.group(from:))
    }

    private static func group(from dto: StandaloneWorkoutGroupDTO) -> Group {
        let exercises = dto.exercises.sorted { $0.order < $1.order }.map(exercise(from:))
        return Group(label: dto.label, restSeconds: dto.restSeconds, exercises: exercises)
    }

    private static func exercise(from dto: StandaloneWorkoutExerciseDTO) -> Exercise {
        let sets = dto.sets.sorted { $0.setNumber < $1.setNumber }.map(setEntry(from:))
        return Exercise(exercise: dto.exercise, sets: sets)
    }

    private static func setEntry(from dto: StandaloneWorkoutSetDTO) -> SetEntry {
        SetEntry(reps: dto.reps, weight: dto.weight, rpe: dto.rpe, effortTarget: dto.effortTarget, notes: dto.notes)
    }

    // MARK: - Editing

    /// Appends a new standard block holding `exercise` with default sets.
    mutating func addGroup(with exercise: ExerciseDTO) {
        guard canAddGroup else { return }
        groups.append(Group(exercises: [Self.newExercise(exercise)]))
    }

    /// Adds `exercise` to an existing block, turning it into a superset.
    mutating func addExercise(_ exercise: ExerciseDTO, toGroup groupId: UUID) {
        guard canAddExercise(toGroup: groupId),
              let index = groups.firstIndex(where: { $0.id == groupId }) else { return }
        groups[index].exercises.append(Self.newExercise(exercise))
    }

    /// Removes an exercise; a block left empty is removed with it.
    mutating func removeExercise(_ exerciseId: UUID, fromGroup groupId: UUID) {
        guard let g = groups.firstIndex(where: { $0.id == groupId }) else { return }
        groups[g].exercises.removeAll { $0.id == exerciseId }
        if groups[g].exercises.isEmpty { groups.remove(at: g) }
    }

    mutating func moveGroup(_ groupId: UUID, by offset: Int) {
        guard let from = groups.firstIndex(where: { $0.id == groupId }) else { return }
        let to = from + offset
        guard groups.indices.contains(to) else { return }
        groups.swapAt(from, to)
    }

    private static func newExercise(_ exercise: ExerciseDTO) -> Exercise {
        Exercise(exercise: exercise, sets: (0..<Limits.defaultSetCount).map { _ in SetEntry() })
    }

    // MARK: - Validation

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The first problem that would make the server reject this draft, worded
    /// for the user, or nil when it's ready to save.
    var validationError: String? {
        if trimmedName.isEmpty { return "Give your workout a name." }
        if trimmedName.count > Limits.nameMax { return "Names can be up to \(Limits.nameMax) characters." }
        if description.trimmingCharacters(in: .whitespacesAndNewlines).count > Limits.descriptionMax {
            return "Descriptions can be up to \(Limits.descriptionMax) characters."
        }
        if groups.isEmpty { return "Add at least one exercise." }
        for group in groups {
            for exercise in group.exercises {
                if exercise.sets.isEmpty { return "\(exercise.exercise.name) needs at least one set." }
                for set in exercise.sets {
                    if let reps = set.reps, !Limits.repsRange.contains(reps) {
                        return "Reps must be between \(Limits.repsRange.lowerBound) and \(Limits.repsRange.upperBound)."
                    }
                    if let weight = set.weight, !Limits.weightRange.contains(weight) {
                        return "Weight must be between 0 and \(Int(Limits.weightRange.upperBound))."
                    }
                    if let effort = set.effortPercent, !Limits.effortPercentRange.contains(effort) {
                        return "Effort must be between \(Int(Limits.effortPercentRange.lowerBound))% and \(Int(Limits.effortPercentRange.upperBound))%."
                    }
                    // A new percentage plus a kept suffix ("… of Bench 1RM")
                    // can run past the cap; clearing the field removes it.
                    if let target = set.effortTarget, target.count > Limits.effortTargetMax {
                        return "Effort targets can be up to \(Limits.effortTargetMax) characters. Clear the Effort % field to remove it."
                    }
                }
            }
        }
        return nil
    }

    var isValid: Bool { validationError == nil }

    /// "80" for whole numbers, "72.5" otherwise: how the builder shows and
    /// writes numbers.
    static func format(_ number: Double) -> String {
        number.rounded() == number && abs(number) < 1e15 ? String(Int(number)) : String(number)
    }

    // MARK: - Wire body

    /// POST/PUT body. Order and set numbers come from array position, so the
    /// draft's order is the saved order.
    func body() -> CustomWorkoutBody {
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return CustomWorkoutBody(
            name: trimmedName,
            description: trimmedDescription.isEmpty ? nil : trimmedDescription,
            groups: groups.map { group in
                CustomWorkoutBody.Group(
                    type: group.type,
                    label: group.label,
                    restSeconds: group.restSeconds,
                    exercises: group.exercises.map { exercise in
                        CustomWorkoutBody.Exercise(
                            exerciseId: exercise.exercise.id,
                            sets: exercise.sets.map { set in
                                CustomWorkoutBody.WorkoutSet(
                                    reps: set.reps, weight: set.weight, rpe: set.rpe,
                                    effortTarget: set.effortTarget, notes: set.notes
                                )
                            }
                        )
                    }
                )
            }
        )
    }
}
