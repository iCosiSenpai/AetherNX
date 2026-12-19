import Foundation
import SwiftUI

/// The four structures the main window can take. Each is a whole way of reaching the same library and the same services: its own
/// navigation, its own Home and its own way of showing the library, drawn from the owner's approved boards (Apple Premium, Next-Gen
/// Console, Luxury Gaming, Neo Japanese). The raw values are stable IDs kept in the defaults; the names are the boards' own.
enum StudioTheme: String, CaseIterable, Identifiable, Sendable {
    case applePremium, nextGenConsole, luxuryGaming, neoJapanese

    /// The defaults key of the choice. Absent: no choice made yet (a new person, or an update from a version without themes). No dot in it:
    /// `@AppStorage` observes its key with key-value observing, which reads a dot as a key path and then reports a change on every update.
    static let key = "studioTheme"
    /// What the window takes while no choice is made.
    static let proposed: StudioTheme = .applePremium

    var id: String { rawValue }

    /// The board's name, as the owner named it: a proper name, the same in every language.
    var displayName: String {
        switch self {
        case .applePremium: "Apple Premium"
        case .nextGenConsole: "Next-Gen Console"
        case .luxuryGaming: "Luxury Gaming"
        case .neoJapanese: "Neo Japanese"
        }
    }

    /// What the structure is, for the Appearance pane and VoiceOver.
    var summary: LocalizedStringKey {
        switch self {
        case .applePremium: "A sidebar, a banner and your recent games"
        case .nextGenConsole: "Full-window artwork, made for a controller"
        case .luxuryGaming: "Your library as a list, beside the game's card"
        case .neoJapanese: "An editorial page with the featured game"
        }
    }

    /// The boards are drawn light (Apple Premium, Neo Japanese) or dark (Next-Gen Console, Luxury Gaming); the system's sheets and
    /// controls follow.
    var colorScheme: ColorScheme {
        switch self {
        case .applePremium, .neoJapanese: .light
        case .nextGenConsole, .luxuryGaming: .dark
        }
    }

    /// View › Theme: ⌃⌘1 to ⌃⌘4, which no text field and no other command of the app uses.
    var shortcut: KeyEquivalent {
        switch self {
        case .applePremium: "1"
        case .nextGenConsole: "2"
        case .luxuryGaming: "3"
        case .neoJapanese: "4"
        }
    }

    /// What the defaults hold: a theme, nothing, or a value this version does not know (written by a later version). An unknown value is
    /// left where it is, so going back to that version finds it; this version shows the proposed theme until the person chooses.
    enum Stored: Equatable {
        case chosen(StudioTheme)
        case none
        case unknown(String)

        var effective: StudioTheme {
            if case .chosen(let theme) = self { return theme }
            return StudioTheme.proposed
        }
    }

    static func stored(in defaults: UserDefaults = .standard) -> Stored {
        guard let raw = defaults.string(forKey: key) else { return .none }
        return StudioTheme(rawValue: raw).map(Stored.chosen) ?? .unknown(raw)
    }

    /// The theme the window shows from a raw stored value (nil: none stored), as `@AppStorage` reads it.
    static func effective(_ raw: String?) -> StudioTheme { raw.flatMap(StudioTheme.init(rawValue:)) ?? proposed }

    static func choose(_ theme: StudioTheme, in defaults: UserDefaults = .standard) {
        defaults.set(theme.rawValue, forKey: key)
    }
}

/// Where the person is in the window, the same in every theme; each theme decides how it shows it (a sidebar row, a tab, the list's
/// filter, a section). A theme change keeps it, with the selection, the search and the filters.
enum StudioRoute: String, CaseIterable, Identifiable, Sendable {
    /// The theme's Home: the featured game and the recent ones.
    case home
    /// The whole library, with the search, the filters and the order.
    case library
    case favorites
    /// The games played, the latest first.
    case recents
    /// Jobs running and waiting, with their progress.
    case activity
    /// iPhone and iPad: where games install.
    case devices
    /// The engines this Mac can build with.
    case engines
    /// Settings (⌘,): the panes of `PreferencesPane`, drawn by the theme as a page of the window.
    case settings

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .home: "Home"
        case .library: "Library"
        case .favorites: "Favorites"
        case .recents: "Recents"
        case .activity: "Activity"
        case .devices: "Devices"
        case .engines: "Engines"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .library: "square.grid.2x2"
        case .favorites: "heart"
        case .recents: "clock"
        case .activity: "waveform.path.ecg"
        case .devices: "iphone"
        case .engines: "cube"
        case .settings: "gearshape"
        }
    }

    /// ⌘1 to ⌘4 in the View menu: Home, Library, Favorites, Recents.
    var menuNumber: Int { (StudioRoute.allCases.firstIndex(of: self) ?? 0) + 1 }

    /// The routes that show games (the others show a service's page).
    var showsGames: Bool { [.home, .library, .favorites, .recents].contains(self) }
}
