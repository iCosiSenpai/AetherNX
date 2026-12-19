import SwiftUI

/// Library, Favorites and Recents: the covers in a grid across the window, over the same picture darkened a little more, with the page's
/// name, the search being applied, the filters, Add Games and the counter above, and the footer below. The arrows and a controller move
/// the outline across the grid (up from the first row reaches the nav), A runs the selected game's action, B goes back to Home; a click
/// selects, a double click opens Details. The grid scrolls to keep the selection in view and never runs under the footer.
struct ConsoleGridPage: View {
    let route: StudioRoute
    let metrics: ConsoleMetrics
    let zone: ConsoleZone
    var select: (Game) -> Void
    var perform: (ConsoleLegendRole) -> Void
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.themeMotion) private var motion
    /// The cover the outline (and, with the focus on the covers, the focus ring) is on: it follows the selection with the theme's spring.
    @State private var ringID: Game.ID?

    /// The smallest cover; the columns are as many as fit, and the covers share the spare width.
    static let minimumTile: CGFloat = 140
    static let rowGap: CGFloat = 28

    /// Library and Favorites end with the library's status (free space, folders not recognised), when there is one to show.
    @MainActor static func hasStatus(route: StudioRoute, model: AppModel) -> Bool {
        (route == .library || route == .favorites) && (!model.libraryFolders.isEmpty || !model.scanErrors.isEmpty)
    }

    static func columns(for width: CGFloat) -> Int {
        max(1, Int((width - 2 * ConsoleStyle.margin + ConsoleStyle.coverGap) / (minimumTile + ConsoleStyle.coverGap)))
    }

    var body: some View {
        let games = ThemeLibrary.games(for: route, model: model, selection: selection, presentation: presentation)
        let width = metrics.size.width
        let columns = Self.columns(for: width)
        let tile = ((width - 2 * ConsoleStyle.margin - CGFloat(columns - 1) * ConsoleStyle.coverGap) / CGFloat(columns)).rounded(.down)
        let selected = games.first { $0.id == selection.selectedID }
        let gridTop = ConsoleStyle.pageTop + metrics.stripHeader + 3
        ZStack(alignment: .topLeading) {
            header(games, selected: selected)
                .frame(width: width - 2 * ConsoleStyle.margin, height: metrics.stripHeader)
                .offset(x: ConsoleStyle.margin, y: ConsoleStyle.pageTop)
            Group {
                if games.isEmpty {
                    PageScroll(insets: EdgeInsets(top: 20, leading: ConsoleStyle.margin, bottom: 28, trailing: ConsoleStyle.margin)) {
                        VStack(alignment: .leading, spacing: 28) {
                            empty
                            if Self.hasStatus(route: route, model: model) {
                                status(showsProblems: !LibraryPageState.of(route, model: model, selection: selection, presentation: presentation).showsScanProblems)
                            }
                        }
                    }
                    .mask { ConsolePageMask() }
                    .frame(width: width, height: max(0, metrics.footerTop - gridTop))
                } else {
                    grid(games, columns: columns, tile: tile)
                        .frame(width: width, height: max(0, metrics.footerTop - gridTop))
                }
            }
            .offset(y: gridTop)
            ConsoleFooter(game: selected, roles: ConsoleLegend.roles(zone: zone, hasGame: selected != nil, canGoBack: true),
                          height: metrics.footerHeight, perform: perform)
                .frame(width: width - 2 * ConsoleStyle.margin)
                .offset(x: ConsoleStyle.margin, y: metrics.footerTop)
        }
        .frame(width: width, height: metrics.size.height, alignment: .topLeading)
    }

    private func header(_ games: [Game], selected: Game?) -> some View {
        HStack(spacing: 18) {
            Text(route.title)
                .font(ThemeFont.system(22, weight: 700))
                .tracking(-0.8)
                .accessibilityAddTraits(.isHeader)
            if !selection.query.isEmpty, route != .recents {   // Recents takes no search: no chip there (G36)
                Button { selection.query = "" } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: "“\(selection.query)”").lineLimit(1)
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                    }
                    .font(ThemeFont.system(14, weight: 560))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                }
                .buttonStyle(ConsoleButtonStyle(kind: .translucent))
                .accessibilityLabel(Text("Clear Search"))
                .accessibilityValue(Text(verbatim: selection.query))
            }
            Spacer(minLength: 0)
            if route != .recents, !model.games.isEmpty {
                LibraryFilterMenu(offersFavoritesOnly: route != .favorites) { isFiltering in
                    Image(systemName: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .font(.system(size: 19, weight: .regular))
                        .frame(width: 23, height: 23)
                        .foregroundStyle(Color.white)
                        .contentShape(Rectangle())
                }
                .opacity(ConsoleStyle.navOpacity)
            }
            AddGamesButton {
                Image(systemName: "plus").font(.system(size: 17, weight: .regular)).frame(width: 23, height: 23)
            }
            .buttonStyle(ConsoleButtonStyle(kind: .bare))
            .opacity(ConsoleStyle.navOpacity)
            if let selected, let index = games.firstIndex(where: { $0.id == selected.id }) {
                HStack(spacing: 0) {
                    Text(verbatim: ConsoleStyle.counter(index + 1))
                    Text(verbatim: "/").padding(.leading, 12.5).padding(.trailing, 13.5)
                    Text(verbatim: ConsoleStyle.counter(games.count))
                }
                .font(ThemeFont.system(12, weight: 650))
                .tracking(2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(index + 1) of \(games.count)"))
            } else if !games.isEmpty {
                Text(verbatim: ConsoleStyle.counter(games.count))
                    .font(ThemeFont.system(12, weight: 650))
                    .tracking(2)
                    .accessibilityLabel(Text("\(games.count) games"))
            }
        }
        .foregroundStyle(Color.white)
    }

    private func grid(_ games: [Game], columns: Int, tile: CGFloat) -> some View {
        let homonyms = LibraryQuery.homonyms(games)
        let focused = zone == .content
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(tile), spacing: ConsoleStyle.coverGap, alignment: .topLeading), count: columns),
                              alignment: .leading, spacing: Self.rowGap) {
                        ForEach(games) { game in
                            ConsoleGridTile(game: game, side: tile, selected: game.id == selection.selectedID, ringed: game.id == (ringID ?? selection.selectedID),
                                            focused: focused, homonym: homonyms[game.id]) {
                                select(game)
                            }
                            .id(game.id)
                        }
                    }
                    .padding(.top, 18)
                    if Self.hasStatus(route: route, model: model) {
                        status(showsProblems: true)
                            .padding(.top, 36)
                            .id(Self.statusID)
                    }
                }
                .padding(.horizontal, ConsoleStyle.margin)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
            // Covers scrolled up fade out under the page's header instead of being cut
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                    Color.black
                }
            }
            .onChange(of: zone) { _, zone in
                guard zone == .status else { return }
                withAnimation(motion.standard) { proxy.scrollTo(Self.statusID) }
            }
            .onChange(of: selection.selectedID) { _, id in
                withAnimation(motion.standard) { ringID = id }
                guard let id, games.contains(where: { $0.id == id }) else { return }
                withAnimation(motion.standard) { proxy.scrollTo(id) }
            }
            .onAppear {
                if let id = selection.selectedID, games.contains(where: { $0.id == id }) { proxy.scrollTo(id) }
            }
        }
    }

    private static let statusID = "console.library.status"

    /// The library's status (the shared `LibraryStatusFooter`) in white, with the focus ring when a controller is on it.
    private func status(showsProblems: Bool) -> some View {
        LibraryStatusFooter(showsProblems: showsProblems)
            .foregroundStyle(Color.white)
            .tint(Color.white)
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .frame(maxWidth: 720, alignment: .leading)
            .consoleFocusRing(zone == .status, cornerRadius: 12)
    }

    /// A page with nothing to show: the shared states in white, with the page's one button (A runs it too).
    private var empty: some View {
        LibraryEmptyPage(state: LibraryPageState.of(route, model: model, selection: selection, presentation: presentation), route: route,
                         style: ConsoleStyle.emptyPage)
    }
}

