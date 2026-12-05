# Fitness Tracker — iOS App

A SwiftUI iOS client for the Fitness Tracker fitness program platform. Talks to a Nuxt 4 / Postgres backend at `/Users/saulgraves/code/fitness-tracker` (separate repo) over HTTP.

- **Bundle ID:** `me.fitness-app.tracker`
- **Minimum Deployment Target:** iOS 17.6
- **Swift Version:** 5.0
- **Xcode Project:** `FitnessTracker/FitnessTracker.xcodeproj`

## Architecture

- **UI**: SwiftUI with `@Observable` view models (not the older `ObservableObject` pattern). Services and the `APIClient` are also `@Observable` so they can be injected with `.environment(...)`.
- **Persistence**: SwiftData (`@Model` types in `Core/Models/`).
- **Networking**: `Core/Networking/` — `APIClient` + `APIEndpoint` enum. JSON keys are camelCase end-to-end (no snake_case conversion — the server speaks camelCase).
- **Auth**: `Core/Auth/` + `Features/Auth/`. Sign in with Apple via `AuthenticationServices`. Tokens (access + refresh) stored in Keychain via `KeychainService`. `TokenStore` is an `actor` (in-memory access token); `TokenRefresher` is also an `actor` with an in-flight Task pattern to coalesce concurrent 401s.
- **Logging**: OSLog via `Logger.networking`, `Logger.auth`, `Logger.data`, `Logger.app` in `Core/Logging/AppLogger.swift`.
- **Crash/error reporting**: Sentry, configured in `FitnessTrackerApp.init()` (skipped when DSN is the placeholder). User identity is set in `SessionManager` (`SentrySDK.setUser(...)`): user ID at bootstrap/sign-in, enriched with email once `loadProfile()` lands, cleared on sign-out. dSYMs upload to Sentry from a Release-only Run Script build phase using `sentry-cli` (installed via `brew install getsentry/tools/sentry-cli` — it is *not* bundled in the sentry-cocoa SPM artifact); auth via a local `.sentryclirc` (gitignored). The Debug skip is first in the script so dev builds don't even check for the CLI.
- **Config**: `Debug.xcconfig` / `Release.xcconfig` populate `API_BASE_URL` and `SENTRY_DSN` into `Info.plist`. Read via `APIConfig`.

## Server contract

The server is at `/Users/saulgraves/code/fitness-tracker` (Nuxt 4 + h3 + Prisma + Postgres). When adding endpoints or DTOs, mirror the Prisma schema (`prisma/schema.prisma`) and the route handlers under `server/api/`. Wire keys are camelCase. Enums (`SessionStatus`, `ExerciseGroupType`, `Platform`, `PushEnvironment`) are uppercase strings.

## Conventions

