import SwiftUI

/// A compact capsule button in one tint: tinted text, a faint tinted fill and
/// a soft tinted border. The same look as a Friends reaction chip you've
/// picked (`ReactionChip`). Dims when disabled and while pressed.
struct SoftBorderButtonStyle: ButtonStyle {
    var tint: Color = .accentColor

    func makeBody(configuration: Configuration) -> some View {
        SoftBorderButton(configuration: configuration, tint: tint)
    }

    private struct SoftBorderButton: View {
        let configuration: ButtonStyleConfiguration
        let tint: Color
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .labelStyle(TightLabelStyle())
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(tint)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(tint.opacity(0.15), in: Capsule())
                .overlay(Capsule().strokeBorder(tint.opacity(0.6), lineWidth: 1))
                .contentShape(Capsule())
                .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
        }
    }

    /// Icon then title, closer together than the system Label's spacing.
    private struct TightLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) {
                configuration.icon
                configuration.title
            }
        }
    }
}

extension ButtonStyle where Self == SoftBorderButtonStyle {
    static func softBorder(_ tint: Color = .accentColor) -> SoftBorderButtonStyle {
        SoftBorderButtonStyle(tint: tint)
    }
}
