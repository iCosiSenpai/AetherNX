import SwiftUI

/// Apple Premium (reference 1): a sidebar of places at full height, and beside it the content under its nav row — Home with the
/// featured game's banner and the recent games, the library pages as grids of covers, Activity, Devices and Engines as their pages.
/// Below a useful width the sidebar keeps its symbols only (⌃⌘S does the same at any width), so every place stays one click away.
/// The window's own buttons are moved to where the board draws its dots.
struct ApplePremiumRoot: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    /// The window's width as last laid out, for the arrows' column count (the handler reads it when a key comes).
    @State private var windowWidth: CGFloat = 1440
    /// The person's choice to keep the sidebar to its symbols (⌃⌘S), kept between launches. (Not SceneStorage: a view hosted outside the
    /// app's scenes — the snapshot tool, the checks — must not depend on one; the key has no dot, so @AppStorage observes only it.)
    @AppStorage(ApplePremium.sidebarCollapsedKey) private var sidebarCollapsed = false
    @AppStorage(ApplePremium.sidebarExpandedKey) private var sidebarExpanded = false

    var body: some View {
        GeometryReader { proxy in
            let layout = Layout(windowWidth: proxy.size.width, collapsed: sidebarCollapsed, expanded: sidebarExpanded)
            HStack(spacing: 0) {
                ApplePremiumSidebar(compact: layout.compactSidebar)
                    .frame(width: layout.sidebarWidth)
                VStack(alignment: .leading, spacing: 0) {
                    ApplePremiumNavBar(route: selection.route)
                        .padding(.horizontal, ApplePremium.margin)
                    // A page rises a little as it fades in (the theme's page move); the route changes at once, so nothing re-lays out under it
                    MotionStack(key: selection.route) { route in
                        page(route, contentWidth: layout.contentWidth, windowHeight: proxy.size.height)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onChange(of: proxy.size.width, initial: true) { _, width in
                windowWidth = width
                let narrow = width < ApplePremium.fullSidebarMinWindow
                if presentation.windowIsNarrow != narrow { presentation.windowIsNarrow = narrow }   // View › Show/Hide Sidebar reads it
            }
        }
        .background(ApplePremium.window)
        .ignoresSafeArea()
        .themeWindow(trafficLights: ApplePremium.trafficLights)
        .themeNavigator(presentation) { input in handle(input) }
        .environment(\.barLook, BarLook(ground: ApplePremium.blue.opacity(0.08), openGround: ApplePremium.blue.opacity(0.16), ring: ApplePremium.blue, ink: ApplePremium.ink,
                                        bar: ApplePremium.window, radius: 14))
        .themeMotion(.applePremium)
    }

    /// Where the columns go at a window width.
    struct Layout {
        var compactSidebar: Bool
        var sidebarWidth: CGFloat
        /// The content between its margins.
        var contentWidth: CGFloat

        init(windowWidth: CGFloat, collapsed: Bool, expanded: Bool = false) {
            compactSidebar = collapsed || (windowWidth < ApplePremium.fullSidebarMinWindow && !expanded)
            sidebarWidth = compactSidebar ? ApplePremium.railWidth : ApplePremium.sidebarWidth
            contentWidth = max(1, windowWidth - sidebarWidth - 2 * ApplePremium.margin)
        }
    }

    @ViewBuilder
    private func page(_ route: StudioRoute, contentWidth: CGFloat, windowHeight: CGFloat) -> some View {
        if route == .settings {
            ApplePremiumSettingsPage()
        } else if !route.showsGames {
            ServicePage(route: route, layout: StudioFormLayout(leading: ApplePremium.margin, trailing: ApplePremium.margin, top: 4))
        } else if route == .home, case let state = LibraryPageState.of(route, model: model, selection: selection, presentation: presentation), state != .games {
            // Home: the Welcome page with no game at all; every game hidden says so, with Show All Again
            let insets = EdgeInsets(top: 8, leading: ApplePremium.margin, bottom: 40, trailing: ApplePremium.margin)
            if state.isWelcome {
                WelcomeView(style: ApplePremium.welcome, insets: insets)
            } else {
                PageScroll(insets: insets) { LibraryEmptyPage(state: state, route: route, style: ApplePremium.emptyPage) }
            }
        } else if route == .home {
            ApplePremiumHome(width: contentWidth, windowHeight: windowHeight)
        } else {
            ApplePremiumGamesPage(route: route, width: contentWidth)
        }
    }

    // MARK: Keys and a controller

    /// Home: left and right walk the recent games, the banner following. The library pages: the arrows move across the grid. Return or
    /// A runs the selected game's primary action on the game pages. Everything else is the window's.
    private func handle(_ input: ThemeNavigator.Input) -> Bool {
        let route = selection.route
        if route == .settings, case .move(let direction) = input {   // up and down change the pane; nothing is above the list
            _ = SettingsNavigation.move(direction, selection: selection)
            return true
        }
        guard route.showsGames, !model.games.isEmpty else { return false }
        switch input {
        case .move(let direction):
            let list: [Game]
            let columns: Int
            if route == .home {
                guard direction == .left || direction == .right else { return false }
                list = ThemeLibrary.recent(model: model, selection: selection, limit: model.games.count)
                columns = list.count
            } else {
                list = ThemeLibrary.games(for: route, model: model, selection: selection, presentation: presentation)
                columns = ApplePremium.columns(for: Layout(windowWidth: windowWidth, collapsed: sidebarCollapsed, expanded: sidebarExpanded).contentWidth)
            }
            guard !list.isEmpty else { return false }
            guard let index = list.firstIndex(where: { $0.id == selection.selectedID }) else {
                selection.selectedID = list[0].id
                return true
            }
            selection.selectedID = list[LibraryQuery.move(from: index, count: list.count, columns: columns, direction: direction)].id
            return true
        case .primary:
            let game: Game?
            if route == .home {
                game = ThemeLibrary.featured(model: model, selection: selection)
            } else {
                game = ThemeLibrary.games(for: route, model: model, selection: selection, presentation: presentation)
                    .first { $0.id == selection.selectedID }
            }
            guard let game else { return false }
            presentation.perform(presentation.action(for: game), for: game)
            return true
        case .back:
            return false
        }
    }
}
