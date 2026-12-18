import AppKit
import SwiftUI

/// The Home of Next-Gen Console: the featured game's stage on the left of the picture (platform and genre, the title, the series and
/// the time played, Play, Details and the heart), the strip of games at the bottom with its counter, and the footer with the legend.
/// The stage starts 182 points down, the strip and the footer hold to the bottom; a shorter window tightens both (`ConsoleMetrics`).
struct ConsoleHome: View {
    let game: Game
    let metrics: ConsoleMetrics
    let zone: ConsoleZone
    /// The stage button the focus is on (0 Play, 1 Details, 2 favorite), while the focus is on the stage.
    let focusedAction: Int?
    var select: (Game) -> Void
    var perform: (ConsoleLegendRole) -> Void
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection

    var body: some View {
        let row = ConsoleHome.row(model: model, selection: selection)
        ZStack(alignment: .topLeading) {
            ConsoleStage(game: game, metrics: metrics, focusedAction: focusedAction)
                .padding(.leading, ConsoleStyle.margin)
                .padding(.top, metrics.stageTop)
            ConsoleStrip(games: row, selectedID: game.id, metrics: metrics, focused: zone == .content, select: select)
                .frame(width: metrics.size.width, height: metrics.size.height - metrics.stripTop, alignment: .topLeading)
                .offset(y: metrics.stripTop)
            ConsoleFooter(game: game, roles: ConsoleLegend.roles(zone: zone, hasGame: true), height: metrics.footerHeight, perform: perform,
                          legendAccessible: false)
                .frame(width: metrics.size.width - 2 * ConsoleStyle.margin)
                .offset(x: ConsoleStyle.margin, y: metrics.footerTop)
        }
        .frame(width: metrics.size.width, height: metrics.size.height, alignment: .topLeading)
    }

    /// The strip's games: every game in the library, the ones played first (the latest first), then the rest by title. Its order does not
    /// follow the selection: moving along it moves the outline, not the games.
    @MainActor static func row(model: AppModel, selection: StudioSelection) -> [Game] {
        let visible = LibraryQuery.visible(model.games, hidden: selection.hiddenGames)
        return LibraryQuery.recent(visible, limit: visible.count) { model.playLog.record(for: $0)?.lastPlayed }
    }
}

/// Platform and genre, the title in two lines at most, the series and the time played, and the three buttons. The title is the game's
/// subtitle when its series is known apart (the series moves to the line under it), else its full name; VoiceOver reads the full name.
private struct ConsoleStage: View {
    let game: Game
    let metrics: ConsoleMetrics
    let focusedAction: Int?
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        let facts = presentation.facts(for: game)
        let title = facts.subtitle ?? facts.title
        let (size, lines) = ConsoleTitleFit.fit(title, width: metrics.titleWidth, preferred: metrics.titleSize)
        VStack(alignment: .leading, spacing: 0) {
            micro(facts)
            Text(verbatim: title)
                .font(ThemeFont.system(size, weight: 700))
                .tracking(-3 * size / 77)
                .lineHeight(.exact(points: (size * 1.04).rounded(toPlaces: 2)))
                .lineLimit(lines)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: metrics.titleWidth, alignment: .leading)
                // SwiftUI sets the first line of an exact line height 8 points (at 77) lower than CSS's half-leading does: the glyphs
                // go back where the board has them; the box, and everything under it, stays where it is
                .offset(y: -8 * size / 77)
                .shadow(color: ConsoleStyle.textShadow, radius: 11, x: 0, y: 2)
                .padding(.top, metrics.microGap)
                .help(Text(verbatim: facts.title))
                .accessibilityLabel(Text(verbatim: facts.title))
                .accessibilityAddTraits(.isHeader)
            tagline(facts)
                .padding(.top, metrics.taglineGap)
            ConsoleStageActions(game: game, metrics: metrics, focused: focusedAction)
                .padding(.top, metrics.actionsGap)
        }
        .foregroundStyle(Color.white)
    }

    /// "NINTENDO SWITCH / AVVENTURA": 12 points, weight 650, tracking 2, upper case; the genre only when a source gives it.
    private func micro(_ facts: GameFacts) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: facts.platform.uppercased())
            if let genre = facts.genre {
                Text(verbatim: "/").padding(.leading, 18.3).padding(.trailing, 18.8).accessibilityHidden(true)
                Text(verbatim: genre.uppercased())
            }
        }
        .font(ThemeFont.system(12, weight: 650))
        .tracking(2)
        .lineLimit(1)
        .frame(height: 14)
        .shadow(color: ConsoleStyle.textShadow, radius: 11, x: 0, y: 2)
        .accessibilityElement(children: .combine)
    }

    /// "The Legend of Zelda · 32 h 18 min": the series (else the platform), then the time played when there is one.
    private func tagline(_ facts: GameFacts) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: facts.franchise ?? facts.platform)
            if let time = facts.playTime {
                Text(verbatim: "·").padding(.horizontal, 19.4).accessibilityHidden(true)
                Text(verbatim: time)
            }
        }
        .font(ThemeFont.system(16))
        .lineLimit(1)
        .opacity(0.9)
        .frame(height: 19)
        .shadow(color: ConsoleStyle.textShadow, radius: 11, x: 0, y: 2)
        .accessibilityElement(children: .combine)
    }
}

