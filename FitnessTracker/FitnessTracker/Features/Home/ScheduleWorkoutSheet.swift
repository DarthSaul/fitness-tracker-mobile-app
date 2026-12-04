import SwiftUI

/// Schedules something on `viewModel.selectedDate` (the sheet is titled with
/// that date, e.g. "Fri, Dec 4"). Two sources:
/// - **Program**: a week/day of the active run. Only completed days are off
///   limits; a day already scheduled elsewhere (say, a missed one) moves here.
/// - **Workouts**: a standalone workout, the user's own or from the catalog.
/// Only the sources the date can still take are offered (no program →
/// Workouts only; a date with a program day → Workouts only, and so on).
struct ScheduleWorkoutSheet: View {
    let viewModel: HomeViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var source: Source
    @State private var selectedWeekNumber: Int
    @State private var selection: Selection?
    @State private var workouts: ScheduleWorkoutPickerModel
    @State private var isScheduling = false

    private enum Source: String, CaseIterable, Identifiable {
        case program = "Program"
        case workouts = "Workouts"
        var id: Self { self }
    }

    private enum Selection: Equatable {
        case programDay(week: Int, day: Int)
        case standalone(id: String)
    }

    /// What the date can still take: a program day needs an active program
    /// and no program day there yet; a standalone needs no standalone there.
    private let allowedSources: [Source]

    init(viewModel: HomeViewModel, standaloneRepository: StandaloneWorkoutRepository) {
        self.viewModel = viewModel
        var allowed: [Source] = []
        if viewModel.canScheduleProgramDayOnSelectedDate { allowed.append(.program) }
        if viewModel.canScheduleStandaloneOnSelectedDate { allowed.append(.workouts) }
        allowedSources = allowed
        _source = State(initialValue: allowed.first ?? .workouts)
        // Default to the program's current week — the most relevant view.
        _selectedWeekNumber = State(initialValue: viewModel.activeProgram?.currentWeek ?? 1)
        _workouts = State(initialValue: ScheduleWorkoutPickerModel(repository: standaloneRepository))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if allowedSources.count > 1 {
                    Picker("Source", selection: $source) {
                        ForEach(allowedSources) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }

                switch source {
                case .program: programContent
                case .workouts: workoutsContent
                }

                if let restoreError = viewModel.restoreError {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(restoreError)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Put it back") {
                            Task { await viewModel.retryRestore() }
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }

                if let scheduleError = viewModel.scheduleError {
                    Text(scheduleError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(formattedTitleDate)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isScheduling {
                        ProgressView()
                    } else {
                        Button("Schedule") { scheduleAndDismiss() }
                            .disabled(selection == nil)
                    }
                }
            }
            .task { await workouts.load() }
            // A pick belongs to the list it was made in; switching list or
            // week clears it so Schedule can't act on a row out of sight.
            .onChange(of: source) { selection = nil }
            .onChange(of: selectedWeekNumber) { selection = nil }
            .onAppear { viewModel.scheduleError = nil }
        }
    }

    // MARK: - Program