/// A cover of the grid with its name under it (and the folder's name when another game has the same name).
private struct ConsoleGridTile: View {
    let game: Game
    let side: CGFloat
    let selected: Bool
    /// The outline is on this cover now (it follows the selection in a short animation).
    let ringed: Bool
    let focused: Bool
    let homonym: String?
    var select: () -> Void
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 10) {
                ConsoleCover(game: game, side: side)
                    .overlay { if ringed { ConsoleSelectionRing(focused: focused) } }
                    .shadow(color: .white.opacity(ringed && focused ? 0.25 : 0), radius: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: game.name)
                        .font(ThemeFont.system(14, weight: selected ? 650 : 500))
                        .lineLimit(1)
                    if let homonym {
                        Text(verbatim: homonym).font(ThemeFont.system(12)).opacity(0.65).lineLimit(1)
                    }
                }
                .foregroundStyle(Color.white.opacity(selected ? 1 : 0.85))
                .frame(width: side, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ConsoleButtonStyle(kind: .bare))
        .gameItem(game, presentation: presentation)
        .help(Text(verbatim: game.name))
        .accessibilityElement(children: .ignore)
        .accessibilityAction(.default, select)   // the button's own press, which a replaced element loses
        .accessibilityLabel(Text(verbatim: homonym.map { "\(game.name), \($0)" } ?? game.name))
        .accessibilityValue(Text(verbatim: presentation.status(for: game)))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: Text("Details")) { presentation.open(.details(game.id)) }

    }
}

