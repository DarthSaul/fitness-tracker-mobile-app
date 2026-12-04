import SwiftUI

/// Create/edit sheet for a custom workout: name, description, then one
/// section per block. A block with several exercises is a superset (amber
/// E1/E2 labels, as in the paged live workout). Each set takes reps and
/// weight. Hands the saved workout back through `onSaved`; after an edit its
/// id may have changed (see `WorkoutBuilderViewModel`).
struct WorkoutBuilderView: View {
    @State private var viewModel: WorkoutBuilderViewModel
    let onSaved: (StandaloneWorkoutDetailDTO) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pickTarget: PickTarget?
    @State private var isConfirmingDiscard = false
    /// Shown set columns per draft exercise, once the user toggles one.
    /// Until then `SetColumn.defaults(for:)` applies.
    @State private var shownColumns: [UUID: Set<SetColumn>] = [:]
    /// Fields holding text that isn't an acceptable number. Their values
    /// aren't published, so Save stays off until each is fixed or cleared.
    @State private var invalidFields: Set<FieldKey> = []

    private struct FieldKey: Hashable {
        let setId: UUID
        let column: SetColumn
    }

    init(viewModel: WorkoutBuilderViewModel, onSaved: @escaping (StandaloneWorkoutDetailDTO) -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.onSaved = onSaved
    }

    /// Where a picked exercise goes: a new block, or an existing one (making
    /// it a superset).
    private enum PickTarget: Identifiable {
        case newGroup
        case group(UUID)

        var id: String {
            switch self {
            case .newGroup: return "new"
            case .group(let id): return id.uuidString
            }
        }
    }

