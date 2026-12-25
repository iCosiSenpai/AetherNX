import SwiftUI

// The look on screen (docs/companion.md, The look): each of the four looks as Studio draws it (the values are Studio's StudioPalette.of, copied,
// not its code: the companion is its own app), the motion each plays, and the store the person's preferences feed. The structures of the
// screens are in LibraryView.swift, GameView.swift, MacView.swift, WelcomeView.swift and SettingsView.swift.

extension Color {
    /// A colour from its RGB value, written as Studio's palette writes it.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// A look's colours, type and shapes. Each value is the one Studio's palette gives the same look; a colour that reads as text is at least 4.5:1
/// on the ground it sits on, and the state colours are at least 3:1 (a symbol always goes with them).
struct Palette {
    let theme: CompanionTheme
    /// Behind a page.
    var window: Color
    /// A row, a card.
    var surface: Color
    var surfaceStroke: Color
    var separator: Color
    var ink: Color
    var secondary: Color
    /// Links, the switches, the selected place of a list, the focus of a control that has none of its own.
    var accent: Color
    /// The main button: its ground and its words.
    var primaryFill: Color
    var primaryInk: Color
    /// The plain button: its ground, its line and its words.
    var control: Color
    var controlStroke: Color
    var controlInk: Color
    /// The selected row of a list: its ground and its words.
    var selection: Color
    var selectionInk: Color
    var ok: Color
    var warning: Color
    var problem: Color
    var focus: Color
    /// The corners of a surface and of a button (a pill is 999).
    var radius: CGFloat
    var controlRadius: CGFloat
    var titleFont: Font
    var headingFont: Font
    var headingCase: Text.Case?
    var headingTracking: CGFloat
    var headingInk: Color
    /// The one appearance the look has: Apple Premium and Neo Japanese are light, Next-Gen Console and Luxury Gaming dark, as in Studio.
    var colorScheme: ColorScheme

    /// The ground of a list's row: the surface, opaque where a picture may be behind the list.
    var row: Color { theme == .nextGenConsole ? Color(hex: 0x0F2331) : surface }

    static func of(_ theme: CompanionTheme) -> Palette {
        switch theme {
        case .applePremium:
            Palette(theme: theme, window: Color(hex: 0xFBFBFD), surface: .white, surfaceStroke: .black.opacity(0.07), separator: .black.opacity(0.08),
                    ink: Color(hex: 0x18191C), secondary: Color(hex: 0x5B5F69), accent: Color(hex: 0x0867DB),
                    primaryFill: Color(hex: 0x0867DB), primaryInk: .white, control: Color(hex: 0xEDEDF1), controlStroke: .clear,
                    controlInk: Color(hex: 0x18191C), selection: Color(hex: 0x0867DB, opacity: 0.11), selectionInk: Color(hex: 0x0867DB),
                    ok: Color(hex: 0x1D7F3A), warning: Color(hex: 0xA8570A), problem: Color(hex: 0xC0271D), focus: Color(hex: 0x0867DB),
                    radius: 14, controlRadius: 999, titleFont: .title2.weight(.bold), headingFont: .subheadline.weight(.semibold),
                    headingCase: nil, headingTracking: 0, headingInk: Color(hex: 0x5B5F69), colorScheme: .light)
        case .nextGenConsole:
            Palette(theme: theme, window: Color(hex: 0x06131D), surface: Color(hex: 0x0A1924, opacity: 0.92), surfaceStroke: .white.opacity(0.12),
                    separator: .white.opacity(0.1), ink: .white, secondary: .white.opacity(0.72), accent: Color(hex: 0x2F7AF0),
                    primaryFill: .white, primaryInk: Color(hex: 0x13171B), control: .white.opacity(Double(0x23) / 255), controlStroke: .clear,
                    controlInk: .white, selection: .white, selectionInk: Color(hex: 0x13171B), ok: Color(hex: 0x62D394), warning: Color(hex: 0xFFB648),
                    problem: Color(hex: 0xFF7468), focus: .white, radius: 20, controlRadius: 999, titleFont: .title2.weight(.bold),
                    headingFont: .caption.weight(.bold), headingCase: .uppercase, headingTracking: 1.6, headingInk: .white.opacity(0.72),
                    colorScheme: .dark)
        case .luxuryGaming:
            Palette(theme: theme, window: Color(hex: 0x141415), surface: Color(hex: 0x19191B), surfaceStroke: .white.opacity(0.09),
                    separator: .white.opacity(0.07), ink: Color(hex: 0xF5EFE5), secondary: Color(hex: 0xB9B8BA), accent: Color(hex: 0xDDBC87),
                    primaryFill: Color(hex: 0xDDBC87), primaryInk: Color(hex: 0x13171B), control: .white.opacity(0.043),
                    controlStroke: .white.opacity(0.133), controlInk: Color(hex: 0xF5EFE5), selection: Color(.sRGB, red: 226 / 255, green: 187 / 255, blue: 129 / 255, opacity: 0.07),
                    selectionInk: Color(hex: 0xDDBC87), ok: Color(hex: 0x8CCB98), warning: Color(hex: 0xE9B871), problem: Color(hex: 0xE5695B),
                    focus: Color(hex: 0xDDBC87), radius: 9, controlRadius: 9, titleFont: .custom("Georgia", size: 30, relativeTo: .title),
                    headingFont: .caption.weight(.semibold), headingCase: .uppercase, headingTracking: 2, headingInk: Color(hex: 0xDDBC87), colorScheme: .dark)
        case .neoJapanese:
            Palette(theme: theme, window: Color(hex: 0xF4F1E9), surface: Color(hex: 0xFBF9F3), surfaceStroke: Color(hex: 0xABA9A4),
                    separator: Color(hex: 0xABA9A4, opacity: 0.55), ink: Color(hex: 0x1D2121), secondary: Color(hex: 0x6B6A66), accent: Color(hex: 0xCF2E1E),
                    primaryFill: Color(hex: 0x1D2121), primaryInk: Color(hex: 0xFBF9F3), control: .clear, controlStroke: Color(hex: 0xABA9A4),
                    controlInk: Color(hex: 0x1D2121), selection: Color(hex: 0xE6E1D4), selectionInk: Color(hex: 0xCF2E1E), ok: Color(hex: 0x2C7348),
                    warning: Color(hex: 0x9A5200), problem: Color(hex: 0xB3261E), focus: Color(hex: 0xD63221), radius: 4, controlRadius: 4,
                    titleFont: .title2.weight(.bold), headingFont: .caption.monospaced().weight(.bold), headingCase: .uppercase, headingTracking: 2,
                    headingInk: Color(hex: 0xCF2E1E), colorScheme: .light)
        }
    }
}

/// How the look's changes play: the curve of each kind of change, and how a page opens. The level is the person's motion setting with Reduce
/// Motion applied (Appearance.resolved): `full` as drawn, `reduced` a cross-fade with nothing that travels or springs, `off` nothing of the app's own.
struct Motion: Equatable {
    /// `arrive` is a part of a page coming in, or the introduction's wheel going to a page: slower than a page's own change, in the look's character.
    enum Kind { case press, select, page, arrive }

