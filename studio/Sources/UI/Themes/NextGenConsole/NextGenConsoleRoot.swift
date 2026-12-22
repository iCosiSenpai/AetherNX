import SwiftUI

/// Where the keyboard's and a controller's focus is on a page of Next-Gen Console: the nav, the stage's buttons (Home only), the page's
/// content (the strip of covers, the grid, a service's panel), or the library's status under the grid (free space, folders not
/// recognised). Up and down move between them, left and right within one.
enum ConsoleZone: Equatable {
    case nav, actions, content, status
}

/// The focus: its zone, and the item it is on in the nav and on the stage. The content zone's item is the selected game.
struct ConsoleFocus: Equatable {
    var zone: ConsoleZone = .content
    var navItem: ConsoleNavItem = .route(.home)
    /// 0 the primary action, 1 Details, 2 the favorite.
    var action = 0
}

/// What the footer's legend lists for where the focus is.
enum ConsoleLegend {
    static func roles(zone: ConsoleZone, hasGame: Bool, canGoBack: Bool = false) -> [ConsoleLegendRole] {
        switch zone {
        case .nav, .actions: return [.select, .back]
        case .status: return [.reveal, .back]
        case .content:
            var roles: [ConsoleLegendRole] = hasGame ? [.primary, .details, .favorite] : []
            if canGoBack { roles.append(.back) }
            return roles
        }
    }
}

