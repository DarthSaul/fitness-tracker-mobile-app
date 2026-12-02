import SwiftUI

/// Small square poster with a play glyph — the paged live-workout card's
/// replacement for `ExerciseDemoInfoButton`. Tapping it calls `action`, which
/// opens `ExerciseDemoSheet` (the sheet still owns playback and the
/// "No demo yet" fallback).
///
/// Fetches GET /api/exercises/:id/info for the poster URL. Media URLs are
/// signed and short-lived, so nothing is cached; the sheet re-fetches its own.
/// With no poster (no media, or the fetch failed) it shows a neutral
/// placeholder, still tappable so the sheet can explain.
struct ExerciseDemoThumbnail: View {
    let exerciseId: String
    let exerciseName: String
    var size: CGFloat = 56
    let action: () -> Void

    @Environment(APIClient.self) private var apiClient
    @State private var posterURL: URL?

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Color(uiColor: .tertiarySystemFill)
                // Neutral placeholder, always drawn underneath: the poster
                // covers it once loaded, and a failed poster renders clear so
                // it shows through (the button stays tappable either way).
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
                if let posterURL {
                    PosterImage(url: posterURL)
                        .scaledToFill()
                }
                Image(systemName: "play.circle.fill")
                    .font(.system(size: size * 0.4))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.45))
            }
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08)))
            .contentShape(shape)
        }
        // `.borderless` so it never fires alongside sibling buttons in a row
        // (same reasoning as the card's chips).
        .buttonStyle(.borderless)
        .accessibilityLabel("Play demo for \(exerciseName)")
        .task(id: exerciseId) { await loadPoster() }
    }

    private func loadPoster() async {
        posterURL = nil
        let info: ExerciseInfoDTO? = try? await apiClient.send(.getExerciseInfo(exerciseId: exerciseId))
        // A swap restarts this task; don't let the superseded fetch overwrite
        // the new exercise's poster.
        guard !Task.isCancelled else { return }
        posterURL = info?.posterURL
    }
}