    var level: MotionLevel
    var theme: CompanionTheme

    /// The animation of a change of this kind; nil where nothing animates. Nothing here repeats: an animation runs only when its value changes.
    func animation(_ kind: Kind) -> Animation? {
        switch level {
        case .off: nil
        case .reduced: .easeInOut(duration: kind == .press ? 0.12 : kind == .arrive ? 0.25 : 0.18)
        case .full:
            switch theme {
            case .applePremium: .timingCurve(0.2, 0.85, 0.3, 1, duration: seconds(kind, 0.15, 0.25, 0.3, 0.55))
            case .nextGenConsole: .timingCurve(0.3, 1.22, 0.55, 1, duration: seconds(kind, 0.12, 0.28, 0.32, 0.5))
            case .luxuryGaming: .timingCurve(0.22, 1, 0.36, 1, duration: seconds(kind, 0.2, 0.35, 0.45, 0.8))
            case .neoJapanese: .easeOut(duration: seconds(kind, 0.15, 0.22, 0.28, 0.45))
            }
        }
    }

    private func seconds(_ kind: Kind, _ press: Double, _ select: Double, _ page: Double, _ arrive: Double) -> Double {
        switch kind {
        case .press: press
        case .select: select
        case .page: page
        case .arrive: arrive
        }
    }

    /// How a part of a page comes in: a fade and a short rise in full motion, a fade when reduced, nothing when off.
    var appear: AnyTransition {
        switch level {
        case .full: .opacity.combined(with: .offset(y: 8))
        case .reduced: .opacity
        case .off: .identity
        }
    }
}

extension EnvironmentValues {
    /// The look on screen: its colours, type and shapes (the window's root sets it, and each sheet gets it again).
    @Entry var palette = Palette.of(.applePremium)
    @Entry var motion = Motion(level: .full, theme: .applePremium)
    /// The page this part is on has come in (`arrives`).
    @Entry var pageArrived = true
    /// The namespace the covers and the pages share for the zoom (RootView makes it).
    @Entry var zoomSpace: Namespace.ID? = nil
}

/// The person's look preferences, read from and written to the defaults (keys without a dot: Appearance.swift), and the look the Mac last said
/// it shows. What is on screen is `effective(paired:)`.
@MainActor
@Observable
final class LookStore {
    private(set) var chosen: CompanionTheme
    private(set) var motion: MotionLevel
    private(set) var followsMac: Bool
    private(set) var macTheme: CompanionTheme?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        chosen = Appearance.chosen(in: defaults)
        motion = Appearance.motion(in: defaults)
        followsMac = Appearance.followsMac(in: defaults)
        macTheme = Appearance.macTheme(in: defaults)
    }

    func choose(_ theme: CompanionTheme) {
        chosen = theme
        followsMac = false
        Appearance.choose(theme, in: defaults)
    }

    func setMotion(_ level: MotionLevel) {
        motion = level
        defaults.set(level.rawValue, forKey: Appearance.motionKey)
    }

    func setFollowsMac(_ on: Bool) {
        followsMac = on
        defaults.set(on, forKey: Appearance.followKey)
    }

    /// A hello of the Mac: the look it shows, or nil for one that shows none the phone knows.
    func noteMacTheme(_ theme: CompanionTheme?) {
        macTheme = theme
        Appearance.storeMacTheme(theme, in: defaults)
    }

    /// The look on screen: the Mac's while the phone follows it and is paired with one (Appearance.effective).
    func effective(paired: Bool) -> CompanionTheme {
        Appearance.effective(chosen: chosen, follows: followsMac, paired: paired, macTheme: macTheme)
    }
}
