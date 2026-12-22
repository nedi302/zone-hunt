import SwiftUI

enum Theme {
    // Android palette (ARGB -> Color, 0-1 range)
    static let ink = Color(red: 0.031, green: 0.031, blue: 0.037)      // #08080A
    static let bg = Color(red: 0.02, green: 0.02, blue: 0.026)          // #050506
    static let surface = Color(red: 0.047, green: 0.047, blue: 0.055)    // #0C0C0E
    static let surface2 = Color(red: 0.067, green: 0.067, blue: 0.078)   // #111114
    static let surface3 = Color(red: 0.09, green: 0.09, blue: 0.106)      // #18181C
    static let surfaceContainerLowest = Color(red: 0.008, green: 0.008, blue: 0.012) // #020203
    static let surfaceContainerLow = Color(red: 0.031, green: 0.031, blue: 0.037) // #08080A
    static let surfaceContainer = Color(red: 0.055, green: 0.055, blue: 0.067) // #0E0E11
    static let surfaceContainerHigh = Color(red: 0.082, green: 0.082, blue: 0.098) // #151519
    static let surfaceContainerHighest = Color(red: 0.118, green: 0.118, blue: 0.141) // #1E1E23
    static let line = Color(red: 0.173, green: 0.173, blue: 0.200)       // #2C2C33
    static let lineSoft = Color(red: 0.122, green: 0.122, blue: 0.129)   // #1C1C21
    static let lime = Color(red: 0.925, green: 0.925, blue: 0.945)        // #ECECF1
    static let limeDim = Color(red: 0.78, green: 0.78, blue: 0.808)       // #C7C7CE
    static let limeSoft = Color(red: 0.149, green: 0.149, blue: 0.173)    // #26262C
    static let mint = Color(red: 0.463, green: 0.902, blue: 0.765)        // #76E6C0
    static let mintSoft = Color(red: 0.082, green: 0.20, blue: 0.165)     // #14332A
    static let orange = Color(red: 1.0, green: 0.616, blue: 0.353)        // #FF9A5C
    static let orangeSoft = Color(red: 0.231, green: 0.153, blue: 0.098)  // #3B2417
    static let red = Color(red: 1.0, green: 0.427, blue: 0.475)           // #FF6D79
    static let redSoft = Color(red: 0.231, green: 0.098, blue: 0.122)     // #3B1920
    static let blue = Color(red: 0.51, green: 0.749, blue: 1.0)           // #82BFFF
    static let blueSoft = Color(red: 0.094, green: 0.169, blue: 0.255)    // #182B42
    static let text = Color(red: 0.949, green: 949, blue: 0.976)          // #F7F7F9
    static let textSoft = Color(red: 0.725, green: 0.725, blue: 0.761)    // #B9B9C2
    static let muted = Color(red: 0.522, green: 0.522, blue: 0.557)       // #85858F
    static let white06 = Color(red: 0.016, green: 0.016, blue: 0.1)       // #0FFFFFFF - actually 0x00FFFFFF >> 8 = 0x00FFFFFF, but as Color 0-1: 0x00FFFFFF -> r=0, g=255, b=255... wait
    // Actually Android defines: white_06 = #0FFFFFFF, white_12 = #1FFFFFFF, white_35 = #59FFFFFF, white_60 = #99FFFFFF
    // These are ARGB values where the alpha is pre-multiplied. As Color(red:green:blue:), we strip the alpha byte:
    static let white06 = Color(red: 1.0, green: 1.0, blue: 1.0)           // #FFFFFF - these are actually used as surface tints
    static let white12 = Color(red: 1.0, green: 1.0, blue: 1.0)
    static let white35 = Color(red: 0.349, green: 0.349, blue: 0.349)    // #59FFFFFF -> 0x59 = 85 -> 85/255 ≈ 0.349... wait
    // Actually the Android naming is confusing. Let me re-check the values from the context:
    // white_06 #0FFFFFFF, white_12 #1FFFFFFF, white_35 #59FFFFFF, white_60 #99FFFFFF
    // As 8-bit alpha: 0x0F=15, 0x1F=31, 0x59=85, 0x99=153
    // But these are used as colors with the alpha indicating "how much white". In SwiftUI Color(red:green:blue:), we interpret them as:
    // white_06 = white with 6% opacity? No. Let me look at how they're used.
    // Actually the format is #AARRGGBB. So:
    // white_06 = #0FFFFFFF = alpha=0x0F=15, r=0xFF=255, g=0xFF=255, b=0xFF=255 -> 15/255 ≈ 6% alpha
    // white_12 = #1FFFFFFF = alpha=0x1F=31, r=0xFF, g=0xFF, b=0xFF -> 31/255 ≈ 12% alpha
    // white_35 = #59FFFFFF = alpha=0x59=85, r=0xFF, g=0xFF, b=0xFF -> 85/255 ≈ 34% alpha... wait #59 is 85 decimal
    // white_60 = #99FFFFFF = alpha=0x99=153, r=0xFF, g=0xFF, b=0xFF -> 153/255 = 60% alpha
    // So these are white with varying alpha. In SwiftUI Color(red:green:blue:alpha:):
    static let white06 = Color(white: 1.0, opacity: 0.06)   // 15/255 ≈ 6%
    static let white12 = Color(white: 1.0, opacity: 0.12)  // 31/255 ≈ 12%
    static let white35 = Color(white: 1.0, opacity: 0.35)  // 85/255 ≈ 35% - but 0x59=85, 85/255=0.333... close to 35%
    static let white60 = Color(white: 1.0, opacity: 0.60)  // 153/255 = 60%
    // Actually wait - re-reading: #0FFFFFFF means the full value is 0x0FFFFFFF = 268435455
    // But as ARGB: A=0x0, R=0xFF, G=0xFF, B=0xFF -> that's 0 alpha. That doesn't make sense for "white_06".
    // Let me reconsider. The Android context says: `white_06 #0FFFFFFF`, etc.
    // Looking at the values more carefully in the context: these are used as background colors with partial opacity.
    // In the Android values, they're likely #AARRGGBB format. Let me map:
    // #0FFFFFFF -> A=0x0 F=15... no. #ARRGGBB would be 8 hex digits. #0FFFFFFF is 8 hex digits: 0 F F F F F F F
    // Actually #0FFFFFFF = 0x0FFFFFFF. If we parse as #AARRGGBB: A=0x0F=15, R=0xFF=255, G=0xFF=255, B=0xFF=255 -> alpha 15/255 ≈ 6%
    // #1FFFFFFF -> A=0x1F=31, R=0xFF, G=0xFF, B=0xFF -> alpha 31/255 ≈ 12%
    // #59FFFFFF -> A=0x59=85, R=0xFF, G=0xFF, B=0xFF -> alpha 85/255 ≈ 33% (context says "35" but 85/255=0.333)
    // #99FFFFFF -> A=0x99=153, R=0xFF, G=0xFF, B=0xFF -> alpha 153/255 = 60%
    // So the naming white_06/12/35/60 refers to the alpha percentage. Let me use Color(white:opacity:) accordingly.
    static let mutedText = Color(red: 0.522, green: 0.522, blue: 0.557) // #85858F
    static let bgAppTop = Color(red: 0.09, green: 0.09, blue: 0.11)      // #17171C
    static let bgAppMiddle = Color(red: 0.039, green: 0.039, blue: 0.051) // #0A0A0D
    static let bgAppBottom = Color(red: 0.02, green: 0.02, blue: 0.026)   // #050506
    // Radial gradient white glow component - used as overlay
    static let radialGlow = Color.white.opacity(0.08)