/// The game's primary action in the white capsule (192 × 59 at the board's size), Details and the heart in translucent capsules, 12 apart.
/// A game that cannot go ahead here gets a translucent button with the reason, which explains itself when pressed.
private struct ConsoleStageActions: View {
    let game: Game
    let metrics: ConsoleMetrics
    let focused: Int?
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        let height = metrics.buttonHeight
        let actionable = presentation.action(for: game).isActionable
        HStack(spacing: 12) {
            GamePrimaryButton(game: game, isDefault: false) { action in
                ConsoleActionLabel(action: action, fontSize: metrics.playFont)
                    .foregroundStyle(actionable ? ConsoleStyle.ink : Color.white)
                    .padding(.horizontal, 25)
                    .frame(minWidth: metrics.playWidth, minHeight: height, maxHeight: height)
            }
            .buttonStyle(ConsoleButtonStyle(kind: actionable ? .primary : .translucent))
            .consoleFocusRing(focused == 0)
            GameDetailsButton(game: game) {
                Text("Details")
                    .font(ThemeFont.system(16, weight: 600))
                    .padding(.horizontal, 25)
                    .frame(height: height)
            }
            .buttonStyle(ConsoleButtonStyle(kind: .translucent))
            .consoleFocusRing(focused == 1)
            GameFavoriteButton(game: game) { isFavorite in
                FavoriteHeart(isFavorite: isFavorite, size: 19)
                    .frame(width: height, height: height)
            }
            .buttonStyle(ConsoleButtonStyle(kind: .translucent))
            .consoleFocusRing(focused == 2)
        }
        .foregroundStyle(Color.white)
    }
}

/// The strip: "Recents" and the counter (the selected game's place and how many), then the covers in one row that scrolls sideways.
/// The selected cover is 171 points with the outline, the others 140, 19 apart, as on the board; moving the selection scrolls just
/// enough to keep it, its outline and the margins in view.
private struct ConsoleStrip: View {
    let games: [Game]
    let selectedID: Game.ID
    let metrics: ConsoleMetrics
    /// The focus is on the covers (not on the stage or the nav): the outline is full.
    let focused: Bool
    var select: (Game) -> Void
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(x: 0)
    /// Where the row is scrolled, as the scroll view reports it: kept out of SwiftUI's state, so scrolling does not redraw the strip.
    @State private var scrolled = ConsoleScrollOffset()

    /// Room above and below the covers inside the scrolling area, for the outline and the shadow.
    private static let above: CGFloat = 10
    private static let below: CGFloat = 40
    /// How far the covers show past the strip's margins (the board's eighth cover runs 9 points past the right one): the outline of a
    /// first or last cover, and no more, so the row ends at the margins as the footer's rule does.
    private static let overhang: CGFloat = 12

