import SwiftUI

/// Cinema: the selected game, large, over its own picture, with one primary action and Details; below, the recent games.
/// The picture follows the selection; the title, the buttons and the row stay where they are.
struct CinemaView: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    let games: [Game]
    let size: CGSize
    /// The toolbar's height: the picture runs under it, the text starts below it.
    var topInset: CGFloat = 0

    var body: some View {
        let margin = StudioStyle.margin(for: size.width)
        let recent = recentGames
        if let game = selectedGame(in: recent) {
            ZStack(alignment: .topLeading) {
                CinemaBackdrop(game: game)
                    .frame(width: size.width, height: (size.height + topInset) * 0.75)
                    .ignoresSafeArea(.container, edges: .top)
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 8).frame(maxHeight: size.height * 0.08)
                    CinemaHero(game: game, width: size.width)
                        .padding(.horizontal, margin)
                    Spacer(minLength: 24)
                    RecentShelf(games: recent, selectedID: game.id, width: size.width, homonyms: LibraryQuery.homonyms(games),
                                played: games.contains { model.playLog.record(for: $0)?.lastPlayed != nil })
                        .padding(.horizontal, margin)
                    KeyHints()
                        .padding(.horizontal, margin)
                        .padding(.top, 20)
                        .padding(.bottom, 18)
                }
            }
        }
    }

    /// The recent row: played games, the latest first, then the rest by title (LibraryQuery.recent); a selection made in the Gallery
    /// or by search that is not in it comes first, so the row always shows what the hero shows.
    private var recentGames: [Game] {
        CinemaView.row(games, selectedID: selection.selectedID, width: size.width) { model.playLog.record(for: $0)?.lastPlayed }
    }

    static func row(_ games: [Game], selectedID: Game.ID?, width: CGFloat, lastPlayed: (Game) -> Date?) -> [Game] {
        let row = LibraryQuery.recent(games, limit: shelfLimit(for: width), lastPlayed: lastPlayed)
        guard let selectedID, !row.contains(where: { $0.id == selectedID }), let selected = games.first(where: { $0.id == selectedID }) else { return row }
        return [selected] + row.dropLast()
    }

    /// Two screens of the row: the rest of the library is in the Gallery.
    static func shelfLimit(for width: CGFloat) -> Int { max(StudioStyle.shelfColumns(for: width), 6) * 2 }

    private func selectedGame(in recent: [Game]) -> Game? {
        if let id = selection.selectedID, let game = games.first(where: { $0.id == id }) { return game }
        return recent.first
    }
}

/// The selected game's wide picture across the top three quarters, under three veils: dark on the left where the title is,
/// a fade into the background at the bottom, and a light shade at the top behind the bar.
private struct CinemaBackdrop: View {
    let game: Game
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            GameArtwork(game: game, kind: .wide)
                .id(game.id)
                .transition(.opacity)
            LinearGradient(stops: [.init(color: StudioStyle.veil.opacity(reduceTransparency ? 1 : 0.97), location: 0),
                                   .init(color: StudioStyle.veil.opacity(reduceTransparency ? 0.7 : 0), location: 0.72)],
                           startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [.init(color: .clear, location: 0.46), .init(color: StudioStyle.cinemaBackground, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [.init(color: Color(red: 0.02, green: 0.03, blue: 0.1).opacity(0.53), location: 0), .init(color: .clear, location: 0.25)],
                           startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: game.id)
        .accessibilityHidden(true)
    }
}

/// Generation and destination, the title, a line of facts, and the two buttons.
private struct CinemaHero: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    let game: Game
    let width: CGFloat

