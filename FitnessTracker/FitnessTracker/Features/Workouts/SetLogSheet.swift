import SwiftUI

/// Sheet for logging or editing one set: reps and weight (or a "Bodyweight" /
/// "Band" label in place of weight for reps-only exercises).
/// Designed to be reused across the M6 retroactive flow and the M7 live workout
/// view — neither owns the persistence logic, that's left to the caller via
/// `onSave` and `onDelete` closures so each flow can route to the right endpoint.
struct SetLogSheet: View {
    let exerciseName: String
    let setNumber: Int
    /// Template values used as placeholders / defaults if no completed set exists.
    let templateSet: ExerciseSetDTO
    /// Existing log, if any. When non-nil, the sheet shows a Delete button.
    let existing: CompletedSetDTO?
    /// Values of the most recent set logged for this exercise, if any. When
    /// non-nil, the "Copy Previous" buttons can fill reps and weight.
    let previousSet: PreviousSetValues?
    /// For a reps-only exercise (`!loadType.logsWeight`) the weight field is
    /// replaced by a "Bodyweight" / "Band" label, a new set saves
    /// `weight: nil`, and an edited set sends its stored weight back unchanged
    /// (one logged before the exercise became reps-only keeps it).
    let loadType: LoadType

    private var logsWeight: Bool { loadType.logsWeight }

    /// Drawer height: name, the inputs and the copy buttons without
    /// scrolling (expandable to large). Shared by every presenter.
    static let detents: Set<PresentationDetent> = [.fraction(0.4), .large]
    /// Returns `true` on successful persistence, `false` on failure. The sheet
    /// only dismisses on `true` so the user can see and recover from errors
    /// the caller already surfaces (e.g. via `viewModel.actionError`).
    let onSave: (_ reps: Int?, _ weight: Double?, _ rpe: Double?, _ notes: String?) async -> Bool
    let onDelete: (() async -> Bool)?

    @Environment(\.dismiss) private var dismiss
    @State private var repsText: String
    @State private var weightText: String
    @State private var isSaving = false
    @State private var isDeleting = false

    /// Each copy button is enabled only when an earlier logged set has that
    /// value. False for the first set logged in the group → buttons disabled.
    private var canCopyPreviousReps: Bool { previousSet?.reps != nil }
    private var canCopyPreviousWeight: Bool { previousSet?.weight != nil }