- **DTOs vs. Models**: `*DTO` types are wire-format `Codable` structs in `Features/<area>/DTOs/`. `*Model` types are SwiftData `@Model` classes in `Core/Models/`. DTOs convert to models via a `toModel()` extension when persistence is needed.
- **Endpoint additions**: add a case to `APIEndpoint` and a request body struct (also in `APIEndpoint.swift`). Request bodies are `nonisolated struct ... : Encodable, Sendable`.
- **Confirmation popups**: every call-to-action confirmation (complete, save, discard, delete…) uses `.confirmationAlert(_:isPresented:message:confirmLabel:confirmRole:onConfirm:)` from `Core/UI/ConfirmationAlert.swift` — a centered system alert with a title, a message, and Cancel + the action side by side. Never use `.confirmationDialog`: it anchors to its trigger (or the top of the page) instead of centering. Raw `.alert` is reserved for error alerts (Retry/Dismiss/OK) and prompts with three or more choices.
- **Edge blur overlays**: for transparent, gradient-blur overlays at a screen or bar edge (e.g. the tab roots' scrolling titles, the paged workout's progress dots), use BlurUIKit's `VariableBlur(direction:)` (`import BlurSwiftUI`) with `.passesTouchesThrough(true)`, not a material or a color fade.
- **Program runs**: a `UserProgram` row is one *run* through a program, not the program itself. `completedAt` / `archivedAt` are terminal. "Start again" is just `activateProgram` on the completed run — the server opens a fresh run at week 1 day 1 and returns a **different id**, so always refetch after activating rather than reusing the id you sent. Treat a run as active only when `isActive && completedAt == nil` (`isActiveRun`). "End program early" is `completeProgram` (`PATCH /api/user-programs/:id/complete`) on an open run, active or paused: terminal (unlike deactivate, which pauses), it deletes the run's unfinished sessions and scheduled workouts and keeps completed ones. It 409s on a terminal run and on a run with no completed workouts, so the action stays hidden until one exists; restarting afterwards is a separate `activateProgram`. Any mutation that changes the current run calls `ProgramRunChanges.notify()` so Home and the resume banner refetch instead of keeping state loaded under the old run id. Server contract: `docs/API_CONTRACT_RUNS_AND_EDITING.md` in the server repo.
- **Editing workouts**: any owned workout session is editable in any status, with or without an active program (server contract: `docs/API_CONTRACT_EDITING_COMPLETED_WORKOUTS.md`). `ProgramDayEditView` is the shared edit screen, reached from both Manage Program and a completed workout's detail view (History / Home). The two server-side exceptions: `/complete` and `DELETE /api/workouts/:id` both 409 on a `COMPLETED` session, so the edit view hides Discard for completed sessions and saves date changes via `PATCH /api/workouts/:id`.
- **Social (Friends tab)**: contracts are `docs/API_CONTRACT_SOCIAL.md` and `docs/API_CONTRACT_NOTIFICATIONS.md` in the server repo. `SocialContext` (injected by `RootTabView`, session-scoped) bundles `SocialRepository`, the `SocialEvents` bus, toasts and the Friends `NavigationStack` path. A change made on one screen (reaction, new/deleted post, block) is broadcast as a `SocialEvent` so every list holding that post or user updates. Keyset-paged lists use `KeysetPaginator` and send cursors back as the raw strings received (`WireTimestamp`). Any screen showing `PostCardView` applies `.postInteractionHost(context:)`; any stack linking to profiles/posts applies `.friendsDestinations()`. **ADR 001:** never show another user's workout data. A shared workout renders as text with the program name only; profiles show just the active program's *name* and the workout count.
- **Workout ratings**: thumbs up/down + optional comment per *session* (contract: `docs/API_CONTRACT_WORKOUT_RATINGS.md` in the server repo). `WorkoutRatingEditor` + `WorkoutRatingControls` (`Features/WorkoutRatings/`) are shared by the post-workout share prompt and both history detail views. PUT replaces both fields, so always resend the comment; only `COMPLETED` sessions can be rated. Ratings are private: never show one in a post, feed, profile or notification (ADR 001).
- **Bodyweight / band exercises**: every `ExerciseDTO` carries a `LoadType` (contract: `docs/API_CONTRACT_BODYWEIGHT_EXERCISES.md` in the server repo); unknown or missing values decode as `.external`. Branch only on `loadType.logsWeight`, never on `.bodyweight` / `.band`. Reps-only exercises replace the weight input with a faint "Bodyweight" / "Band" label (`SetLogSheet(loadType:)`, Copy Previous weight kept but disabled) and show "bw" in the set grids' "lb" column (`\.setGridLoadType`, display only), send `weight: null` for new sets and resend a stored weight unchanged on edit, and trend on `bestReps` instead of e1RM (`ExerciseTrend.Metric`).
- **Sign-out**: `SessionManager.signOutByUser()` (Sign Out button) calls `POST /api/auth/logout` with the refresh + APNs device token. `signOut()` is the local-only teardown used for forced sign-outs (`.unauthorized`) and after account deletion. Never call logout there.
- **Tests**: under `FitnessTrackerTests/` mirroring source structure. Use `MockAPIClient` and `TestModelContainer` helpers. Use `swift-testing` (`@Test`, `#expect`) — not XCTest.
- **xcconfig URL gotcha**: xcconfig treats `//` as a comment regardless of variable expansion. To embed `//` in a value, use `SLASH = /` then `http:$(SLASH)/host` so the two slashes are never adjacent in the source. Don't use `\/\/` — backslashes pass through literally and percent-encode to `%5C`.
- **Milestone PR/worktree naming**: every PR in the milestone stack uses a consistent integer N across three places: worktree directory `.claude/worktrees/milestone-N-<slug>/`, branch name `milestone-N-<slug>`, and PR title `Milestone N — <title>`. Always pick N first and use it consistently.
- **Commits**: imperative mood, no prefixes. Co-authored-by line for AI-assisted commits.

## Build & test

- Build/run: open `FitnessTracker/FitnessTracker.xcodeproj` in Xcode → ⌘R. Synchronized folders (`PBXFileSystemSynchronizedRootGroup`) auto-include new Swift files.
- Clean build: ⇧⌘K.
- Test: `xcodebuild test` from the terminal, or ⌘U in Xcode.

## Verification workflow

- **Compile check**: run `xcodebuild build` or `xcodebuild build-for-testing` yourself.
- **Test suite**: do **not** run `xcodebuild test` yourself — the simulator devices it spins up are too disruptive right now. Tell me to run the tests myself (⌘U in Xcode, scheme `FitnessTracker`) and report back. When a change warrants it, remind me to run the suite.
- **Smoke test**: tell me to run ⌘⇧K then ⌘R in Xcode — I want to keep driving smoke tests myself.

Keep recommending tests and smoke tests in your verification steps.

## Local dev server

Run the server from `/Users/saulgraves/code/fitness-tracker` with `pnpm dev` — it listens on `localhost:3000`, which `Debug.xcconfig` points at.

## Fastlane (TestFlight releases)

One command builds and ships a beta:

```sh
bundle exec fastlane beta
```

