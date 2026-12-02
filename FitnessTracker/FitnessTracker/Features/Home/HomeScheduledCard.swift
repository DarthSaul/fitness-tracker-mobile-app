import SwiftUI

/// Non-today view: either show the schedule for selectedDate (with an Unschedule
/// action) or invite the user to schedule a workout. Hidden entirely when no
/// active program — the parent view shows the "no active program" empty state.
///
/// Both variants use the today card's chrome, type and 46pt action button (in
/// blue), and take `minHeight` from the today card's measured height so the
/// card keeps its size as the user moves between days.
struct HomeScheduledCard: View {
    let viewModel: HomeViewModel
    let minHeight: CGFloat
    let onScheduleTapped: () -> Void

    var body: some View {
        if let scheduled = viewModel.scheduledForSelectedDate {
            ScheduledRow(viewModel: viewModel, scheduled: scheduled, minHeight: minHeight)
        } else if viewModel.hasActiveProgram {
            ScheduleCTA(minHeight: minHeight, onTap: onScheduleTapped)
        }
    }
}

/// Caption + title, typeset like the today card's "Next up" header.
private struct ScheduledCardHeader: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Scheduled")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 21, weight: .bold))
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
    }
}

private struct ScheduledRow: View {
    let viewModel: HomeViewModel
    let scheduled: ScheduledWorkoutDTO
    let minHeight: CGFloat

    var body: some View {
        HomeCardChrome(minHeight: minHeight) {
            ScheduledCardHeader(
                title: "Week \(scheduled.weekNumber) · Day \(scheduled.dayNumber)",
                detail: viewModel.dayName(forWeek: scheduled.weekNumber, day: scheduled.dayNumber)
            )
        } footer: {
            Button {
                Task { await viewModel.unscheduleSelected() }
            } label: {
                PrimaryWorkoutButtonLabel(
                    title: viewModel.isUnscheduling ? "Unscheduling…" : "Unschedule",
                    background: .accentColor,
                    foreground: .white
                )
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isUnscheduling)
            .opacity(viewModel.isUnscheduling ? 0.6 : 1)
            .padding(.top, 12)
        }
    }
}

private struct ScheduleCTA: View {
    let minHeight: CGFloat
    let onTap: () -> Void

    var body: some View {
        HomeCardChrome(minHeight: minHeight) {
            ScheduledCardHeader(title: "No workout scheduled")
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
