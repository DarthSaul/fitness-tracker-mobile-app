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
    @Environment(\.colorScheme) private var colorScheme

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

    /// Wash in the system background color so the title, calendar, date and
    /// section headers (drawn straight on the photo, not on a card) stay
    /// legible. In dark mode it darkens the photo enough that tinted text
    /// ("See all") reads over the lit floor mid-screen; light mode needs
    /// enough white for black text. Heaviest at the top.
    private var readabilityScrim: some View {
        let (top, middle, bottom): (Double, Double, Double) =
            colorScheme == .dark ? (0.60, 0.45, 0.55) : (0.72, 0.55, 0.65)
        let base = Color(uiColor: .systemBackground)
        return LinearGradient(
            stops: [
                .init(color: base.opacity(top), location: 0),
                .init(color: base.opacity(middle), location: 0.4),
                .init(color: base.opacity(bottom), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// What the photo turns into behind the feed: a monochrome fade matching
    /// the photo's tones (charcoal to black in dark mode, light gray to white
    /// in light mode).
    private var gradient: some View {
        LinearGradient(
            colors: [Color(uiColor: .systemGray5), Color(uiColor: .systemBackground)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
