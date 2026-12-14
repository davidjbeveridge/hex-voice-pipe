import SwiftUI

enum Theme {
    static let popoverWidth: CGFloat = 380

    static let background = Color(red: 0.125, green: 0.133, blue: 0.145)
    static let cardBackground = Color.white.opacity(0.055)
    static let elevatedCardBackground = Color.white.opacity(0.085)
    static let cardBorder = Color.white.opacity(0.10)
    static let subtleBorder = Color.white.opacity(0.07)

    static let textPrimary = Color(red: 0.95, green: 0.96, blue: 0.97)
    static let textSecondary = Color(red: 0.65, green: 0.68, blue: 0.72)
    static let textMuted = Color(red: 0.48, green: 0.51, blue: 0.56)

    static let accentGreen = Color(red: 0.19, green: 0.80, blue: 0.42)
    static let accentGreenBadgeFill = Color(red: 0.13, green: 0.28, blue: 0.19)
    static let accentGreenBadgeBorder = Color(red: 0.21, green: 0.54, blue: 0.33)

    static let amberBadgeFill = Color(red: 0.43, green: 0.30, blue: 0.11)
    static let amberBadgeText = Color(red: 0.98, green: 0.78, blue: 0.34)

    static let commandBadgeFill = Color(red: 0.14, green: 0.28, blue: 0.46)
    static let commandBadgeText = Color(red: 0.45, green: 0.75, blue: 1.00)

    static let errorRed = Color(red: 0.95, green: 0.38, blue: 0.36)
}

struct DarkCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 10
    var fill: Color = Theme.cardBackground

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.cardBorder, lineWidth: 0.75)
            )
    }
}

extension View {
    func darkCard(cornerRadius: CGFloat = 10, fill: Color = Theme.cardBackground) -> some View {
        modifier(DarkCardModifier(cornerRadius: cornerRadius, fill: fill))
    }
}

struct ActionPillButtonStyle: ButtonStyle {
    var isEmphasized: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Theme.textPrimary)
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        configuration.isPressed
                        ? Color.white.opacity(0.18)
                        : (isEmphasized ? Color.white.opacity(0.13) : Color.white.opacity(0.10))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
