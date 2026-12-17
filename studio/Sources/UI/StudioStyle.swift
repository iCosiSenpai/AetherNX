import SwiftUI

/// The approved design's values (design/AetherNX.html, Cinema and Gallery), in one place. Colours are sRGB from the
/// prototype; sizes are points at the prototype's 1280 × 860 window and scale with the window where the prototype used
/// viewport units.
enum StudioStyle {
    // MARK: Colours

    static let cinemaBackground = Color(red: 0x10 / 255, green: 0x12 / 255, blue: 0x17 / 255)
    static let galleryBackground = Color(red: 0x19 / 255, green: 0x19 / 255, blue: 0x1B / 255)
    static let cinemaText = Color(red: 0xFA / 255, green: 0xFA / 255, blue: 0xFA / 255)
    static let galleryText = Color(red: 0xF6 / 255, green: 0xF1 / 255, blue: 0xE7 / 255)
    /// The brand mark and the generation tag.
    static let brand = Color(red: 0xFF / 255, green: 0x73 / 255, blue: 0x5F / 255)
    static let tag = Color(red: 0xFF / 255, green: 0xB6 / 255, blue: 0xA0 / 255)
    /// The Gallery's selection and its primary button: light yellow.
    static let galleryAccent = Color(red: 0xED / 255, green: 0xFA / 255, blue: 0x81 / 255)
    /// Keyboard focus that is not the selection (buttons, fields).
    static let focusRing = Color(red: 0x60 / 255, green: 0x9A / 255, blue: 0xFF / 255)
    static let primaryLabel = Color(red: 0x16 / 255, green: 0x19 / 255, blue: 0x22 / 255)
    /// Bar buttons and secondary pills (the prototype's #89899422 and #8883).
    static let barFill = Color(red: 0x89 / 255, green: 0x89 / 255, blue: 0x94 / 255).opacity(0.18)
    static let secondaryFill = Color(red: 0x88 / 255, green: 0x88 / 255, blue: 0x88 / 255).opacity(0.22)
    static let dock = Color(red: 0x28 / 255, green: 0x28 / 255, blue: 0x2A / 255)
    static let hairline = Color(red: 0x89 / 255, green: 0x89 / 255, blue: 0x94 / 255).opacity(0.27)
    /// The left veil over Cinema's picture, where the title is (#090d19 at 97 %).
    static let veil = Color(red: 0x09 / 255, green: 0x0D / 255, blue: 0x19 / 255)

    // MARK: Layout

    /// The side margin: 5 % of the width, never less than 24 pt (the prototype's `padding: … 5%`).
    static func margin(for width: CGFloat) -> CGFloat { max(24, (width * 0.05).rounded()) }

    /// Cinema's title: 7 % of the width between 50 and 115 pt (`clamp(50px, 7vw, 115px)`).
    static func heroTitleSize(for width: CGFloat) -> CGFloat { min(115, max(50, width * 0.07)) }

    /// Columns of Cinema's recent row: six at the design width, fewer in a narrow window, more on a wide display.
    static func shelfColumns(for width: CGFloat) -> Int { max(3, min(9, Int((width - 2 * margin(for: width) + 18) / 196))) }

    /// Columns of the Gallery: three at the design width; the compact density fits more.
    static func galleryColumns(for width: CGFloat, compact: Bool) -> Int {
        let tile: CGFloat = compact ? 240 : 340
        return max(2, min(8, Int((width - 2 * margin(for: width) + 24) / (tile + 24))))
    }

    static let shelfSpacing: CGFloat = 18
    static let gallerySpacing: CGFloat = 24
    /// Picture proportions: Cinema's row 1.55 : 1, the Gallery 2.1 : 1.
    static let shelfAspect: CGFloat = 1.55
    static let galleryAspect: CGFloat = 2.1
    static let topBarHeight: CGFloat = 56
}

// MARK: Buttons

/// The one primary action: a white pill (Cinema) or a light-yellow one (Gallery).
struct PrimaryPillStyle: ButtonStyle {
    var fill: Color = .white
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(StudioStyle.primaryLabel)
            .padding(.horizontal, 26)
            .frame(minHeight: 46)
            .background(Capsule().fill(fill.opacity(configuration.isPressed ? 0.82 : 1)))
            .overlay(Capsule().strokeBorder(.black.opacity(contrast == .increased ? 0.6 : 0), lineWidth: 1.5))
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
    }
}

/// Details, and the other secondary actions: a translucent grey pill.
struct SecondaryPillStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .padding(.horizontal, 20)
            .frame(minHeight: 46)
            .background(Capsule().fill(StudioStyle.secondaryFill.opacity(configuration.isPressed ? 1.6 : contrast == .increased ? 1.8 : 1)))
            .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.5 : 0), lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
    }
}

/// The top bar's buttons: Cinema, Gallery, Search, Activity. `isOn` draws the current view as a white chip.
struct BarButtonStyle: ButtonStyle {
    var isOn = false
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(isOn ? StudioStyle.primaryLabel : Color.primary)
            .padding(.horizontal, 15)
            .frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isOn ? Color.white : StudioStyle.barFill.opacity(configuration.isPressed ? 2 : contrast == .increased ? 2.2 : 1)))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

extension View {
    /// The ring keyboard focus draws on bar buttons and pills (`:focus-visible` in the prototype).
    func studioFocusRing(_ focused: Bool, cornerRadius: CGFloat = 12) -> some View {
        overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(StudioStyle.focusRing, lineWidth: 3)
            .padding(-4)
            .opacity(focused ? 1 : 0))
    }
}