The lane authenticates with App Store Connect via API key (JWT), pulls the latest TestFlight build number, bumps `CURRENT_PROJECT_VERSION`, archives the `FitnessTracker` scheme (Release), uploads the `.ipa` to TestFlight, then commits the version bump **locally** (no auto-push — review with `git show HEAD` and push manually).

**One-time setup:**
1. Generate an App Store Connect API key (App Manager role) at https://appstoreconnect.apple.com/access/integrations/api — download the `.p8` immediately, it's only offered once.
2. Store it outside the repo: `mkdir -p ~/.appstoreconnect/private_keys && mv ~/Downloads/AuthKey_*.p8 ~/.appstoreconnect/private_keys/`.
3. `cp fastlane/.env.example fastlane/.env` and fill in `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_FILEPATH`. The `.env` is gitignored.
4. `bundle install` (Fastlane is pinned in the root `Gemfile`).

**Files:**
- `Gemfile` / `Gemfile.lock` — pinned Fastlane version
- `fastlane/Appfile` — app identifier + Team ID (non-secret)
- `fastlane/Fastfile` — the `beta` lane, fully commented
- `fastlane/.env.example` — variable documentation
- `~/.appstoreconnect/private_keys/AuthKey_*.p8` — the actual key (outside repo)

**Versioning:** `VERSIONING_SYSTEM = apple-generic` is set on the app target so `agvtool` / `increment_build_number` work — don't remove it.

**Bundler path:** `.bundle/config` pins `path: vendor/bundle` so Fastlane installs locally (sidesteps system-Ruby sudo). `vendor/bundle/` is gitignored; whether to commit `.bundle/config` itself is up to you (committing makes setup reproducible for a teammate or CI).

**CI later:** GitHub Actions would inject the same three env vars from repo secrets and write the `.p8` to a tempfile before running `bundle exec fastlane beta`. The Fastfile itself wouldn't change.

## Git command conventions

* Never prefix git commands with `cd`.

---

## Backlog

Items deliberately deferred. Roughly ordered by priority within each tier.

### High

- **Feedback tab.** Skipped from milestone 2. Web has a full feedback feature: list with addressed/unaddressed filter tabs, submit form with optional screenshot upload (multipart/form-data). iOS port needs `PhotosPicker` for image selection and multipart body construction in `APIClient`.

### Medium

- **Core workout delete UI.** `deleteCoreWorkout` is wired in `WorkoutRepository`, but `CoreView` has no UI trigger for it — no way to remove a saved circuit once saved (only Edit to unlock and re-save). Add a "Remove core workout" action alongside `saveEditButton`/`startButton` that calls the delete endpoint and clears local Core state.
- **Report handled `APIError`s to Sentry.** Handled Swift errors are never auto-captured — Sentry only auto-reports crashes, unhandled exceptions, hangs, and failed (error-status) HTTP requests, and OSLog doesn't bridge to Sentry. So errors like the feedback POST decode failure (201 response, `DecodingError` caught in `APIClient`, surfaced only as a UI string) are invisible in Sentry. Add `SentrySDK.capture(error:)` in `APIClient`'s decode catch blocks (tag with the endpoint path); `.decoding` errors are the priority since they always mean a client/server contract violation.
- **DTO decode-time invariant validation.** Several DTOs model server shapes where a payload is only valid if exactly one of a set of optional fields is populated (e.g., `CompletedSetDTO`'s three set-flavor fields: `exerciseSetId` / `programExerciseId` / `adhocExerciseName`). Currently synthesized `Decodable` lets zero or multiple coexist silently. Audit all DTOs with mutually-exclusive optional fields and add a custom `init(from decoder:)` that decodes all properties, then `guard`s the invariant and throws `DecodingError.dataCorrupted` with a clear `debugDescription` on violation. Keeps bad server payloads from flowing into the UI as ambiguous state.
- **Email auth deep links.** Email sign-in shipped without universal links: the Supabase confirmation/reset emails open the *web* pages, and iOS shows "check your email, then sign in" (`AuthView` form modes + `pendingConfirmationEmail` resend affordance). Deep-linking them into the app needs an associated-domains entitlement, an AASA file served by the Nuxt server, a bounce page (Supabase puts tokens in a URL hash fragment, which universal links don't deliver), an in-app reset screen, and Supabase redirect-allowlist entries.
- **HealthKit integration.** Read workout / body composition signals where useful; write completed workouts as `HKWorkout` entries. Not present on web (web can't access HealthKit).
- **Push notifications.** APNs is server-side scaffolded (`server/utils/apns.ts`, `registerDevice` endpoint exists in iOS scaffold). Need to: register for remote notifications, capture device token, call `registerDevice`, handle notification delivery / deep links.

### Low

- **Calendar strip enhancements.** MVP is a basic week-scrolling carousel; a tappable month/year caret now opens a full month-grid sheet (`MonthCalendarView`) and a return-to-today button jumps back to the current day. Future polish: gesture-driven scrubbing, stronger accessibility (VoiceOver labels per day, dynamic type sizing).
