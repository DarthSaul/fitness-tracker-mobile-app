import Foundation
import Observation
import OSLog

/// The App Store Guideline 1.2 Terms of Use gate (server contract:
/// `docs/API_CONTRACT_TERMS_OF_USE.md`). Until the user has accepted the
/// current terms, the app blocks creating a post, uploading a post photo and
/// setting a non-empty bio. Everything else (reading, reacting, following,
/// reporting, blocking, clearing a bio) stays available.
///
/// The app is the gate: server enforcement is off so older builds keep
/// working. Once it's on, a gated route that still slips through returns
/// `403 terms_not_accepted`, which `retryingIfNotAccepted` handles.
///
/// Each screen with a gated action owns one prompt and presents it with
/// `.termsOfUseSheet(_:)`, so the sheet always comes up over the screen that
/// asked, even when another gated screen is alive in a different tab.
@Observable
@MainActor
final class TermsPrompt {
    /// Drives the sheet. Setting it false (a swipe down) declines.
    var isPresented = false
    private(set) var isAccepting = false
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    private let context: SocialContext
    /// The suspended gated action, resumed once the sheet has fully
    /// dismissed so whatever comes next (the photo picker) can present.
    private var waiting: CheckedContinuation<Bool, Never>?
    private var outcome = false
    private var hasOffered = false

    init(context: SocialContext) {
        self.context = context
    }

    /// The acceptance state from the cached `/api/auth/me` profile.
    var terms: TermsStatus? { context.sessionManager.userProfile?.terms }

    var isAccepted: Bool { terms?.accepted == true }

    // MARK: - Gating

    /// Returns true at once if the current terms are accepted. Otherwise
    /// shows the terms and returns whether the user agreed. The gated action
    /// continues only on true.
    func requireAcceptance() async -> Bool {
        if isAccepted { return true }
        // Already asking (a second tap behind the sheet): don't stack a
        // second request, just don't run this one.
        guard waiting == nil else { return false }
        errorMessage = nil
        outcome = false
        return await withCheckedContinuation { continuation in
            waiting = continuation
            isPresented = true
        }
    }

    /// The launch check: the terms cover the whole app, so offer them once
    /// (per prompt, i.e. per signed-in session) as soon as they're known to
    /// be unaccepted. Dismissible, and nothing waits on the answer: the
    /// gated actions still ask on their own if the user picks Not Now.
    func offerIfNeeded() {
        // Accepted through another screen's prompt while this offer was up
        // or queued: withdraw it rather than ask again.
        if isAccepted, isPresented, waiting == nil {
            isPresented = false
            return
        }
        guard !hasOffered, let terms, !terms.accepted, !isPresented else { return }
        hasOffered = true
        errorMessage = nil
        outcome = false
        isPresented = true
    }

    /// Runs a gated request that has already passed `requireAcceptance()`.
    /// If the server refuses it with `403 terms_not_accepted` (the terms
    /// changed since the profile was fetched), shows the version it names
    /// and retries once. Returns nil if the user doesn't agree.
    func retryingIfNotAccepted<T>(_ request: () async throws -> T) async throws -> T? {
        do {
            return try await request()
        } catch let error as APIError where error.isTermsNotAccepted {
            Logger.data.info("Gated request refused: terms not accepted. Asking again.")
            if case .httpError(_, _, let data) = error,
               let version = APIError.decodeTermsCurrentVersion(from: data) {
                context.sessionManager.markTermsNotAccepted(currentVersion: version)
            } else {
                await context.sessionManager.loadProfile()
            }
            guard await requireAcceptance() else { return nil }
            return try await request()
        }
    }

    // MARK: - Sheet actions

    /// The sheet's `.task`: fetches the profile if the terms aren't known
    /// yet (the launch fetch failed).
    func loadIfNeeded() async {
        guard terms == nil, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        await context.sessionManager.loadProfile()
        if terms == nil {
            errorMessage = "Couldn't load the Terms of Use. Check your connection and try again."
        } else {
            errorMessage = nil
            if isAccepted { finish(accepted: true) }
        }
    }

    /// Agree: accepts the version on screen.
    func accept() async {
        guard let version = terms?.currentVersion, !isAccepting else { return }
        isAccepting = true
        errorMessage = nil
        defer { isAccepting = false }
        do {
            let status = try await context.repository.acceptTerms(version: version)
            context.sessionManager.applyTerms(status)
            finish(accepted: status.accepted)
        } catch let error as APIError {
            await handle(error)
        } catch {
            Logger.data.error("Accept terms failed: \(error)")
            errorMessage = APIFailure(error).message
        }
    }

    /// Not Now.
    func decline() {
        finish(accepted: false)
    }

    /// The sheet's `onDismiss`, however it closed.
    func sheetDidDismiss() {
        let continuation = waiting
        waiting = nil
        continuation?.resume(returning: outcome)
        outcome = false
    }

    private func finish(accepted: Bool) {
        outcome = accepted
        isPresented = false
    }

    private func handle(_ error: APIError) async {
        Logger.data.error("Accept terms failed: \(error)")
        switch error {
        case .httpError(409, _, let data)
            where APIError.decodeServerErrorCode(from: data) == "terms_version_outdated":
            // The terms changed while the sheet was open. Never accept the
            // new version unseen: refetch and show it.
            await context.sessionManager.loadProfile()
            if isAccepted {
                finish(accepted: true)
            } else {
                errorMessage = "The Terms of Use were just updated. Please review them and agree again."
            }
        case .httpError(404, _, _):
            // The account no longer exists. Signing out tears the screen
            // down, so the sheet's onDismiss may never run: resume now.
            finish(accepted: false)
            sheetDidDismiss()
            await context.handleUnauthorized()
        default:
            guard let failure = await context.failure(from: error) else {
                // Signed out (401), as above.
                finish(accepted: false)
                sheetDidDismiss()
                return
            }
            errorMessage = failure.message
        }
    }
}