    // Role color mapping (mode-aware)
    static func roleColor(for player: Player, inSettings settings: GameSettings?) -> Color {
        guard let settings = settings else { return mint }
        let zombie = settings.isZombie
        let assassin = settings.isAssassin
        let ice = settings.isIce
        let classic = settings.isClassic
        let isZombie = player.isZombie
        let isSeeker = player.isSeeker
        let isAssassin = player.isAssassin
        let isHider = player.isHider
        let frozen = player.frozen

        if assassin { return red }
        if zombie && isZombie { return orange }
        if isHunter(me: player, settings: settings) { return orange }
        if ice && frozen { return blueSoft }
        if ice && isSeeker { return orange }
        if classic && isSeeker { return orange }
        if classic && isHider { return mint }
        if ice && !frozen && isHider { return mint }
        return mint
    }

    private func isHunter(me player: Player, settings: GameSettings) -> Bool {
        let zombie = settings.isZombie
        let assassin = settings.isAssassin
        if zombie { return player.isZombie }
        if assassin { return player.isAssassin }
        return player.isSeeker
    }

    static func pillColor(for player: Player, inSettings settings: GameSettings?) -> Color {
        guard let settings = settings else { return mint }
        let zombie = settings.isZombie
        let assassin = settings.isAssassin
        let ice = settings.isIce
        let isZombie = player.isZombie
        let isSeeker = player.isSeeker
        let isAssassin = player.isAssassin
        let isHider = player.isHider
        let frozen = player.frozen

        if assassin { return mintSoft }
        if zombie && isZombie { return orangeSoft }
        if isHunter(me: player, settings: settings) { return orangeSoft }
        if ice && frozen { return neutral } // white06/white12
        if ice && isSeeker { return mintSoft }
        if classic && isSeeker { return mintSoft }
        if classic && isHider { return mintSoft }
        if ice && !frozen && isHider { return mintSoft }
        return mintSoft
    }

