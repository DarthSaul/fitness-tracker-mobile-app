import Foundation
import Testing
import UIKit
@testable import FitnessTracker

@Suite("Terms of Use gate")
@MainActor
struct TermsPromptTests {
    private let acceptEndpoint = APIEndpoint.acceptTerms(AcceptTermsBody(version: ""))
    private let createEndpoint = APIEndpoint.createPost(CreatePostBody(body: nil))

    private func acceptedStatus(_ version: String = SocialTestHarness.termsVersion) -> TermsStatus {
        TermsStatus(currentVersion: version, acceptedVersion: version, acceptedAt: "2026-12-04T03:36:18.488Z", accepted: true)
    }

    private func sentVersions(_ harness: SocialTestHarness) -> [String] {
        harness.sent { if case .acceptTerms(let body) = $0 { body.version } else { nil } }
    }

    private func createCount(_ harness: SocialTestHarness) -> Int {
        harness.sent { if case .createPost(let body) = $0 { body } else { nil } }.count
    }

    /// Waits for the gate to put its sheet up.
    private func waitForSheet(_ prompt: TermsPrompt) async {
        for _ in 0..<200 where !prompt.isPresented { await Task.yield() }
    }

    /// What the sheet does when the user taps Agree: accept, then dismiss.
    private func agree(_ prompt: TermsPrompt) async {
        await waitForSheet(prompt)
        await prompt.accept()
        prompt.sheetDidDismiss()
    }

    // MARK: - Wire

