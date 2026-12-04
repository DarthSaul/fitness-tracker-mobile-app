import Foundation
import Observation
import OSLog

@Observable
@MainActor
final class HomeViewModel {
    // MARK: - State
    var activeProgram: ActiveUserProgramDTO?
    var activeWorkout: ActiveWorkoutResponseDTO?
    var sessions: [ActiveProgramSessionDTO] = []
    var scheduledWorkouts: [ScheduledWorkoutDTO] = []
    /// In-progress standalone sessions. The app allows one active workout at a
    /// time across program and standalone, so a non-empty list blocks "Start
    /// next workout" until the user completes or discards it.
    var activeStandaloneSessions: [StandaloneSessionListItemDTO] = []
    /// Completed sessions — program and standalone interleaved, newest first —
    /// accumulated by paging the unified GET /api/history back to the calendar
    /// strip's window. Drives the calendar's completed-day highlights, the
    /// selected-day completed cards, and the Home "History" preview.
    var history: [HistoryEntryDTO] = []

    var selectedDate: Date = HomeViewModel.startOfDay(.now)
    var isLoading = false
    /// True once `load()` has completed at least once (success or failure).
    /// Used to suppress the "No active program" empty state during the first
    /// fetch — otherwise it briefly flashes on sign-in before data arrives.
    private(set) var hasLoadedOnce = false
    /// True once `history` has been fetched successfully at least once, so an
    /// empty list means "no workouts" rather than "couldn't load".
    private(set) var hasLoadedHistory = false
    var loadError: Error?
    var scheduleError: String?
    /// Failure surfaced on the Today card when completing/discarding a
    /// blocking standalone session ahead of a program start.
    var startConflictError: String?
    var isStartingWorkout = false
    var isUnscheduling = false
    /// A program day taken off its date by a move whose new date then failed,
    /// and whose put-back failed too. Kept until `retryRestore()` succeeds.
    private(set) var pendingRestore: PendingRestore?
    /// Reports `pendingRestore`, separate from the target date's `scheduleError`.
    private(set) var restoreError: String?

    struct PendingRestore: Equatable {
        let userProgramId: String
        let weekNumber: Int
        let dayNumber: Int
        let scheduledDate: CalendarDay

        func isDay(_ userProgramId: String, _ weekNumber: Int, _ dayNumber: Int) -> Bool {
            self.userProgramId == userProgramId && self.weekNumber == weekNumber && self.dayNumber == dayNumber
        }
    }

    /// Bumped by every schedule refresh after a mutation. A `load()` whose
    /// schedule request started before one must not publish over it.
    private var scheduleRevision = 0

    // MARK: - Dependencies
    private let repository: HomeRepository
    private let historyRepository: HistoryRepository
    private let standaloneRepository: StandaloneWorkoutRepository
    private let sessionManager: SessionManager
    private let calendar: Calendar
    private let historyPageSize: Int
    private let historyMaxPageCount: Int
    private let calendarWeeksBack: Int
    /// Cleans up the device-local per-exercise "complete" flags when a
    /// standalone session is finalized from the conflict prompt.
    private let markedCompleteStore = MarkedCompleteStore()

    init(
        repository: HomeRepository,
        historyRepository: HistoryRepository,
        standaloneRepository: StandaloneWorkoutRepository,
        sessionManager: SessionManager,
        calendar: Calendar = .current,
        historyPageSize: Int = 50,
        historyMaxPageCount: Int = 10,
        calendarWeeksBack: Int = 52
    ) {
        self.repository = repository
        self.historyRepository = historyRepository
        self.standaloneRepository = standaloneRepository
        self.sessionManager = sessionManager
        self.calendar = calendar
        self.historyPageSize = historyPageSize
        self.historyMaxPageCount = historyMaxPageCount
        self.calendarWeeksBack = calendarWeeksBack
    }

    // MARK: - Derived state

    var hasActiveProgram: Bool { activeProgram != nil }

    var hasActiveWorkout: Bool { activeWorkout != nil }

