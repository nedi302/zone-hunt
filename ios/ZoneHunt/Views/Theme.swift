import SwiftUI

/// Shared palette and small styling helpers. The palette mirrors Android's
/// `res/values/colors.xml`; the legacy aliases keep older screens on the same
/// dark visual language.
enum Theme {
    // MARK: Android palette
    static let ink = Color(red: 0.031, green: 0.031, blue: 0.039)                 // #08080A
    static let bg = Color(red: 0.020, green: 0.020, blue: 0.024)                  // #050506
    static let surface = Color(red: 0.047, green: 0.047, blue: 0.055)             // #0C0C0E
    static let surface2 = Color(red: 0.067, green: 0.067, blue: 0.078)            // #111114
    static let surface3 = Color(red: 0.094, green: 0.094, blue: 0.110)            // #18181C
    static let surfaceContainerLowest = Color(red: 0.008, green: 0.008, blue: 0.012)
    static let surfaceContainerLow = Color(red: 0.031, green: 0.031, blue: 0.039)
    static let surfaceContainer = Color(red: 0.055, green: 0.055, blue: 0.067)
    static let surfaceContainerHigh = Color(red: 0.082, green: 0.082, blue: 0.098)
    static let surfaceContainerHighest = Color(red: 0.118, green: 0.118, blue: 0.141)
    static let line = Color(red: 0.173, green: 0.173, blue: 0.200)                // #2C2C33
    static let lineSoft = Color(red: 0.110, green: 0.110, blue: 0.129)            // #1C1C21
    static let lime = Color(red: 0.925, green: 0.925, blue: 0.945)                // #ECECF1
    static let limeDim = Color(red: 0.780, green: 0.780, blue: 0.808)             // #C7C7CE
    static let limeSoft = Color(red: 0.149, green: 0.149, blue: 0.173)            // #26262C
    static let mint = Color(red: 0.463, green: 0.902, blue: 0.765)                // #76E6C0
    static let mintSoft = Color(red: 0.078, green: 0.200, blue: 0.165)            // #14332A
    static let orange = Color(red: 1.000, green: 0.604, blue: 0.361)              // #FF9A5C
    static let orangeSoft = Color(red: 0.231, green: 0.141, blue: 0.090)          // #3B2417
    static let red = Color(red: 1.000, green: 0.427, blue: 0.475)                 // #FF6D79
    static let redSoft = Color(red: 0.231, green: 0.098, blue: 0.125)             // #3B1920
    static let blue = Color(red: 0.510, green: 0.749, blue: 1.000)                // #82BFFF
    static let blueSoft = Color(red: 0.094, green: 0.169, blue: 0.259)            // #182B42
    static let text = Color(red: 0.969, green: 0.969, blue: 0.976)                // #F7F7F9
    static let textSoft = Color(red: 0.725, green: 0.725, blue: 0.761)            // #B9B9C2
    static let muted = Color(red: 0.522, green: 0.522, blue: 0.561)               // #85858F

    static let white06 = Color.white.opacity(0.06)
    static let white12 = Color.white.opacity(0.12)
    static let white35 = Color.white.opacity(0.35)
    static let white60 = Color.white.opacity(0.60)

    // Backgrounds
    static let bgAppTop = Color(red: 0.090, green: 0.090, blue: 0.110)            // #17171C
    static let bgAppMiddle = Color(red: 0.039, green: 0.039, blue: 0.051)         // #0A0A0D
    static let bgAppBottom = bg

    // MARK: Legacy aliases
    static let background = bg
    static let backgroundTop = bgAppTop
    static let card = surface
    static let cardStrong = surface2
    static let border = line
    static let textSecondary = textSoft
    static let mutedText = muted
    static let neutral = white06
    static let cyan = Color(red: 0.361, green: 0.851, blue: 1.000)
    static let purple = Color(red: 0.720, green: 0.530, blue: 1.000)

    static let appBackground = LinearGradient(
        colors: [bgAppTop, bgAppMiddle, bgAppBottom],
        startPoint: .top,
        endPoint: .bottom
    )
    static let appBackgroundGlow = Color.white.opacity(0.05)

    // MARK: Role helpers (mode aware, matching GameActivity.java)

    static func roleColor(for player: Player?, inSettings settings: GameSettings?) -> Color {
        if let settings = settings {
            if settings.isAssassin { return lime }
            if settings.isZombie {
                return player?.isZombie == true ? orange : mint
            }
            if settings.isIce {
                if player?.isSeeker == true { return orange }
                return player?.frozen == true ? blue : mint
            }
            return player?.isSeeker == true ? orange : mint
        }
        guard let player = player else { return mint }
        if player.frozen { return cyan }
        if player.isAssassin { return red }
        if player.isSeeker || player.isZombie { return orange }
        return mint
    }

    static func pillColor(for player: Player?, inSettings settings: GameSettings?) -> Color {
        if let settings = settings {
            if settings.isAssassin { return limeSoft }
            if settings.isZombie {
                return player?.isZombie == true ? orangeSoft : mintSoft
            }
            if settings.isIce {
                if player?.isSeeker == true { return orangeSoft }
                return player?.frozen == true ? neutral : mintSoft
            }
            return player?.isSeeker == true ? orangeSoft : mintSoft
        }
        if player?.isSeeker == true || player?.isAssassin == true { return orangeSoft }
        if player?.frozen == true { return neutral }
        return mintSoft
    }

    static func color(for player: Player?) -> Color {
        return roleColor(for: player, inSettings: nil)
    }
}

// MARK: - Shared views & modifiers

struct AppBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.bgAppTop, Theme.bgAppMiddle, Theme.bgAppBottom],
                           startPoint: .top,
                           endPoint: .bottom)
            LinearGradient(colors: [Theme.appBackgroundGlow, Color.clear],
                           startPoint: .topLeading,
                           endPoint: .center)
        }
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
    var role: String? = nil
    var isDisabled = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .bold, design: .rounded))
            .foregroundColor(foregroundColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(backgroundColor)
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
    }

    private var foregroundColor: Color {
        if isDisabled { return Theme.textSoft }
        return Color(red: 0.020, green: 0.100, blue: 0.070)
    }

    private var backgroundColor: Color {
        if isDisabled { return Theme.cardStrong }
        if let role = role {
            switch role {
            case "assassin": return Theme.orange
            case "zombie": return Theme.red
            case "ice": return Theme.blue
            case "seeker", "hider": return Theme.mint
            default: return Theme.mint
            }
        }
        return Theme.mint
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var role: String? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundColor(Theme.text)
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
    var role: String? = nil
    var soft: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
            .foregroundColor(color)
    }

    private var backgroundColor: Color {
        if let role = role {
            switch role.lowercased() {
            case "assassin": return Theme.limeSoft
            case "zombie", "infected", "seeker": return Theme.orangeSoft
            case "ice": return Theme.neutral
            default: return Theme.mintSoft
            }
        }
        if soft { return color.opacity(0.16) }
        return color.opacity(0.16)
    }

    private var borderColor: Color {
        if let role = role {
            switch role.lowercased() {
            case "assassin": return Theme.lime.opacity(0.28)
            case "ice": return Theme.blue.opacity(0.28)
            case "zombie", "infected", "seeker": return Theme.orange.opacity(0.28)
            default: return Theme.mint.opacity(0.28)
            }
        }
        return color.opacity(0.35)
    }
}