    var body: some View {
        let action = presentation.action(for: game)
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "\(game.generationName)  /  \(selection.destination.name)")
                .font(.system(size: 12, weight: .semibold))
                .tracking(1.6)
                .textCase(.uppercase)
                .foregroundStyle(StudioStyle.tag)
            Text(verbatim: game.name)
                .font(.system(size: StudioStyle.heroTitleSize(for: width), weight: .heavy))
                .tracking(-0.065 * StudioStyle.heroTitleSize(for: width))
                .lineSpacing(0)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .truncationMode(.tail)
                .help(game.name)
                .padding(.vertical, 18)
                .frame(maxWidth: width * 0.62, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: facts(action))
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
                .padding(.bottom, 26)
            HStack(spacing: 12) {
                PrimaryActionButton(game: game, action: action, fill: .white)
                Button { presentation.open(.details(game.id)) } label: { Text("Details") }
                    .buttonStyle(SecondaryPillStyle())
                    .keyboardShortcut("i", modifiers: .command)
                    .accessibilityHint(Text("Versions, builds, saves and settings of \(game.name)"))
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// One line of facts the library really has: the state at this destination, then the last time played or the version.
    private func facts(_ action: GameAction) -> String {
        var parts = [action.status(progress: presentation.progress(for: game))]
        if let failed = model.outcomes[game.id], !failed.succeeded { parts.append(String(localized: "\(failed.title) stopped with an error")) }
        if let record = model.playLog.record(for: game), let last = record.lastPlayed {
            parts.append(String(localized: "Last played \(last.formatted(.relative(presentation: .named)))"))
        } else if let version = game.displayVersion {
            parts.append(String(localized: "Version \(version)"))
        }
        return parts.joined(separator: "  ·  ")
    }
}

/// The primary action as one button, with its icon; an unavailable game shows its reason as a button that explains it.
struct PrimaryActionButton: View {
    @Environment(StudioPresentation.self) private var presentation
    let game: Game
    let action: GameAction
    var fill: Color

    var body: some View {
        Button { presentation.perform(action, for: game) } label: {
            HStack(spacing: 10) {
                if let image = action.systemImage { Image(systemName: image).font(.system(size: 13, weight: .bold)).accessibilityHidden(true) }
                if case .unavailable(let blocker) = action { Text(verbatim: blocker.status) } else { Text(action.title) }
            }
        }
        .buttonStyle(PrimaryPillStyle(fill: action.isActionable ? fill : StudioStyle.secondaryFill))
        .keyboardShortcut(.defaultAction)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
    }

    private var accessibilityLabel: Text {
        if case .unavailable(let blocker) = action { return Text("Not available: \(blocker.status)") }
        return Text(action.title)
    }

    private var accessibilityHint: Text {
        switch action {
        case .play, .playing: Text("Starts \(game.name)")
        case .prepare: Text("Builds \(game.name) for this destination")
        case .exportIPA: Text("Saves a copy of the IPA")
        case .showProgress: Text("Opens Activity")
        case .resolve(let blocker), .unavailable(let blocker): Text(blocker.explanation)
        }
    }
}

/// "Your Library": the recent games in a row, with the selected one ringed and its place counted. The arrow keys move the
/// selection (StudioRootView), the row scrolls to keep it in view.
private struct RecentShelf: View {
    let games: [Game]
    let selectedID: Game.ID
    let width: CGFloat
    let homonyms: [Game.ID: String]
    /// Something was played: the row is "Recent"; otherwise it is the start of the library.
    let played: Bool
    /// VoiceOver's cursor follows the selection the arrow keys or a controller move.
    @AccessibilityFocusState private var voiceOverFocus: Game.ID?