    init(
        exerciseName: String,
        setNumber: Int,
        templateSet: ExerciseSetDTO,
        existing: CompletedSetDTO?,
        previousSet: PreviousSetValues? = nil,
        loadType: LoadType,
        onSave: @escaping (_ reps: Int?, _ weight: Double?, _ rpe: Double?, _ notes: String?) async -> Bool,
        onDelete: (() async -> Bool)? = nil
    ) {
        self.exerciseName = exerciseName
        self.setNumber = setNumber
        self.templateSet = templateSet
        self.existing = existing
        self.previousSet = previousSet
        self.loadType = loadType
        self.onSave = onSave
        self.onDelete = onDelete

        let initialReps = existing?.reps ?? templateSet.reps
        let initialWeight = existing?.weight ?? templateSet.weight
        _repsText = State(initialValue: initialReps.map(String.init) ?? "")
        _weightText = State(initialValue: initialWeight.map { Self.formatDouble($0) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // The name shares the inputs' card; the row separator
                    // under it is the thin divider.
                    Text(exerciseName)
                        .font(.headline)

                    // Fields laid out side-by-side, each label left-aligned above
                    // its input, so the drawer stays short.
                    HStack(alignment: .top, spacing: 12) {
                        LabeledField(label: "Reps") {
                            // Number on the left, −/+ steppers on the right, all
                            // inside one boxed container (no per-button chrome).
                            HStack(spacing: 14) {
                                TextField(placeholderInt(templateSet.reps), text: $repsText)
                                    .keyboardType(.numberPad)
                                Button { adjustReps(by: -1) } label: {
                                    Image(systemName: "minus")
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.tint)
                                Button { adjustReps(by: 1) } label: {
                                    Image(systemName: "plus")
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.tint)
                            }
                            .boxedField()
                        }
                        if logsWeight {
                            LabeledField(label: "Weight (lb)") {
                                TextField(placeholderDouble(templateSet.weight), text: $weightText)
                                    .keyboardType(.decimalPad)
                                    .boxedField()
                            }
                        } else {
                            // No input: a quiet note of what the load is, at
                            // the field's height so the columns stay level.
                            LabeledField(label: "Weight") {
                                RepsOnlyLoadLabel(loadType: loadType)
                                    .padding(.vertical, 10)
                            }
                        }
                    }

                    // One copy button under each field, same column width and
                    // height as the field above it. Always shown; each is
                    // unavailable until an earlier set has that value.
                    HStack(alignment: .top, spacing: 12) {
                        CopyPreviousButton(isEnabled: canCopyPreviousReps) {
                            if let reps = previousSet?.reps { repsText = String(reps) }
                        }
                        .accessibilityLabel("Copy previous reps")
                        if logsWeight {
                            CopyPreviousButton(isEnabled: canCopyPreviousWeight) {
                                if let weight = previousSet?.weight { weightText = Self.formatDouble(weight) }
                            }
                            .accessibilityLabel("Copy previous weight")
                        } else {
                            // Nothing to copy for a reps-only exercise: shown
                            // disabled so the two columns stay matched.
                            CopyPreviousButton(isEnabled: false) {}
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.top, 4)
                }

                if let onDelete, existing != nil {
                    Section {
                        Button(role: .destructive) {
                            // Guard against tapping Delete while a Save is mid-flight.
                            // Without this, Save and Delete on the same record can
                            // race — server-side ordering is undefined and local state
                            // can end up out of sync with the server.
                            guard !isSaving else { return }
                            Task {
                                isDeleting = true
                                let ok = await onDelete()
                                isDeleting = false
                                if ok { dismiss() }
                            }
                        } label: {
                            HStack {
                                if isDeleting { ProgressView().controlSize(.small) }
                                Text("Delete this set")
                            }
                        }
                        .disabled(isDeleting || isSaving)
                    }
                }
            }
            // Pull the header card up closer to the inline "Log set" title by
            // trimming the Form's default top inset.
            .contentMargins(.top, 8, for: .scrollContent)
            .navigationTitle("Set \(setNumber)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving || isDeleting)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { saveAndDismiss() }
                        .disabled(isSaving || isDeleting)
                }
            }
            // Stays open until a pending save or delete settles, so nothing
            // (e.g. finishing the workout) runs ahead of it.
            .interactiveDismissDisabled(isSaving || isDeleting)
        }
    }

    private func saveAndDismiss() {
        // Match the Delete-button guard: don't queue a Save while a Delete is
        // already in flight on the same record.
        guard !isDeleting else { return }
        isSaving = true
        Task {
            // Per-set notes were removed from this sheet — set notes now live
            // at the exercise level (Notes chip) and workout level (Workout
            // Notes card). RPE was dropped from this form too. Pass nil for both
            // so those fields are left untouched server-side.
            let ok = await onSave(parseInt(repsText), weightToSave, nil, nil)
            isSaving = false
            if ok { dismiss() }
        }
    }

    private var weightToSave: Double? {
        Self.weightToSave(logsWeight: logsWeight, typed: parseDouble(weightText), stored: existing?.weight)
    }

    /// The typed weight; for a reps-only exercise, nil on a new set and the
    /// stored weight on an edit, so a legacy weight isn't silently cleared.
    nonisolated static func weightToSave(logsWeight: Bool, typed: Double?, stored: Double?) -> Double? {
        logsWeight ? typed : stored
    }

    /// Steps the reps field up or down via the inline −/+ buttons. Bases off the
    /// current text (falling back to the template default) and clamps at 0.
    private func adjustReps(by delta: Int) {
        let base = parseInt(repsText) ?? templateSet.reps ?? 0
        repsText = String(max(0, base + delta))
    }

    // MARK: - Helpers

    private func parseInt(_ s: String) -> Int? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : Int(trimmed)
    }

    private func parseDouble(_ s: String) -> Double? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        // The decimalPad keyboard emits the user's locale separator (e.g. ","
        // in DE/FR), and `formatDouble` already produces locale-aware strings
        // for placeholders and prefills. Parse with the matching locale so the
        // round-trip works — `Double(_:)` only accepts "." and would silently
        // discard otherwise-valid input.
        let formatter = NumberFormatter()
        formatter.locale = Locale.current
        formatter.numberStyle = .decimal
        return formatter.number(from: trimmed)?.doubleValue
    }

    private func placeholderInt(_ value: Int?) -> String {
        value.map(String.init) ?? "—"
    }

    private func placeholderDouble(_ value: Double?) -> String {
        value.map { Self.formatDouble($0) } ?? "—"
    }

    private static func formatDouble(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

// MARK: - Previous-set values

/// Snapshot of a previously logged set, used to prefill the form via the
/// two "Copy Previous" buttons (reps, weight). Decoupled from
/// `CompletedSetDTO` so the sheet stays agnostic about where the values came
/// from.
struct PreviousSetValues: Equatable {
    let reps: Int?
    let weight: Double?
}

// MARK: - Copy previous button

/// "Copy Previous" under one input. Same height as `boxedField()` (body text,
/// 10pt vertical padding, radius 8) so it reads as a twin of the field above.
/// Colors are explicit rather than the prominent style's automatic states so
/// the disabled look reads clearly in light and dark mode:
///   enabled  → accent background, white label
///   disabled → no fill, dashed grey outline, faint label. A grey fill
///              blended into the card and read as plain text; the outline
///              keeps the button's shape so it reads as unavailable.
private struct CopyPreviousButton: View {
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        Button(action: action) {
            Text("Copy Previous")
                .font(.body.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isEnabled ? Color.white : Color(uiColor: .tertiaryLabel))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(isEnabled ? Color.accentColor : Color.clear, in: shape)
                .overlay {
                    if !isEnabled {
                        shape.strokeBorder(
                            Color(uiColor: .systemGray3),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                        )
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        // Non-tappable when there's nothing to copy, without the opacity
        // dimming `.disabled` would apply over these colors.
        .allowsHitTesting(isEnabled)
    }
}

// MARK: - Reps-only load label

/// Subtle thin "Bodyweight" / "Band" shown in place of the weight input for
/// exercises that log reps only. Tertiary, so it sits a step fainter than the
/// secondary "Weight" caption above it.
private struct RepsOnlyLoadLabel: View {
    let loadType: LoadType

    var body: some View {
        Text(loadType.label)
            .font(.body.weight(.light))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

// MARK: - Boxed text field

// Internal (not private) so the same boxed field / labeled-column styling can
// back the "Reps"-style inputs elsewhere in the Workouts feature (e.g. the Core
// setup row in `CoreView`).
extension View {
    /// Rounded, filled text-field box that's a little taller than the default
    /// `.roundedBorder` style — gives the reps / weight inputs more height.
    func boxedField() -> some View {
        self
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(uiColor: .tertiarySystemFill))
            )
    }
}

// MARK: - Labeled field

/// One column of the side-by-side input row: a caption label stacked above an
/// arbitrary field, expanding to share width equally with its siblings. The
/// label sits at the leading edge above its input. Internal so `CoreView`'s
/// setup row can reuse the same column style as the Log Set reps/weight fields.
struct LabeledField<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
