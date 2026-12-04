import BlurSwiftUI
import BlurUIKit
import SwiftUI

/// Page indexing for the "One at a time" layout: an optional warm-up page
/// first, then one page per exercise group (block), then the finish page.
/// Shared by the pager and the bottom-bar dots so they can't disagree.
struct PagedWorkoutPages {
    let groups: [ExerciseGroupDTO]
    let warmUp: String?

    var hasWarmUp: Bool { !(warmUp ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// Page index of the first block.
    var blockOffset: Int { hasWarmUp ? 1 : 0 }
    var finishPage: Int { blockOffset + groups.count }
    var pageCount: Int { finishPage + 1 }

    func page(forBlock index: Int) -> Int { blockOffset + index }

    func blockIndex(forPage page: Int) -> Int? {
        let index = page - blockOffset
        return groups.indices.contains(index) ? index : nil
    }
}

/// "One at a time" presentation of the live workout: a warm-up page (when the
/// day has one), one full-height card per exercise group (block), swiped
/// horizontally, then a finish page hosting Core / ad-hoc / actions / Complete.
///
/// The view owns no sheets — it's handed builders from `LiveWorkoutView` so the
/// Log Set drawer, swap, trend, etc. are exactly the ones the list layout uses.
struct PagedWorkoutView<ExerciseContent: View, FinishContent: View>: View {
    let viewModel: LiveWorkoutViewModel
    let pages: PagedWorkoutPages
    /// Index into `pages` (warm-up, blocks, finish).
    @Binding var currentPage: Int
    /// Builds the always-expanded card for one exercise of a block. The second
    /// argument is the superset label ("E1", "E2", …) or nil for standard blocks.
    @ViewBuilder let exerciseContent: (ProgramExerciseDTO, String?) -> ExerciseContent
    @ViewBuilder let finishContent: () -> FinishContent
    /// Opens the demo drawer from a collapsed banner's thumbnail.
    let onShowDemo: (ProgramExerciseDTO) -> Void

    /// Which exercise of each block has its set grid open, keyed by group id.
    /// Lives here rather than in `BlockCard` so it survives the TabView
    /// discarding off-screen pages.
    @State private var activeExerciseByGroup: [String: Int] = [:]

    var body: some View {
        pager
            // Page tracker floats over the bottom of the pages, just above the
            // bottom bar's divider — outside the TabView so it stays put while
            // pages swipe. Pages pad their content by `dotsRowHeight` so the
            // last card can always scroll clear of it.
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    actionErrorBanner
                    dotsRow
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .onChange(of: pages.pageCount) { _, count in
                currentPage = min(currentPage, count - 1)
            }
    }

    /// Surfaces `viewModel.actionError` (e.g. a failed extra-set delete) on the
    /// warm-up and block pages. The finish page already shows it inline in its
    /// form, so the banner stays out of the way there.
    @ViewBuilder
    private var actionErrorBanner: some View {
        if let message = viewModel.actionError, currentPage != pages.finishPage {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(message)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    viewModel.actionError = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss error")
            }
            .font(.footnote)
            .foregroundStyle(.red)
            .padding(12)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            .padding(.horizontal)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Dots over a progressive blur rising from the bottom edge, so cards
    /// scrolling underneath dissolve rather than collide with them: the
    /// bottom-edge twin of the tab roots' top-edge blur (`ScrollingTitleChrome`).
    /// It reaches `dotsFadeHeight` above the row so the ramp has room, and
    /// has no tint of its own, so with nothing behind it there's no bar.
    /// Sits 2pt below center by design.
    private var dotsRow: some View {
        BlockProgressDots(viewModel: viewModel, pages: pages, currentPage: currentPage)
            .padding(.top, PagedMetrics.dotsVerticalPadding + PagedMetrics.dotsNudgeDown)
            .padding(.bottom, PagedMetrics.dotsVerticalPadding - PagedMetrics.dotsNudgeDown)
            .frame(maxWidth: .infinity)
            .background(alignment: .bottom) {
                // Bleeds `blurBleed` below the row, under the bottom bar, at
                // full strength: ending exactly at the bar's divider left a
                // black hairline (the blur renders at reduced scale, so its
                // edge row can come out empty). The visible ramp is unchanged.
                VariableBlur(direction: .up)
                    .blurStartingInset(.absolute(position: PagedMetrics.blurBleed))
                    .dimmingStartingInset(.absolute(position: PagedMetrics.blurBleed))
                    .passesTouchesThrough(true)
                    .frame(height: PagedMetrics.dotsRowHeight + PagedMetrics.dotsFadeHeight + PagedMetrics.blurBleed)
                    .offset(y: PagedMetrics.blurBleed)
            }
    }

    private var pager: some View {
        TabView(selection: $currentPage) {
            if pages.hasWarmUp, let warmUp = pages.warmUp {
                PageLayout {
                    PageRowLabel(title: "WARM-UP", tint: .orange)
                } content: {
                    // Warm-up text in a content-sized card at the top; the
                    // lifter animation floats, card-less, in the space below.
                    VStack(spacing: 0) {
                        Text(warmUp)
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .pagedCard()
                        Spacer(minLength: 24)
                        WarmUpHeroView()
                        Spacer(minLength: 24)
                    }
                }
                .tag(0)
            }

            ForEach(Array(pages.groups.enumerated()), id: \.element.id) { index, group in
                PageLayout {
                    BlockTagRow(group: group)
                } content: {
                    BlockCards(
                        viewModel: viewModel,
                        group: group,
                        activeIndex: activeIndexBinding(for: group),
                        exerciseContent: exerciseContent,
                        onShowDemo: onShowDemo
                    )
                }
                .tag(pages.page(forBlock: index))
            }

            finishContent()
                .contentMargins(.bottom, PagedMetrics.dotsRowHeight, for: .scrollContent)
                .tag(pages.finishPage)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
    }

    private func activeIndexBinding(for group: ExerciseGroupDTO) -> Binding<Int> {
        Binding(
            get: { min(activeExerciseByGroup[group.id] ?? 0, max(group.exercises.count - 1, 0)) },
            set: { activeExerciseByGroup[group.id] = $0 }
        )
    }
}

// MARK: - Page layout

private enum PagedMetrics {
    static let dotSize: CGFloat = 6
    /// Base space above and below the dots…
    static let dotsVerticalPadding: CGFloat = 10
    /// …with the dots shifted this far down within the row (row height is
    /// unchanged).
    static let dotsNudgeDown: CGFloat = 2
    static var dotsRowHeight: CGFloat { dotSize + dotsVerticalPadding * 2 }
    /// How far above the dots row the blur fades in from clear.
    static let dotsFadeHeight: CGFloat = 20
    /// How far the dots blur continues under the bottom bar: more than the
    /// bar plus home indicator, so its bottom edge is always off-screen.
    static let blurBleed: CGFloat = 120
}

/// A label row above the page's card(s) (block type, "Warm-up"), then a
/// scrolling area. The content is proposed the visible height (above the dots
/// row), so `Spacer`s inside it can distribute leftover space.
private struct PageLayout<Label: View, Content: View>: View {
    @ViewBuilder let label: Label
    @ViewBuilder let content: Content

    /// Gap between the last card and the dots row, plus the row itself (the
    /// row overlays the page, so content scrolls under its gradient).
    private let bottomInset: CGFloat = 8 + PagedMetrics.dotsRowHeight

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            label
                .padding(.horizontal)
            GeometryReader { geo in
                ScrollView {
                    content
                        .frame(
                            maxWidth: .infinity,
                            minHeight: max(geo.size.height - bottomInset, 0),
                            alignment: .top
                        )
                        .padding(.horizontal)
                        .padding(.bottom, bottomInset)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(.top, 8)
    }
}

private extension View {
    /// Card chrome for the paged layout; the card is sized to its content.
    func pagedCard(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .top)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
    }
}

/// The capsule label that sits above a page's card.
private struct PageRowLabel: View {
    let title: String
    let tint: Color

    var body: some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .tracking(0.6)
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.15), in: Capsule())
    }
}

/// STANDARD / SUPERSET chip plus the block's rest period.
private struct BlockTagRow: View {
    let group: ExerciseGroupDTO

