import SwiftUI

/// Luxury Gaming (reference/3.png): a list beside a card. The bar on top (Collection, Favorites, Activity and the utilities); on the
/// left the collection as a list that scrolls on its own; on the right the selected game's card, or the page of the place chosen
/// (Activity, Devices, Engines), or what to do when there is nothing to list.
///
/// Every place keeps the list: Home and Library show the collection (Home in the order the games were played, Library with the search,
/// the filters and the order), Favorites and Recents their own lists. The arrows move along the list on screen. Nothing here changes
/// the selection or the place when the theme appears, so a theme change keeps both as they were.
struct LuxuryGamingRoot: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// In a narrow window, the person's choice between the covers only (true) and the full list; nil follows the width.
    @State private var railChoice: Bool?

    /// Below this width the full list would squeeze the card: the list shows covers only until the person asks for the titles.
    private static let fullListWidth: CGFloat = 1180

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let narrow = size.width < Self.fullListWidth
            let rail = narrow && (railChoice ?? true)
            let route = selection.route
            let games = LuxuryCollection.games(for: route, model: model, selection: selection, presentation: presentation)
            VStack(spacing: 0) {
                LuxuryGamingBar(compact: size.width < 1060)
                if route == .settings {
                    // Settings: the panes in the list's place, the open pane in the card's
                    let listWidth = narrow ? Luxury.settingsListWidth : Luxury.listWidth
                    HStack(spacing: 0) {
                        LuxurySettingsList()
                            .frame(width: listWidth)
                        LuxurySettingsPane(margin: LuxuryCardLayout(width: max(0, size.width - listWidth), height: max(0, size.height - Luxury.barHeight)).margin)
                    }
                } else {
                    HStack(spacing: 0) {
                        LuxuryGamingList(games: games, route: route, rail: rail, toggle: narrow ? { railChoice = !rail } : nil)
                            .frame(width: rail ? Luxury.railWidth : Luxury.listWidth)
                        let card = LuxuryCardLayout(width: max(0, size.width - (rail ? Luxury.railWidth : Luxury.listWidth)),
                                                    height: max(0, size.height - Luxury.barHeight))
                        cardArea(games: games, route: route, layout: card)
                            .frame(width: card.width, height: card.height)
                            .clipped()
                    }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .background(Luxury.ground)
        .foregroundStyle(Luxury.ivory)
        .themeWindow(trafficLights: CGPoint(x: 42, y: 35))
        .themeNavigator(presentation) { input in navigate(input) }
        .onChange(of: selection.gallery) { old, new in
            // A filter or an order chosen from the list header beside Home or a service page: the library is the list that has them (G25)
            if old != new, [.home, .activity, .devices, .engines].contains(selection.route) { selection.route = .library }
        }
    }

    // MARK: The card's place

    @ViewBuilder
    private func cardArea(games: [Game], route: StudioRoute, layout: LuxuryCardLayout) -> some View {
        let state = LibraryPageState.of(route, model: model, selection: selection, presentation: presentation)
        if !LuxuryCollection.showsCard(route) {   // Activity, Devices and Engines work with an empty library too
            LuxuryServicePage(route: route, margin: layout.margin)
        } else if route == .home, state.isWelcome {   // the Welcome page is Home's only (G06)
            WelcomeView(style: WelcomeStyle(titleFont: ThemeFont.georgia(44), titleTracking: -1.5, accent: Luxury.gold, accentLabel: Luxury.onGold,
                                            text: Luxury.ivory, buttonRadius: 9),
                        insets: EdgeInsets(top: 40, leading: layout.margin, bottom: 40, trailing: layout.margin))
        } else if state != .games {
            LuxuryEmptyCard(state: state, route: route, margin: layout.margin)
        } else if let game = shownGame(in: games) {
            ZStack(alignment: .topLeading) {
                LuxuryGamingCard(game: game, layout: layout)
                    .id(game.id)
                    .transition(.opacity)
                // The selection stays when a list leaves it out (a search, a filter, Favorites): the card says so, the list does not lie
                if !games.contains(where: { $0.id == game.id }) {
                    Text("Not in this list")
                        .font(ThemeFont.system(12, weight: 650))
                        .tracking(2)
                        .textCase(.uppercase)
                        .foregroundStyle(Luxury.gold)
                        .padding(.horizontal, layout.margin)
                        .padding(.top, 24)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: game.id)
        }
    }

    /// The selected game, even when the list on screen leaves it out (a search, a filter): the card is the selection's. With no
    /// selection, the list's first game.
    private func shownGame(in games: [Game]) -> Game? {
        if let id = selection.selectedID, let game = LibraryQuery.visible(model.games, hidden: selection.hiddenGames).first(where: { $0.id == id }) {
            return game
        }
        return games.first
    }

    // MARK: Keys and controller

    /// Up and down (and left and right, for a controller's stick) move the selection along the list on screen, one row at a time,
    /// stopping at the ends. Return, Esc and the controller's buttons are left to the window.
    private func navigate(_ input: ThemeNavigator.Input) -> Bool {
        guard case .move(let direction) = input else { return false }
        if selection.route == .settings {   // up and down change the pane
            _ = SettingsNavigation.move(direction, selection: selection)
            return true
        }
        let games = LuxuryCollection.games(for: selection.route, model: model, selection: selection, presentation: presentation)
        guard !games.isEmpty else { return true }
        let step = direction == .down || direction == .right ? 1 : -1
        if let index = games.firstIndex(where: { $0.id == selection.selectedID }) {
            selection.selectedID = games[min(max(index + step, 0), games.count - 1)].id
        } else {
            selection.selectedID = (step > 0 ? games.first : games.last)?.id
        }
        return true
    }
}
