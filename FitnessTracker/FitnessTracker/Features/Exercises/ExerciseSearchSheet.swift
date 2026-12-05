import SwiftUI

/// Inner search-and-pick component (no NavigationStack / toolbar of its own).
/// Extracted from `ExerciseSearchSheet` so other sheets can host the same
/// search experience inside their own stable `NavigationStack`, which avoids
/// the `_UIReparentingView` warning that comes from swapping one root
/// `NavigationStack` for another inside a single SwiftUI sheet.
struct ExerciseSearchList: View {
    /// Optional copy shown above the list when the query is empty.
    let subtitle: String?
    /// Sync callback — the host decides what to do with the picked exercise
    /// (e.g. dismiss its sheet, advance to a confirmation step).
    let onPick: (ExerciseDTO) -> Void

    @Environment(APIClient.self) private var apiClient

    @State private var query = ExerciseQuery()
    @State private var results: [ExerciseDTO] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var searchTask: Task<Void, Never>?
    /// Monotonic counter incremented on each `runSearch` invocation. The
    /// initial empty-query load and any debounced calls capture the value
    /// before they await; if a newer search has started by the time they
    /// resume, they bail out without touching `results` / `loadError` so a
    /// stale response can't flash matches for the wrong term.
    @State private var searchRevision: Int = 0

    var body: some View {
        // The filter chips are the list's first row (as My workouts' sort
        // chips are), so they stay put while a filter change loads or fails.
        List {
            Section {
                ExerciseFilterBar(query: $query)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            // Keep the subtitle / results snug under the chips.
            .listSectionSpacing(8)

            content
        }
        // An inset-grouped list leaves a tall gap above its first section;
        // pull the chips up under the search field.
        .contentMargins(.top, 4, for: .scrollContent)
        .searchable(text: $query.search, prompt: "Search exercises")
        .onChange(of: query) { old, new in
            // Debounce typing; apply filter taps immediately.
            scheduleSearch(new, debounce: old.search != new.search)
        }
        .task {
            await runSearch(query)
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && results.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
        } else if let loadError {
            ContentUnavailableView(
                "Couldn't load exercises",
                systemImage: "exclamationmark.triangle",
                description: Text(loadError)
            )
            .listRowBackground(Color.clear)
        } else {
            if let subtitle, query.search.isEmpty, !query.hasFilters {
                Section { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
            Section {
                ForEach(results) { exercise in
                    Button {
                        onPick(exercise)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exercise.name).foregroundStyle(.primary)
                            if let caption = Self.caption(for: exercise) {
                                Text(caption)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                if !isLoading && results.isEmpty {
                    emptyResults
                }
            }
        }
    }

    @ViewBuilder
    private var emptyResults: some View {
        let term = query.search.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 8) {
            Text(term.isEmpty ? "No exercises match these filters." : "No matches for \"\(term)\".")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if query.hasFilters {
                Button("Clear filters") { query.clearFilters() }
                    .font(.subheadline)
            }
        }
    }

    /// Muscle focus ("Shoulders · Triceps"); falls back to the description
    /// for rows the catalog hasn't tagged yet.
    static func caption(for exercise: ExerciseDTO) -> String? {
        if !exercise.muscleFocus.isEmpty {
            return exercise.muscleFocus.map(\.label).joined(separator: " · ")
        }
        guard let description = exercise.description, !description.isEmpty else { return nil }
        return description
    }

    // MARK: - Search

    private func scheduleSearch(_ query: ExerciseQuery, debounce: Bool) {
        searchTask?.cancel()
        searchTask = Task {
            if debounce {
                try? await Task.sleep(nanoseconds: 300_000_000)  // 0.3s debounce
                if Task.isCancelled { return }
            }
            await runSearch(query)
        }
    }

    private func runSearch(_ query: ExerciseQuery) async {
        searchRevision += 1
        let revision = searchRevision
        isLoading = true
        loadError = nil
        do {
            let exercises: [ExerciseDTO] = try await apiClient.send(.getExercises(query))
            // Newer search already ran (or this one was superseded by the
            // initial empty-query .task) — drop our results on the floor.
            guard revision == searchRevision else { return }
            self.results = exercises
            self.isLoading = false
        } catch {
            guard revision == searchRevision else { return }
            self.loadError = error.localizedDescription
            self.isLoading = false
        }
    }
}

/// Searchable exercise picker presented as a sheet on its own. Wraps
/// `ExerciseSearchList` in a NavigationStack with a Cancel toolbar item.
struct ExerciseSearchSheet: View {
    let title: String
    let subtitle: String?
    let onPick: (ExerciseDTO) async -> Void

    @Environment(\.dismiss) private var dismiss

    init(
        title: String,
        subtitle: String? = nil,
        onPick: @escaping (ExerciseDTO) async -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.onPick = onPick
    }

    var body: some View {
        NavigationStack {
            ExerciseSearchList(subtitle: subtitle) { exercise in
                Task {
                    await onPick(exercise)
                    dismiss()
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
