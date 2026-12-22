import Foundation

/// A row of the person's panel that does something, in the panel's order: the arrow keys and a controller move along these.
enum ProfileItem: Hashable {
    case game(Game.ID)
    case statistics, captures, saves, online, companion
    case place(StudioRoute)
    case addGames

    /// The places the panel leads to: the ones a theme's bar may have no room for, and Settings.
    static let places: [StudioRoute] = [.library, .recents, .activity, .devices, .engines, .settings]
}

/// What the person's panel says, read from the play log and the services as they are now.
struct ProfileFacts: Equatable {
    var seconds: Double
    var gamesPlayed: Int
    var sessions: Int

    init(_ records: [String: PlayRecord]) {
        seconds = records.values.reduce(0) { $0 + $1.seconds }
        gamesPlayed = records.values.filter { $0.sessions > 0 || $0.seconds > 0 }.count
        sessions = records.values.reduce(0) { $0 + $1.sessions }
    }

    /// "12 h 40 min", "0 min": the time played with every game.
    var time: String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2, zeroValueUnits: .show(length: 1)))
    }
}

extension StudioPresentation {
    /// The games played last, at most three.
    var lastPlayed: [Game] {
        LibraryQuery.visible(model.games, hidden: selection.hiddenGames)
            .compactMap { game in model.playLog.record(for: game)?.lastPlayed.map { (game, $0) } }
            .sorted { $0.1 > $1.1 }
            .prefix(3).map(\.0)
    }

    var profileItems: [ProfileItem] { lastPlayed.map { .game($0.id) } + [.saves, .online, .companion, .statistics, .captures] + ProfileItem.places.map { .place($0) } + [.addGames] }

    /// How many of the library's games have something to play or install at a destination now.
    func readyCount(at destination: Destination) -> (ready: Int, all: Int) {
        let games = LibraryQuery.visible(model.games, hidden: selection.hiddenGames)
        let ready = games.filter { game in
            switch GameAction.derive(for: game, at: destination, context: context(for: game, at: destination)) {
            case .play, .playing, .exportIPA: true
            default: false
            }
        }
        return (ready.count, games.count)
    }

    // MARK: The panels' rows

    /// Up and down along the open panel's rows.
    func movePopover(_ step: Int) {
        switch popover {
        case .destination:
            let all = Destination.allCases
            let index = all.firstIndex(of: destinationHighlight ?? selection.destination) ?? 0
            destinationHighlight = destinationHighlight == nil ? all[index] : all[min(max(index + step, 0), all.count - 1)]
        case .profile:
            let items = profileItems
            guard let current = profileHighlight, let index = items.firstIndex(of: current) else { profileHighlight = items.first; return }
            profileHighlight = items[min(max(index + step, 0), items.count - 1)]
        case nil: break
        }
    }

    /// Return or A: the row the keys are on.
    func choosePopover() {
        switch popover {
        case .destination:
            if let destinationHighlight { selection.destination = destinationHighlight }
            popover = nil
        case .profile:
            if let profileHighlight { activate(profileHighlight) }
        case nil: break
        }
    }

    /// A row of the person's panel: a game does what its button does, the services open their page of Settings, a place is shown.
    func activate(_ item: ProfileItem) {
        popover = nil
        switch item {
        case .game(let id):
            guard let game = model.games.first(where: { $0.id == id }) else { return }
            selection.selectedID = id
            perform(action(for: game), for: game)
        case .statistics: open(.statistics)   // the play statistics of the whole library (PlayStatsView)
        case .captures: open(.captures)       // the captures of every game
        case .saves: openSettings(.saves)
        case .online: openSettings(.online)
        case .companion: openSettings(.companion)
        case .place(.settings): openSettings()
        case .place(let route): selection.route = route
        case .addGames: model.chooseLibraryFolder(selectsGames: true)
        }
    }
}