    @Test("terms decode from /api/auth/me, never accepted")
    func decodesProfileTerms() throws {
        let json = #"""
        {"id":"u","email":"e@x.com","name":null,"avatarUrl":null,
         "terms":{"currentVersion":"2026-12-03","acceptedVersion":null,"acceptedAt":null,"accepted":false}}
        """#
        let profile = try JSONCoding.decoder.decode(UserProfile.self, from: Data(json.utf8))
        #expect(profile.terms == TermsStatus(currentVersion: "2026-12-03", acceptedVersion: nil, acceptedAt: nil, accepted: false))
    }

    @Test("accept is POST /api/terms/accept with the version")
    func acceptEndpointShape() {
        let endpoint = APIEndpoint.acceptTerms(AcceptTermsBody(version: "2026-12-03"))
        #expect(endpoint.path == "/api/terms/accept")
        #expect(endpoint.method == .post)
        #expect(endpoint.body as? AcceptTermsBody == AcceptTermsBody(version: "2026-12-03"))
    }

    // MARK: - Gate

    @Test("accepted terms pass straight through without the sheet")
    func acceptedPassesThrough() async {
        let harness = SocialTestHarness()
        let prompt = TermsPrompt(context: harness.context)
        #expect(await prompt.requireAcceptance())
        #expect(!prompt.isPresented)
    }

    @Test("agreeing accepts the version shown, stores the result, then posts")
    func agreeThenPost() async {
        let harness = SocialTestHarness()
        harness.setTerms(accepted: false)
        harness.client.stub(acceptEndpoint, response: acceptedStatus())
        harness.client.stub(createEndpoint, response: SocialFactory.post("new", isMine: true))
        let viewModel = ComposeViewModel(context: harness.context)
        viewModel.caption = "First post"

        let submit = Task { await viewModel.submit() }
        await waitForSheet(viewModel.terms)
        #expect(createCount(harness) == 0, "nothing is posted before agreeing")
        await agree(viewModel.terms)

        #expect(await submit.value)
        #expect(sentVersions(harness) == [SocialTestHarness.termsVersion])
        #expect(harness.sessionManager.userProfile?.terms?.accepted == true)
        #expect(createCount(harness) == 1)
    }

    @Test("Not Now cancels the post and sends nothing")
    func declineCancels() async {
        let harness = SocialTestHarness()
        harness.setTerms(accepted: false)
        let viewModel = ComposeViewModel(context: harness.context)
        viewModel.caption = "First post"

        let submit = Task { await viewModel.submit() }
        await waitForSheet(viewModel.terms)
        viewModel.terms.decline()
        viewModel.terms.sheetDidDismiss()

        #expect(await submit.value == false)
        #expect(createCount(harness) == 0)
        #expect(sentVersions(harness).isEmpty)
        #expect(viewModel.errorMessage == nil)
    }

    @Test("409 terms_version_outdated refetches and asks again without accepting the new version")
    func outdatedVersion() async {
        let harness = SocialTestHarness()
        harness.setTerms(accepted: false, version: "2026-12-03")
        harness.client.stubHTTPError(
            acceptEndpoint, status: 409,
            body: #"{"data":{"code":"terms_version_outdated","currentVersion":"2027-01-10"}}"#
        )
        harness.client.stubJSON(.getMe, #"""
        {"id":"user-me","email":"me@example.com","name":null,"avatarUrl":null,
         "terms":{"currentVersion":"2027-01-10","acceptedVersion":null,"acceptedAt":null,"accepted":false}}
        """#)
        let prompt = TermsPrompt(context: harness.context)

        let gate = Task { await prompt.requireAcceptance() }
        await waitForSheet(prompt)
        await prompt.accept()

        #expect(prompt.isPresented, "the sheet stays up, now showing the new terms")
        #expect(prompt.terms?.currentVersion == "2027-01-10")
        #expect(prompt.errorMessage != nil)
        #expect(sentVersions(harness) == ["2026-12-03"], "the new version isn't sent unseen")

        prompt.decline()
        prompt.sheetDidDismiss()
        #expect(await gate.value == false)
    }

    @Test("a server 403 terms_not_accepted shows the named version, accepts it and retries once")
    func serverRefusalRetries() async throws {
        let harness = SocialTestHarness()  // cached as accepted, but the terms changed
        harness.client.stub(acceptEndpoint, response: acceptedStatus("2027-01-10"))
        var attempts = 0
        harness.client.handlers[MockAPIClient.key(for: createEndpoint)] = { _ in
            attempts += 1
            if attempts == 1 {
                throw APIError.httpError(
                    statusCode: 403, message: "Accept the Terms of Use to continue",
                    data: Data(#"{"data":{"code":"terms_not_accepted","currentVersion":"2027-01-10"}}"#.utf8)
                )
            }
            return try JSONCoding.encoder.encode(SocialFactory.post("new", isMine: true))
        }
        let viewModel = ComposeViewModel(context: harness.context)
        viewModel.caption = "Hello"

        let submit = Task { await viewModel.submit() }
        await agree(viewModel.terms)

        #expect(await submit.value)
        #expect(attempts == 2)
        #expect(sentVersions(harness) == ["2027-01-10"])
    }

    @Test("another 403 (profile_private) isn't mistaken for the terms")
    func otherForbiddenIsNotTerms() {
        let error = APIError.httpError(statusCode: 403, message: nil, data: Data(#"{"data":{"code":"profile_private"}}"#.utf8))
        #expect(!error.isTermsNotAccepted)
    }

    @Test("the 404 path resumes the gate with false and signs out")
    func accountGone() async {
        let harness = SocialTestHarness()
        harness.setTerms(accepted: false)
        harness.client.stubHTTPError(acceptEndpoint, status: 404)
        let prompt = TermsPrompt(context: harness.context)

        let gate = Task { await prompt.requireAcceptance() }
        await waitForSheet(prompt)
        await prompt.accept()

        #expect(await gate.value == false, "the gated task doesn't hang")
        #expect(harness.sessionManager.authState == .unauthenticated)
    }

    @Test("unknown terms that load as accepted resume the gate without an Agree tap")
    func loadsAsAccepted() async {
        let harness = SocialTestHarness()
        // A profile from before terms existed: terms unknown.
        harness.sessionManager.applyProfile(UserProfile(id: "user-me", email: "me@example.com", name: nil, avatarUrl: nil))
        harness.client.stubJSON(.getMe, #"""
        {"id":"user-me","email":"me@example.com","name":null,"avatarUrl":null,
         "terms":{"currentVersion":"2026-12-03","acceptedVersion":"2026-12-03","acceptedAt":"2026-12-04T03:36:18.488Z","accepted":true}}
        """#)
        let prompt = TermsPrompt(context: harness.context)

        let gate = Task { await prompt.requireAcceptance() }
        await waitForSheet(prompt)
        await prompt.loadIfNeeded()
        #expect(!prompt.isPresented)
        prompt.sheetDidDismiss()

        #expect(await gate.value)
        #expect(sentVersions(harness).isEmpty)
    }

    // MARK: - Photos and the share prompt

    @Test("a photo upload refused for terms, then declined, fails with the terms message")
    func photoUploadDeclined() async throws {
        let harness = SocialTestHarness()  // cached as accepted, but the terms changed
        harness.client.stubHTTPError(
            .uploadPostPhoto, status: 403,
            body: #"{"data":{"code":"terms_not_accepted","currentVersion":"2027-01-10"}}"#
        )
        let viewModel = ComposeViewModel(context: harness.context)
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }.pngData())

        let add = Task { await viewModel.addPhotos([png]) }
        await waitForSheet(viewModel.terms)
        #expect(viewModel.terms.terms?.currentVersion == "2027-01-10")
        viewModel.terms.decline()
        viewModel.terms.sheetDidDismiss()
        await add.value

        #expect(viewModel.photos.first?.state == .failed("Agree to the Terms of Use to add photos."))
        #expect(!viewModel.canSubmit)
    }

    @Test("sharing a workout asks for the terms first, then shares")
    func shareGated() async {
        let harness = SocialTestHarness()
        harness.setTerms(accepted: false)
        harness.client.stub(acceptEndpoint, response: acceptedStatus())
        harness.client.stub(createEndpoint, response: SocialFactory.post("new", isMine: true))
        let viewModel = PostWorkoutShareViewModel(
            summary: WorkoutCompletionSummary(share: .program(sessionId: "ws-1"), sets: 1, volumeLbs: 100),
            context: harness.context,
            historyRepository: HistoryRepository(apiClient: harness.client)
        )

        let share = Task { await viewModel.share() }
        await waitForSheet(viewModel.terms)
        #expect(createCount(harness) == 0, "nothing is shared before agreeing")
        await agree(viewModel.terms)

        #expect(await share.value)
        #expect(createCount(harness) == 1)
    }

    // MARK: - Bio

    @Test("clearing a bio isn't gated")
    func clearingBioNotGated() async {
        let harness = SocialTestHarness()
        harness.sessionManager.applyProfile(UserProfile(id: "user-me", email: "me@example.com", name: nil, avatarUrl: nil, bio: "Old"))
        harness.setTerms(accepted: false)
        harness.client.stub(.updateMe(UpdateMeBody()), response: UserProfile(id: "user-me", email: "me@example.com", name: nil, avatarUrl: nil))
        let viewModel = EditProfileViewModel(context: harness.context, debounce: .zero)
        viewModel.bio = ""

        #expect(await viewModel.save())
        #expect(!viewModel.terms.isPresented)
    }

    @Test("setting a bio asks for the terms first")
    func settingBioGated() async {
        let harness = SocialTestHarness()
        harness.setTerms(accepted: false)
        let viewModel = EditProfileViewModel(context: harness.context, debounce: .zero)
        viewModel.bio = "Lifting daily"

        let save = Task { await viewModel.save() }
        await waitForSheet(viewModel.terms)
        #expect(viewModel.terms.isPresented)
        viewModel.terms.decline()
        viewModel.terms.sheetDidDismiss()

        #expect(await save.value == false)
        #expect(harness.sent { if case .updateMe(let body) = $0 { body } else { nil } }.isEmpty)
    }
}

@Suite("Terms of Use launch check")
@MainActor
struct TermsLaunchCheckTests {
    @Test("offers unaccepted terms once, dismissibly")
    func offersOnce() {
        let harness = SocialTestHarness()
        harness.setTerms(accepted: false)
        let prompt = TermsPrompt(context: harness.context)

        prompt.offerIfNeeded()
        #expect(prompt.isPresented)

        prompt.decline()
        prompt.sheetDidDismiss()
        prompt.offerIfNeeded()
        #expect(!prompt.isPresented, "Not Now isn't asked again this session")
    }

    @Test("an offer still up when the terms are accepted elsewhere is withdrawn")
    func withdrawsWhenAcceptedElsewhere() {
        let harness = SocialTestHarness()
        harness.setTerms(accepted: false)
        let prompt = TermsPrompt(context: harness.context)
        prompt.offerIfNeeded()
        #expect(prompt.isPresented)

        harness.setTerms(accepted: true)  // e.g. agreed in the share prompt
        prompt.offerIfNeeded()
        #expect(!prompt.isPresented)
    }

    @Test("doesn't offer accepted or not-yet-loaded terms")
    func skipsAcceptedOrUnknown() {
        let accepted = SocialTestHarness()
        let acceptedPrompt = TermsPrompt(context: accepted.context)
        acceptedPrompt.offerIfNeeded()
        #expect(!acceptedPrompt.isPresented)

        let unknown = SocialTestHarness()
        unknown.sessionManager.applyProfile(UserProfile(id: "user-me", email: "me@example.com", name: nil, avatarUrl: nil))
        let unknownPrompt = TermsPrompt(context: unknown.context)
        unknownPrompt.offerIfNeeded()
        #expect(!unknownPrompt.isPresented)

        // Once the profile arrives unaccepted, the offer goes up.
        unknown.setTerms(accepted: false)
        unknownPrompt.offerIfNeeded()
        #expect(unknownPrompt.isPresented)
    }
}