/// Next-Gen Console (board 2): one picture across the whole window — the selected game's — with the window's head over it, the game's
/// stage on the left, the strip of games and the controller legend at the bottom. Made for a controller as much as for the keyboard and
/// the mouse: the directions move the selection along the strip or the grid and move the focus between the nav, the stage and the covers;
/// A (Return) does what the focus is on, B (Esc) goes back a level. Library and Favorites are full-window grids; Recents, Activity,
/// Devices and Engines (View menu) are pages under the same nav.
struct NextGenConsoleRoot: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @State private var focus = ConsoleFocus()
    /// The window's width as last laid out: the grid's columns, for a direction read outside a draw.
    @State private var width: CGFloat = 1440
    @Environment(MotionGate.self) private var gate
    /// Where the one focus ring travels: between covers, tabs and the stage's buttons.
    @Namespace private var focusSpace

    var body: some View {
        GeometryReader { proxy in
            let metrics = ConsoleMetrics(size: proxy.size)
            let route = selection.route
            let featured = ThemeLibrary.featured(model: model, selection: selection)
            ZStack(alignment: .topLeading) {
                ConsoleBackdrop(game: featured, veil: route == .home || featured == nil ? 0 : route.showsGames ? 0.45 : 0.7)
                // A grid or a page comes in from 96 % as the one it replaces grows away (the theme's page move)
                MotionStack(key: route) { route in
                    page(route: route, featured: ThemeLibrary.featured(model: model, selection: selection), metrics: metrics)
                }
                ConsoleNav(width: proxy.size.width, focused: focus.zone == .nav ? focus.navItem : nil) { activateNav($0) }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .clipped()
            // The focus ring flies to where the focus goes, with the theme's slight overshoot
            .animation(motion.standard, value: focus)
        }
        .ignoresSafeArea()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .foregroundStyle(Color.white)
        .themeWindow(trafficLights: ConsoleStyle.trafficLights)
        .themeNavigator(presentation) { input in handle(input) }
        .onChange(of: selection.route) { _, _ in focus.zone = .content }
        .environment(\.consoleFocusSpace, focusSpace)
        .themeMotion(.nextGenConsole)
    }

    /// The theme's tokens as the gate allows them (the root reads its own: the environment it sets is for the views inside).
    private var motion: ThemeMotion { ThemeMotion.tokens(for: .nextGenConsole).resolved(for: gate.level) }

    @ViewBuilder
    private func page(route: StudioRoute, featured: Game?, metrics: ConsoleMetrics) -> some View {
        switch route {
        case .settings:
            ConsoleSettingsPage(metrics: metrics, focused: focus.zone == .content) { run($0) }
        case .activity, .devices, .engines:
            ConsoleServicePage(route: route, metrics: metrics, focused: focus.zone == .content) { run($0) }
        case .library, .favorites, .recents:
            // Each page of games keeps its own title and says what it is missing (no games, no favorites, nothing played…); the
            // Welcome page is Home's only (G06)
            ConsoleGridPage(route: route, metrics: metrics, zone: focus.zone, select: { choose($0) }, perform: { run($0) })
        case .home:
            if let featured {
                ConsoleHome(game: featured, metrics: metrics, zone: focus.zone, focusedAction: focus.zone == .actions ? focus.action : nil,
                            select: { choose($0) }, perform: { run($0) })
            } else if model.games.isEmpty {
                ConsoleWelcome(metrics: metrics)
            } else {
                ConsoleEmptyHome(metrics: metrics)   // every game hidden
            }
        }
    }

    // MARK: Mouse

    /// A click on a cover: it becomes the selection, and the focus goes back to the covers.
    private func choose(_ game: Game) {
        selection.selectedID = game.id
        focus.zone = .content
    }

    /// A legend entry clicked: what its button does.
    private func run(_ role: ConsoleLegendRole) {
        switch role {
        case .primary:
            guard let game = model.selectedGame else { return }
            presentation.perform(presentation.action(for: game), for: game)
        case .details:
            if let id = selection.selectedID { presentation.open(.details(id)) }
        case .favorite:
            if let id = selection.selectedID { selection.toggleFavorite(id) }
        case .select:
            _ = handle(.primary)
        case .reveal:
            if let folder = model.scanErrors.first?.folder { Finder.reveal(folder) }
        case .back:
            if !handle(.back) {
                if selection.route == .settings { selection.leaveSettings() }
                else if !selection.query.isEmpty { selection.query = "" } else { selection.route = .home }
            }
        }
    }

    // MARK: Keyboard and controller

    /// The window's arrows, Return and Esc, and a controller's directions, A and B. Everything is read live (the selection, the lists,
    /// the focus), never from the values of the last draw. False: the window does its shared thing (Esc clears a search, then goes Home).
    private func handle(_ input: ThemeNavigator.Input) -> Bool {
        switch input {
        case .move(let direction): return move(direction)
        case .primary: return activate()
        case .back:
            guard focus.zone != .content else { return false }
            focus.zone = .content
            return true
        }
    }

    private func move(_ direction: LibraryQuery.MoveDirection) -> Bool {
        let route = selection.route
        switch focus.zone {
        case .nav:
            let items = ConsoleNavItem.items(route: route, model: model)
            let index = items.firstIndex(of: focus.navItem) ?? 0
            switch direction {
            case .left: focus.navItem = items[max(0, index - 1)]
            case .right: focus.navItem = items[min(items.count - 1, index + 1)]
            case .down: focus.zone = route == .home && hasFeatured ? .actions : .content
            case .up: break
            }
            return true
        case .status:
            if direction == .up { focus.zone = .content }
            return true
        case .actions:
            switch direction {
            case .left: focus.action = max(0, focus.action - 1)
            case .right: focus.action = min(2, focus.action + 1)
            case .up: enterNav()
            case .down: focus.zone = .content
            }
            return true
        case .content:
            switch route {
            case .home:
                guard hasFeatured else {
                    if direction == .up { enterNav() }
                    return true
                }
                switch direction {
                case .left, .right: step(in: ConsoleHome.row(model: model, selection: selection), columns: .max, direction)
                case .up:
                    focus.action = 0
                    focus.zone = .actions
                case .down: break
                }
                return true
            case .library, .favorites, .recents:
                let games = ThemeLibrary.games(for: route, model: model, selection: selection, presentation: presentation)
                let columns = ConsoleGridPage.columns(for: width)
                let index = games.firstIndex { $0.id == selection.selectedID }
                if direction == .up, (index ?? 0) < columns { enterNav(); return true }
                // Down from the last row (or from an empty page): the library's status, when it has something to say
                if direction == .down, ConsoleGridPage.hasStatus(route: route, model: model),
                   games.isEmpty || index.map({ $0 / columns == (games.count - 1) / columns }) == true {
                    focus.zone = .status
                    return true
                }
                step(in: games, columns: columns, direction)
                return true
            case .settings:
                // Up and down change the pane; up from the first one reaches the nav
                if !SettingsNavigation.move(direction, selection: selection) { enterNav() }
                return true
            case .activity, .devices, .engines:
                if direction == .up { enterNav() }
                return true
            }
        }
    }

    /// Moves the selection along a list (`columns` per row; `.max` for a single row); with nothing of the list selected, the first.
    private func step(in games: [Game], columns: Int, _ direction: LibraryQuery.MoveDirection) {
        guard !games.isEmpty else { return }
        guard let index = games.firstIndex(where: { $0.id == selection.selectedID }) else {
            selection.selectedID = games[0].id
            return
        }
        let next = LibraryQuery.move(from: index, count: games.count, columns: min(columns, games.count), direction: direction)
        if next != index { selection.selectedID = games[next].id }
    }

    /// A or Return: the nav item, the stage button, or the selected game's primary action.
    private func activate() -> Bool {
        switch focus.zone {
        case .nav:
            activateNav(focus.navItem)
            return true
        case .actions:
            guard let game = ThemeLibrary.featured(model: model, selection: selection) else { return true }
            switch focus.action {
            case 0: presentation.perform(presentation.action(for: game), for: game)
            case 1: presentation.open(.details(game.id))
            default: selection.toggleFavorite(game.id)
            }
            return true
        case .status:
            if let folder = model.scanErrors.first?.folder { Finder.reveal(folder) }
            return true
        case .content:
            if selection.route.showsGames {
                // A page with nothing to show: A does its one button (Add Games, Show All Again, Show Library, Clear Filters)
                let state = LibraryPageState.of(selection.route, model: model, selection: selection, presentation: presentation)
                if state != .games {
                    switch state {
                    case .noGames: if model.engine != nil { model.chooseLibraryFolder(selectsGames: true) }
                    case .allHidden: selection.showAllHidden()
                    case .noFavorites, .nothingPlayed: selection.route = .library
                    case .noMatches: selection.gallery.resetFilters(); selection.query = ""
                    case .reading, .games: break
                    }
                    return true
                }
                if selection.route != .home {
                    // A grid: A is for the outlined game; with none of the page outlined yet, it outlines the first
                    let games = ThemeLibrary.games(for: selection.route, model: model, selection: selection, presentation: presentation)
                    guard let game = games.first(where: { $0.id == selection.selectedID }) else {
                        if let first = games.first { selection.selectedID = first.id }
                        return true
                    }
                    presentation.perform(presentation.action(for: game), for: game)
                    return true
                }
                guard let game = model.selectedGame else { return true }
                presentation.perform(presentation.action(for: game), for: game)
                return true
            }
            return false
        }
    }

    /// A nav item chosen (a click, A or Return): a tab goes to its page; the destination and the profile open their panels, which the
    /// controller moves in too; search, Activity and Settings open.
    private func activateNav(_ item: ConsoleNavItem) {
        switch item {
        case .route(let route):
            selection.route = route
            focus.zone = .content
        case .activity:
            selection.route = .activity
            focus.zone = .content
        case .search:
            if !model.games.isEmpty { presentation.open(.search) }
        case .destination:
            presentation.popover = .destination
            presentation.destinationHighlight = selection.destination
        case .profile:
            presentation.popover = .profile
            presentation.profileHighlight = presentation.profileItems.first
        case .preferences:
            presentation.openSettings()
            focus.zone = .content
        }
    }

    private func enterNav() {
        if selection.route == .settings {
            focus.navItem = .preferences
        } else {
            focus.navItem = .route(ConsoleNav.tabs(for: selection.route).contains(selection.route) ? selection.route : .home)
        }
        focus.zone = .nav
    }

    private var hasFeatured: Bool { ThemeLibrary.featured(model: model, selection: selection) != nil }
}
