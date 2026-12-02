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
            .navigationTitle(viewModel.isEditing ? "Edit workout" : "New workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        if viewModel.hasChanges { isConfirmingDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if viewModel.isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(!viewModel.canSave)
                    }
                }
            }
            .interactiveDismissDisabled(viewModel.hasChanges)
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
                    setRow(set, number: setIndex + 1, groupId: group.id, exerciseId: exercise.id)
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
            if viewModel.hasChanges, let message = viewModel.draft.validationError {
                Text(message)
            }
        }
    }

    // MARK: - Rows

    private func exerciseHeader(_ exercise: WorkoutDraft.Exercise, in group: WorkoutDraft.Group, supersetLabel: String?) -> some View {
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
    }

    private func setRow(_ set: WorkoutDraft.SetEntry, number: Int, groupId: UUID, exerciseId: UUID) -> some View {
        HStack(spacing: 12) {
            Text("Set \(number)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            DraftNumberField(unit: "reps", value: Binding(
                get: { set.reps.map(Double.init) },
                set: { newValue in
                    updateSet(set.id, exerciseId: exerciseId, groupId: groupId) {
                        // Clamp before converting: an absurd entry must fail
                        // validation, not trap in Int(_:).
                        $0.reps = newValue.map { Int(min($0, 1_000_000)) }
                    }
                }
            ), allowsDecimal: false)
            DraftNumberField(unit: "lb", value: Binding(
                get: { set.weight },
                set: { newValue in
                    updateSet(set.id, exerciseId: exerciseId, groupId: groupId) { $0.weight = newValue }
                }
            ), allowsDecimal: true)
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

/// A boxed numeric input that keeps its own text while typing (so "12." isn't
/// reformatted mid-entry) and publishes the parsed value. Empty → nil.
private struct DraftNumberField: View {
    let unit: String
    @Binding var value: Double?
    let allowsDecimal: Bool

    @State private var text: String

    init(unit: String, value: Binding<Double?>, allowsDecimal: Bool) {
        self.unit = unit
        self._value = value
        self.allowsDecimal = allowsDecimal
        _text = State(initialValue: value.wrappedValue.map(Self.format) ?? "")
    }

    var body: some View {
        HStack(spacing: 4) {
            TextField("", text: $text)
                .accessibilityLabel(unit)
                .keyboardType(allowsDecimal ? .decimalPad : .numberPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
            Text(unit)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
        .onChange(of: text) { _, newText in
            let trimmed = newText.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: ",", with: ".")
            value = trimmed.isEmpty ? nil : Double(trimmed)
        }
    }

    static func format(_ number: Double) -> String {
        number.rounded() == number ? String(Int(number)) : String(number)
    }
}
