import Foundation
import Observation

/// What the library pages show and in which order. Kept between launches, so the collection looks as the person left it.
struct GalleryOptions: Codable, Equatable, Sendable {
    enum Generation: String, Codable, CaseIterable, Identifiable, Sendable {
        case all, switch1, switch2
        var id: String { rawValue }
    }

    enum Status: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Every game.
        case all
        /// Playable now at the chosen destination.
        case ready
        /// Needs a build first.
        case needsBuild
        /// Building or waiting in the queue.
        case inProgress
        /// Something to resolve first (keys, a disk, an archive), or not possible at this destination.
        case attention
        var id: String { rawValue }
    }

    enum Sort: String, Codable, CaseIterable, Identifiable, Sendable {
        case title, recentlyPlayed, size
        var id: String { rawValue }
    }

    var generation: Generation = .all
    var status: Status = .all
    /// Only games this destination can run (Switch 2 games are left out on iPhone and iPad).
    var compatibleOnly = false
    var favoritesOnly = false
    var sort: Sort = .title

    var isFiltering: Bool { generation != .all || status != .all || compatibleOnly || favoritesOnly }

    mutating func resetFilters() {
        generation = .all
        status = .all
        compatibleOnly = false
        favoritesOnly = false
    }
}

/// The window's selection and view choices, apart from any view and any theme: which game, where in the window, which destination,
/// how the library filters and sorts, the favorites. A theme change keeps all of it. Games are referred to by their stable ID (`Game.id`: the title ID, or the folder of an
/// archive), never by their position, so a rescan or a filter keeps the selection.
@MainActor
@Observable
final class StudioSelection {
    /// No dot in a key: `@AppStorage` observes a key by key-value observing, which reads a dot as a key path and redraws at every change of
    /// anything (memory note on dotted keys). The dotted names of earlier versions move to these once (`migrate`).
    enum Keys {
        static let selectedGame = "studioSelectedGame"
        static let destination = "studioDestination"
        static let gallery = "studioGallery"
        static let favorites = "studioFavorites"
        static let hiddenGames = "studioHiddenGames"
        static let engineChoice = "studioEngineChoice"

        /// The names before 2.0.0, with their place now.
        static let renamed = [("studio.selectedGame", selectedGame), ("studio.destination", destination), ("studio.gallery", gallery),
                              ("studio.favorites", favorites), ("studio.hiddenGames", hiddenGames), ("studio.engineChoice", engineChoice)]

        /// Moves what an earlier version kept under a dotted name to its new key, once: a value already under the new key wins.
        static func migrate(_ defaults: UserDefaults) {
            for (old, new) in renamed {
                guard let value = defaults.object(forKey: old) else { continue }
                if defaults.object(forKey: new) == nil { defaults.set(value, forKey: new) }
                defaults.removeObject(forKey: old)
            }
        }
    }

