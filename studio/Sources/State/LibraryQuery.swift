import Foundation

/// The orders and filters the views share, as pure functions over the scanned games: Cinema's recent row and the Gallery's
/// grid draw these lists, and the arrow keys move along the same lists.
enum LibraryQuery {
    /// The games not hidden from the library (their files stay; Preferences → Library shows them again).
    static func visible(_ games: [Game], hidden: Set<String>) -> [Game] {
        hidden.isEmpty ? games : games.filter { !hidden.contains($0.id) }
    }

    /// Games that share their name with another (two copies, two regions): each gets its folder's name, so the rows can be told
    /// apart; a name that is unique gets nothing.
    static func homonyms(_ games: [Game]) -> [Game.ID: String] {
        var byName: [String: [Game]] = [:]
        for game in games { byName[game.name.lowercased(), default: []].append(game) }
        var labels: [Game.ID: String] = [:]
        for group in byName.values where group.count > 1 {
            for game in group { labels[game.id] = URL(filePath: game.kind == .archives ? game.id : game.folder).lastPathComponent }
        }
        return labels
    }

    /// Cinema's row: the games played, the latest first; then the rest by title. One entry per game, at most `limit`.
    static func recent(_ games: [Game], limit: Int, lastPlayed: (Game) -> Date?) -> [Game] {
        var dated: [(game: Game, date: Date)] = []
        var rest: [Game] = []
        for game in games {
            if let date = lastPlayed(game) { dated.append((game, date)) } else { rest.append(game) }
        }
        dated.sort { a, b in a.date != b.date ? a.date > b.date : a.game.id < b.game.id }
        rest.sort(by: StudioSelection.titleOrder)
        let ordered: [Game] = dated.map { $0.game } + rest
        return Array(ordered.prefix(max(0, limit)))
    }

    /// The Gallery's grid: the search, then the filters, then the order the person chose.
    static func gallery(_ games: [Game], options: GalleryOptions, query: String, favorites: Set<Game.ID>, destination: Destination,
                        action: (Game) -> GameAction, lastPlayed: (Game) -> Date?) -> [Game] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = games.filter { game in
            guard game.matchesSearch(trimmed) else { return false }
            switch options.generation {
            case .all: break
            case .switch1: if game.isSwitch2 { return false }
            case .switch2: if !game.isSwitch2 { return false }
            }
            if options.favoritesOnly, !favorites.contains(game.id) { return false }
            let derived = action(game)
            if options.compatibleOnly, case .unavailable = derived { return false }
            return matches(options.status, derived)
        }
        switch options.sort {
        case .title:
            return filtered.sorted(by: StudioSelection.titleOrder)
        case .recentlyPlayed:
            return filtered.sorted { a, b in
                switch (lastPlayed(a), lastPlayed(b)) {
                case let (x?, y?): x != y ? x > y : StudioSelection.titleOrder(a, b)
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil): StudioSelection.titleOrder(a, b)
                }
            }
        case .size:
            return filtered.sorted { $0.totalSize != $1.totalSize ? $0.totalSize > $1.totalSize : StudioSelection.titleOrder($0, $1) }
        }
    }

    static func matches(_ status: GalleryOptions.Status, _ action: GameAction) -> Bool {
        switch (status, action) {
        case (.all, _): true
        case (.ready, .play), (.ready, .playing), (.ready, .exportIPA): true
        case (.needsBuild, .prepare): true
        case (.inProgress, .showProgress): true
        case (.attention, .resolve), (.attention, .unavailable): true
        default: false
        }
    }

    /// Where an arrow key moves in a grid of `columns` (a row of one line: `columns` = count): no wrap past the ends, and up or
    /// down by a whole row, landing on the last game of a short last row.
    static func move(from index: Int, count: Int, columns: Int, direction: MoveDirection) -> Int {
        guard count > 0 else { return 0 }
        let columns = max(1, columns)
        let index = min(max(index, 0), count - 1)
        switch direction {
        case .left: return max(index - 1, 0)
        case .right: return min(index + 1, count - 1)
        case .up: return index - columns >= 0 ? index - columns : index
        case .down:
            if index + columns < count { return index + columns }
            return index / columns < (count - 1) / columns ? count - 1 : index   // a shorter last row below: its last game
        }
    }

    enum MoveDirection: Sendable { case left, right, up, down }
}
