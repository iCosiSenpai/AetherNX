import SwiftUI

/// "12 games" with a chevron: the engine's games in a popover (`EngineGamesList`). It opens at once: the rows are lazy, and the list is what
/// `aethernx engines --json` gave, filtered by the search field when there are many.
struct EngineGamesButton: View {
    let record: EngineRecord
    @State private var isOpen = false
    @Environment(\.studioPalette) private var palette

    var body: some View {
        let count = record.gamesCount ?? record.games?.count ?? 0
        Button { isOpen.toggle() } label: {
            HStack(spacing: 4) {
                Text("\(count) games")
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(palette.accent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text("Show the games this engine covers"))
        .accessibilityLabel(Text("\(count) games"))
        .accessibilityHint(Text("Show the games this engine covers"))
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            EngineGamesList(record: record)
                .studioSheet(palette)
        }
    }
}

/// The games of one engine: the count, an honest note on who checked them, a search field when there are more than a dozen, and a scrollable list.
/// A game of the owner's library comes first, with its artwork and a mark; then the games the adapter offers; then the rest.
struct EngineGamesList: View {
    let record: EngineRecord
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette
    @State private var search = ""

    private var games: [EngineGame] { record.games ?? [] }

    var body: some View {
        let owned = libraryByTitle
        let rows = shown(owned)
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(games.count) games").font(.headline)
                Text(verbatim: String(localized: "Each row says who checked it: AetherNX itself, or the engine's project, which AetherNX has not reproduced."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if games.count > 12 {
                TextField(text: $search, prompt: Text("Search games")) { Text("Search games") }
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(Text("Search games"))
            }
            if rows.isEmpty {
                Text("No game matches your search").font(.callout).foregroundStyle(palette.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { game in
                            EngineGameRow(game: game, owned: owned[game.titleId.uppercased()])
                            Divider().overlay(palette.separator)
                        }
                    }
                }
                .frame(maxHeight: 380)
            }
        }
        .padding(14)
        .frame(width: 400)
    }

    private var libraryByTitle: [String: Game] {
        Dictionary(model.games.compactMap { game in game.titleId.map { ($0.uppercased(), game) } }, uniquingKeysWith: { first, _ in first })
    }

    /// The games the search leaves, in the order of the rows: the library's first, the offered before the others, then as the command gave them.
    private func shown(_ owned: [String: Game]) -> [EngineGame] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = query.isEmpty ? games : games.filter { $0.name.localizedStandardContains(query) || $0.titleId.localizedStandardContains(query) }
        func rank(_ game: EngineGame) -> Int { (owned[game.titleId.uppercased()] == nil ? 2 : 0) + (game.offered ? 0 : 1) }
        return matching.enumerated().sorted { a, b in
            let (x, y) = (rank(a.element), rank(b.element))
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
    }
}

/// One game: its artwork when it is in the library, its name, the versions verified, its platforms, the level and date of its best check and who
/// recorded it.
private struct EngineGameRow: View {
    let game: EngineGame
    let owned: Game?
    @Environment(\.studioPalette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let owned {
                GameArtwork(game: owned, kind: .square)
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: game.name).font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    if owned != nil {
                        Text("In your library").font(.caption2.weight(.semibold)).foregroundStyle(palette.accent)
                    }
                }
                if let line = detail {
                    Text(verbatim: line).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if game.offered && (game.checks ?? []).isEmpty {
                    Text("Offered, not verified yet").font(.caption).foregroundStyle(palette.secondary)
                } else if !game.offered {
                    Text("Not offered by AetherNX").font(.caption).foregroundStyle(palette.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "Version 1.10 · Mac only · Gameplay · 15 Dec 2026 · its project's own claim, not reproduced here".
    private var detail: String? {
        let inherited = (game.checks ?? []).first { $0.level == game.level && $0.inheritedFrom != nil }?.inheritedFrom
        var parts: [String] = []
        if let versions = game.versions, !versions.isEmpty { parts.append(String(localized: "Version \(versions.joined(separator: ", "))")) }
        if let platforms = EngineWords.gamePlatforms(game.platforms) { parts.append(platforms) }
        if let level = game.level { parts.append(EngineWords.levelTitle(level)) }
        if let day = RecommendationText.date(game.date) { parts.append(day) }
        if let author = RecommendationText.author(by: game.by, inheritedFrom: inherited) { parts.append(author) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
