import Foundation

// The look of the companion (docs/companion.md, The look): the four structures of AetherNX Studio's themes, the motion level, and the Mac's
// theme the phone follows over the link. Pure logic, compiled for the Mac too (companion/tests): the views read it, nothing here draws.

/// The four looks, as Studio names them. The raw values are Studio's own (StudioTheme), so the `theme` line of the link names one of them.
enum CompanionTheme: String, CaseIterable, Identifiable, Sendable {
    case applePremium, nextGenConsole, luxuryGaming, neoJapanese

    var id: String { rawValue }

    /// A proper name, the same in every language.
    var name: String {
        switch self {
        case .applePremium: "Apple Premium"
        case .nextGenConsole: "Next-Gen Console"
        case .luxuryGaming: "Luxury Gaming"
        case .neoJapanese: "Neo Japanese"
        }
    }
}

/// The motion the phone plays: `full` as drawn, `reduced` crossfades only, `off` plays no animation of the app's own.
enum MotionLevel: String, CaseIterable, Identifiable, Sendable {
    case full, reduced, off

    var id: String { rawValue }
}

/// The preferences of the look, and what is on screen from them. The defaults keys have no dot in them (a dotted key observed by `@AppStorage`
/// redraws at full CPU): the look the person chose, the motion, whether the phone follows the Mac's look, and the look the Mac last said it shows.
enum Appearance {
    static let themeKey = "companionTheme"
    static let motionKey = "companionMotion"
    static let followKey = "companionFollowMac"
    static let macThemeKey = "companionMacTheme"
    /// What a phone that has made no choice shows: Studio's own proposed look, so a new person sees the Mac's first.
    static let proposed: CompanionTheme = .applePremium

    /// The look the person chose; the proposed one while none is chosen or the stored value is not one of the four.
    static func chosen(in defaults: UserDefaults = .standard) -> CompanionTheme {
        defaults.string(forKey: themeKey).flatMap(CompanionTheme.init(rawValue:)) ?? proposed
    }

    /// The person picks a look: it shows at once, so the phone stops following the Mac's (else the pick would be stored and never seen).
    static func choose(_ theme: CompanionTheme, in defaults: UserDefaults = .standard) {
        defaults.set(theme.rawValue, forKey: themeKey)
        defaults.set(false, forKey: followKey)
    }

    static func motion(in defaults: UserDefaults = .standard) -> MotionLevel {
        defaults.string(forKey: motionKey).flatMap(MotionLevel.init(rawValue:)) ?? .full
    }

    static func followsMac(in defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: followKey) }

    /// The look the last Mac that said hello shows; nil for a Mac that says nothing of its look (an older Studio) or none yet.
    static func macTheme(in defaults: UserDefaults = .standard) -> CompanionTheme? {
        defaults.string(forKey: macThemeKey).flatMap(CompanionTheme.init(rawValue:))
    }

    /// Keeps the Mac's look of the last hello: a Mac that sends none leaves the phone with its own choice, so the stored one goes.
    static func storeMacTheme(_ theme: CompanionTheme?, in defaults: UserDefaults = .standard) {
        if let theme {
            defaults.set(theme.rawValue, forKey: macThemeKey)
        } else {
            defaults.removeObject(forKey: macThemeKey)
        }
    }

    /// The look on screen: the Mac's while the phone follows it and is paired with a Mac, else the chosen one. A Mac that says no look
    /// (`macTheme` nil) leaves the choice in place.
    static func effective(chosen: CompanionTheme, follows: Bool, paired: Bool, macTheme: CompanionTheme?) -> CompanionTheme {
        follows && paired ? (macTheme ?? chosen) : chosen
    }

    /// Reduce Motion in iOS makes `full` into `reduced`; `off` stays off, and `reduced` stays as it is.
    static func resolved(_ level: MotionLevel, reduceMotion: Bool) -> MotionLevel {
        level == .full && reduceMotion ? .reduced : level
    }
}