    @ViewBuilder
    private var programContent: some View {
        if let program = viewModel.activeProgram {
            Picker("Week", selection: $selectedWeekNumber) {
                ForEach(program.program.weeks, id: \.weekNumber) { week in
                    Text("Week \(week.weekNumber)").tag(week.weekNumber)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)

            List {
                if let week = program.program.weeks.first(where: { $0.weekNumber == selectedWeekNumber }) {
                    Section(program.program.name) {
                        ForEach(week.days, id: \.id) { day in
                            dayRow(weekNumber: selectedWeekNumber, day: day)
                        }
                    }
                }
            }
        }
    }

    private func dayRow(weekNumber: Int, day: ProgramDayDTO) -> some View {
        let isCompleted = viewModel.isDayCompleted(week: weekNumber, day: day.dayNumber)
        let caption: String? = if isCompleted {
            "Completed"
        } else if let existing = viewModel.schedule(forWeek: weekNumber, day: day.dayNumber) {
            "Scheduled \(Self.format(existing.scheduledDate)) · moves here"
        } else {
            nil
        }
        return pickRow(
            title: "Day \(day.dayNumber)" + (day.name.map { " — \($0)" } ?? ""),
            caption: caption,
            isDisabled: isCompleted,
            selection: .programDay(week: weekNumber, day: day.dayNumber)
        )
    }

    // MARK: - Workouts

    @ViewBuilder
    private var workoutsContent: some View {
        if !workouts.hasLoadedOnce {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if workouts.mine.isEmpty && workouts.catalog.isEmpty, let loadError = workouts.loadError {
            // Not a scroll view, so pull-to-refresh can't fire: retry here.
            ContentUnavailableView {
                Label("Couldn't load workouts", systemImage: "exclamationmark.triangle")
            } description: {
                Text(loadError.localizedDescription)
            } actions: {
                Button("Try again") { Task { await workouts.load() } }
            }
        } else if workouts.mine.isEmpty && workouts.catalog.isEmpty {
            ContentUnavailableView(
                "No workouts to schedule",
                systemImage: "dumbbell",
                description: Text("Build one in My Workouts, or check back for On Demand workouts.")
            )
        } else {
            List {
                if !workouts.mine.isEmpty {
                    Section("My workouts") {
                        ForEach(workouts.mine) { workoutRow($0) }
                    }
                }
                ForEach(workouts.catalogSections, id: \.title) { section in
                    Section(section.title) {
                        ForEach(section.workouts) { workoutRow($0) }
                    }
                }
            }
            .refreshable { await workouts.load() }
        }
    }

    private func workoutRow(_ workout: StandaloneWorkoutSummaryDTO) -> some View {
        let blocks = workout.count.groups
        return pickRow(
            title: workout.displayName,
            caption: "\(blocks) \(blocks == 1 ? "block" : "blocks")",
            isDisabled: false,
            selection: .standalone(id: workout.id)
        )
    }

    // MARK: - Shared

    private func pickRow(title: String, caption: String?, isDisabled: Bool, selection value: Selection) -> some View {
        Button {
            selection = value
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(isDisabled ? .secondary : .primary)
                    if let caption {
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selection == value {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }

    /// "Fri, Dec 4".
    private var formattedTitleDate: String {
        viewModel.selectedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// "Thu, Dec 3" for a scheduled row's day.
    private static func format(_ day: CalendarDay) -> String {
        HomeViewModel.displayDate(day)
    }

    private func scheduleAndDismiss() {
        guard let selection else { return }
        isScheduling = true
        Task {
            switch selection {
            case .programDay(let week, let day):
                await viewModel.schedule(weekNumber: week, dayNumber: day)
            case .standalone(let id):
                await viewModel.scheduleStandalone(workoutId: id)
            }
            isScheduling = false
            // Only dismiss on success — schedule errors stay visible in the sheet.
            if viewModel.scheduleError == nil {
                dismiss()
            }
        }
    }
}

/// The Workouts tab's data: the user's custom workouts and the curated
/// catalog, loaded side by side. Either can fail alone.
@Observable
@MainActor
final class ScheduleWorkoutPickerModel {
    private(set) var mine: [StandaloneWorkoutSummaryDTO] = []
    private(set) var catalog: [StandaloneWorkoutSummaryDTO] = []
    private(set) var hasLoadedOnce = false
    private(set) var loadError: Error?

    private let repository: StandaloneWorkoutRepository

    init(repository: StandaloneWorkoutRepository) {
        self.repository = repository
    }

    /// The catalog by category, in the server's order (category, then order).
    var catalogSections: [(title: String, workouts: [StandaloneWorkoutSummaryDTO])] {
        var sections: [(title: String, workouts: [StandaloneWorkoutSummaryDTO])] = []
        for workout in catalog {
            let title = workout.category ?? "On Demand"
            if let last = sections.indices.last, sections[last].title == title {
                sections[last].workouts.append(workout)
            } else {
                sections.append((title, [workout]))
            }
        }
        return sections
    }

    func load() async {
        loadError = nil
        defer { hasLoadedOnce = true }
        async let mineTask = repository.fetchMyWorkouts()
        async let catalogTask = repository.fetchCatalog()
        do { mine = try await mineTask } catch { loadError = error }
        do { catalog = try await catalogTask } catch { loadError = error }
    }
}