    /// The standalone session (if any) blocking a program-workout start —
    /// newest first, matching the server's /active ordering.
    var blockingStandaloneSession: StandaloneSessionListItemDTO? {
        activeStandaloneSessions.first
    }

    private var progress: ProgramProgress {
        ProgramProgress(program: activeProgram, sessions: sessions)
    }

    var totalDays: Int { progress.totalDays }

    /// Distinct days, not sessions: a day logged twice must not push progress
    /// past 100%.
    var completedDays: Int { progress.completedDays }

    /// Integer percentage clamped to 0...100. Returns 0 when the program has no days.
    var progressPercent: Int { progress.percent }

    /// The ProgramDay the user is currently on, lifted out of the active program tree.
    var nextWorkoutDay: ProgramDayWithExercises? {
        guard let activeProgram else { return nil }
        let week = activeProgram.program.weeks.first { $0.weekNumber == activeProgram.currentWeek }
        return week?.days.first { $0.dayNumber == activeProgram.currentDay }
    }

    /// All exercise names from the next workout day. The Today card slices the
    /// first three for its preview list and uses the full count to render
    /// "+N more" — keep returning the full list rather than pre-slicing here.
    var nextWorkoutExerciseNames: [String] {
        guard let activeProgram else { return [] }
        return exerciseNames(forWeek: activeProgram.currentWeek, day: activeProgram.currentDay)
    }

    var isViewingToday: Bool {
        calendar.isDate(selectedDate, inSameDayAs: .now)
    }

    /// True when the selected date is strictly after today (drives whether the
    /// "Schedule a workout" CTA is offered — scheduling is future-only).
    var isSelectedDateInFuture: Bool {
        calendar.startOfDay(for: selectedDate) > calendar.startOfDay(for: .now)
    }

    /// True when the selected date is strictly before today.
    var isSelectedDateInPast: Bool {
        calendar.startOfDay(for: selectedDate) < calendar.startOfDay(for: .now)
    }

    /// The most recent completed sessions, newest first, for Home's History
    /// section (`history` is already newest-first).
    var recentHistory: [HistoryEntryDTO] {
        Array(history.prefix(HomeRecentWorkoutsSection.limit))
    }

    /// All completed sessions (program + standalone) on the selected calendar
    /// day, newest first. The past-date view renders one card per entry — a
    /// program session and a standalone session can share a day.
    var completedEntriesForSelectedDate: [HistoryEntryDTO] {
        history.filter {
            $0.completedAt.map { calendar.isDate($0, inSameDayAs: selectedDate) } ?? false
        }
    }

    /// Everything scheduled on the selected date, program day first: at most
    /// one of each kind (a program day and a standalone can share a date).
    var scheduledForSelectedDate: [ScheduledWorkoutDTO] {
        let day = CalendarDay(selectedDate, in: calendar)
        return scheduledWorkouts
            .filter { $0.scheduledDate == day }
            .sorted { !$0.isStandalone && $1.isStandalone }
    }

    /// A date holds at most one program day (of the active run) and one
    /// standalone workout; these say which can still be added to the selected date.
    var canScheduleProgramDayOnSelectedDate: Bool {
        hasActiveProgram && !scheduledForSelectedDate.contains { !$0.isStandalone }
    }

    var canScheduleStandaloneOnSelectedDate: Bool {
        !scheduledForSelectedDate.contains(where: \.isStandalone)
    }

    /// Returns the schedule (if any) for a given week/day in the active program.
    func schedule(forWeek weekNumber: Int, day dayNumber: Int) -> ScheduledWorkoutDTO? {
        scheduledWorkouts.first { !$0.isStandalone && $0.weekNumber == weekNumber && $0.dayNumber == dayNumber }
    }

    /// Whether the active run has completed this day. Only completed days are
    /// off-limits for scheduling; a scheduled-but-missed day can move.
    func isDayCompleted(week weekNumber: Int, day dayNumber: Int) -> Bool {
        sessions.contains { $0.weekNumber == weekNumber && $0.dayNumber == dayNumber && $0.status == .completed }
    }