    var body: some View {
        let index = games.firstIndex { $0.id == selectedID }
        let homonyms = LibraryQuery.homonyms(games)
        let played = games.contains { model.playLog.record(for: $0)?.lastPlayed != nil }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                Text(played ? "Recents" : "Your Library")
                    .font(ThemeFont.system(22, weight: 700))
                    .tracking(-0.8)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let index {
                    HStack(spacing: 0) {
                        Text(verbatim: ConsoleStyle.counter(index + 1))
                        Text(verbatim: "/").padding(.leading, 12.5).padding(.trailing, 13.5)
                        Text(verbatim: ConsoleStyle.counter(games.count))
                    }
                    .font(ThemeFont.system(12, weight: 650))
                    .tracking(2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(index + 1) of \(games.count)"))
                }
            }
            .frame(height: metrics.stripHeader)
            .padding(.horizontal, ConsoleStyle.margin)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .center, spacing: ConsoleStyle.coverGap) {
                    ForEach(games) { game in
                        tile(game, selected: game.id == selectedID, homonym: homonyms[game.id])
                    }
                }
                .frame(height: metrics.selectedCover)
                .padding(.horizontal, Self.overhang)
                .padding(.top, Self.above)
                .padding(.bottom, Self.below)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selectedID)
            }
            .scrollIndicators(.never)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, value in scrolled.x = value }
            .frame(width: metrics.size.width - 2 * (ConsoleStyle.margin - Self.overhang), height: metrics.selectedCover + Self.above + Self.below)
            .padding(.leading, ConsoleStyle.margin - Self.overhang)
            .padding(.top, metrics.stripHeaderGap - Self.above)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(played ? Text("Recents") : Text("Your Library"))
        }
        .foregroundStyle(Color.white)
        .onChange(of: selectedID) { _, _ in reveal(animated: true) }
        .onChange(of: metrics.size) { _, _ in reveal(animated: false) }
        .onAppear { reveal(animated: false) }
    }

    private func tile(_ game: Game, selected: Bool, homonym: String?) -> some View {
        let side = selected ? metrics.selectedCover : metrics.cover
        return Button { select(game) } label: {
            ConsoleCover(game: game, side: side)
                .overlay { if selected { ConsoleSelectionRing(focused: focused) } }
                .contentShape(RoundedRectangle(cornerRadius: ConsoleStyle.coverRadius, style: .circular))
        }
        .buttonStyle(ConsoleButtonStyle(kind: .bare))
        .padding(.leading, selected ? 5 : 0)
        .padding(.trailing, selected ? 10 : 0)
        .id(game.id)
        .help(Text(verbatim: game.name))
        .accessibilityLabel(Text(verbatim: homonym.map { "\(game.name), \($0)" } ?? game.name))
        .accessibilityValue(Text(verbatim: presentation.status(for: game)))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .contextMenu { ConsoleGameMenu(game: game) }
    }

    /// Scrolls just enough that the selected cover, its outline and the strip's margins are in view (nothing when they already are).
    private func reveal(animated: Bool) {
        guard let index = games.firstIndex(where: { $0.id == selectedID }) else { return }
        let step = metrics.cover + ConsoleStyle.coverGap
        let grown = metrics.selectedCover + 15 - metrics.cover   // the selected slot: 5 + cover + 10
        let left = CGFloat(index) * step                           // where the selected slot starts, after the leading margin
        let right = left + metrics.selectedCover + 15
        let content = 2 * Self.overhang + CGFloat(games.count) * step - ConsoleStyle.coverGap + grown
        let width = metrics.size.width - 2 * (ConsoleStyle.margin - Self.overhang)   // the scrolling area's
        let offset = scrolled.x
        var target = offset
        if left < target { target = left }
        if right + 2 * Self.overhang > target + width { target = right + 2 * Self.overhang - width }
        target = min(max(0, target), max(0, content - width))
        guard abs(target - offset) > 0.5 else { return }
        if animated && !reduceMotion {
            withAnimation(.easeOut(duration: 0.2)) { position.scrollTo(x: target) }
        } else {
            position.scrollTo(x: target)
        }
    }
}

/// The strip's scroll offset, read when the selection moves.
final class ConsoleScrollOffset {
    var x: CGFloat = 0
}

/// The actions of a cover's context menu: the primary action for its state, Details, and the favorite.
struct ConsoleGameMenu: View {
    let game: Game
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        let action = presentation.action(for: game)
        Button { presentation.perform(presentation.action(for: game), for: game) } label: {
            if case .unavailable(let blocker) = action { Text(verbatim: blocker.status) } else { Text(action.title) }
        }
        Button("Details") { presentation.open(.details(game.id)) }
        Button(selection.isFavorite(game.id) ? "Remove from Favorites" : "Add to Favorites") { selection.toggleFavorite(game.id) }
    }
}

/// The title's size and lines: the stage's size in two lines at most; a name that needs more gets a smaller size, then three lines at
/// the smallest (about the height of two at full size), and only past that an ellipsis — VoiceOver and the tooltip keep the full name.
/// Measured with the same font, tracking and width the title draws with.
enum ConsoleTitleFit {
    static func fit(_ title: String, width: CGFloat, preferred: CGFloat) -> (size: CGFloat, lines: Int) {
        for factor in [1.0, 0.84] as [CGFloat] {
            let size = (preferred * factor).rounded()
            if lines(title, width: width, size: size) <= 2 { return (size, 2) }
        }
        return ((preferred * 0.7).rounded(), 3)
    }

    static func lines(_ title: String, width: CGFloat, size: CGFloat) -> Int {
        let font = ThemeFont.nsFont(size, weight: 700)
        let text = NSAttributedString(string: title, attributes: [.font: font, .kern: -3 * size / 77])
        let bounds = text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
        let line = font.ascender - font.descender + font.leading
        return max(1, Int((bounds.height / line).rounded()))
    }
}

private extension CGFloat {
    func rounded(toPlaces places: Int) -> CGFloat {
        let factor = pow(10, CGFloat(places))
        return (self * factor).rounded() / factor
    }
}
