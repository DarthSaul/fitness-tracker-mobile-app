import Foundation
import Observation
import OSLog

/// Edits the rating of one completed session: thumbs up / down plus an
/// optional comment. Shared by the post-workout share prompt and the
/// history detail screens.
///
/// Saving: tapping a thumb saves right away; the comment saves when the
/// field loses focus, on its Save button, and on `flush()` before the screen
/// goes away. Tapping the selected thumb again clears the rating. PUT
/// replaces both fields, so every save sends the current comment too.
/// Saves run one after another and each sends the state at the time it
/// runs, so the last thing the user did is what the server keeps.
@Observable
@MainActor
final class WorkoutRatingEditor {
    /// Server limit, counted in Unicode scalars after trimming.
    static let commentMax = 500

    let session: RatedSession
    private(set) var value: WorkoutRatingValue?
    var comment: String
    /// What the server holds, as last confirmed.
    private(set) var saved: WorkoutRatingDTO?
    private(set) var isSaving = false
    private(set) var errorMessage: String?

    private let repository: WorkoutRatingRepository
    private let onUnauthorized: @MainActor () async -> Void
    /// Tail of the serial save queue.
    private var saveChain: Task<Void, Never>?

    init(
        session: RatedSession,
        rating: WorkoutRatingDTO?,
        repository: WorkoutRatingRepository,
        onUnauthorized: @escaping @MainActor () async -> Void = {}
    ) {
        self.session = session
        self.saved = rating
        self.value = rating?.value
        self.comment = rating?.comment ?? ""
        self.repository = repository
        self.onUnauthorized = onUnauthorized
    }

    // MARK: - Derived state

    /// What the server would store: trimmed, nil when blank.
    var normalizedComment: String? {
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var commentLength: Int { normalizedComment?.unicodeScalars.count ?? 0 }
    var isCommentTooLong: Bool { commentLength > Self.commentMax }

    var hasUnsavedChanges: Bool {
        value != saved?.value || (value != nil && normalizedComment != saved?.comment)
    }

    /// A rating is picked and only the comment differs from the server's.
    var hasUnsavedComment: Bool {
        value != nil && value == saved?.value && normalizedComment != saved?.comment
    }

    // MARK: - Actions

    /// Picks a thumb, or clears the rating when the picked one is tapped again.
    func toggle(_ newValue: WorkoutRatingValue) {
        value = (value == newValue) ? nil : newValue
        save()
    }

    /// Queues a save of the current state. No-op when nothing changed.
    /// The task holds the editor strongly so a save queued as the screen
    /// closes (onDisappear) still runs after the view model is released.
    func save() {
        let previous = saveChain
        saveChain = Task {
            await previous?.value
            await self.performSave()
        }
    }

    /// Saves anything pending and waits for every queued save to finish.
    func flush() async {
        save()
        await saveChain?.value
    }

    private func performSave() async {
        // Clearing doesn't send the comment, so only a PUT checks its length.
        guard hasUnsavedChanges, value == nil || !isCommentTooLong else { return }
        let value = self.value
        let comment = normalizedComment
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            if let value {
                saved = try await repository.rate(session, value: value, comment: comment)
            } else {
                try await repository.clear(session)
                saved = nil
            }
        } catch {
            let failure = APIFailure(error)
            if failure == .unauthorized {
                await onUnauthorized()
                return
            }
            Logger.data.error("Saving workout rating failed: \(error)")
            errorMessage = failure.message
        }
    }
}