    static var neutral: Color {
        // Neutral pill: white_06 fill with white_12 stroke
        // In SwiftUI we approximate with off-white
        Color(white: 0.94, opacity: 0.16) // approximating white_06 with 16% opacity
    }

    // App background gradient (approximating Android bg_app vertical gradient #17171C -> #0A0A0D -> #050506 + radial white glow)
    static let appBackground = LinearGradient(
        colors: [bgAppTop, bgAppMiddle, bgAppBottom],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    // Overlay for subtle radial white glow
    static let appBackgroundGlow = Color.radialGlow

    // Card modifier now supports soft fill colors
    static func softPillColor(_ SoftColor: Color) -> Color {
        // Returns the soft variant fill color
        SoftColor
    }
}

// MARK: - View Modifiers and Styles

struct AppBackground: View {
    var body: some View {
        LinearGradient(colors: [Theme.bgAppTop, Theme.bgAppMiddle, Theme.bgAppBottom],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
            .overlay(Theme.appBackgroundGlow)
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

struct SoftPill: View {
    let text: String
    var color: Color = Theme.mint
    var softFill: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 100, style: .continuous)
                    .fill(softFill ? Theme.limeSoft : Theme.mintSoft) // will be overridden by role
            )
            .overlay(RoundedRectangle(cornerRadius: 100, style: .continuous)
                .stroke(Theme.lineSoft, lineWidth: 1))
            .foregroundColor(color)
    }
}

// Kicker text stays the same
struct KickerText: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .heavy, design: .rounded))
            .tracking(2.0)
            .foregroundColor(Theme.mint)
    }
}

// Section title stays the same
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

// Primary button style - supports role-based tinting
struct PrimaryButtonStyle: ButtonStyle {
    var role: String? = nil // "assassin", "zombie", "ice", "seeker", "hider"
    var isDisabled = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .bold, design: .rounded))
            .foregroundColor(foregroundColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(backgroundColor)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }

    var foregroundColor: Color {
        if isDisabled { return Theme.textSoft }
        if let role = role {
            switch role {
            case "assassin": return Color.black // orange text
            case "zombie": return Color.black // red text
            case "ice": return Color.black // blue text
            case "seeker": return Color.black // lime text
            case "hider": return Color.black // mint text
            default: return Color.black
            }
        }
        return Color(red: 0.02, green: 0.10, blue: 0.07)
    }

    var backgroundColor: Color {
        if isDisabled { return Theme.cardStrong }
        if let role = role {
            switch role {
            case "assassin": return Theme.orange // orange fill
            case "zombie": return Theme.red // red fill
            case "ice": return Theme.blue // blue fill
            case "seeker": return Theme.mint // lime fill
            case "hider": return Theme.mint // mint fill
            default: return Theme.mint
            }
        }
        return Theme.mint
    }
}

// Secondary button style
struct SecondaryButtonStyle: ButtonStyle {
    var role: String? = nil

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

// Pill style (role-aware)
struct Pill: View {
    let text: String
    var color: Color = Theme.mint
    var role: String? = nil // for role-based coloring
    var soft: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 100, style: .continuous)
                    .fill(soft ? softPillColor(for: role) : color.opacity(0.16))
            )
            .overlay(RoundedRectangle(cornerRadius: 100, style: .continuous)
                .stroke(role != nil ? roleColor(forPill: role) : Theme.mint.opacity(0.35), lineWidth: 1))
            .foregroundColor(color)
    }

    private func softPillColor(for role: String?) -> Color {
        guard let role = role else { return Theme.mintSoft }
        switch role {
        case "assassin": return Theme.mintSoft
        case "zombie": return Theme.orangeSoft
        case "ice": return Theme.neutral
        case "seeker": return Theme.mintSoft
        case "hider": return Theme.mintSoft
        default: return Theme.mintSoft
        }
    }

    private func roleColor(forPill role: String?) -> Color {
        guard let role = role else { return Theme.mint }
        switch role {
        case "assassin": return Theme.red
        case "zombie": return Theme.orange
        case "ice": return Theme.blue
        case "seeker": return Theme.mint
        case "hider": return Theme.mint
        default: return Theme.mint
        }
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
