import SwiftUI

/// Library, Favorites and Recents: every game of the place as a scrolling grid of the board's covers, as many across as fit at about
/// their size. The arrows move the selection across the grid (`ApplePremiumRoot`), and the grid scrolls to show it.
struct ApplePremiumGamesPage: View {
    let route: StudioRoute
    let width: CGFloat
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let games = ThemeLibrary.games(for: route, model: model, selection: selection, presentation: presentation)
        let columns = ApplePremium.columns(for: width)
        let side = ApplePremium.coverSide(for: width, columns: columns)
        if games.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    empty
                    footer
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
                                ApplePremiumTile(game: game, side: side, isSelected: game.id == selection.selectedID, homonym: homonyms[game.id])
                                    .id(game.id)
                            }
                        }
                        footer
                    }
                    .padding(.horizontal, ApplePremium.margin)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.automatic)
                .onAppear { reveal(selection.selectedID, in: games, proxy: proxy, animated: false) }
                .onChange(of: selection.selectedID) { _, id in reveal(id, in: games, proxy: proxy, animated: true) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(route.title))
        }
    }

    /// Scrolls the least that shows the selected game, when it is on this page.
    private func reveal(_ id: Game.ID?, in games: [Game], proxy: ScrollViewProxy, animated: Bool) {
        guard let id, games.contains(where: { $0.id == id }) else { return }
        if animated, !reduceMotion {
            withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(id) }
        } else {
            proxy.scrollTo(id)
        }
    }

    /// After the last row: the free space on the library's disk and the folders the scan did not recognise, with Show in Finder.
    private var footer: some View {
        LibraryStatusFooter()
            .foregroundStyle(ApplePremium.ink)
            .tint(ApplePremium.blue)
            .padding(.top, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A page with nothing to show says why, and what changes it.
    @ViewBuilder private var empty: some View {
        let visible = LibraryQuery.visible(model.games, hidden: selection.hiddenGames)
        if route == .favorites, !visible.contains(where: { selection.isFavorite($0.id) }) {
            ApplePremiumEmptyNote(title: Text("No favorites yet"),
                                  detail: Text("Add a game with the heart on its banner, or with ⌘D."))
        } else if route == .recents {
            ApplePremiumEmptyNote(title: Text("No games played yet"),
                                  detail: Text("The games you play appear here, the latest first."))
        } else {
            LibraryNoResults(tint: ApplePremium.action)
                .foregroundStyle(ApplePremium.ink)
        }
    }
}

/// A short explanation where a page has no games, in the page's type.
private struct ApplePremiumEmptyNote: View {
    let title: Text
    let detail: Text

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            title
                .font(ThemeFont.system(17, weight: 600))
                .foregroundStyle(ApplePremium.ink)
            detail
                .font(ThemeFont.system(15))
                .foregroundStyle(ApplePremium.ink.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 24)
        .accessibilityElement(children: .combine)
    }
}
