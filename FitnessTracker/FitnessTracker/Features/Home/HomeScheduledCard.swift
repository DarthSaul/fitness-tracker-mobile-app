import SwiftUI

/// Future-date card: what's scheduled that day (with Unschedule, and an add
/// button while the other kind still fits), or an invitation to schedule
/// something. Shown with or without an active program,
/// since standalone workouts can be scheduled either way.
///
/// Uses the today card's chrome (green, like Next Up), type and 46pt action
/// button (in blue), and takes `minHeight` from the today card's measured
/// height so the card keeps its size as the user moves between days.
struct HomeScheduledCard: View {
    let viewModel: HomeViewModel
    let minHeight: CGFloat
    let onScheduleTapped: () -> Void

    var body: some View {
        let scheduled = viewModel.scheduledForSelectedDate
        if scheduled.isEmpty {
            ScheduleCTA(minHeight: minHeight, onTap: onScheduleTapped)
        } else {
            ScheduledItemsCard(
                viewModel: viewModel,
                items: scheduled,
                minHeight: minHeight,
                onScheduleTapped: onScheduleTapped
            )
        }
    }
}

private struct ScheduledItemsCard: View {
    let viewModel: HomeViewModel
    /// Program day first; at most one of each kind.
    let items: [ScheduledWorkoutDTO]
    let minHeight: CGFloat
    let onScheduleTapped: () -> Void

    /// The date can still take the other kind (a standalone beside a program
    /// day, or the reverse).
    private var canAddAnother: Bool {
        viewModel.canScheduleProgramDayOnSelectedDate || viewModel.canScheduleStandaloneOnSelectedDate
    }

    var body: some View {
        HomeCardChrome(minHeight: minHeight, accent: AccentGradient.green) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(items) { item in
                    ScheduledItemView(viewModel: viewModel, item: item)
                }
            }
        } footer: {
            // Unschedule, plus a square add button beside it when there's
            // room for another workout: the Next Up card's Start + Preview pair.
            HStack(spacing: 8) {
                unscheduleButton
                    .disabled(viewModel.isUnscheduling)
                    .opacity(viewModel.isUnscheduling ? 0.6 : 1)
                if canAddAnother {
                    Button(action: onScheduleTapped) {
                        Image(systemName: "plus")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 46, height: 46)
                            .background(Color(.systemGray4), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Schedule another workout")
                }
            }
            .padding(.top, 12)
        }
    }

    private var buttonLabel: some View {
        PrimaryWorkoutButtonLabel(
            title: viewModel.isUnscheduling ? "Unscheduling…" : "Unschedule",
            background: .accentColor,
            foreground: .white
        )
    }

    /// One workout: unschedule it directly. Two: ask which.
    @ViewBuilder
    private var unscheduleButton: some View {
        if items.count == 1, let item = items.first {
            Button {
                Task { await viewModel.unschedule(item) }
            } label: { buttonLabel }
            .buttonStyle(.plain)
        } else {
            Menu {
                ForEach(items) { item in
                    Button(title(for: item)) {
                        Task { await viewModel.unschedule(item) }
                    }
                }
            } label: { buttonLabel }
            .buttonStyle(.plain)
        }
    }

    private func title(for item: ScheduledWorkoutDTO) -> String {
        if let ref = item.standaloneWorkout { return ref.displayName }
        if let week = item.weekNumber, let day = item.dayNumber { return "Week \(week) · Day \(day)" }
        return "Workout"
    }
}

/// Caption, title, detail line and exercise bullets for one scheduled workout,
/// typeset like the Next Up card.
private struct ScheduledItemView: View {
    let viewModel: HomeViewModel
    let item: ScheduledWorkoutDTO

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(caption)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(title)
                    .font(.system(size: 21, weight: .bold))
                    .lineLimit(2)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
            }
            ExercisePreviewList(names: exerciseNames)
                .padding(.top, 2)
        }
        .task(id: item.standaloneWorkoutId) {
            if let id = item.standaloneWorkoutId {
                await viewModel.loadStandaloneExerciseNames(workoutId: id)
            }
        }
    }

    private var caption: String {
        if let ref = item.standaloneWorkout {
            let source = ref.collection?.name ?? (ref.origin == .user ? "My workout" : nil)
            return ["Scheduled", source].compactMap { $0 }.joined(separator: " · ")
        }
        if let program = viewModel.activeProgram {
            return "Scheduled · \(program.program.name)"
        }
        return "Scheduled"
    }

    private var title: String {
        if let ref = item.standaloneWorkout { return ref.displayName }
        guard let week = item.weekNumber, let day = item.dayNumber else { return "Workout" }
        return "Week \(week) · Day \(day)"
    }

    /// A program day's name, when the program gives it one.
    private var detail: String? {
        guard !item.isStandalone, let week = item.weekNumber, let day = item.dayNumber else { return nil }
        return viewModel.dayName(forWeek: week, day: day)
    }

    private var exerciseNames: [String] {
        if let id = item.standaloneWorkoutId {
            return viewModel.standaloneExerciseNames[id] ?? []
        }
        guard let week = item.weekNumber, let day = item.dayNumber else { return [] }
        return viewModel.exerciseNames(forWeek: week, day: day)
    }
}

private struct ScheduleCTA: View {
    let minHeight: CGFloat
    let onTap: () -> Void

    var body: some View {
        HomeCardChrome(minHeight: minHeight, accent: AccentGradient.green) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Scheduled")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                Text("No workout scheduled")
                    .font(.system(size: 21, weight: .bold))
            }
        } footer: {
            Button(action: onTap) {
                PrimaryWorkoutButtonLabel(
                    title: "Schedule a workout",
                    background: .accentColor,
                    foreground: .white
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
        }
    }
}
