import Foundation
import Observation
import OSLog

/// Drives the create/edit sheet for a custom workout. Creating POSTs; editing
/// PUTs the whole workout. A PUT can answer with a **different id** (the old
/// version is archived when it has history), so callers must use the returned
/// workout, never the id they sent.
@Observable
@MainActor
final class WorkoutBuilderViewModel: Identifiable {
    var draft: WorkoutDraft
    private(set) var isSaving = false
    /// A failed save, shown as an error alert.
    var saveError: String?

    /// The workout being edited, or nil when creating.
    let editingId: String?
    private let initialDraft: WorkoutDraft
    private let repository: StandaloneWorkoutRepository
    private let sessionManager: SessionManager

    init(
        editing workout: StandaloneWorkoutDetailDTO? = nil,
        repository: StandaloneWorkoutRepository,
        sessionManager: SessionManager
    ) {
        let draft = workout.map(WorkoutDraft.init(workout:)) ?? WorkoutDraft()
        self.draft = draft
        self.initialDraft = draft
        self.editingId = workout?.id
        self.repository = repository
        self.sessionManager = sessionManager
    }

    var isEditing: Bool { editingId != nil }
    var hasChanges: Bool { draft != initialDraft }
    var canSave: Bool { draft.isValid && !isSaving && (hasChanges || !isEditing) }

    /// Saves the draft. Returns the saved workout (with its current id), or nil
    /// on failure, with `saveError` set.
    func save() async -> StandaloneWorkoutDetailDTO? {
        if let message = draft.validationError {
            saveError = message
            return nil
        }
        isSaving = true
        defer { isSaving = false }
        do {
            let body = draft.body()
            if let editingId {
                return try await repository.replaceWorkout(id: editingId, body)
            }
            return try await repository.createWorkout(body)
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("WorkoutBuilderViewModel.save failed: \(error)")
            saveError = Self.saveErrorMessage(for: error, isEditing: isEditing)
        }
        return nil
    }

    /// 409 on edit: a session for this workout is in progress. 409 on create:
    /// the 100-workout cap. 400 carries the server's reason (e.g. a field path).
    nonisolated static func saveErrorMessage(for error: any Error, isEditing: Bool) -> String {
        switch APIFailure(error) {
        case .conflict(let message):
            if isEditing { return "This workout is in progress. Finish or discard it before editing." }
            return message ?? "You've reached the maximum number of workouts."
        case .notFound:
            return "This workout no longer exists."
        case let failure:
            return failure.message
        }
    }
}