    private var saveErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.saveError != nil },
            set: { if !$0 { viewModel.saveError = nil } }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                detailsSection
                ForEach(Array(viewModel.draft.groups.enumerated()), id: \.element.id) { index, group in
                    groupSection(group, index: index)
                }
                addExerciseSection
            }
            // No edits while a save is in flight: the sheet closes on success,
            // so a change made meanwhile would be silently dropped. Editing
            // comes back if the save fails.
            .disabled(viewModel.isSaving)
            .navigationTitle(viewModel.isEditing ? "Edit workout" : "New workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        if viewModel.hasChanges { isConfirmingDiscard = true } else { dismiss() }
                    }
                    // The server may already have accepted the save.
                    .disabled(viewModel.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if viewModel.isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(!viewModel.canSave || !invalidFields.isEmpty)
                    }
                }
            }
            .interactiveDismissDisabled(viewModel.hasChanges || viewModel.isSaving)
            .sheet(item: $pickTarget) { target in
                ExerciseSearchSheet(
                    title: "Add exercise",
                    subtitle: pickSubtitle(for: target)
                ) { exercise in
                    switch target {
                    case .newGroup: viewModel.draft.addGroup(with: exercise)
                    case .group(let id): viewModel.draft.addExercise(exercise, toGroup: id)
                    }
                }
            }
            .confirmationAlert(
                "Discard changes?",
                isPresented: $isConfirmingDiscard,
                message: "Your changes to this workout won't be saved.",
                confirmLabel: "Discard",
                confirmRole: .destructive
            ) {
                dismiss()
            }
            .alert("Couldn't save workout", isPresented: saveErrorBinding) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(viewModel.saveError ?? "")
            }
        }
    }

    // MARK: - Sections

    private var detailsSection: some View {
        Section {
            TextField("Name", text: $viewModel.draft.name)
                .textInputAutocapitalization(.words)
            TextField("Description (optional)", text: $viewModel.draft.description, axis: .vertical)
                .lineLimit(1...4)
        }
    }

    private func groupSection(_ group: WorkoutDraft.Group, index: Int) -> some View {
        Section {
            ForEach(Array(group.exercises.enumerated()), id: \.element.id) { exerciseIndex, exercise in
                exerciseHeader(exercise, in: group, supersetLabel: group.type == .superset ? "E\(exerciseIndex + 1)" : nil)
                ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { setIndex, set in
                    setRow(set, number: setIndex + 1, groupId: group.id, exercise: exercise)
                        // The sets read as one grid under the column labels:
                        // no dividers from the header down to "Add set".
                        .listRowSeparator(.hidden)
                        .swipeActions(edge: .trailing) {
                            if exercise.sets.count > 1 {
                                Button("Delete", role: .destructive) {
                                    updateExercise(exercise.id, in: group.id) { $0.sets.removeAll { $0.id == set.id } }
                                }
                            }
                        }
                }
                Button {
                    updateExercise(exercise.id, in: group.id) { exercise in
                        exercise.sets.append(exercise.sets.last?.duplicated() ?? WorkoutDraft.SetEntry())
                    }
                } label: {
                    Label("Add set", systemImage: "plus")
                        .font(.subheadline)
                }
                .disabled(exercise.sets.count >= WorkoutDraft.Limits.setsPerExerciseMax)
                // A Label row's separator starts at its title, past the icon;
                // pin it to the row's leading edge like the other rows.
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            }
            Button {
                pickTarget = .group(group.id)
            } label: {
                Label("Add to superset", systemImage: "link")
                    .font(.subheadline)
                    .foregroundStyle(Color.amberAccent)
            }
            .disabled(!viewModel.draft.canAddExercise(toGroup: group.id))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        } header: {
            HStack {
                Text(group.type == .superset ? "Superset" : "Exercise \(index + 1)")
                Spacer()
                Menu {
                    Button("Move up", systemImage: "arrow.up") {
                        withAnimation { viewModel.draft.moveGroup(group.id, by: -1) }
                    }
                    .disabled(index == 0)
                    Button("Move down", systemImage: "arrow.down") {
                        withAnimation { viewModel.draft.moveGroup(group.id, by: 1) }
                    }
                    .disabled(index == viewModel.draft.groups.count - 1)
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        withAnimation { viewModel.draft.groups.removeAll { $0.id == group.id } }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .imageScale(.large)
                }
                .accessibilityLabel("Block options")
            }
        }
    }

    private var addExerciseSection: some View {
        Section {
            Button {
                pickTarget = .newGroup
            } label: {
                Label("Add exercise", systemImage: "plus.circle.fill")
                    .font(.headline)
            }
            .disabled(!viewModel.draft.canAddGroup)
        } footer: {
            if !invalidFields.isEmpty {
                Text("Fix the highlighted numbers. Reps are whole numbers from \(WorkoutDraft.Limits.repsRange.lowerBound) to \(WorkoutDraft.Limits.repsRange.upperBound).")
            } else if viewModel.hasChanges, let message = viewModel.draft.validationError {
                Text(message)
            }
        }
    }

    // MARK: - Rows

    /// Exercise name, then the set grid's column labels with their show/hide
    /// toggles (sitting directly above the columns, since the set rows have
    /// no dividers).
    private func exerciseHeader(_ exercise: WorkoutDraft.Exercise, in group: WorkoutDraft.Group, supersetLabel: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let supersetLabel {
                    SupersetLabelBadge(label: supersetLabel)
                }
                Text(exercise.exercise.name)
                    .font(.headline)
                    .lineLimit(2)
                Spacer()
                Button(role: .destructive) {
                    withAnimation { viewModel.draft.removeExercise(exercise.id, fromGroup: group.id) }
                } label: {
                    Image(systemName: "minus.circle")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove \(exercise.exercise.name)")
            }

            HStack(spacing: Self.gridSpacing) {
                // Under the set rows' "Set N" labels.
                Color.clear.frame(width: Self.setLabelWidth, height: 0)
                setGrid(shown: shown(for: exercise)) { column, isShown in
                    columnHeader(column, isShown: isShown, exerciseId: exercise.id)
                }
            }
        }
    }

    private func columnHeader(_ column: SetColumn, isShown: Bool, exerciseId: UUID) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { toggle(column, for: exerciseId) }
        } label: {
            HStack(spacing: 3) {
                if isShown {
                    Text(column.title)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Image(systemName: isShown ? "eye" : "eye.slash")
                    .imageScale(.small)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(isShown ? .secondary : .tertiary)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isShown ? "Hide \(column.title)" : "Show \(column.title)")
    }

    private func setRow(_ set: WorkoutDraft.SetEntry, number: Int, groupId: UUID, exercise: WorkoutDraft.Exercise) -> some View {
        HStack(spacing: Self.gridSpacing) {
            Text("Set \(number)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: Self.setLabelWidth, alignment: .leading)
            setGrid(shown: shown(for: exercise)) { column, isShown in
                if isShown {
                    DraftNumberField(
                        accessibilityLabel: "Set \(number) \(column.title)",
                        value: binding(for: column, set: set, exerciseId: exercise.id, groupId: groupId),
                        allowsDecimal: column != .reps,
                        accepts: column.accepts,
                        onValidityChange: { isValid in
                            let key = FieldKey(setId: set.id, column: column)
                            if isValid { invalidFields.remove(key) } else { invalidFields.insert(key) }
                        }
                    )
                } else {
                    Color.clear.frame(height: 0)
                }
            }
        }
    }

    // MARK: - Set grid

    private static let setLabelWidth: CGFloat = 52
    private static let gridSpacing: CGFloat = 12
    private static let columnSpacing: CGFloat = 8
    /// A hidden column keeps a sliver of the row: room for its show toggle.
    private static let hiddenColumnWidth: CGFloat = 26

    /// The three set columns, in the space the old two took (everything right
    /// of the set label): shown ones share it equally, hidden ones keep
    /// `hiddenColumnWidth`. The header and every set row lay out through
    /// here, so the labels line up over the fields.
    private func setGrid<Cell: View>(
        shown: Set<SetColumn>,
        @ViewBuilder cell: @escaping (SetColumn, Bool) -> Cell
    ) -> some View {
        HStack(spacing: Self.columnSpacing) {
            ForEach(SetColumn.allCases) { column in
                if shown.contains(column) {
                    cell(column, true).frame(maxWidth: .infinity)
                } else {
                    cell(column, false).frame(width: Self.hiddenColumnWidth)
                }
            }
        }
    }

    private func shown(for exercise: WorkoutDraft.Exercise) -> Set<SetColumn> {
        shownColumns[exercise.id] ?? SetColumn.defaults(for: exercise)
    }

    private func toggle(_ column: SetColumn, for exerciseId: UUID) {
        guard let exercise = viewModel.draft.groups.lazy.flatMap(\.exercises).first(where: { $0.id == exerciseId }) else { return }
        var shown = shown(for: exercise)
        if shown.contains(column) { shown.remove(column) } else { shown.insert(column) }
        shownColumns[exerciseId] = shown
    }

    private func binding(for column: SetColumn, set: WorkoutDraft.SetEntry, exerciseId: UUID, groupId: UUID) -> Binding<Double?> {
        switch column {
        case .reps:
            return Binding(
                get: { set.reps.map(Double.init) },
                set: { newValue in
                    updateSet(set.id, exerciseId: exerciseId, groupId: groupId) {
                        // The field publishes only values `SetColumn.reps`
                        // accepts (finite, whole, in range), so Int(_:)
                        // can't trap here.
                        $0.reps = newValue.map { Int($0) }
                    }
                }
            )
        case .effort:
            return Binding(
                get: { set.effortPercent },
                set: { newValue in
                    updateSet(set.id, exerciseId: exerciseId, groupId: groupId) { $0.effortPercent = newValue }
                }
            )
        case .weight:
            return Binding(
                get: { set.weight },
                set: { newValue in
                    updateSet(set.id, exerciseId: exerciseId, groupId: groupId) { $0.weight = newValue }
                }
            )
        }
    }

    // MARK: - Mutations

    private func updateExercise(_ exerciseId: UUID, in groupId: UUID, _ change: (inout WorkoutDraft.Exercise) -> Void) {
        guard let g = viewModel.draft.groups.firstIndex(where: { $0.id == groupId }),
              let e = viewModel.draft.groups[g].exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        change(&viewModel.draft.groups[g].exercises[e])
    }

    private func updateSet(_ setId: UUID, exerciseId: UUID, groupId: UUID, _ change: (inout WorkoutDraft.SetEntry) -> Void) {
        updateExercise(exerciseId, in: groupId) { exercise in
            guard let s = exercise.sets.firstIndex(where: { $0.id == setId }) else { return }
            change(&exercise.sets[s])
        }
    }

    private func pickSubtitle(for target: PickTarget) -> String {
        switch target {
        case .newGroup: return "Pick an exercise to add to your workout."
        case .group: return "Pick an exercise to pair in a superset."
        }
    }

    private func save() async {
        if let saved = await viewModel.save() {
            onSaved(saved)
            dismiss()
        }
    }
}

/// A column of the builder's set grid. Each exercise shows or hides columns
/// on its own; hidden ones keep their values and still save.
private enum SetColumn: CaseIterable, Identifiable, Hashable {
    case reps, weight, effort

    var id: Self { self }

    var title: String {
        switch self {
        case .reps: return "Reps"
        case .weight: return "lb"
        case .effort: return "Effort %"
        }
    }

    /// Whether a parsed number may be published. Reps are checked fully here,
    /// before conversion to Int; weight and effort only need to be finite,
    /// since the draft's validation covers their ranges with its own messages.
    var accepts: (Double) -> Bool {
        switch self {
        case .reps:
            let range = WorkoutDraft.Limits.repsRange
            return { $0.isFinite && $0.rounded() == $0 && $0 >= Double(range.lowerBound) && $0 <= Double(range.upperBound) }
        case .weight, .effort:
            return { $0.isFinite }
        }
    }

    /// Reps always; weight and effort only when a set already has one
    /// (editing a saved workout), since a workout planned ahead rarely
    /// records weight and only sometimes effort.
    static func defaults(for exercise: WorkoutDraft.Exercise) -> Set<SetColumn> {
        var shown: Set<SetColumn> = [.reps]
        if exercise.sets.contains(where: { $0.weight != nil }) { shown.insert(.weight) }
        if exercise.sets.contains(where: { $0.effortPercent != nil }) { shown.insert(.effort) }
        return shown
    }
}

/// A boxed numeric input that keeps its own text while typing (so "12." isn't
/// reformatted mid-entry) and publishes the parsed value. Empty → nil. Its
/// column label sits above the grid, so the box holds only the number.
///
/// Text that doesn't parse, or parses to a number `accepts` rejects (pasted
/// "nan", "1.2.3", reps of 5.5), isn't published: the box turns red and
/// `onValidityChange(false)` fires until the text is fixed or cleared.
private struct DraftNumberField: View {
    let accessibilityLabel: String
    @Binding var value: Double?
    let allowsDecimal: Bool
    let accepts: (Double) -> Bool
    let onValidityChange: (Bool) -> Void

    @State private var text: String
    @State private var isInvalid = false

    init(
        accessibilityLabel: String,
        value: Binding<Double?>,
        allowsDecimal: Bool,
        accepts: @escaping (Double) -> Bool,
        onValidityChange: @escaping (Bool) -> Void
    ) {
        self.accessibilityLabel = accessibilityLabel
        self._value = value
        self.allowsDecimal = allowsDecimal
        self.accepts = accepts
        self.onValidityChange = onValidityChange
        _text = State(initialValue: value.wrappedValue.map(WorkoutDraft.format) ?? "")
    }

    var body: some View {
        TextField("", text: $text)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(isInvalid ? "Invalid number" : "")
            .keyboardType(allowsDecimal ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .monospacedDigit()
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if isInvalid {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(.red, lineWidth: 1.5)
                }
            }
            .onChange(of: text) { _, newText in
                let trimmed = newText.trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: ",", with: ".")
                if trimmed.isEmpty {
                    setInvalid(false)
                    value = nil
                } else if let number = Double(trimmed), accepts(number) {
                    setInvalid(false)
                    value = number
                } else {
                    setInvalid(true)
                }
            }
            // A removed or hidden field can't block Save. (Its text resets
            // from the published value if the row comes back.)
            .onDisappear { setInvalid(false) }
    }

    private func setInvalid(_ invalid: Bool) {
        guard invalid != isInvalid else { return }
        isInvalid = invalid
        onValidityChange(!invalid)
    }
}