    private var isSuperset: Bool { group.type == .superset }

    var body: some View {
        HStack(spacing: 8) {
            PageRowLabel(
                title: isSuperset ? "SUPERSET" : "STANDARD",
                tint: isSuperset ? .purple : .accentColor
            )
            Spacer()
            if let rest = group.restSeconds, rest > 0 {
                Label(formatRest(rest), systemImage: "clock")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Rest \(formatRest(rest))\(isSuperset ? " after each round" : "")")
            }
        }
    }
}

// MARK: - Block card

/// One exercise group, one card per exercise, each sized to its content. The
/// active exercise's card shows its full set grid; every other exercise is a
/// collapsed card in its natural position (so for a superset, E1 is
/// open by default and E2 / E3 sit underneath — tapping one swaps which card
/// is expanded).
private struct BlockCards<ExerciseContent: View>: View {
    let viewModel: LiveWorkoutViewModel
    let group: ExerciseGroupDTO
    @Binding var activeIndex: Int
    let exerciseContent: (ProgramExerciseDTO, String?) -> ExerciseContent
    let onShowDemo: (ProgramExerciseDTO) -> Void

    private var isSuperset: Bool { group.type == .superset }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(group.exercises.enumerated()), id: \.element.id) { index, exercise in
                if index == activeIndex {
                    exerciseContent(exercise, label(for: index))
                        .pagedCard()
                        .transition(.opacity)
                } else {
                    BlockBanner(
                        exercise: exercise.exercise,
                        label: label(for: index),
                        reps: repsSummary(exercise),
                        isDone: isExerciseDone(exercise, in: viewModel),
                        onShowDemo: { onShowDemo(exercise) }
                    ) {
                        withAnimation(.snappy(duration: 0.25)) { activeIndex = index }
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    /// E1 / E2 / E3 … for supersets only — a standard block's exercises are
    /// independent, so numbering them would imply a pairing that isn't there.
    private func label(for index: Int) -> String? {
        isSuperset ? "E\(index + 1)" : nil
    }

    /// One entry per template set: the logged reps once a set is logged,
    /// otherwise the prescribed reps ("—" when the template has none).
    private func repsSummary(_ exercise: ProgramExerciseDTO) -> [BlockBanner.RepsEntry] {
        exercise.sets.map { set in
            let completed = viewModel.completedSet(forExerciseSetId: set.id)
            // A logged set shows what was logged — "—" if reps were left
            // blank — never the prescription it replaced.
            let reps = completed.map(\.reps) ?? set.reps
            return .init(text: reps.map(String.init) ?? "—", isLogged: completed != nil)
        }
    }
}

/// Collapsed card for a non-active exercise in a block. Laid out like the open
/// card's header: demo thumbnail, then label + name over a reps summary.
///
/// The card is not a Button: the thumbnail is its own Button (opens the demo
/// drawer), and a Button nested in a Button gets ambiguous tap routing. The
/// rest of the card expands via `onTapGesture` — child Buttons win their own
/// taps — the same pattern `ExerciseCard` uses for its header.
private struct BlockBanner: View {
    struct RepsEntry {
        let text: String
        let isLogged: Bool
    }

    let exercise: ExerciseDTO
    let label: String?
    let reps: [RepsEntry]
    let isDone: Bool
    let onShowDemo: () -> Void
    let onExpand: () -> Void

    var body: some View {
        row
            .pagedCard()
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .onTapGesture(perform: onExpand)
            .accessibilityAction(named: "Show sets", onExpand)
    }

    /// Thumbnail and name match the expanded card's header (56pt thumbnail,
    /// headline name) so swapping which exercise is open doesn't resize them.
    private var row: some View {
        HStack(spacing: 12) {
            ExerciseDemoThumbnail(
                exerciseId: exercise.id,
                exerciseName: exercise.name,
                action: onShowDemo
            )
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        if let label {
                            SupersetLabelBadge(label: label, isDone: isDone)
                        }
                        Text(exercise.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    if !reps.isEmpty {
                        repsLine
                    }
                }
                Spacer(minLength: 8)
                if isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Shows this exercise's sets")
        }
    }

    /// "**Reps:** 10  8  8  6  10" — the label is bold primary (white in dark
    /// mode); a number is bold primary once that set is logged, regular
    /// secondary until then. Built as one `Text` so the whole line shrinks
    /// uniformly to fit rather than truncating.
    private var repsLine: some View {
        let gap = "\u{2002}\u{2002}" // two en spaces between numbers
        let label = Text("Reps:").fontWeight(.bold).foregroundStyle(.primary)
        let line = reps.reduce(label) { line, entry in
            let value = Text(entry.text)
                .fontWeight(entry.isLogged ? .bold : .regular)
                .foregroundStyle(entry.isLogged ? Color.primary : Color.secondary)
            return Text("\(line)\(gap)\(value)")
        }
        return line
            .font(.caption.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

/// Superset position label ("E1", "E2", …) in a thin-bordered rounded square:
/// amber text and border on a clear background, switching to green once that
/// exercise is done.
struct SupersetLabelBadge: View {
    let label: String
    var isDone: Bool = false

    private var tint: Color { isDone ? .green : .amberAccent }

    var body: some View {
        Text(label)
            .font(.system(size: 9, weight: .bold).monospacedDigit())
            .foregroundStyle(tint)
            .padding(.horizontal, 3)
            .frame(minWidth: 19, minHeight: 15)
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(tint, lineWidth: 1)
            )
            .fixedSize()
            .accessibilityHidden(true)
    }
}

// MARK: - Progress dots

/// Subtle page tracker under the cards: one dot per page (warm-up, each
/// block, finish). The current page stretches into a short capsule; finished
/// blocks turn green.
private struct BlockProgressDots: View {
    let viewModel: LiveWorkoutViewModel
    let pages: PagedWorkoutPages
    let currentPage: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<pages.pageCount, id: \.self) { page in
                Capsule()
                    .fill(color(for: page))
                    .frame(width: page == currentPage ? 16 : PagedMetrics.dotSize, height: PagedMetrics.dotSize)
            }
        }
        .animation(.snappy(duration: 0.25), value: currentPage)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func color(for page: Int) -> Color {
        let isDone = pages.blockIndex(forPage: page).map { index in
            pages.groups[index].exercises.allSatisfy { isExerciseDone($0, in: viewModel) }
        } ?? false
        if isDone { return page == currentPage ? .green : .green.opacity(0.55) }
        return page == currentPage ? .primary.opacity(0.7) : .secondary.opacity(0.3)
    }

    private var accessibilityText: String {
        if let index = pages.blockIndex(forPage: currentPage) {
            return "Block \(index + 1) of \(pages.groups.count)"
        }
        return currentPage == pages.finishPage ? "Finish" : "Warm-up"
    }
}

// MARK: - Helpers

/// An exercise counts as done once the user marks it complete or every
/// template set has been logged. Shared with `ExerciseCard` so the open
/// card's superset badge agrees with the collapsed cards and progress dots.
@MainActor
func isExerciseDone(_ exercise: ProgramExerciseDTO, in viewModel: LiveWorkoutViewModel) -> Bool {
    if viewModel.isMarkedComplete(programExerciseId: exercise.id) { return true }
    return !exercise.sets.isEmpty
        && exercise.sets.allSatisfy { viewModel.completedSet(forExerciseSetId: $0.id) != nil }
}

/// 150 → "2.5 min", 120 → "2 min", 45 → "45 sec".
private func formatRest(_ seconds: Int) -> String {
    if seconds < 60 { return "\(seconds) sec" }
    return "\(formatDouble(Double(seconds) / 60)) min"
}
