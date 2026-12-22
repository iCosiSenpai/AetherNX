import SwiftUI
import WidgetKit

// "Recent games": the games last saved, from the snapshot. Small shows the latest game; medium and large show rows. Each row opens its game's page
// (aethernx-companion://game/<title ID>); the widget's background opens the app.

struct RecentGamesWidget: Widget {
    let kind = "io.github.icosisenpai.aethernx.companion.recent"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SnapshotProvider()) { entry in
            RecentGamesView(entry: entry)
                .containerBackground(Palette.widget(entry.theme).window, for: .widget)
        }
        .configurationDisplayName("Recent games")
        .description("The last games you saved, from the library in the app. Tap one to open it.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct RecentGamesView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let palette = Palette.widget(entry.theme)
        switch entry.content {
        case .neutral:
            NeutralView(palette: palette)
        case .ready(let snapshot):
            let games = snapshot.recentGames
            if games.isEmpty {
                Text("No games yet")
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if family == .systemSmall, let game = games.first {
                WidgetSmallGame(game: game, palette: palette)
                    .widgetURL(CompanionRoute.url(.game(titleId: game.titleId)))
            } else {
                let rows = Array(games.prefix(family == .systemLarge ? 6 : 3))
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows) { game in
                        Link(destination: CompanionRoute.url(.game(titleId: game.titleId)) ?? CompanionRoute.appURL) {
                            WidgetGameRow(game: game, palette: palette)
                        }
                        .accessibilityLabel(Text("Open \(game.name)"))
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

private struct WidgetSmallGame: View {
    let game: CompanionSnapshot.Game
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverView(titleId: game.titleId, palette: palette)
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
            Text(verbatim: game.name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.ink)
                .lineLimit(2)
            if let saved = savedText(game.lastSaved) {
                Text(saved)
                    .font(.caption2)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

private struct WidgetGameRow: View {
    let game: CompanionSnapshot.Game
    let palette: Palette

    var body: some View {
        HStack(spacing: 10) {
            CoverView(titleId: game.titleId, palette: palette, corner: 7)
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: game.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                if let saved = savedText(game.lastSaved) {
                    Text(saved)
                        .font(.caption2)
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}
