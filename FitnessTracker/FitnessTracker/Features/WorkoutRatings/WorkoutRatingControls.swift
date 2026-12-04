import SwiftUI

/// Thumbs up / thumbs down and a comment box for a `WorkoutRatingEditor`.
/// Unstyled container: the share prompt wraps it in a card, the history
/// detail screens put it in a Form section. With a `title`, the title sits
/// on the left of the thumbs' row and the thumbs in the top-right corner.
struct WorkoutRatingControls: View {
    @Bindable var editor: WorkoutRatingEditor
    var title: String? = nil
    @FocusState private var commentFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                if let title {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                    Spacer(minLength: 8)
                    thumbs
                        // Glyphs flush with the trailing edge; the tap
                        // targets spill into the card's padding.
                        .padding(.trailing, -9)
                } else {
                    thumbs
                        .padding(.leading, -9)
                    Spacer(minLength: 0)
                }
            }
            // The 44pt tap targets shouldn't push the comment box down.
            .padding(.vertical, -8)

            TextField("Comments (optional)", text: $editor.comment, axis: .vertical)
                .font(.system(size: 15))
                .lineLimit(3...6)
                .focused($commentFocused)
                .disabled(editor.value == nil)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack {
                Text("Only you can see your rating.")
                Spacer(minLength: 8)
                status
            }
            .font(.footnote)
            .foregroundStyle(.secondary)

            commentFooter
        }
        .onChange(of: commentFocused) { _, focused in
            if !focused { editor.save() }
        }
        .sensoryFeedback(.selection, trigger: editor.value)
    }

    private var thumbs: some View {
        HStack(spacing: 0) {
            thumb(.liked)
            thumb(.disliked)
        }
    }

    private func thumb(_ value: WorkoutRatingValue) -> some View {
        let isSelected = editor.value == value
        let symbol = value == .liked ? "hand.thumbsup" : "hand.thumbsdown"
        return Button {
            commentFocused = false
            editor.toggle(value)
        } label: {
            Image(systemName: isSelected ? "\(symbol).fill" : symbol)
                .font(.system(size: 26))
                .foregroundStyle(isSelected ? .primary : .secondary)
                // Bare icon, but keep a comfortable tap target.
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        // Plain style so a Form row doesn't turn the whole row into one button.
        .buttonStyle(.plain)
        .accessibilityLabel(value == .liked ? "Thumbs up" : "Thumbs down")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var status: some View {
        if editor.isSaving {
            ProgressView()
                .controlSize(.mini)
        } else if editor.saved != nil && !editor.hasUnsavedChanges {
            Text("Saved")
                .bold()
        }
    }

    @ViewBuilder
    private var commentFooter: some View {
        if editor.isCommentTooLong {
            Text("Comments can be up to \(WorkoutRatingEditor.commentMax) characters (\(editor.commentLength) now).")
                .font(.footnote)
                .foregroundStyle(.red)
        } else if editor.hasUnsavedComment && !editor.isSaving {
            Button("Save comment") {
                commentFocused = false
                editor.save()
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderless)
        }
        if let error = editor.errorMessage {
            HStack(alignment: .firstTextBaseline) {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                Spacer(minLength: 8)
                if editor.hasUnsavedChanges && !editor.isSaving {
                    Button("Retry") { editor.save() }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.borderless)
                }
            }
        }
    }
}
