import SwiftUI

/// A theme's colours, type and materials for what every theme shares: the Settings page, the sheets, the notes and the system controls
/// inside its pages (switches, links and prominent buttons take `accent`). Each theme's own pieces keep their own names (`ApplePremium`,
/// `ConsoleStyle`, `Luxury`, `NeoPalette`); this is the same choice said once, so a shared view looks like the theme it is in.
/// The window's root puts the palette of the theme on screen in the environment, and each sheet gets it again.
struct StudioPalette {
    let theme: StudioTheme
    /// Behind a page or a sheet.
    var window: Color
    /// A group of rows, a card.
    var surface: Color
    /// The line around a surface, when the theme draws one.
    var surfaceStroke: Color
    /// Between two rows of a surface.
    var separator: Color
    var ink: Color
    /// Second lines, footers, labels of values. At least 4.5:1 on `surface`.
    var secondary: Color
    /// Switches, links, the selected place of a list, prominent buttons.
    var accent: Color
    /// Words over `accent`.
    var onAccent: Color
    /// Behind the selected row of a list of places (Settings' panes, Details' sections).
    var selection: Color
    /// The selected row's words.
    var selectionInk: Color
    /// A plain button's ground, its line, and its words.
    var control: Color
    var controlStroke: Color
    var controlInk: Color
    var radius: CGFloat
    var controlRadius: CGFloat
    /// State colours, at least 3:1 on `surface` (a symbol always goes with them, never the colour alone).
    var ok: Color
    var warning: Color
    var problem: Color
    /// The keyboard's and a controller's focus.
    var focus: Color
    /// A page's title, a section's heading, and the body text of shared pages.
    var titleFont: Font
    var headingFont: Font
    var headingCase: Text.Case?
    var headingTracking: CGFloat
    var headingInk: Color
    var bodyFont: Font

    var colorScheme: ColorScheme { theme.colorScheme }

    static func of(_ theme: StudioTheme) -> StudioPalette {
        switch theme {
        case .applePremium:
            StudioPalette(theme: theme, window: ApplePremium.window, surface: .white, surfaceStroke: Color.black.opacity(0.07),
                          separator: Color.black.opacity(0.08), ink: ApplePremium.ink, secondary: Color(hex: 0x5B5F69),
                          accent: ApplePremium.blue, onAccent: .white, selection: ApplePremium.blue.opacity(0.11), selectionInk: ApplePremium.blue,
                          control: ApplePremium.searchField, controlStroke: .clear, controlInk: ApplePremium.ink,
                          radius: 14, controlRadius: 999,
                          ok: Color(hex: 0x1D7F3A), warning: Color(hex: 0xA8570A), problem: Color(hex: 0xC0271D), focus: ApplePremium.blue,
                          titleFont: .system(.title2, weight: .bold), headingFont: .system(.subheadline, weight: .semibold),
                          headingCase: nil, headingTracking: 0, headingInk: Color(hex: 0x5B5F69), bodyFont: .body)
        case .nextGenConsole:
            StudioPalette(theme: theme, window: ConsoleStyle.background, surface: ConsoleStyle.panel.opacity(0.92), surfaceStroke: Color.white.opacity(0.12),
                          separator: Color.white.opacity(0.1), ink: .white, secondary: Color.white.opacity(0.72),
                          accent: ConsoleStyle.accent, onAccent: .white, selection: Color.white, selectionInk: ConsoleStyle.ink,
                          control: ConsoleStyle.translucent, controlStroke: .clear, controlInk: .white,
                          radius: 20, controlRadius: 999,
                          ok: Color(hex: 0x62D394), warning: Color(hex: 0xFFB648), problem: Color(hex: 0xFF7468), focus: .white,
                          titleFont: .system(.title2, weight: .bold), headingFont: .system(.caption, weight: .bold),
                          headingCase: .uppercase, headingTracking: 1.6, headingInk: Color.white.opacity(0.72), bodyFont: .body)
        case .luxuryGaming:
            StudioPalette(theme: theme, window: Luxury.ground, surface: Luxury.listGround, surfaceStroke: Color.white.opacity(0.09),
                          separator: Color.white.opacity(0.07), ink: Luxury.ivory, secondary: Luxury.footerText,
                          accent: Luxury.gold, onAccent: Luxury.onGold, selection: Luxury.selectedRow, selectionInk: Luxury.gold,
                          control: Color.white.opacity(0.043), controlStroke: Color.white.opacity(0.133), controlInk: Luxury.ivory,
                          radius: 9, controlRadius: 9,
                          ok: Color(hex: 0x8CCB98), warning: Color(hex: 0xE9B871), problem: Luxury.warning, focus: Luxury.gold,
                          titleFont: .custom("Georgia", size: 30, relativeTo: .title), headingFont: .system(.caption, weight: .semibold),
                          headingCase: .uppercase, headingTracking: 2, headingInk: Luxury.gold, bodyFont: .body)
        case .neoJapanese:
            StudioPalette(theme: theme, window: NeoPalette.paper, surface: Color(hex: 0xFBF9F3), surfaceStroke: NeoPalette.border,
                          separator: NeoPalette.border.opacity(0.55), ink: NeoPalette.ink, secondary: NeoPalette.muted,
                          accent: NeoPalette.vermilionText, onAccent: .white, selection: NeoPalette.paperDeep, selectionInk: NeoPalette.vermilionText,
                          control: .clear, controlStroke: NeoPalette.border, controlInk: NeoPalette.ink,
                          radius: 4, controlRadius: 4,
                          ok: Color(hex: 0x2C7348), warning: Color(hex: 0x9A5200), problem: Color(hex: 0xB3261E), focus: NeoPalette.vermilion,
                          titleFont: .system(.title2, weight: .bold), headingFont: .system(.caption, design: .monospaced, weight: .bold),
                          headingCase: .uppercase, headingTracking: 2, headingInk: NeoPalette.vermilionText, bodyFont: .body)
        }
    }
}

