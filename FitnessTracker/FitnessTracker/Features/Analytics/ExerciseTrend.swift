import Foundation

/// The range picker under the trend chart.
nonisolated enum TrendRange: String, CaseIterable, Identifiable, Sendable {
    case oneMonth = "1M"
    case threeMonths = "3M"
    case sixMonths = "6M"
    case oneYear = "1Y"
    case all = "All"

    var id: String { rawValue }

    /// Days back from now; nil for all time.
    var days: Int? {
        switch self {
        case .oneMonth: 30
        case .threeMonths: 90
        case .sixMonths: 180
        case .oneYear: 365
        case .all: nil
        }
    }
}

/// Everything the exercise detail shows, derived on the device from
/// `GET /api/analytics/exercises/:id` (which returns the exercise's full
/// history, every set included) — so changing the range never refetches.
nonisolated struct ExerciseTrend: Sendable {
    /// What the chart tracks: best e1RM per session for exercises that log a
    /// weight, most reps in one set per session for reps-only ones.
    enum Metric: Sendable {
        case e1rm
        case reps

        init(loadType: LoadType) {
            self = loadType.logsWeight ? .e1rm : .reps
        }
    }

    struct Point: Identifiable, Equatable, Sendable {
        let id: String
        let date: Date
        /// e1RM in lb, or a rep count — per `metric`.
        let value: Double
    }

    struct TopSet: Equatable, Sendable {
        /// Nil for a set logged without weight.
        let weight: Double?
        let reps: Int
        let e1rm: Double?
        let date: Date
    }

    struct RecentSession: Identifiable, Equatable, Sendable {
        let id: String
        let date: Date
        let setCount: Int
        let topSet: TopSet?
        /// The session's best e1RM or most reps, per `metric`.
        let value: Double?
    }

    let metric: Metric
    /// Sessions with a value inside the range, oldest first. Sessions without
    /// one are left off rather than plotted at zero.
    let points: [Point]
    /// The most recent value overall — the headline number, whatever the range.
    let current: Point?
    /// Change across the range (last − first point); nil with fewer than two.
    let change: Double?
    /// When the range's first point was, for "since Jul".
    let changeSince: Date?
    /// The all-time best set: highest e1RM, or most reps.
    let bestSet: TopSet?
    /// Every session, newest first.
    let recentSessions: [RecentSession]

    init(
        history: [AnalyticsExerciseHistoryDTO.SessionEntry],
        metric: Metric = .e1rm,
        range: TrendRange,
        now: Date = .now
    ) {
        let chronological = history.sorted { $0.completedAt < $1.completedAt }
        let value: (AnalyticsExerciseHistoryDTO.SessionEntry) -> Double? = switch metric {
        case .e1rm: { $0.bestE1rm }
        case .reps: { $0.bestReps.map(Double.init) }
        }
        let allPoints = chronological.compactMap { entry in
            value(entry).map { Point(id: entry.sessionId, date: entry.completedAt, value: $0) }
        }
        let cutoff = range.days.map { now.addingTimeInterval(-Double($0) * 86_400) }
        let points = cutoff.map { cutoff in allPoints.filter { $0.date >= cutoff } } ?? allPoints

        self.metric = metric
        self.points = points
        current = allPoints.last
        if points.count >= 2, let first = points.first, let last = points.last {
            change = last.value - first.value
            changeSince = first.date
        } else {
            change = nil
            changeSince = nil
        }

        let topSets = chronological.map { entry in
            entry.sets
                .compactMap { Self.topSet($0, metric: metric, date: entry.completedAt) }
                .max { Self.rank($0, metric) < Self.rank($1, metric) }
        }
        bestSet = topSets.compactMap { $0 }.max { Self.rank($0, metric) < Self.rank($1, metric) }

        recentSessions = zip(chronological, topSets).reversed().map { entry, topSet in
            RecentSession(
                id: entry.sessionId,
                date: entry.completedAt,
                setCount: entry.sets.count,
                topSet: topSet,
                value: value(entry)
            )
        }
    }

    /// A set that counts toward the metric: e1RM needs weight, reps and an
    /// e1RM; most reps needs only reps.
    private static func topSet(_ set: AnalyticsExerciseHistoryDTO.SessionSet, metric: Metric, date: Date) -> TopSet? {
        guard let reps = set.reps else { return nil }
        switch metric {
        case .e1rm:
            guard let weight = set.weight, let e1rm = set.e1rm else { return nil }
            return TopSet(weight: weight, reps: reps, e1rm: e1rm, date: date)
        case .reps:
            return TopSet(weight: set.weight, reps: reps, e1rm: set.e1rm, date: date)
        }
    }

    private static func rank(_ set: TopSet, _ metric: Metric) -> Double {
        switch metric {
        case .e1rm: set.e1rm ?? 0
        case .reps: Double(set.reps)
        }
    }

    // MARK: - Chart scale

    /// Three evenly spaced, round gridline values that bracket `values`
    /// (e.g. 380 / 420 / 460), for the chart's labeled gridlines.
    static func gridlines(for values: [Double]) -> [Double] {
        guard let low = values.min(), let high = values.max() else { return [0, 50, 100] }
        let span = max(high - low, 10)
        var step = niceStep(span / 2)
        var start = (low / step).rounded(.down) * step
        // Widen until three lines reach the top value.
        while start + 2 * step < high {
            step = niceStep(step * 1.5)
            start = (low / step).rounded(.down) * step
        }
        return [start, start + step, start + 2 * step]
    }

    /// The next "round" step at or above `raw`: 1, 2, 2.5 or 5 × 10ⁿ.
    static func niceStep(_ raw: Double) -> Double {
        guard raw > 0 else { return 1 }
        let magnitude = pow(10, (log10(raw)).rounded(.down))
        for multiplier in [1, 2, 2.5, 5, 10] where multiplier * magnitude >= raw {
            return multiplier * magnitude
        }
        return 10 * magnitude
    }

    // MARK: - Formatting

    /// "+74", "−5", or nil when there's no change to show.
    static func formatChange(_ change: Double) -> String {
        let rounded = Int(change.rounded())
        if rounded > 0 { return "+\(rounded)" }
        if rounded < 0 { return "−\(abs(rounded))" }
        return "±0"
    }

    /// "405 × 3" for the e1RM metric; "15 reps" for the reps metric, even
    /// when the set has a weight logged before the exercise became reps-only
    /// (or, under e1RM, a set with no weight).
    static func formatSet(_ set: TopSet, metric: Metric) -> String {
        guard metric == .e1rm, let weight = set.weight else {
            return "\(set.reps) rep\(set.reps == 1 ? "" : "s")"
        }
        return "\(formatWeight(weight)) × \(set.reps)"
    }

    static func formatWeight(_ weight: Double) -> String {
        weight.rounded() == weight ? String(Int(weight)) : String(format: "%.1f", weight)
    }
}
