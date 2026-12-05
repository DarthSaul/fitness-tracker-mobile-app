import SwiftUI

/// Post-workout share prompt (design-spec 05), shown in the live-workout
/// cover right after the user confirms Complete: a hero, the workout's
/// highlights (sets · lbs), a private rating card, then a card offering to
/// share it with a caption and photos. The rating sits above the share card
/// because both of its buttons leave the screen.
struct PostWorkoutShareView: View {
    @State private var viewModel: PostWorkoutShareViewModel
    @State private var ratingEditor: WorkoutRatingEditor
    private let onDone: () -> Void
    @State private var showPhotoPicker = false
    /// The exit button tapped, while it waits for the rating save (and, for
    /// Share, the post). Locks both buttons and the rating card so a second
    /// tap or a late comment edit can't slip past the final save.
    @State private var exitAction: ExitAction?
    private enum ExitAction { case notNow, share }
    @FocusState private var captionFocused: Bool

    init(viewModel: PostWorkoutShareViewModel, ratingEditor: WorkoutRatingEditor, onDone: @escaping () -> Void) {
        _viewModel = State(initialValue: viewModel)
        _ratingEditor = State(initialValue: ratingEditor)
        self.onDone = onDone
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                    .padding(.top, 60)
                highlights
                    .padding(.top, 26)
                ratingCard
                    .padding(.top, 12)
                shareCard
                    .padding(.top, 12)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemBackground))
        .task { await viewModel.load() }
        .photoAttachmentPicker(isPresented: $showPhotoPicker, attachments: viewModel.photoAttachments)
        .termsOfUseSheet(viewModel.terms)
        .sensoryFeedback(.success, trigger: viewModel.didShare)
    }

    // MARK: Hero

    private var hero: some View {
        VStack(spacing: 4) {
            Text("💪")
                .font(.system(size: 56))
                .accessibilityHidden(true)
            Text("Workout complete")
                .font(.system(size: 30, weight: .bold))
                .padding(.top, 4)
            if !viewModel.summary.subtitle.isEmpty {
                Text(viewModel.summary.subtitle)
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Highlights

    private var highlights: some View {
        HStack(spacing: 10) {
            if let interval = viewModel.summary.interval {
                highlight(value: "\(interval.count)", label: interval.count == 1 ? "interval" : "intervals")
                highlight(
                    value: String(format: "%d:%02d", interval.seconds / 60, interval.seconds % 60),
                    label: "time"
                )
            } else {
                highlight(value: "\(viewModel.summary.sets)", label: viewModel.summary.sets == 1 ? "set" : "sets")
                highlight(value: viewModel.summary.formattedVolume, label: "lbs")
            }
        }
    }

    private func highlight(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 24, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Rating card

    private var ratingCard: some View {
        WorkoutRatingControls(editor: ratingEditor, title: "How was it?")
        .disabled(exitAction != nil)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: Share card

    private var shareCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Share with friends?")
                .font(.system(size: 17, weight: .semibold))
            Text(viewModel.audienceText)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .padding(.top, 2)

            TextField("Add a caption…", text: $viewModel.caption, axis: .vertical)
                .font(.system(size: 15))
                .lineLimit(1...5)
                .focused($captionFocused)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.top, 14)

            if !viewModel.photoAttachments.photos.isEmpty {
                AttachedPhotoStrip(attachments: viewModel.photoAttachments)
                    .padding(.top, 12)
            }

            Button {
                captionFocused = false
                Task { if await viewModel.photoAttachments.requestPicker() { showPhotoPicker = true } }
            } label: {
                Label("Photo", systemImage: "photo")
            }
            .buttonStyle(.pill(.gray))
            .disabled(viewModel.photoAttachments.remainingPhotoSlots == 0 || viewModel.isSharing)
            .padding(.top, 12)

            if viewModel.isCaptionTooLong {
                Text("Captions can be up to \(PostWorkoutShareViewModel.captionMax) characters.")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.top, 6)
            }
            if let error = viewModel.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.top, 8)
            }

            buttons
                .padding(.top, 18)
        }
        .padding(20)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var buttons: some View {
        // "Share" gets 1.4× the width of "Not now".
        GeometryReader { proxy in
            let spacing: CGFloat = 10
            let unit = (proxy.size.width - spacing) / 2.4
            HStack(spacing: spacing) {
                Button {
                    captionFocused = false
                    exitAction = .notNow
                    Task {
                        // Best effort: a failed save shows its error on the
                        // rating card but doesn't trap the user here.
                        await ratingEditor.flush()
                        onDone()
                    }
                } label: {
                    Group {
                        if exitAction == .notNow {
                            ProgressView()
                        } else {
                            Text("Not now")
                                .font(.system(size: 17, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.primary)
                    .frame(width: unit, height: 50)
                    .background(Color(.systemGray4), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isSharing || exitAction != nil)

                Button {
                    captionFocused = false
                    exitAction = .share
                    Task {
                        await ratingEditor.flush()
                        if await viewModel.share() {
                            onDone()
                        } else {
                            exitAction = nil
                        }
                    }
                } label: {
                    Group {
                        if exitAction == .share {
                            ProgressView().tint(.white)
                        } else {
                            Text("Share")
                                .font(.system(size: 17, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: unit * 1.4, height: 50)
                    .background(Color.blue, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.canShare || exitAction != nil)
                .opacity(viewModel.canShare && exitAction != .notNow ? 1 : 0.5)
            }
        }
        .frame(height: 50)
    }
}
