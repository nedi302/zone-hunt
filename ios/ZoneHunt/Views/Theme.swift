import SwiftUI

enum Theme {
    static let background = Color(red: 0.035, green: 0.05, blue: 0.055)
    static let backgroundTop = Color(red: 0.06, green: 0.11, blue: 0.10)
    static let mint = Color(red: 0.36, green: 0.95, blue: 0.70)
    static let orange = Color(red: 1.00, green: 0.62, blue: 0.26)
    static let red = Color(red: 1.00, green: 0.32, blue: 0.32)
    static let purple = Color(red: 0.72, green: 0.53, blue: 1.00)
    static let cyan = Color(red: 0.36, green: 0.85, blue: 1.00)
    static let card = Color.white.opacity(0.065)
    static let cardStrong = Color.white.opacity(0.10)
    static let border = Color.white.opacity(0.10)
    static let textSecondary = Color.white.opacity(0.62)

    static func color(for player: Player) -> Color {
        if player.isAssassin { return red }
        if player.frozen { return cyan }
        if player.isZombie { return purple }
        if player.isSeeker { return orange }
        return mint
    }
}

struct AppBackground: View {
    var body: some View {
        LinearGradient(colors: [Theme.backgroundTop, Theme.background, Theme.background],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }
}

struct CardModifier: ViewModifier {
    var strong = false
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(strong ? Theme.cardStrong : Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
    }
}

extension View {
    func cardStyle(strong: Bool = false) -> some View {
        modifier(CardModifier(strong: strong))
    }
}

struct KickerText: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .heavy, design: .rounded))
            .tracking(2.0)
            .foregroundColor(Theme.mint)
    }
}

struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .heavy, design: .rounded))
            .tracking(1.6)
            .foregroundColor(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .bold, design: .rounded))
            .foregroundColor(Color(red: 0.02, green: 0.10, blue: 0.07))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.mint)
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.cardStrong)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct Pill: View {
    let text: String
    var color: Color = Theme.mint

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(0.16)))
            .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 1))
            .foregroundColor(color)
    }
}
