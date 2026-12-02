import SwiftUI

/// Playful header for the paged layout's warm-up page: a pixel-art lifter
/// pressing a barbell overhead, over "Let's get HUGE". Pure SwiftUI — the
/// sprite frames are character grids drawn into a `Canvas` — so there are no
/// assets to ship. Holds still on the "up" frame when Reduce Motion is on.
struct WarmUpHeroView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Time per frame. One rep = down + up.
    private static let frameDuration: TimeInterval = 0.5

    var body: some View {
        VStack(spacing: 14) {
            if reduceMotion {
                PixelLifter(frame: .up)
                strongText(pulse: false)
            } else {
                TimelineView(.periodic(from: .now, by: Self.frameDuration)) { context in
                    let tick = Int(context.date.timeIntervalSinceReferenceDate / Self.frameDuration)
                    let isUp = tick.isMultiple(of: 2)
                    VStack(spacing: 14) {
                        PixelLifter(frame: isUp ? .up : .down)
                            .offset(y: isUp ? -2 : 2)
                        strongText(pulse: isUp)
                    }
                    .animation(.spring(response: 0.25, dampingFraction: 0.5), value: isUp)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Let's get huge")
    }

    private func strongText(pulse: Bool) -> some View {
        HStack(spacing: 6) {
            Text("Let's get")
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .foregroundStyle(.secondary)
            Text("HUGE")
                .font(.system(.title2, design: .monospaced).weight(.black))
                .foregroundStyle(.orange)
                .scaleEffect(pulse ? 1.12 : 1, anchor: .leading)
        }
    }
}

// MARK: - Sprite

/// A 20×20 pixel sprite. Each character in a frame row is one pixel; see
/// `color(for:)` for the palette. `.` is transparent.
private struct PixelLifter: View {
    enum Frame { case down, up }

    let frame: Frame
    var size: CGFloat = 140

    // Plates are 4 px wide × 5 px tall discs (corners clipped). The lifter
    // wears a tank top (bare shoulders / arms) and shorts (bare legs).

    private static let down: [String] = [
        "....................",
        "....................",
        "....................",
        "....................",
        "....................",
        "........HHHH........",
        "........SSSS........",
        ".WWW....SESE.D..WWW.",
        "WWWW....SMMS....WWWW",
        "WWWWBBSBBBBBBSBBWWWW",
        "WWWW..SSTTTTSS..WWWW",
        ".WWW....TTTT....WWW.",
        "........PPPP........",
        "........PPPP........",
        "........S..S........",
        "........S..S........",
        ".......KK..KK.......",
        "....................",
        "....................",
        "....................",
    ]

    private static let up: [String] = [
        ".WWW............WWW.",
        "WWWW............WWWW",
        "WWWWBBSBBBBBBSBBWWWW",
        "WWWW..S......S..WWWW",
        ".WWW..S......S..WWW.",
        "......S.HHHH.S......",
        "......S.SSSS.S......",
        "......S.SESE.S......",
        "......S.SSSS.S......",
        "......SSTTTTSS......",
        "........TTTT........",
        "........TTTT........",
        "........PPPP........",
        "........PPPP........",
        "........S..S........",
        "........S..S........",
        ".......KK..KK.......",
        "....................",
        "....................",
        "....................",
    ]

    var body: some View {
        let rows = frame == .up ? Self.up : Self.down
        Canvas { context, canvasSize in
            let pixel = canvasSize.width / 20
            for (y, row) in rows.enumerated() {
                for (x, char) in row.enumerated() {
                    guard let color = Self.color(for: char) else { continue }
                    let rect = CGRect(
                        x: CGFloat(x) * pixel,
                        y: CGFloat(y) * pixel,
                        width: pixel,
                        height: pixel
                    )
                    context.fill(Path(rect), with: .color(color))
                }
            }
            // Floor line under the shoes.
            let floor = CGRect(x: pixel * 3, y: pixel * 17, width: pixel * 14, height: pixel * 0.5)
            context.fill(Path(floor), with: .color(.secondary.opacity(0.35)))
        }
        .frame(width: size, height: size)
    }

    private static func color(for char: Character) -> Color? {
        switch char {
        case "H": Color(red: 0.36, green: 0.22, blue: 0.12)  // hair
        case "S": Color(red: 0.96, green: 0.76, blue: 0.60)  // skin
        case "E": Color(red: 0.15, green: 0.12, blue: 0.12)  // eyes
        case "M": Color(red: 0.75, green: 0.30, blue: 0.28)  // gritted mouth
        case "T": .orange                                     // tank top
        case "P": Color(red: 0.20, green: 0.27, blue: 0.50)  // shorts
        case "K": Color(white: 0.25)                          // shoes
        case "B": Color(white: 0.72)                          // bar
        case "W": Color(white: 0.42)                          // plates
        case "D": Color(red: 0.45, green: 0.80, blue: 1.0)   // sweat drop
        default: nil
        }
    }
}

#Preview {
    WarmUpHeroView()
        .padding()
}