    var body: some View {
        let columns = StudioStyle.shelfColumns(for: width)
        let margin = StudioStyle.margin(for: width)
        let tile = (width - 2 * margin - CGFloat(columns - 1) * StudioStyle.shelfSpacing) / CGFloat(columns)
        let index = games.firstIndex { $0.id == selectedID }
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(played ? "Recent" : "Your Library")
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.6)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let index {
                    Text(verbatim: String(format: "%02d  /  %02d", index + 1, games.count))
                        .font(.system(size: 15).monospacedDigit())
                        .accessibilityLabel(Text("\(index + 1) of \(games.count)"))
                }
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: StudioStyle.shelfSpacing) {
                        ForEach(games) { game in
                            ShelfTile(game: game, isSelected: game.id == selectedID, width: tile, folderNote: homonyms[game.id])
                                .accessibilityFocused($voiceOverFocus, equals: game.id)
                                .id(game.id)
                        }
                    }
                    .padding(8)
                }
                .scrollIndicators(.never)
                .fixedSize(horizontal: false, vertical: true)   // as tall as its tiles: a scroll view takes every point it is offered
                .padding(-8)
                .onChange(of: selectedID) { _, id in
                    proxy.scrollTo(id)
                    if voiceOverFocus != nil, voiceOverFocus != id { voiceOverFocus = id }   // only while VoiceOver is on a tile
                }
                .onAppear { proxy.scrollTo(selectedID) }
            }
        }
    }
}

private struct ShelfTile: View {
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    let game: Game
    let isSelected: Bool
    let width: CGFloat
    /// The folder's name, for a game that shares its name with another.
    var folderNote: String?
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let status = folderNote.map { "\($0) · \(presentation.status(for: game))" } ?? presentation.status(for: game)
        VStack(alignment: .leading, spacing: 0) {
                GameArtwork(game: game, kind: .wide)
                    .frame(width: width, height: width / StudioStyle.shelfAspect)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white, lineWidth: 3)
                            .padding(-5)
                            .opacity(isSelected ? 1 : 0)
                    }
                    .padding(.bottom, 12)
                Text(verbatim: game.name)
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(-0.3)
                    .lineLimit(1)
                Text(verbatim: status)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                    .padding(.top, 5)
            }
            .frame(width: width, alignment: .leading)
            .offset(y: hovering && !isSelected && !reduceMotion ? -3 : 0)
            .contentShape(Rectangle())
        .onTapGesture(count: 2) { presentation.perform(presentation.action(for: game), for: game) }
        .simultaneousGesture(TapGesture().onEnded { selection.selectedID = game.id })
        .onHover { hovering = $0 }
        .help(game.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(game.name), \(status)"))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityHint(Text("Selects this game; double-click runs its primary action"))
        .accessibilityAction { selection.selectedID = game.id }
        .accessibilityAction(named: presentation.action(for: game).title) { presentation.perform(presentation.action(for: game), for: game) }
        .accessibilityAction(named: Text("Details")) { presentation.open(.details(game.id)) }
    }
}

/// The keys that work here, written as the prototype's footer, without its demo label.
struct KeyHints: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let pad = model.gamepad
        VStack(spacing: 0) {
            Rectangle().fill(StudioStyle.hairline).frame(height: 1)
            HStack(spacing: 28) {
                if pad.isConnected {
                    glyph(pad.glyphs.primary, Text("Primary action"))
                    glyph(pad.glyphs.secondary, Text("Details"))
                    glyph(pad.glyphs.back, Text("Back"))
                    glyph(pad.glyphs.menu, Text("Cinema or Gallery"))
                    Spacer()
                    if let name = pad.name {
                        HStack(spacing: 8) {
                            Image(systemName: "gamecontroller.fill")
                            Text(verbatim: name)
                            if let level = pad.batteryLevel { Text(Double(level).formatted(.percent.precision(.fractionLength(0)))).monospacedDigit() }
                        }
                    }
                } else {
                    hint("← →", Text("Select"))
                    hint("↵", Text("Primary action"))
                    hint("⌘ I", Text("Details"))
                    hint("⌘ K", Text("Search"))
                    Spacer()
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(.white.opacity(0.8))
            .padding(.top, 16)
        }
        .accessibilityHidden(true)   // VoiceOver users get the same as hints and menu items
    }

    private func hint(_ keys: String, _ label: Text) -> some View {
        HStack(spacing: 14) { Text(verbatim: keys); label }
    }

    private func glyph(_ symbol: String, _ label: Text) -> some View {
        HStack(spacing: 10) { Image(systemName: symbol).font(.system(size: 16)); label }
    }
}
