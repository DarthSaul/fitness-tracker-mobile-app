import SwiftUI

/// "My workouts": the user's own custom workouts under a filter row, with
/// Create in the navigation bar and a floating "Freestyle workout" button
/// that starts an empty session to build while training. Pushed from Home's `StartWorkoutCard`, so it
/// lives in Home's NavigationStack. Rows push the shared standalone detail screen (Start,
/// Edit, Delete). Reloads whenever it reappears, so changes made on the detail
/// screen show up on return.
struct MyWorkoutsView: View {
    @State private var viewModel: MyWorkoutsViewModel
    private let repository: StandaloneWorkoutRepository
    private let workoutRepository: WorkoutRepository
    private let sessionManager: SessionManager

    @State private var freestyle: FreestyleStartViewModel
    @State private var isCreating = false
    @State private var pendingDelete: StandaloneWorkoutSummaryDTO?
    @Environment(LiveWorkoutPresentation.self) private var liveWorkout

    init(
        viewModel: MyWorkoutsViewModel,
        repository: StandaloneWorkoutRepository,
        workoutRepository: WorkoutRepository,
        sessionManager: SessionManager
    ) {
        _viewModel = State(initialValue: viewModel)
        _freestyle = State(initialValue: FreestyleStartViewModel(
            repository: repository,
            workoutRepository: workoutRepository,
            sessionManager: sessionManager
        ))
        self.repository = repository
        self.workoutRepository = workoutRepository
        self.sessionManager = sessionManager
    }

    private var deleteConfirmBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var actionErrorBinding: Binding<Bool> {
        Binding(get: { viewModel.actionError != nil }, set: { if !$0 { viewModel.actionError = nil } })
    }

    private var freestyleBlockerBinding: Binding<Bool> {
        Binding(get: { freestyle.blocker != nil }, set: { if !$0 { freestyle.blocker = nil } })
    }

    private var freestyleErrorBinding: Binding<Bool> {
        Binding(get: { freestyle.actionError != nil }, set: { if !$0 { freestyle.actionError = nil } })
    }

    var body: some View {
        List {
            Section {
                filterRow
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            workoutsSection
        }
        .safeAreaInset(edge: .bottom) { freestyleButton }
        .navigationTitle("My workouts")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isCreating = true
                } label: {
                    Label("Create", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
            }
        }
        // Every appearance (first push and every return from detail) reloads.
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
        // A freestyle workout saved with "Save to My Workouts" belongs here
        // once the live cover closes.
        .onChange(of: liveWorkout.isPresented) { _, isPresented in
            if !isPresented { Task { await viewModel.load() } }
        }
        .sheet(isPresented: $isCreating) {
            WorkoutBuilderView(
                viewModel: WorkoutBuilderViewModel(repository: repository, sessionManager: sessionManager)
            ) { _ in
                Task { await viewModel.load() }
            }
        }
        .confirmationAlert(
            "Delete workout?",
            isPresented: deleteConfirmBinding,
            message: "\(pendingDelete?.displayName ?? "This workout") will be removed from your workouts. Workouts you've already logged stay in your history.",
            confirmLabel: "Delete",
            confirmRole: .destructive
        ) {
            guard let workout = pendingDelete else { return }
            Task { await viewModel.delete(id: workout.id) }
        }
        .alert("Couldn't delete workout", isPresented: actionErrorBinding) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(viewModel.actionError ?? "")
        }
        .alert("Workout in progress", isPresented: freestyleBlockerBinding) {
            freestyleBlockerActions
        } message: {
            Text("You're in the middle of \(freestyle.blocker?.workoutName ?? "another workout"). Complete it or discard it to start a freestyle workout.")
        }
        .alert("Couldn't start workout", isPresented: freestyleErrorBinding) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(freestyle.actionError ?? "")
        }
    }

    // MARK: - Freestyle

    /// Floats over the list's bottom edge; the safe-area inset keeps the last
    /// rows scrollable out from under it.
    private var freestyleButton: some View {
        Button {
            Task { present(await freestyle.start()) }
        } label: {
            // Same face as Home's green Start workout button.
            PrimaryWorkoutButtonLabel(
                title: freestyle.isStarting ? "Starting…" : "Start a workout",
                systemImage: "figure.strengthtraining.traditional"
            )
        }
        .buttonStyle(.plain)
        .disabled(freestyle.isStarting)
        .opacity(freestyle.isStarting ? 0.6 : 1)
        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
        .padding(.horizontal)
        .padding(.bottom, 8)
        .accessibilityHint("Starts an empty workout you build as you train")
    }

    @ViewBuilder
    private var freestyleBlockerActions: some View {
        // Capture the blocker synchronously: the alert binding clears it
        // before the Task body runs.
        Button("Complete it") {
            guard let blocker = freestyle.blocker else { return }
            Task { present(await freestyle.resolveBlockerAndStart(blocker, discard: false)) }
        }
        Button("Discard it", role: .destructive) {
            guard let blocker = freestyle.blocker else { return }
            Task { present(await freestyle.resolveBlockerAndStart(blocker, discard: true)) }
        }
        Button("Cancel", role: .cancel) { }
    }

    private func present(_ sessionId: String?) {
        guard let sessionId else { return }
        liveWorkout.presentStandalone(sessionId: sessionId)
    }

    /// Capsule chips for the list's order, in the blue of the Create button.
    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MyWorkoutsViewModel.SortOrder.allCases) { order in
                    let isSelected = viewModel.sortOrder == order
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { viewModel.sortOrder = order }
                    } label: {
                        Text(order.rawValue)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? Color.accentColor : Color(uiColor: .secondarySystemGroupedBackground),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
        .disabled(viewModel.workouts.count < 2)
    }

    @ViewBuilder
    private var workoutsSection: some View {
        if viewModel.workouts.isEmpty {
            Section {
                if !viewModel.hasLoadedOnce || viewModel.isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                } else if let loadError = viewModel.loadError {
                    ContentUnavailableView(
                        "Couldn't load your workouts",
                        systemImage: "exclamationmark.triangle",
                        description: Text(loadError.localizedDescription)
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ContentUnavailableView(
                        "No workouts yet",
                        systemImage: "dumbbell",
                        description: Text("Build your own workout from the exercise library, then start it any time.")
                    )
                    .listRowBackground(Color.clear)
                }
            }
        } else {
            Section {
                ForEach(viewModel.displayedWorkouts) { workout in
                    NavigationLink {
                        StandaloneWorkoutDetailView(
                            viewModel: StandaloneWorkoutDetailViewModel(
                                workoutId: workout.id,
                                repository: repository,
                                workoutRepository: workoutRepository,
                                sessionManager: sessionManager
                            )
                        )
                    } label: {
                        StandaloneWorkoutRow(workout: workout, isInProgress: false)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            pendingDelete = workout
                        }
                    }
                }
            } footer: {
                // A failed reload keeps the rows it had; say so, as the
                // On Demand list does.
                if let loadError = viewModel.loadError {
                    Text(loadError.localizedDescription)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
    }
}
