import AppIntents
import SwiftUI
import WidgetKit

// "A game": one game of the library, chosen in the widget's settings, with its last save and a Play. Play opens the companion's own link for the
// game (aethernx-companion://game/<title ID>/play), which starts the game's app as the game's page does. The picker lists the snapshot's games: with
// no App Group (an unsigned build) it is empty, and the widget says it needs the app.

/// A game as the picker lists it: its title ID, and its name.
struct GameEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Game")
    static let defaultQuery = GameQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    init(_ game: CompanionSnapshot.Game) {
        id = game.titleId
        name = game.name
    }
}

struct GameQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [GameEntity] {
        let games = SnapshotStore.shared().read()?.games ?? []
        return identifiers.compactMap { id in games.first { $0.titleId == id }.map(GameEntity.init) }
    }

    func suggestedEntities() async throws -> [GameEntity] {
        (SnapshotStore.shared().read()?.recentGames ?? []).map(GameEntity.init)
    }
}

struct GameChoiceIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Game"
    static let description = IntentDescription("Choose the game this widget shows.")

    @Parameter(title: "Game")
    var game: GameEntity?
}

struct GameEntry: TimelineEntry {
    let date: Date
    let content: WidgetContent
    /// The game the widget was given, as the snapshot has it now; nil when none is chosen or the game is no longer in the library.
    let game: CompanionSnapshot.Game?
}

struct GameProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> GameEntry {
        GameEntry(date: .now, content: .neutral, game: nil)
    }

    func snapshot(for configuration: GameChoiceIntent, in context: Context) async -> GameEntry {
        entry(for: configuration)
    }

    func timeline(for configuration: GameChoiceIntent, in context: Context) async -> Timeline<GameEntry> {
        Timeline(entries: [entry(for: configuration)], policy: .after(.now.addingTimeInterval(30 * 60)))
    }

    private func entry(for configuration: GameChoiceIntent) -> GameEntry {
        let snapshot = SnapshotStore.shared().read()
        // Until a game is chosen, the one saved last
        let chosen = configuration.game.map { choice in snapshot?.game(titleId: choice.id) } ?? snapshot?.recentGames.first
        return GameEntry(date: .now, content: WidgetContent.of(snapshot), game: chosen)
    }
}

struct GameWidget: Widget {
    let kind = "io.github.icosisenpai.aethernx.companion.game"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: GameChoiceIntent.self, provider: GameProvider()) { entry in
            GameWidgetView(entry: entry)
                .containerBackground(Palette.widget(entry.theme).window, for: .widget)
        }
        .configurationDisplayName("A game")
        .description("A game's last save, and Play. Choose the game in the widget's settings.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

extension GameEntry {
    var theme: String? {
        if case .ready(let snapshot) = content { return snapshot.theme }
        return nil
    }
}

struct GameWidgetView: View {
    let entry: GameEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let palette = Palette.widget(entry.theme)
        switch entry.content {
        case .neutral:
            NeutralView(palette: palette)
        case .ready:
            if let game = entry.game {
                content(game, palette: palette)
            } else {
                Text("Choose a game")
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    @ViewBuilder
    private func content(_ game: CompanionSnapshot.Game, palette: Palette) -> some View {
        let play = CompanionRoute.url(.play(titleId: game.titleId)) ?? CompanionRoute.appURL
        let open = CompanionRoute.url(.game(titleId: game.titleId)) ?? CompanionRoute.appURL
        if family == .systemSmall {
            VStack(alignment: .leading, spacing: 6) {
                CoverView(titleId: game.titleId, palette: palette)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1, contentMode: .fit)
                Text(verbatim: game.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(2)
                Label("Play", systemImage: "play.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.accent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Play \(game.name)"))
            .widgetURL(play)   // a small widget has one tap (it takes no Link), and it says Play
        } else {
            HStack(alignment: .center, spacing: 12) {
                CoverView(titleId: game.titleId, palette: palette)
                    .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: game.name)
                        .font(.headline)
                        .foregroundStyle(palette.ink)
                        .lineLimit(2)
                    if let saved = savedText(game.lastSaved) {
                        Text(saved)
                            .font(.caption)
                            .foregroundStyle(palette.secondary)
                            .lineLimit(1)
                    } else {
                        Text("No save yet")
                            .font(.caption)
                            .foregroundStyle(palette.secondary)
                    }
                    Link(destination: play) {
                        Label("Play", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(palette.accent, in: Capsule())
                            .foregroundStyle(palette.primaryInk)
                    }
                    .accessibilityLabel(Text("Play \(game.name)"))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(open)
        }
    }
}
