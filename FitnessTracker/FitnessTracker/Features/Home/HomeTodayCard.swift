import SwiftUI

/// Today-view card with three states keyed off HomeViewModel:
///   1. Active workout exists  → "Resume workout" with X/Y sets progress.
///   2. Active program but no active workout → the Next Up card: program and
///      position (with the completed/total count), exercise preview, then a
///      "Start workout" button with a square Preview button beside it.
///   3. No active program → empty state pointing at Program → Explore.
struct HomeTodayCard: View {
    let viewModel: HomeViewModel

    var body: some View {
        if let active = viewModel.activeWorkout {
            ResumeCard(active: active)
        } else if let program = viewModel.activeProgram {
            StartNextCard(viewModel: viewModel, program: program)
        } else if !viewModel.hasLoadedOnce {
            LoadingCard()
        } else {
            NoProgramCard()
        }
    }
}

// MARK: - Loading

private struct LoadingCard: View {
    var body: some View {
        HomeCardChrome(accent: AccentGradient.blue) {
            VStack(alignment: .leading, spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading your program…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Resume

private struct ResumeCard: View {
    let active: ActiveWorkoutResponseDTO
    @Environment(LiveWorkoutPresentation.self) private var liveWorkout

    private var totalSets: Int {
        active.day.exerciseGroups.reduce(0) { sum, group in
            sum + group.exercises.reduce(0) { $0 + $1.sets.count }
        }
    }

    private var completedSets: Int {
        active.session.completedSets.count
    }

    private var progress: Double {
        guard totalSets > 0 else { return 0 }
        return min(1, max(0, Double(completedSets) / Double(totalSets)))
    }

    private var nextExerciseName: String? {
        // First exercise that still has unrecorded sets, in order.
        let recordedSetIds = Set(active.session.completedSets.compactMap(\.exerciseSetId))
        for group in active.day.exerciseGroups {
            for exercise in group.exercises {
                let unrecorded = exercise.sets.first { !recordedSetIds.contains($0.id) }
                if unrecorded != nil { return exercise.exercise.name }
            }
        }
        return nil
    }

    var body: some View {
        HomeCardChrome(accent: AccentGradient.green) {
            VStack(alignment: .leading, spacing: 8) {
                Text("In progress")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Week \(active.session.weekNumber) · Day \(active.session.dayNumber)")
                    .font(.headline)

                ProgressView(value: progress)
                    .tint(.accentColor)
                    .padding(.top, 4)
                Text("\(completedSets) / \(totalSets) sets")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                if let nextExerciseName {
                    Label("Next: \(nextExerciseName)", systemImage: "arrow.forward.circle")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                }

                Spacer(minLength: 0)

                // Same style as Next Up's Start workout, full width (there's
                // no Preview beside it).
                Button {
                    liveWorkout.present()
                } label: {
                    PrimaryWorkoutButtonLabel(title: "Resume workout")
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
    }
}

// MARK: - Start Next

private struct StartNextCard: View {
    let viewModel: HomeViewModel
    /// Unwrapped by the parent's `if let`. Passed as a value rather than
    /// re-read from `viewModel.activeProgram` here: when a reload clears the
    /// active program, SwiftUI can re-evaluate this body in the same
    /// transaction before HomeTodayCard swaps it out, so a force-unwrap
    /// inside this body crashes (DR-DUMBBELL-IOS-6).
    let program: ActiveUserProgramDTO
    @Environment(LiveWorkoutPresentation.self) private var liveWorkout
    @State private var showPreview = false
    /// "One active workout at a time" prompt — shown when Start is tapped
    /// while a standalone session is still in progress.
    @State private var showStandaloneConflict = false

    var body: some View {
        // Card is no longer wrapped in one big Button — Preview and Start are
        // both real interactive controls inside a non-tappable container so
        // they don't collide with each other or with NavigationLink/Sheet
        // semantics around the card.
        HomeCardChrome(minHeight: nil, accent: AccentGradient.green) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Next up · \(program.program.name)")
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(viewModel.completedDays)/\(viewModel.totalDays)")
                            .monospacedDigit()
                            .accessibilityLabel("\(viewModel.completedDays) of \(viewModel.totalDays) workouts done")
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)

                    Text("Week \(program.currentWeek) · Day \(program.currentDay)")
                        .font(.system(size: 21, weight: .bold))
                }

                ExercisePreviewList(names: viewModel.nextWorkoutExerciseNames)
                    .padding(.top, 2)

                HStack(spacing: 8) {
                    Button {
                        if viewModel.blockingStandaloneSession != nil {
                            showStandaloneConflict = true
                        } else {
                            Task { await startAndPresent() }
                        }
                    } label: {
                        PrimaryWorkoutButtonLabel(title: viewModel.isStartingWorkout ? "Starting…" : "Start workout")
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isStartingWorkout)
                    .opacity(viewModel.isStartingWorkout ? 0.6 : 1)

                    Button {
                        showPreview = true
                    } label: {
                        Image(systemName: "eye")
                            .font(.system(size: 20))
                            // Black on the light grey in light mode, white in dark.
                            .foregroundStyle(.primary)
                            .frame(width: 46, height: 46)
                            .background(Color(.systemGray4), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Preview workout")
                }
                .padding(.top, 6)

                if let startConflictError = viewModel.startConflictError {
                    Text(startConflictError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .sheet(isPresented: $showPreview) {
            WorkoutPreviewSheet(day: viewModel.nextWorkoutDay)
        }
        .alert("Workout in progress", isPresented: $showStandaloneConflict) {
            Button("Complete it") {
                Task {
                    if await viewModel.resolveStandaloneSessions(discard: false) {
                        await startAndPresent()
                    }
                }
            }
            Button("Discard it", role: .destructive) {
                Task {
                    if await viewModel.resolveStandaloneSessions(discard: true) {
                        await startAndPresent()
                    }
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("You're in the middle of \(viewModel.blockingStandaloneSession?.standaloneWorkout.displayName ?? "a standalone workout"). Complete it or discard it to start your program workout.")
        }
    }

    private func startAndPresent() async {
        if await viewModel.startNextWorkout() != nil {
            liveWorkout.present()
        }
    }
}

// MARK: - Exercise preview

/// The first three exercise names as a bulleted list, then "+N more". Bullets
/// take the text colour (white in dark mode, black in light) so they read as
/// list marks, not an accent.
struct ExercisePreviewList: View {
    let names: [String]

    var body: some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(names.prefix(3).enumerated()), id: \.offset) { _, name in
                    HStack(spacing: 8) {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 6))
                            .foregroundStyle(.primary)
                            .accessibilityHidden(true)
                        Text(name)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                    }
                }
                if names.count > 3 {
                    Text("+\(names.count - 3) more")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }
}

// MARK: - No program

private struct NoProgramCard: View {
    @Environment(TabSelection.self) private var tabSelection

    var body: some View {
        HomeCardChrome(accent: AccentGradient.blue) {
            VStack(alignment: .leading, spacing: 6) {
                Text("No active program")
                    .font(.headline)
                Text("Find a program in Program → Explore, use a saved workout, build a new workout, or browse the catalog below.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Button { tabSelection.selectProgram(.explore) } label: {
                PrimaryWorkoutButtonLabel(title: "Explore programs", background: .accentColor, foreground: .white)
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
        }
    }
}

// MARK: - Shared chrome

/// Card with a gradient accent bar down its leading edge (`accent`: brand by
/// default, green on Next Up). Shared by the today and scheduled
/// (future-date) Home cards so they read as one card.
///
/// An optional `footer` (e.g. a full-width button) is pinned to the bottom
/// edge, so when `minHeight` makes the card taller than its content the
/// button still sits at the bottom. A hidden copy of the footer reserves its
/// space in the flow, keeping short content from sliding under it.
struct HomeCardChrome<Content: View, Footer: View>: View {
    /// The Next Up card sizes to its content; the other states keep a
    /// minimum height so the card doesn't jump between them.
    var minHeight: CGFloat? = 180
    var accent: [Color] = AccentGradient.brand
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
            footer().hidden().accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            footer()
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
        // The 5pt bar sits beside the content, not under it.
        .padding(.leading, 5)
        .leadingAccentBar(accent)
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

extension HomeCardChrome where Footer == EmptyView {
    init(minHeight: CGFloat? = 180, accent: [Color] = AccentGradient.brand, @ViewBuilder content: @escaping () -> Content) {
        self.init(minHeight: minHeight, accent: accent, content: content, footer: { EmptyView() })
    }
}

/// Solid 46pt button face with bold text: Start / Resume workout (green with
/// black text), and the scheduled card's actions (blue with white text).
struct PrimaryWorkoutButtonLabel: View {
    let title: String
    var background: Color = .green
    var foreground: Color = .black
    /// Optional SF Symbol shown before the title.
    var systemImage: String? = nil
    /// Capsule instead of the 14pt rounded rectangle, for buttons floating
    /// over a list (`FloatingWorkoutButton`).
    var isPill: Bool = false

    var body: some View {
        let shape = isPill
            ? AnyShape(Capsule())
            : AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        HStack(spacing: 8) {
            if let systemImage { Image(systemName: systemImage) }
            Text(title)
        }
        .font(.system(size: 17, weight: .bold))
        .foregroundStyle(foreground)
        .frame(maxWidth: .infinity)
        .frame(height: 46)
        .background(background, in: shape)
        .contentShape(shape)
    }
}