/// Activity, Devices and Engines: the service's own page (the same content as its sheet and its Settings pane) under the nav, its groups
/// on the theme's dark panels over the darkened picture, with the footer. The page scrolls across the whole window between its title and
/// the footer, its scroller at the window's edge; its rows line up with the title. The controller reaches it from the nav and B goes back.
struct ConsoleServicePage: View {
    let route: StudioRoute
    let metrics: ConsoleMetrics
    let focused: Bool
    var perform: (ConsoleLegendRole) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let width = metrics.size.width
        let top = ConsoleStyle.pageTop + metrics.stripHeader + 12
        ZStack(alignment: .topLeading) {
            Text(route.title)
                .font(ThemeFont.system(22, weight: 700))
                .tracking(-0.8)
                .foregroundStyle(Color.white)
                .frame(height: metrics.stripHeader)
                .accessibilityAddTraits(.isHeader)
                .offset(x: ConsoleStyle.margin, y: ConsoleStyle.pageTop)
            ServicePage(route: route, layout: StudioFormLayout(leading: ConsoleStyle.margin, trailing: ConsoleStyle.margin, top: 10, bottom: 28, maxWidth: 900))
                .frame(width: width, height: max(120, metrics.footerTop - top))
                .mask { ConsolePageMask() }
                .offset(y: top)
            ConsoleFooter(game: model.selectedGame, roles: [.back], height: metrics.footerHeight, perform: perform)
                .frame(width: width - 2 * ConsoleStyle.margin)
                .offset(x: ConsoleStyle.margin, y: metrics.footerTop)
        }
        .frame(width: width, height: metrics.size.height, alignment: .topLeading)
    }
}

/// Settings under the nav: "Settings" where the pages put their title, the panes as a column of the theme's capsules on the left (the
/// controller's up and down move along it, with the white focus ring), the open pane on the right on the dark panels, scrolling to the
/// window's edge, and the footer's legend (Back).
struct ConsoleSettingsPage: View {
    let metrics: ConsoleMetrics
    let focused: Bool
    var perform: (ConsoleLegendRole) -> Void
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection

    var body: some View {
        let width = metrics.size.width
        let top = ConsoleStyle.pageTop + metrics.stripHeader + 12
        let listWidth: CGFloat = width < 1100 ? 220 : 250
        ZStack(alignment: .topLeading) {
            Text(StudioRoute.settings.title)
                .font(ThemeFont.system(22, weight: 700))
                .tracking(-0.8)
                .foregroundStyle(Color.white)
                .frame(height: metrics.stripHeader)
                .accessibilityAddTraits(.isHeader)
                .offset(x: ConsoleStyle.margin, y: ConsoleStyle.pageTop)
            HStack(alignment: .top, spacing: 0) {
                SettingsPaneList(focused: focused, rowHeight: metrics.k < 0.5 ? 32 : 38)
                    .frame(width: listWidth)
                    .padding(.leading, ConsoleStyle.margin - 10)
                SettingsPaneContent(pane: selection.settingsPane,
                                    layout: StudioFormLayout(leading: 28, trailing: ConsoleStyle.margin, top: 6, bottom: 28, maxWidth: 760))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .mask { ConsolePageMask() }
            }
            .frame(width: width, height: max(120, metrics.footerTop - top), alignment: .topLeading)
            .offset(y: top)
            ConsoleFooter(game: model.selectedGame, roles: [.back], height: metrics.footerHeight, perform: perform)
                .frame(width: width - 2 * ConsoleStyle.margin)
                .offset(x: ConsoleStyle.margin, y: metrics.footerTop)
        }
        .frame(width: width, height: metrics.size.height, alignment: .topLeading)
    }
}

/// A page's scrolling content fades out at its top edge under the title, instead of being cut on a hard line.
struct ConsolePageMask: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 10)
            Color.black
        }
    }
}

/// Home with every game hidden: the shared state in white over the theme's dark backdrop, Show All Again (A runs it too).
struct ConsoleEmptyHome: View {
    let metrics: ConsoleMetrics
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        PageScroll(insets: ConsoleWelcome.insets) {
            LibraryEmptyPage(state: LibraryPageState.of(.home, model: model, selection: selection, presentation: presentation), route: .home,
                             style: ConsoleStyle.emptyPage)
        }
        .mask { ConsoleWelcome.underNav }
        .frame(width: metrics.size.width, height: metrics.size.height, alignment: .topLeading)
    }
}

/// No game to show: the shared first-run content (reading the library, Add Games, what a first build needs) on the theme's dark
/// picture-less backdrop, in white with the white capsule. It scrolls across the whole window, under the nav (where it fades out), its
/// scroller at the window's edge and its content in line with the pages' titles.
struct ConsoleWelcome: View {
    let metrics: ConsoleMetrics

    static let insets = EdgeInsets(top: ConsoleStyle.pageTop + 24, leading: ConsoleStyle.margin, bottom: 40, trailing: ConsoleStyle.margin)

    /// The content fades out where the nav is, instead of running under its words.
    static var underNav: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: ConsoleStyle.navHeight - 10)
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
            Color.black
        }
    }

    var body: some View {
        WelcomeView(style: WelcomeStyle(titleFont: ThemeFont.system(metrics.titleSize * 0.75, weight: 700), titleTracking: -2.2,
                                        accent: .white, accentLabel: ConsoleStyle.ink, text: .white, buttonRadius: 999),
                    insets: Self.insets)
            .mask { Self.underNav }
            .frame(width: metrics.size.width, height: metrics.size.height, alignment: .topLeading)
    }
}
