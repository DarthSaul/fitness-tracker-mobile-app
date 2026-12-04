import SwiftUI

/// Scroll state behind Home's photo backdrop. Kept in its own observable so
/// only `HomeBackdrop` re-renders as the user scrolls, not all of `HomeView`.
@MainActor @Observable
final class HomeBackdropScroll {
    /// How far the content has scrolled down (points; 0 at rest, negative
    /// while pulling to refresh).
    var offset: CGFloat = 0
    /// Where the feed (Following + recent workouts) starts within the
    /// scroll content.
    var feedY: CGFloat = .greatestFiniteMagnitude
    /// Visible height of the scroll view.
    var viewportHeight: CGFloat = 0

    /// 0 = full photo, 1 = full gradient. The fade begins once the feed's
    /// top edge scrolls up past `startFraction` of the screen (or with the
    /// first scroll, if the feed is already that high at rest) and finishes
    /// `fadeFraction` of a screen later.
    var progress: CGFloat {
        guard viewportHeight > 0, feedY < .greatestFiniteMagnitude else { return 0 }
        let start = max(0, feedY - viewportHeight * Self.startFraction)
        let length = viewportHeight * Self.fadeFraction
        return min(max((offset - start) / length, 0), 1)
    }

    private static let startFraction: CGFloat = 0.85
    private static let fadeFraction: CGFloat = 0.5
}

/// Home's fixed background: a full-bleed photo that turns into a soft
/// gradient as the user scrolls down to the feed. Apply with
/// `.background { HomeBackdrop(scroll:) }` on the scroll container so it
/// stays put while content scrolls over it.
struct HomeBackdrop: View {
    let scroll: HomeBackdropScroll

    /// Asset catalog name of the photo.
    static let imageName = "HomeBackground"

    var body: some View {
        let progress = scroll.progress
        ZStack {
            Color(uiColor: .systemBackground)

            // `Color.clear` takes the screen's size; the photo fills it and is
            // clipped, so scaledToFill never widens the layout.
            Color.clear
                .overlay {
                    Image(Self.imageName)
                        .resizable()
                        .scaledToFill()
                }
                .clipped()
                .overlay(readabilityScrim)
                .opacity(1 - progress)

            gradient
                .opacity(progress)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Light wash so the title, date and section headers (drawn straight on
    /// the photo, not on a card) stay legible. Heaviest at the top.
    private var readabilityScrim: some View {
        LinearGradient(
            stops: [
                .init(color: Color(uiColor: .systemBackground).opacity(0.55), location: 0),
                .init(color: Color(uiColor: .systemBackground).opacity(0.15), location: 0.35),
                .init(color: Color(uiColor: .systemBackground).opacity(0.35), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// What the photo turns into behind the feed.
    private var gradient: some View {
        ZStack {
            Color(uiColor: .systemBackground)
            LinearGradient(
                colors: [Color.accentColor.opacity(0.30), Color.accentColor.opacity(0.05)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}
