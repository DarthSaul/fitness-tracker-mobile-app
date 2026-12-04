import SwiftUI

/// Scroll state behind Home's photo backdrop. Kept in its own observable so
/// only `PhotoBackdrop` re-renders as the user scrolls, not all of `HomeView`.
@MainActor @Observable
final class PhotoBackdropScroll {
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

/// The tab roots' fixed background (Home, Friends, Progress, Program): a
/// full-bleed photo. Apply with `.background { PhotoBackdrop() }` on the
/// scroll container so it stays put while content scrolls over it; Lists
/// also need `.scrollContentBackground(.hidden)` to show it.
///
/// With a `scroll` tracker (Home) the photo turns into a soft gradient as
/// the user scrolls down to the feed; without one it stays a photo.
struct PhotoBackdrop: View {
    var scroll: PhotoBackdropScroll? = nil
    @Environment(\.colorScheme) private var colorScheme

    /// Asset catalog name of the photo.
    static let imageName = "HomeBackground"
    /// Light-mode photo adjustment: maps the photo's tones to roughly
    /// 85–96% gray.
    private static let lightContrast: Double = 0.35
    private static let lightBrightness: Double = 0.5

    var body: some View {
        let progress = scroll?.progress ?? 0
        ZStack {
            Color(uiColor: .systemBackground)

            // `Color.clear` takes the screen's size; the photo fills it and is
            // clipped, so scaledToFill never widens the layout.
            Color.clear
                .overlay {
                    Image(Self.imageName)
                        .resizable()
                        .scaledToFill()
                        // Light mode: turn the dark photo high-key (flatten
                        // its range, lift it toward white) so black and tinted
                        // text read on it while it still shows detail. A plain
                        // white wash bright enough for that hides the photo.
                        .contrast(colorScheme == .dark ? 1 : Self.lightContrast)
                        .brightness(colorScheme == .dark ? 0 : Self.lightBrightness)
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
    /// ("See all") reads over the lit floor mid-screen; in light mode the
    /// photo is already lifted, so this only adds a little extra behind the
    /// title. Heaviest at the top.
    private var readabilityScrim: some View {
        let (top, middle, bottom): (Double, Double, Double) =
            colorScheme == .dark ? (0.75, 0.60, 0.70) : (0.50, 0.20, 0.35)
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