extension EnvironmentValues {
    /// The palette of the theme on screen (the window's root sets it, and each sheet).
    @Entry var studioPalette = StudioPalette.of(.applePremium)
}

extension View {
    /// The theme's palette for the shared views under this one, its accent on the system's controls and its light or dark scheme.
    func studioPalette(_ palette: StudioPalette) -> some View {
        environment(\.studioPalette, palette)
            .tint(palette.accent)
            .preferredColorScheme(palette.colorScheme)
    }

    /// A sheet in the theme's clothes: the palette, the theme's ground behind it, its ink.
    func studioSheet(_ palette: StudioPalette) -> some View {
        studioPalette(palette)
            .foregroundStyle(palette.ink)
            .presentationBackground(palette.window)
    }
}

/// A colour of the palette in the environment, usable where a view has no palette of its own: `.foregroundStyle(.paletteWarning)` takes
/// the warning colour of the theme on screen (in a sheet too, which gets the palette again).
struct PaletteStyle: ShapeStyle {
    enum Role { case ink, secondary, accent, surface, ok, warning, problem }
    let role: Role

    func resolve(in environment: EnvironmentValues) -> Color {
        let palette = environment.studioPalette
        switch role {
        case .ink: return palette.ink
        case .secondary: return palette.secondary
        case .accent: return palette.accent
        case .surface: return palette.surface
        case .ok: return palette.ok
        case .warning: return palette.warning
        case .problem: return palette.problem
        }
    }
}

extension ShapeStyle where Self == PaletteStyle {
    static var paletteInk: PaletteStyle { PaletteStyle(role: .ink) }
    static var paletteSecondary: PaletteStyle { PaletteStyle(role: .secondary) }
    static var paletteAccent: PaletteStyle { PaletteStyle(role: .accent) }
    static var paletteSurface: PaletteStyle { PaletteStyle(role: .surface) }
    static var paletteOK: PaletteStyle { PaletteStyle(role: .ok) }
    static var paletteWarning: PaletteStyle { PaletteStyle(role: .warning) }
    static var paletteProblem: PaletteStyle { PaletteStyle(role: .problem) }
}
