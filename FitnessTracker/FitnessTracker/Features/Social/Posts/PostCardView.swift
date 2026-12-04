import SwiftUI

/// One post (design-spec 01): header, caption, an optional attachment, and
/// the reaction bar. Shared by the feed, profiles and the single-post screen.
/// Needs a `PostInteractions` in the environment (`.postInteractionHost`)
/// for the menu, the picker and the sheets.
struct PostCardView: View {
    let post: PostDTO
    /// Off while this card is the lifted copy inside the picker overlay.
    var isInteractive = true

    @Environment(PostInteractions.self) private var interactions
    @State private var frame: CGRect = .zero

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if !post.body.isEmpty {
                Text(post.body)
                    .font(.system(size: 16))
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let workout = post.workout {
                WorkoutShareEmbed(workout: workout, authorName: post.author.displayName)
            }
            if !post.photos.isEmpty {
                PostPhotos(photos: post.photos) { index in
                    interactions.photoViewer = .init(post: post, index: index)
                }
                .allowsHitTesting(isInteractive)
            }
            ReactionBar(
                reactions: post.reactions,
                onToggle: { interactions.toggle($0, on: post) },
                onShowReactors: { interactions.reactors = .init(post: post, emoji: $0) },
                onOpenPicker: { openStage(.react) }
            )
            .allowsHitTesting(isInteractive)
        }
        .padding(16)
        .background(SocialStyle.card, in: RoundedRectangle(cornerRadius: SocialStyle.cardRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: SocialStyle.cardRadius, style: .continuous))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .onLongPressGesture(minimumDuration: 0.4) {
            if isInteractive { openStage(.react) }
        }
        // Medium haptic as the long-press picker opens on this post (not
        // when it closes, and not for the ⋯ menu).
        .sensoryFeedback(.impact(weight: .medium), trigger: isReactionPickerOpen) { _, isOpen in isOpen }
        .accessibilityAction(named: "React") { openStage(.react) }
        .accessibilityAction(named: "More") { openStage(.menu) }
    }

    private var isReactionPickerOpen: Bool {
        guard let picker = interactions.picker else { return false }
        return picker.id == post.id && picker.mode == .react
    }

    /// Lifts this post onto the dimmed stage with the emoji tray (`.react`)
    /// or the post menu (`.menu`).
    private func openStage(_ mode: PostInteractions.PickerTarget.Mode) {
        guard isInteractive else { return }
        interactions.setPicker(.init(post: post, frame: frame, mode: mode))
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            NavigationLink(value: FriendsRoute.profile(userId: post.author.id)) {
                HStack(spacing: 10) {
                    UserAvatarView(user: post.author, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(post.author.displayName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(metaLine)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(!isInteractive)

            Spacer(minLength: 0)

            if isInteractive {
                Button {
                    openStage(.menu)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(SocialStyle.tertiaryText)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More")
            }
        }
    }

    /// "Finished a workout · 2h"; other posts show just the time, plus
    /// "Edited" when the text changed after posting.
    private var metaLine: String {
        var parts: [String] = []
        if post.workout != nil { parts.append("Finished a workout") }
        parts.append(RelativeTime.short(post.createdAt.date))
        if post.editedAt != nil { parts.append("Edited") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Menu

/// The post menu shown on stage from the ⋯ button. My posts: Delete.
/// Others': Report and Block (App Store Guideline 1.2). Reporting comes
/// first so the post is still visible to report; the report sheet then
/// offers to block. The choice is handed to `onSelect`; the stage runs it
/// once it has closed (see `PostInteractions.queueMenuAction`).
struct PostMenuItems: View {
    let post: PostDTO
    let onSelect: (PostInteractions.MenuAction) -> Void

    var body: some View {
        if post.isMine {
            Button(role: .destructive) {
                onSelect(.delete(post))
            } label: {
                Label("Delete post", systemImage: "trash")
            }
        } else {
            Button {
                onSelect(.report(post))
            } label: {
                Label("Report post…", systemImage: "exclamationmark.bubble")
            }
            Button(role: .destructive) {
                onSelect(.block(post.author))
            } label: {
                Label("Block \(post.author.firstName)", systemImage: "hand.raised")
            }
        }
    }
}

// MARK: - Attachments

/// A shared workout, as text only (ADR 001): the program's name and the
/// fact of finishing, in the spec's embed styling (gradient accent bar).
/// No sets, weights, time or week/day ever reach another user.
struct WorkoutShareEmbed: View {
    let workout: SharedWorkoutDTO
    let authorName: String

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                if let sourceName = workout.sourceName {
                    Text("Completed a workout from")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Text(sourceName)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(2)
                } else {
                    // Custom workouts: nothing is named (ADR 001).
                    Text("Completed a workout")
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            Spacer(minLength: 0)
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(size: 20))
                .foregroundStyle(SocialStyle.brandPink)
                .padding(.trailing, 14)
        }
        .leadingAccentBar()
        .background(SocialStyle.embed)
        .clipShape(RoundedRectangle(cornerRadius: SocialStyle.embedRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(workout.line(authorName: authorName))
    }
}

/// 1–4 photos in display order. A single photo keeps its own shape (within
/// `displayAspectRatio`'s limits); 2–4 share a 220pt cropped grid. Tapping a
/// photo hands its index to `onTap`, which opens the full-screen viewer.
/// Each is identified by its photo id (`.id`), not its signed URL, which
/// changes on every fetch.
struct PostPhotos: View {
    let photos: [PostPhotoDTO]
    let onTap: (Int) -> Void

    /// The photo's width / height, clamped between 3:4 portrait and 16:9
    /// landscape so one photo can't take over the feed or shrink to a strip.
    static func displayAspectRatio(for photo: PostPhotoDTO) -> CGFloat {
        min(max(photo.aspectRatio, 3.0 / 4.0), 16.0 / 9.0)
    }

    var body: some View {
        Group {
            switch photos.count {
            case 1:
                cell(0)
                    .aspectRatio(Self.displayAspectRatio(for: photos[0]), contentMode: .fit)
            case 2:
                HStack(spacing: 4) {
                    cell(0)
                    cell(1)
                }
                .frame(height: 220)
            default:
                HStack(spacing: 4) {
                    cell(0)
                    VStack(spacing: 4) {
                        ForEach(1..<min(photos.count, 4), id: \.self) { cell($0) }
                    }
                }
                .frame(height: 220)
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: SocialStyle.embedRadius, style: .continuous))
    }

    private func cell(_ index: Int) -> some View {
        Button {
            onTap(index)
        } label: {
            PostPhotoView(photo: photos[index])
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photos.count > 1 ? "Photo \(index + 1) of \(photos.count)" : "Photo")
        .accessibilityHint("Opens full screen")
    }
}

private struct PostPhotoView: View {
    let photo: PostPhotoDTO

    var body: some View {
        Color.clear
            .overlay {
                AsyncImage(url: URL(string: photo.url)) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        SocialStyle.embed.overlay {
                            Image(systemName: "photo").foregroundStyle(.secondary)
                        }
                    default:
                        SocialStyle.embed
                    }
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .id(photo.id)
    }
}

extension PublicUserDTO {
    /// The first word of the name, or the handle without a name.
    var firstName: String {
        if let name, let first = name.split(separator: " ").first, !first.isEmpty { return String(first) }
        return handle
    }
}
