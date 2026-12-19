import SwiftUI

/// Library, Favorites and Recents: every game of the place as a scrolling grid of the board's covers, as many across as fit at about
/// their size. The arrows move the selection across the grid (`ApplePremiumRoot`), and the grid scrolls to show it.
struct ApplePremiumGamesPage: View {
    let route: StudioRoute
    let width: CGFloat
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.themeMotion) private var motion
    @Namespace private var ringSpace
    /// The game the selection ring is on: it follows the selection with the standard timing and moves from cover to cover.
    @State private var ringID: Game.ID?

    var body: some View {
        let games = ThemeLibrary.games(for: route, model: model, selection: selection, presentation: presentation)
        let columns = ApplePremium.columns(for: width)
        let side = ApplePremium.coverSide(for: width, columns: columns)
        if games.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    empty
                    footer(showsProblems: !LibraryPageState.of(route, model: model, selection: selection, presentation: presentation).showsScanProblems)
                }
                .padding(.horizontal, ApplePremium.margin)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            let homonyms = LibraryQuery.homonyms(model.games)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: ApplePremium.coverGap, alignment: .top), count: columns),
                                  alignment: .leading, spacing: ApplePremium.rowGap) {
                            ForEach(games) { game in
                                ApplePremiumTile(game: game, side: side, isSelected: game.id == selection.selectedID, homonym: homonyms[game.id],
                                                 showsRing: game.id == (ringID ?? selection.selectedID), ringSpace: ringSpace)
                                    .id(game.id)
                            }
                        }
                        footer(showsProblems: true)
                    }
                    .padding(.horizontal, ApplePremium.margin)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.automatic)
                .onAppear { reveal(selection.selectedID, in: games, proxy: proxy, animated: false) }
                .onChange(of: selection.selectedID) { _, id in
                    withAnimation(motion.standard) { ringID = id }
                    reveal(id, in: games, proxy: proxy, animated: true)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(route.title))
        }
    }

    /// Scrolls the least that shows the selected game, when it is on this page.
    private func reveal(_ id: Game.ID?, in games: [Game], proxy: ScrollViewProxy, animated: Bool) {
        guard let id, games.contains(where: { $0.id == id }) else { return }
        if animated, let scroll = motion.standard {
            withAnimation(scroll) { proxy.scrollTo(id) }
        } else {
            proxy.scrollTo(id)
        }
    }

    /// After the last row: the free space on the library's disk and the folders the scan did not recognise, with Show in Finder.
    private func footer(showsProblems: Bool) -> some View {
        LibraryStatusFooter(showsProblems: showsProblems)
            .foregroundStyle(ApplePremium.ink)
            .tint(ApplePremium.blue)
            .padding(.top, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A page with nothing to show says why, and what changes it (the shared states: no games, all hidden, no favorites, nothing played,
    /// no match).
    private var empty: some View {
        LibraryEmptyPage(state: LibraryPageState.of(route, model: model, selection: selection, presentation: presentation), route: route,
                         style: ApplePremium.emptyPage)
            .padding(.vertical, 16)
    }
}