    /// Exercise names of an active-program day, in order, for card previews.
    func exerciseNames(forWeek weekNumber: Int, day dayNumber: Int) -> [String] {
        guard let activeProgram else { return [] }
        let week = activeProgram.program.weeks.first { $0.weekNumber == weekNumber }
        guard let day = week?.days.first(where: { $0.dayNumber == dayNumber }) else { return [] }
        return day.exerciseGroups.flatMap { $0.exercises.map { $0.exercise.name } }
    }

    /// Exercise names of scheduled standalone workouts, by workout id, loaded
    /// on demand (the schedule embed carries only a label).
    private(set) var standaloneExerciseNames: [String: [String]] = [:]

    func loadStandaloneExerciseNames(workoutId: String) async {
        guard standaloneExerciseNames[workoutId] == nil else { return }
        do {
            let workout = try await standaloneRepository.fetchWorkout(id: workoutId)
            standaloneExerciseNames[workoutId] = workout.groups
                .sorted { $0.order < $1.order }
                .flatMap { $0.exercises.sorted { $0.order < $1.order }.map(\.exercise.name) }
        } catch {
            // The card just shows no preview.
            Logger.data.error("Failed to load standalone workout \(workoutId): \(error)")
        }
    }

    /// Day-string keys ("yyyy-MM-dd") used by the calendar strip to mark dates that have schedules.
    var scheduledDateKeys: Set<String> {
        Set(scheduledWorkouts.map(\.scheduledDate.key))
    }

    /// Day-string keys ("yyyy-MM-dd") for dates with a completed session, used by
    /// the calendar to mark days the user finished a workout. Built from the
    /// unified history so standalone and prior-program completions count too —
    /// history rows are completed by definition, so no status filter is needed.
    var completedDateKeys: Set<String> {
        Set(history.compactMap { entry in
            entry.completedAt.map { Self.dayKey($0, calendar: calendar) }
        })
    }

    /// Day name from the active program tree, when present.
    func dayName(forWeek weekNumber: Int, day dayNumber: Int) -> String? {
        guard let activeProgram else { return nil }
        let week = activeProgram.program.weeks.first { $0.weekNumber == weekNumber }
        return week?.days.first { $0.dayNumber == dayNumber }?.name
    }

    // MARK: - Load

    /// Bumped by every `load()`. Loads overlap — the view task, pull-to-refresh,
    /// the live-workout dismissal and the run-change observer can all fire
    /// while one is in flight — and an older load finishing last must not
    /// publish over a newer one (e.g. re-showing a run that was just ended).
    private var loadGeneration = 0

    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        var isCurrent: Bool { generation == loadGeneration }

        isLoading = true
        loadError = nil
        defer {
            // A superseded load leaves the spinner to the newer one.
            if isCurrent { isLoading = false }
            hasLoadedOnce = true
        }