    /// Where the person is: Home at every launch, then wherever the theme's navigation leads. Not kept between launches.
    var route: StudioRoute = .home {
        didSet { if route == .settings, oldValue != .settings { routeBeforeSettings = oldValue } }
    }
    /// The place Settings was opened from: Back (Esc, B) returns there.
    private(set) var routeBeforeSettings: StudioRoute = .home
    /// The pane Settings shows, kept between launches (Settings opens where the person left it).
    var settingsPane: PreferencesPane {
        didSet { if settingsPane != oldValue { defaults.set(settingsPane.rawValue, forKey: PreferencesPane.key) } }
    }
    var selectedID: Game.ID? {
        didSet { if selectedID != oldValue { defaults.set(selectedID, forKey: Keys.selectedGame) } }
    }
    var destination: Destination {
        didSet { if destination != oldValue { defaults.set(destination.rawValue, forKey: Keys.destination) } }
    }
    var gallery: GalleryOptions {
        didSet { if gallery != oldValue, let data = try? JSONEncoder().encode(gallery) { defaults.set(data, forKey: Keys.gallery) } }
    }
    private(set) var favorites: Set<Game.ID>
    /// Games hidden from the library by their entry (`Game.id`, the folder): one copy of a game can be hidden and the other kept.
    /// Their files stay where they are.
    private(set) var hiddenGames: Set<String>
    /// The engine chosen per game (by its stable key) for the Mac, and under `<key>#ios` for iPhone and iPad; a game not listed is Automatic
    /// (EngineResolver: the recommended engine).
    private(set) var engineChoice: [String: String]
    /// The search field's text (⌘K); not kept between launches.
    var query = ""

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        Keys.migrate(defaults)
        selectedID = defaults.string(forKey: Keys.selectedGame)
        destination = defaults.string(forKey: Keys.destination).flatMap(Destination.init(rawValue:)) ?? .mac
        gallery = defaults.data(forKey: Keys.gallery).flatMap { try? JSONDecoder().decode(GalleryOptions.self, from: $0) } ?? GalleryOptions()
        favorites = Set(defaults.stringArray(forKey: Keys.favorites) ?? [])
        hiddenGames = Set(defaults.stringArray(forKey: Keys.hiddenGames) ?? [])
        engineChoice = defaults.dictionary(forKey: Keys.engineChoice) as? [String: String] ?? [:]
        settingsPane = defaults.string(forKey: PreferencesPane.key).flatMap(PreferencesPane.init(rawValue:)) ?? .general
    }

    /// Back from Settings to the place it was opened from.
    func leaveSettings() {
        route = routeBeforeSettings == .settings ? .home : routeBeforeSettings
    }

    func chosenEngine(for game: Game, at destination: Destination = .mac) -> String? { engineChoice[Self.engineKey(game, destination)] }

    /// nil or EngineResolver.automatic: back to Automatic. iPhone and iPad share one choice (one IPA for both).
    func setEngine(_ id: String?, for game: Game, at destination: Destination = .mac) {
        let key = Self.engineKey(game, destination)
        if let id, id != EngineResolver.automatic { engineChoice[key] = id } else { engineChoice[key] = nil }
        defaults.set(engineChoice, forKey: Keys.engineChoice)
    }

    private static func engineKey(_ game: Game, _ destination: Destination) -> String {
        destination == .mac ? PlayLog.key(for: game) : PlayLog.key(for: game) + "#ios"
    }

    func isHidden(_ game: Game) -> Bool { hiddenGames.contains(game.id) }

    func setHidden(_ hidden: Bool, _ game: Game) {
        if hidden { hiddenGames.insert(game.id) } else { hiddenGames.remove(game.id) }
        defaults.set(hiddenGames.sorted(), forKey: Keys.hiddenGames)
        if hidden, selectedID == game.id { selectedID = nil }
    }

    /// Shows every hidden game again (Settings › Library).
    func showAllHidden() {
        hiddenGames.removeAll()
        defaults.set([String](), forKey: Keys.hiddenGames)
    }

    func isFavorite(_ id: Game.ID) -> Bool { favorites.contains(id) }

    func toggleFavorite(_ id: Game.ID) {
        if favorites.remove(id) == nil { favorites.insert(id) }
        defaults.set(favorites.sorted(), forKey: Keys.favorites)
    }

    /// The game to show: the saved selection while it is in the library; else the game played last; else the first by title.
    /// Deterministic for the same library and play history, so a launch never lands on a random game.
    static func resolve(selected: Game.ID?, in games: [Game], lastPlayed: (Game) -> Date?) -> Game.ID? {
        if let selected, games.contains(where: { $0.id == selected }) { return selected }
        var latest: (id: Game.ID, date: Date)?
        for game in games {
            guard let date = lastPlayed(game) else { continue }
            if let current = latest, current.date > date || (current.date == date && current.id < game.id) { continue }
            latest = (game.id, date)
        }
        if let latest { return latest.id }
        return games.sorted(by: Self.titleOrder).first?.id
    }

    /// Titles as a person reads them (case and accents ignored, numbers in order); the ID settles two games with one name.
    nonisolated static func titleOrder(_ a: Game, _ b: Game) -> Bool {
        switch a.name.localizedStandardCompare(b.name) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: a.id < b.id
        }
    }

    /// Makes the selection valid for this library (after a scan, a removal, a filter).
    func settle(in games: [Game], lastPlayed: (Game) -> Date?) {
        let resolved = Self.resolve(selected: selectedID, in: games, lastPlayed: lastPlayed)
        if resolved != selectedID { selectedID = resolved }
    }
}
