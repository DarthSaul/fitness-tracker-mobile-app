import SwiftUI

/// Composes the home dashboard: calendar strip, date header, today/scheduled
/// card, On Demand (today and later only), the Following section,
/// and the five most recent workouts. Program progress and
/// management live in the Program tab. The tab provides the NavigationStack —
/// this view is content-only.
struct HomeView: View {
    @State private var viewModel: HomeViewModel
    @State private var friends: HomeFriendsViewModel?
    @State private var scheduleSheetPresented = false
    /// Last measured height of today's card; future dates' scheduled card
    /// matches it. Nil until today has rendered once.
    @State private var todayCardHeight: CGFloat?
    /// Scroll position for the photo backdrop. Written from geometry
    /// callbacks; only `PhotoBackdrop` reads it, so scrolling doesn't
    /// re-evaluate this body.
    @State private var backdropScroll = PhotoBackdropScroll()
    @Environment(LiveWorkoutPresentation.self) private var liveWorkout
    @Environment(ProgramRunChanges.self) private var runChanges
    @Environment(SocialContext.self) private var socialContext
    private let workoutRepository: WorkoutRepository
    private let standaloneRepository: StandaloneWorkoutRepository

    init(
        viewModel: HomeViewModel,
        workoutRepository: WorkoutRepository,
        standaloneRepository: StandaloneWorkoutRepository
    ) {
        _viewModel = State(initialValue: viewModel)
        self.workoutRepository = workoutRepository
        self.standaloneRepository = standaloneRepository
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenTitleHeader(title: "Home", emoji: "💪")

                CalendarStripView(
                    selectedDate: Binding(
                        get: { viewModel.selectedDate },
                        set: { viewModel.selectedDate = $0 }
                    ),
                    scheduledDateKeys: viewModel.scheduledDateKeys,
                    completedDateKeys: viewModel.completedDateKeys
                )

                Text(formattedSelectedDate)
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal)

                Group {
                    if viewModel.isViewingToday {
                        HomeTodayCard(viewModel: viewModel)
                            // The scheduled card on future dates takes this
                            // height so the card doesn't resize between days.
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                todayCardHeight = height
                            }
                    } else if !viewModel.completedEntriesForSelectedDate.isEmpty {
                        // Past date with completed workout(s) → one card per
                        // session (a program and a standalone can share a day).
                        VStack(spacing: 12) {
                            ForEach(viewModel.completedEntriesForSelectedDate) { entry in
                                HomeCompletedCard(
                                    viewModel: viewModel,
                                    entry: entry,
                                    workoutRepository: workoutRepository,
                                    standaloneRepository: standaloneRepository
                                )
                            }
                        }
                    } else if viewModel.isSelectedDateInFuture {
                        // Future date → scheduling lives here, program or not
                        // (standalone workouts schedule without one).
                        HomeScheduledCard(viewModel: viewModel, minHeight: todayCardHeight ?? 180) {
                            scheduleSheetPresented = true
                        }
                    } else {
                        // Past date with nothing completed → neutral placeholder.
                        HomeNoWorkoutCard()
                    }
                }
                .padding(.horizontal)

                // "Start now" actions, so neither shows on a past date.
                if !viewModel.isSelectedDateInPast {
                    StartWorkoutCard(
                        standaloneRepository: standaloneRepository,
                        workoutRepository: workoutRepository
                    )
                    .padding(.horizontal)

                    OnDemandCard(
                        standaloneRepository: standaloneRepository,
                        workoutRepository: workoutRepository
                    )
                    .padding(.horizontal)
                }

                // The feed starts here: the backdrop fades from photo to
                // gradient as this point scrolls up the screen.
                Color.clear
                    .frame(height: 0)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.frame(in: .named(Self.contentSpace)).minY
                    } action: { backdropScroll.feedY = $0 }

                if let friends {
                    HomeFriendsSection(viewModel: friends)
                        .padding(.top, 6)
                }

                if viewModel.hasLoadedOnce {
                    HomeRecentWorkoutsSection(
                        entries: viewModel.recentHistory,
                        hasLoaded: viewModel.hasLoadedHistory,
                        isLoading: viewModel.isLoading,
                        onRetry: { Task { await viewModel.load() } },
                        workoutRepository: workoutRepository,
                        standaloneRepository: standaloneRepository,
                        onChange: { Task { await viewModel.load() } }
                    )
                    .padding(.top, 6)
                }

                if let loadError = viewModel.loadError {
                    Text(loadError.localizedDescription)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal)
                }
            }
            .padding(.vertical, 12)
            .coordinateSpace(name: Self.contentSpace)
            .onGeometryChange(for: CGFloat.self) {
                -$0.frame(in: .scrollView).minY
            } action: { backdropScroll.offset = $0 }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
            backdropScroll.viewportHeight = $0
        }
        .background { PhotoBackdrop(scroll: backdropScroll) }
        .scrollingTitleChrome(title: "Home")
        .toolbar(.hidden, for: .navigationBar)
        .task {
            if friends == nil { friends = HomeFriendsViewModel(context: socialContext) }
            async let home: Void = viewModel.load()
            async let friendsPosts: Void = friends?.load() ?? ()
            _ = await (home, friendsPosts)
        }
        .refreshable {
            async let home: Void = viewModel.load()
            async let friendsPosts: Void = friends?.load() ?? ()
            _ = await (home, friendsPosts)
        }
        // Refresh on transitions of the live-workout sheet so the today card
        // flips back from "Resume workout" to "Start next workout" after the
        // user completes or abandons a session.
        .onChange(of: liveWorkout.isPresented) { wasPresented, isPresented in
            if wasPresented && !isPresented {
                Task { await viewModel.load() }
            }
        }
        // The run changed (activated / paused / ended, possibly from the
        // Program tab). Activate can hand back a different run id, so refetch
        // rather than keep anything loaded under the previous one.
        .onChange(of: runChanges.revision) {
            Task { await viewModel.load() }
        }
        .sheet(isPresented: $scheduleSheetPresented) {
            ScheduleWorkoutSheet(viewModel: viewModel, standaloneRepository: standaloneRepository)
        }
    }

    private static let contentSpace = "homeContent"

    private var formattedSelectedDate: String {
        if viewModel.isViewingToday {
            let f = DateFormatter(); f.dateFormat = "MMM d"
            return "Today, \(f.string(from: viewModel.selectedDate))"
        }
        let f = DateFormatter(); f.dateFormat = "EEEE, MMM d"
        return f.string(from: viewModel.selectedDate)
    }
}
