import Foundation
import Observation
import OSLog

/// What the post-workout share prompt shows about the workout just finished.
/// These are the user's own stats, shown only to them; the post they share
/// carries just the program's name (ADR 001).
nonisolated struct WorkoutCompletionSummary: Equatable, Sendable {
    /// The id field the post needs (program vs standalone session).
    let share: CreatePostBody.SharedWorkout
    /// Program or standalone workout name, when known up front.
    var title: String?
    /// "Week 2 · Day 4" for a program workout.
    var position: String?
    let sets: Int
    let volumeLbs: Double
    /// Set for a timed circuit: the share prompt shows intervals and time
    /// instead of sets and lbs (none are logged).
    var interval: IntervalStats? = nil

    nonisolated struct IntervalStats: Equatable, Sendable {
        let count: Int
        let seconds: Int
    }

    /// "Arm Farm 2 · Week 2 · Day 4".
    var subtitle: String {
        [title, position].compactMap { $0 }.joined(separator: " · ")
    }

    /// The session to rate on the share prompt.
    var ratedSession: RatedSession {
        switch share {
        case .program(let id): return .program(sessionId: id)
        case .standalone(let id): return .standalone(sessionId: id)
        }
    }

    var formattedVolume: String {
        volumeLbs >= 1000 ? String(format: "%.1fk", volumeLbs / 1000) : String(format: "%.0f", volumeLbs)
    }

    /// `completedSets` must be the live view model's current sets, not the
    /// session's `completedSets` — that's the snapshot from when the workout
    /// loaded and misses every set logged since.
    static func program(
        _ session: ActiveWorkoutResponseDTO.ActiveWorkoutSession,
        completedSets: [CompletedSetDTO]
    ) -> WorkoutCompletionSummary {
        WorkoutCompletionSummary(
            share: .program(sessionId: session.id),
            title: nil,
            position: "Week \(session.weekNumber) · Day \(session.dayNumber)",
            sets: completedSets.count,
            volumeLbs: volume(completedSets.map { ($0.reps, $0.weight) })
        )
    }

    /// See `program(_:completedSets:)` on which sets to pass.
    static func standalone(
        sessionId: String,
        workoutName: String,
        completedSets: [StandaloneCompletedSetDTO]
    ) -> WorkoutCompletionSummary {
        WorkoutCompletionSummary(
            share: .standalone(sessionId: sessionId),
            title: workoutName,
            position: nil,
            sets: completedSets.count,
            volumeLbs: volume(completedSets.map { ($0.reps, $0.weight) })
        )
    }

    /// Σ reps × weight over sets that have both.
    static func volume(_ sets: [(reps: Int?, weight: Double?)]) -> Double {
        sets.reduce(0) { total, set in
            guard let reps = set.reps, let weight = set.weight else { return total }
            return total + Double(reps) * weight
        }
    }
}

/// The post-workout share prompt (design-spec 05): shown right after a
/// workout is completed, offering to post it to followers with a caption
/// and up to four photos.
@Observable
@MainActor
final class PostWorkoutShareViewModel {
    static let captionMax = ComposeViewModel.captionMax

    private(set) var summary: WorkoutCompletionSummary
    var caption = ""
    let photoAttachments: PhotoAttachments
    /// My follower count, for "48 followers will see it"; nil until loaded.
    private(set) var followerCount: Int?
    private(set) var isSharing = false
    private(set) var errorMessage: String?
    /// Flips on a successful share, for the success haptic.
    private(set) var didShare = false

    private let context: SocialContext
    private let historyRepository: HistoryRepository
    /// The Terms of Use gate for sharing and photo uploads.
    let terms: TermsPrompt

    init(
        summary: WorkoutCompletionSummary,
        context: SocialContext,
        historyRepository: HistoryRepository
    ) {
        self.summary = summary
        self.context = context
        let terms = TermsPrompt(context: context)
        self.terms = terms
        self.photoAttachments = PhotoAttachments(context: context, terms: terms)
        self.historyRepository = historyRepository
    }

    // MARK: - Loading

    /// Follower count, plus the program's name for a program workout (the
    /// live session doesn't carry it; the newest history row does, even
    /// when this workout finished the program).
    func load() async {
        async let count = loadFollowerCount()
        async let name = loadProgramName()
        let (followers, programName) = await (count, name)
        followerCount = followers
        if summary.title == nil, let programName { summary.title = programName }
    }

    private func loadFollowerCount() async -> Int? {
        guard let userId = context.currentUserId else { return nil }
        return try? await context.repository.fetchProfile(userId: userId).followerCount
    }

    private func loadProgramName() async -> String? {
        guard case .program(let sessionId) = summary.share else { return nil }
        let recent = try? await historyRepository.fetchHistory(limit: 5)
        for entry in recent ?? [] {
            if case .program(let session) = entry, session.id == sessionId { return session.programName }
        }
        return nil
    }

    // MARK: - Copy

    /// "48 followers will see it on their timeline."
    var audienceText: String {
        switch followerCount {
        case .some(0):
            return "No one follows you yet. It'll show on your profile."
        case .some(1):
            return "1 follower will see it on their timeline."
        case .some(let count):
            return "\(count) followers will see it on their timeline."
        case nil:
            return "Your followers will see it on their timeline."
        }
    }

    var isCaptionTooLong: Bool { SocialRules.postBodyLength(caption) > Self.captionMax }

    /// Off while sharing, over the caption limit, while photos upload, or
    /// with a failed photo still attached.
    var canShare: Bool { !isSharing && !isCaptionTooLong && photoAttachments.isReadyToPost }

    // MARK: - Share

    /// Posts the workout with the caption and photos. Returns whether the prompt can
    /// close (shared, or already shared before).
    func share() async -> Bool {
        guard canShare, await terms.requireAcceptance(), canShare else { return false }
        isSharing = true
        errorMessage = nil
        defer { isSharing = false }
        let body = CreatePostBody(
            body: caption,
            photoIds: photoAttachments.uploadedPhotoIds,
            sharing: summary.share
        )
        do {
            guard let post = try await terms.retryingIfNotAccepted({
                try await context.repository.createPost(body)
            }) else { return false }
            context.events.send(.postCreated(post))
            didShare = true
            return true
        } catch {
            guard let failure = await context.failure(from: error) else { return false }
            Logger.data.error("Share workout failed: \(error)")
            if case .conflict(let message) = failure, message == "Workout already shared" {
                // A retried tap after a post that did go through: it's shared.
                return true
            }
            errorMessage = failure.message
            return false
        }
    }
}
