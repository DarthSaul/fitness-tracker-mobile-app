import SwiftUI

/// "Start a workout": a Create button over the user's own custom workouts.
/// Pushed from Home's `StartWorkoutCard`, so it lives in Home's
/// NavigationStack. Rows push the shared standalone detail screen (Start,
/// Edit, Delete). Reloads whenever it reappears, so changes made on the detail
/// screen show up on return.
struct MyWorkoutsView: View {
    @State private var viewModel: MyWorkoutsViewModel
    private let repository: StandaloneWorkoutRepository
    private let workoutRepository: WorkoutRepository
    private let sessionManager: SessionManager

    @State private var isCreating = false
    @State private var pendingDelete: StandaloneWorkoutSummaryDTO?

    init(
        viewModel: MyWorkoutsViewModel,
        repository: StandaloneWorkoutRepository,
        workoutRepository: WorkoutRepository,
        sessionManager: SessionManager
    ) {
        _viewModel = State(initialValue: viewModel)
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

    var body: some View {
        List {
            Section {
                Button {
                    isCreating = true
                } label: {
                    // Not a Label: inside a List, Label adopts the row layout
                    // (fixed icon column, leading text), which pushed the
                    // title off-centre.
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                        Text("Create a workout")
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            workoutsSection
        }
        .navigationTitle("Start a workout")
        .navigationBarTitleDisplayMode(.large)
        // Every appearance (first push and every return from detail) reloads.
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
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
            Section("My workouts") {
                ForEach(viewModel.workouts) { workout in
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
            }
        }
    }
}
