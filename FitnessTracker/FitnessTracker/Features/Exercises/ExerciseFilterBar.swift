import SwiftUI

/// Horizontal chip row at the top of the exercise list, styled like My
/// workouts' sort chips (`filterChipStyle`). Each chip opens a
/// multi-select menu for one catalog dimension; a Clear chip appears once any
/// filter is set. The menus stay open between taps so several values can be
/// picked in one go.
struct ExerciseFilterBar: View {
    @Binding var query: ExerciseQuery

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FilterChip(title: "Muscle", selection: $query.muscles, label: \.label)
                FilterChip(title: "Equipment", selection: $query.equipment, label: \.label)
                FilterChip(title: "Pattern", selection: $query.patterns, label: \.label)
                if query.hasFilters {
                    Button {
                        query.clearFilters()
                    } label: {
                        Label("Clear", systemImage: "xmark")
                            .filterChipStyle(isSelected: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear filters")
                }
            }
            .padding(.vertical, 4)
        }
        .animation(.default, value: query.hasFilters)
    }
}

private struct FilterChip<Tag: ExerciseCatalogTag>: View {
    let title: String
    @Binding var selection: Set<Tag>
    let label: (Tag) -> String

    var body: some View {
        Menu {
            ForEach(Array(Tag.allCases), id: \.self) { tag in
                Toggle(label(tag), isOn: binding(for: tag))
            }
            if !selection.isEmpty {
                Divider()
                Button("Clear \(title)", role: .destructive) { selection = [] }
            }
        } label: {
            HStack(spacing: 4) {
                Text(selection.isEmpty ? title : "\(title) · \(selection.count)")
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .filterChipStyle(isSelected: !selection.isEmpty)
        }
        .menuActionDismissBehavior(.disabled)
        .accessibilityLabel(title)
        .accessibilityValue(selection.isEmpty ? "Any" : "\(selection.count) selected")
    }

    private func binding(for tag: Tag) -> Binding<Bool> {
        Binding(
            get: { selection.contains(tag) },
            set: { isOn in
                if isOn { selection.insert(tag) } else { selection.remove(tag) }
            }
        )
    }
}