        do {
            async let activeProgramTask = repository.fetchActiveUserProgram()
            async let activeWorkoutTask = repository.fetchActiveWorkout()
            async let sessionsTask = repository.fetchActiveProgramSessions()
            // Kicked off in parallel but awaited below — history and standalone
            // sessions are secondary to the dashboard, so their failure
            // shouldn't blank out the rest of the page.
            async let historyTask = fetchCalendarHistory()
            async let standaloneSessionsTask = standaloneRepository.fetchActiveSessions()
            let (program, workout, sessions) = try await (activeProgramTask, activeWorkoutTask, sessionsTask)
            guard isCurrent else { return }
            // A different run id (activate can return one, even for the same
            // program) means the loaded schedule belongs to the previous run —
            // drop it now rather than show it against the new run while the
            // second-pass fetch below is in flight.
            if program?.id != activeProgram?.id {
                self.scheduledWorkouts = []
            }
            self.activeProgram = program
            self.activeWorkout = workout
            self.sessions = sessions

            do {
                // Assigned only when the whole paging loop succeeds — on a
                // refresh failure, stale highlights beat blanked ones.
                let history = try await historyTask
                guard isCurrent else { return }
                self.history = history
                self.hasLoadedHistory = true
            } catch {
                Logger.data.error("Failed to fetch history: \(error)")
            }

            do {
                let standaloneSessions = try await standaloneSessionsTask
                guard isCurrent else { return }
                self.activeStandaloneSessions = standaloneSessions
            } catch {
                Logger.data.error("Failed to fetch active standalone sessions: \(error)")
            }
            guard isCurrent else { return }

            // Second pass, once the run is known: the calendar form returns
            // every run's days, and only the active run's belong on Home.
            // Standalone rows need no program, so this runs without one too.
            let revision = scheduleRevision
            do {
                let scheduled = try await repository.fetchScheduledWorkouts()
                guard isCurrent else { return }
                // A mutation refreshed the schedule while this was in flight;
                // its list is newer. Skip only this assignment.
                if revision == scheduleRevision {
                    self.scheduledWorkouts = Self.visibleSchedule(scheduled, activeRunId: program?.id)
                }
            } catch let apiError as APIError where apiError == .unauthorized {
                await sessionManager.signOut()
                return
            } catch {
                guard isCurrent else { return }
                // Surface the failure to the user but keep the rest of the
                // dashboard usable — the active program / workout / sessions
                // we just loaded are still valid; only the schedule list is missing.
                Logger.data.error("Failed to fetch scheduled workouts: \(error)")
                // A confirmed write since this request started is newer
                // than "nothing loaded": keep it, but still report the failure.
                if revision == scheduleRevision { self.scheduledWorkouts = [] }
                self.loadError = error
            }
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("HomeViewModel.load failed: \(error)")
            guard isCurrent else { return }
            self.loadError = error
        }
    }

    // MARK: - Schedule / Unschedule

    /// Schedules an active-run day on the selected date. A run holds each day
    /// once, so a day already on another date (say, a missed one) moves here:
    /// DELETE then POST, as the contract prescribes. If the POST fails, the
    /// day is put back on its old date rather than lost.
    func schedule(weekNumber: Int, dayNumber: Int) async {
        guard let userProgramId = activeProgram?.id else { return }
        scheduleError = nil
        let target = CalendarDay(selectedDate, in: calendar)
        let existing = schedule(forWeek: weekNumber, day: dayNumber)
        if existing?.scheduledDate == target { return }
        // One put-back record at a time. Only a move (an existing row to
        // DELETE) can create one, so while a record is pending, moves of any
        // other day, in any run, wait for it. Fresh schedules, and the pending
        // day itself (a recovery in its own right), go ahead.
        if let pendingRestore, existing != nil, !pendingRestore.isDay(userProgramId, weekNumber, dayNumber) {
            scheduleError = "Put Week \(pendingRestore.weekNumber) · Day \(pendingRestore.dayNumber) back first."
            return
        }
        do {
            if let existing {
                try await repository.unscheduleWorkout(id: existing.id)
                applyConfirmed { $0.removeAll { $0.id == existing.id } }
            }
            do {
                let created = try await repository.scheduleWorkout(
                    userProgramId: userProgramId,
                    weekNumber: weekNumber,
                    dayNumber: dayNumber,
                    scheduledDate: target
                )
                applyConfirmed { $0 += self.visibleRows([created]) }
                if pendingRestore?.isDay(userProgramId, weekNumber, dayNumber) == true {
                    pendingRestore = nil
                    restoreError = nil
                }
            } catch {
                if let existing {
                    let original = PendingRestore(
                        userProgramId: userProgramId,
                        weekNumber: weekNumber,
                        dayNumber: dayNumber,
                        scheduledDate: existing.scheduledDate
                    )
                    // Held until the put-back succeeds, so a failure leaves
                    // something to retry rather than a silently lost day.
                    pendingRestore = original
                    await restore(original)
                }
                throw error
            }
            await refreshScheduled()
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("schedule failed: \(error)")
            scheduleError = error.localizedDescription
            await refreshScheduled()
        }
    }

    /// Retries putting back a day a failed move took off its date.
    func retryRestore() async {
        guard let pendingRestore else { return }
        await restore(pendingRestore)
        if self.pendingRestore == nil { await refreshScheduled() }
    }

    /// Re-POSTs `original`; clears the recovery state only on success.
    private func restore(_ original: PendingRestore) async {
        do {
            let restored = try await repository.scheduleWorkout(
                userProgramId: original.userProgramId,
                weekNumber: original.weekNumber,
                dayNumber: original.dayNumber,
                scheduledDate: original.scheduledDate
            )
            applyConfirmed { $0 += self.visibleRows([restored]) }
            // Only this record: a different one may have been set meanwhile.
            if pendingRestore == original {
                pendingRestore = nil
                restoreError = nil
            }
        } catch {
            Logger.data.error("restore after failed move failed: \(error)")
            // A concurrent retry may already have restored this record.
            guard pendingRestore == original else { return }
            restoreError = "Week \(original.weekNumber) · Day \(original.dayNumber) was taken off "
                + "\(Self.displayDate(original.scheduledDate, calendar: calendar)) and couldn't be put back."
        }
    }

    /// "Thu, Dec 3".
    static func displayDate(_ day: CalendarDay, calendar: Calendar = .current) -> String {
        let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day))
        return date?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) ?? day.key
    }

    /// Schedules a standalone workout (curated or custom) on the selected date.
    func scheduleStandalone(workoutId: String) async {
        scheduleError = nil
        do {
            let created = try await repository.scheduleStandaloneWorkout(
                id: workoutId,
                scheduledDate: CalendarDay(selectedDate, in: calendar)
            )
            applyConfirmed { $0 += self.visibleRows([created]) }
            await refreshScheduled()
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("scheduleStandalone failed: \(error)")
            scheduleError = error.localizedDescription
        }
    }

    func unschedule(_ scheduled: ScheduledWorkoutDTO) async {
        guard !isUnscheduling else { return }
        isUnscheduling = true
        scheduleError = nil
        defer { isUnscheduling = false }
        do {
            try await repository.unscheduleWorkout(id: scheduled.id)
            applyConfirmed { $0.removeAll { $0.id == scheduled.id } }
            await refreshScheduled()
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
        } catch {
            Logger.data.error("unschedule failed: \(error)")
            scheduleError = error.localizedDescription
        }
    }

    /// Completes (or discards) every in-progress standalone session so the
    /// program workout can start — the "one active workout at a time" prompt's
    /// action. Normally there's exactly one; iterating keeps the invariant
    /// even if the web app left extras behind. Returns true when clear.
    func resolveStandaloneSessions(discard: Bool) async -> Bool {
        startConflictError = nil
        do {
            // Iterate a snapshot and drop each session from the published list
            // as soon as it's resolved, so a mid-loop failure leaves only the
            // unresolved sessions behind — a retry won't re-complete (and 409
            // on) sessions that already went through.
            for session in activeStandaloneSessions {
                if discard {
                    try await standaloneRepository.abandonSession(id: session.id)
                } else {
                    // A freestyle draft can't complete without a keep choice
                    // (400); keep it in history but out of My Workouts, as the
                    // other start blockers do.
                    let keep: Bool? = session.standaloneWorkout.isFreestyleDraft ? false : nil
                    _ = try await standaloneRepository.completeSession(id: session.id, keep: keep)
                }
                markedCompleteStore.clear(sessionId: session.id)
                activeStandaloneSessions.removeAll { $0.id == session.id }
            }
            return true
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
            return false
        } catch {
            Logger.data.error("resolveStandaloneSessions failed: \(error)")
            startConflictError = error.localizedDescription
            return false
        }
    }

    /// Starts the next workout in the active program. Returns the new session id, or nil on failure.
    /// PR #7 wires up navigation to the live workout view from the returned id.
    func startNextWorkout() async -> String? {
        guard !isStartingWorkout else { return nil }
        isStartingWorkout = true
        defer { isStartingWorkout = false }
        do {
            let response = try await repository.startWorkout()
            // Optimistically reflect the new active workout so the UI flips state immediately.
            self.activeWorkout = nil  // Will be repopulated by the next load.
            await load()
            return response.session.id
        } catch let apiError as APIError where apiError == .unauthorized {
            await sessionManager.signOut()
            return nil
        } catch {
            Logger.data.error("startNextWorkout failed: \(error)")
            scheduleError = error.localizedDescription
            return nil
        }
    }

    // MARK: - Helpers

    /// Oldest date the calendar strip can display. The strip pages -52 weeks
    /// from the start of the CURRENT WEEK — up to 6 days before today minus 52
    /// weeks — so one extra week of slack covers the earliest visible week.
    /// The month sheet can browse further back; days beyond this window are
    /// accepted as unhighlighted.
    private var calendarCutoff: Date {
        let today = calendar.startOfDay(for: .now)
        return calendar.date(byAdding: .weekOfYear, value: -(calendarWeeksBack + 1), to: today) ?? .distantPast
    }

    /// Pages GET /api/history newest-first until the server is exhausted
    /// (short page — the wire has no hasMore field), rows predate the calendar
    /// window, or the safety cap is hit.
    private func fetchCalendarHistory() async throws -> [HistoryEntryDTO] {
        let cutoff = calendarCutoff
        var accumulated: [HistoryEntryDTO] = []
        var cursor: (before: Date, id: String)?
        for _ in 0..<historyMaxPageCount {
            let page = try await historyRepository.fetchHistory(
                limit: historyPageSize,
                before: cursor?.before,
                beforeId: cursor?.id
            )
            accumulated.append(contentsOf: page)
            // A nil completedAt shouldn't occur on /api/history, but without it
            // the server's (before, beforeId) cursor pair can't be formed —
            // stop rather than loop.
            guard page.count >= historyPageSize,
                  let last = page.last, let lastCompletedAt = last.completedAt
            else { break }
            // Newest-first: once this page's oldest row predates the window,
            // everything older is off-screen. The boundary page is kept whole —
            // extra too-old rows are harmless, their day keys never render.
            if lastCompletedAt < cutoff { break }
            cursor = (lastCompletedAt, last.id)
        }
        return accumulated
    }

    /// Reflects a write the server confirmed, before (and regardless of) the
    /// follow-up refresh: if that GET fails the list is still right, and
    /// pull-to-refresh is a refresh-only retry. Bumps `scheduleRevision` so an
    /// in-flight `load()` can't publish a pre-write list over it.
    private func applyConfirmed(_ change: (inout [ScheduledWorkoutDTO]) -> Void) {
        scheduleRevision += 1
        change(&scheduledWorkouts)
    }

    /// `rows` filtered for Home as it stands now: a program-day POST that
    /// lands after the active run changed belongs to the old run.
    private func visibleRows(_ rows: [ScheduledWorkoutDTO]) -> [ScheduledWorkoutDTO] {
        Self.visibleSchedule(rows, activeRunId: activeProgram?.id)
    }

    private func refreshScheduled() async {
        scheduleRevision += 1
        let revision = scheduleRevision
        do {
            let scheduled = try await repository.fetchScheduledWorkouts()
            // A later refresh supersedes this one.
            guard revision == scheduleRevision else { return }
            scheduledWorkouts = Self.visibleSchedule(scheduled, activeRunId: activeProgram?.id)
        } catch {
            Logger.data.error("Failed to refresh scheduled workouts: \(error)")
        }
    }

    /// Standalone rows, plus program days of the active run only. Days left
    /// on a paused run would otherwise show up unlabelled, and could clash
    /// with the active run's days in `schedule(forWeek:day:)`.
    static func visibleSchedule(_ rows: [ScheduledWorkoutDTO], activeRunId: String?) -> [ScheduledWorkoutDTO] {
        rows.filter { row in
            row.isStandalone || (activeRunId != nil && row.userProgramId == activeRunId)
        }
    }

    private static func startOfDay(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: date)
    }

    /// "yyyy-MM-dd" key in the given calendar's time zone. Built from components
    /// rather than a shared DateFormatter so calls from any actor are safe.
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        CalendarDay(date, in: calendar).key
    }
}

/// Convenience alias for the deeply-nested ProgramDay shape inside ActiveUserProgramDTO.
typealias ProgramDayWithExercises = ProgramDayDTO
