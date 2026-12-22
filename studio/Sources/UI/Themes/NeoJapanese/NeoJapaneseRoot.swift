import SwiftUI

/// Neo Japanese (board 4): an editorial page on warm paper. A navigation line with the brand at the left and the places at the right,
/// ruled in ink; Home is the featured game composed over a vermilion disc with the recent games under a rule; the library, the
/// favorites, the recent games and the services are sections of the same page, each under its heading and rule. No sidebar, no bar
/// of tabs, no gradients. The window's own buttons stand where the board draws its three dots.
struct NeoJapaneseRoot: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    /// The game Home's row starts with. It follows the selection when the selection leaves the row (from the search, the library, the
    /// menus, or an arrow past the row's end), and stays while the selection moves inside the row, so a cover never jumps away from
    /// the pointer between the two clicks of a double click.
    @State private var shelfAnchor: Game.ID?
    /// The window's size, for the arrows (how many covers a row holds).
    @State private var windowSize = CGSize(width: 1440, height: 920)

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                NeoNavigation(compact: proxy.size.width < 1100)
                // A page turn: the old page leaves to the left, the new one comes from the right
                MotionStack(key: selection.route) { route in
                    page(route, size: proxy.size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .background(NeoPalette.paper)
        .foregroundStyle(NeoPalette.ink)
        .tint(NeoPalette.vermilionText)
        .ignoresSafeArea()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { windowSize = $0 }
        .themeWindow(trafficLights: NeoMetrics.trafficLights)
        .themeNavigator(presentation) { input in handle(input) }
        .onChange(of: selection.selectedID) { _, _ in shelfAnchor = currentAnchor() }
        .themeMotion(.neoJapanese)
    }

    @ViewBuilder private func page(_ route: StudioRoute, size: CGSize) -> some View {
        switch route {
        case .settings:
            NeoSettingsPage(size: size)
        case .activity, .devices, .engines:
            NeoServicePage(route: route)
        case .home:
            if model.games.isEmpty {
                welcome
            } else if let featured = ThemeLibrary.featured(model: model, selection: selection) {
                NeoHome(featured: featured, row: shelfRow(anchor: currentAnchor(), featured: featured), size: size) { selection.route = .recents }
            } else {
                // Every game hidden: Featured says so under its own heading (G11), never the Library's page
                NeoLibraryPage(route: .home, size: size)
            }
        case .library, .favorites, .recents:
            NeoLibraryPage(route: route, size: size)   // its own empty state; the Welcome page is Home's only (G06)
        }
    }

    /// No game yet (or the library still being read): the shared welcome, in the page's type and its near-black button.
    private var welcome: some View {
        WelcomeView(style: WelcomeStyle(titleFont: NeoType.pageTitle, titleTracking: -1.6, accent: NeoPalette.button, accentLabel: .white,
                                        text: NeoPalette.ink, buttonRadius: 4),
                    insets: EdgeInsets(top: 36, leading: NeoMetrics.margin, bottom: 48, trailing: NeoMetrics.margin))
    }

    // MARK: Home's row

    /// The recent games, the latest first (the order "01 / 10" counts in).
    private func recentOrder() -> [Game] {
        ThemeLibrary.recent(model: model, selection: selection, limit: Int.max)
    }

    /// Home's row in full: the anchor first, then the recent order without it. The view shows as many as the width holds.
    private func shelfRow(anchor: Game.ID?, featured: Game) -> [Game] {
        let recent = recentOrder()
        guard let first = recent.first(where: { $0.id == anchor }) ?? recent.first(where: { $0.id == featured.id }) else { return recent }
        return [first] + recent.filter { $0.id != first.id }
    }

    private var rowCapacity: Int {
        NeoMetrics.columns(width: windowSize.width - 2 * NeoMetrics.margin).count
    }

    /// The anchor the row has now: the stored one while the featured game is among the covers it shows, else the featured game.
    private func currentAnchor() -> Game.ID? {
        guard let featured = ThemeLibrary.featured(model: model, selection: selection) else { return nil }
        if let anchor = shelfAnchor, shelfRow(anchor: anchor, featured: featured).prefix(rowCapacity).contains(where: { $0.id == featured.id }) {
            return anchor
        }
        return featured.id
    }

    // MARK: Arrows, Return and a controller

    /// Home: left and right move along the row; past its end they go on in the recent order (the row then starts with the new game).
    /// The library pages: the four directions move in the grid. Return and A run the selected game's button there; on Home the hero's
    /// button is the window's default and takes Return itself. Esc and B are the window's (back to Home).
    private func handle(_ input: ThemeNavigator.Input) -> Bool {
        if selection.route == .settings, case .move(let direction) = input {   // up and down change the pane
            _ = SettingsNavigation.move(direction, selection: selection)
            return true
        }
        guard !model.games.isEmpty else { return false }
        switch input {
        case .move(let direction):
            switch selection.route {
            case .home:
                guard direction == .left || direction == .right, let featured = ThemeLibrary.featured(model: model, selection: selection) else {
                    return direction == .up || direction == .down   // one row: nothing above or below to reach, and nothing else moves
                }
                let row = Array(shelfRow(anchor: currentAnchor(), featured: featured).prefix(rowCapacity))
                guard let index = row.firstIndex(where: { $0.id == featured.id }) else { return false }
                let next = index + (direction == .right ? 1 : -1)
                if row.indices.contains(next) {
                    selection.selectedID = row[next].id
                } else {
                    let recent = recentOrder()
                    guard let position = recent.firstIndex(where: { $0.id == featured.id }) else { return true }
                    // Past the row's end: the next game of the recent order not shown; before its start: the one before the first
                    let target: Game? = direction == .right
                        ? recent.first(where: { game in !row.contains(where: { $0.id == game.id }) && (recent.firstIndex(where: { $0.id == game.id }) ?? 0) > position })
                        : (position > 0 ? recent[position - 1] : nil)
                    if let target {
                        shelfAnchor = target.id
                        selection.selectedID = target.id
                    }
                }
                return true
            case .library, .favorites, .recents:
                let games = ThemeLibrary.games(for: selection.route, model: model, selection: selection, presentation: presentation)
                guard !games.isEmpty else { return true }
                guard let index = games.firstIndex(where: { $0.id == selection.selectedID }) else {
                    selection.selectedID = games[0].id
                    return true
                }
                let columns = NeoMetrics.columns(width: windowSize.width - 2 * NeoMetrics.margin).count
                selection.selectedID = games[LibraryQuery.move(from: index, count: games.count, columns: columns, direction: direction)].id
                return true
            default:
                return false
            }
        case .primary:
            // Only a game the page lists: never one a filter, a search or Favorites leaves out (G08). Elsewhere the window decides
            // (on Home the hero's button is the default one and takes Return itself)
            guard [.library, .favorites, .recents].contains(selection.route) else { return false }
            guard let id = selection.selectedID,
                  let game = ThemeLibrary.games(for: selection.route, model: model, selection: selection, presentation: presentation).first(where: { $0.id == id })
            else { return true }
            presentation.perform(presentation.action(for: game), for: game)
            return true
        case .back:
            return false
        }
    }
}

// MARK: The navigation

/// The board's navigation line (x 54, 1332 wide, 83 tall, ruled 1.5 in ink): room for the window's buttons, the brand; then at the
/// right Featured (Home), Library, Favorites, the search, the destination and Settings, 32 apart. Activity joins them while a job
/// runs or waits. The line's empty paper moves the window.
struct NeoNavigation: View {
    /// A narrow window: Activity shows its dot and count without its word, the destination its symbol.
    var compact = false
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(\.themeMotion) private var motion
    @Namespace private var markerSpace
    /// The place the vermilion marker is under: it follows the route and slides from place to place.
    @State private var marked: StudioRoute?

    var body: some View {
        VStack(spacing: 0) {
            // The board's line, then tighter ones when the words are longer than the window has room for (German, French at 960
            // points): the gaps close, the destination keeps its symbol, Activity its dot and count (G30)
            ViewThatFits(in: .horizontal) {
                line(gap: 32, activityCompact: compact, destinationCompact: false)
                line(gap: 24, activityCompact: true, destinationCompact: true)
                line(gap: 16, activityCompact: true, destinationCompact: true, brandGap: 12)
            }
            .padding(.horizontal, NeoMetrics.margin)
            .frame(height: NeoMetrics.navHeight - NeoMetrics.rule)
            .background(Color.clear.contentShape(Rectangle()).windowDragArea())
            NeoRule().padding(.horizontal, NeoMetrics.margin)
        }
        .frame(height: NeoMetrics.navHeight)
        .onChange(of: selection.route) { _, route in withAnimation(motion.standard) { marked = route } }
    }

    private func line(gap: CGFloat, activityCompact: Bool, destinationCompact: Bool, brandGap: CGFloat = 32) -> some View {
        let activity = ActivityCount(model)
        return HStack(spacing: brandGap) {
            Color.clear.frame(width: 62, height: 13)   // the window's close, minimize and zoom buttons
                .accessibilityHidden(true)
            BrandMark(glyph: NeoPalette.vermilion, text: NeoPalette.ink)
            Spacer(minLength: 0)
            HStack(spacing: gap) {
                if activity.running > 0 || selection.route == .activity {
                    activityItem(activity, compact: activityCompact)
                }
                place(.home, title: Text("Featured"), line: gap)
                place(.library, title: Text(StudioRoute.library.title), line: gap)
                place(.favorites, title: Text(StudioRoute.favorites.title), line: gap)
                SearchButton { NeoGlyph(kind: .search) }
                    .buttonStyle(NeoNavButtonStyle())
                DestinationMenu { destination in
                    HStack(spacing: 10) {
                        NeoGlyph(kind: destination.neoIcon)
                        if !destinationCompact { Text(destination.title).font(NeoType.nav) }
                        NeoGlyph(kind: .chevronDown)
                    }
                    .foregroundStyle(NeoPalette.ink)
                    .contentShape(Rectangle())
                }
                SettingsButton { _ in NeoGlyph(kind: .gear) }
                    .buttonStyle(NeoNavButtonStyle(selected: selection.route == .settings))
                ProfileButton {
                    ProfileChip(avatar: ProfileAvatar(size: 28, ground: NeoPalette.ink, ink: NeoPalette.paper, font: NeoType.micro))
                }
            }
            .environment(\.barLook, BarLook(ground: NeoPalette.ink.opacity(0.07), openGround: NeoPalette.vermilion.opacity(0.14), ring: NeoPalette.vermilion, ink: NeoPalette.ink,
                                            bar: NeoPalette.paper, radius: 4))
            .fixedSize()
        }
    }

    private func place(_ route: StudioRoute, title: Text, line: CGFloat) -> some View {
        let selected = selection.route == route
        return Button { selection.route = route } label: { title }
            .buttonStyle(NeoNavButtonStyle(selected: selected))
            .overlay(alignment: .bottom) {
                // Under the words, out of the layout: one marker per line of the navigation, so only the line on screen has one
                if (marked ?? selection.route) == route {
                    Rectangle()
                        .fill(NeoPalette.vermilion)
                        .frame(height: 2)
                        .matchedGeometryEffect(id: "placeMarker\(Int(line))", in: markerSpace)
                        .offset(y: 7)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityInputLabels(route == .home ? [title, Text("Home")] : [title])   // Voice Control: Featured is Home (G29)
    }

    /// Activity, while there is something to follow: a vermilion dot and how many jobs run or wait.
    private func activityItem(_ activity: ActivityCount, compact: Bool) -> some View {
        Button { selection.route = .activity } label: {
            HStack(spacing: 8) {
                // The dot says that something runs; on the Activity page with nothing running, only the word, as the other places
                if activity.running > 0 { Circle().fill(NeoPalette.vermilion).frame(width: 7, height: 7) }
                if !compact || activity.running == 0 { Text("Activity") }
                if activity.running > 0 {
                    Text(verbatim: "\(activity.running)").font(NeoType.micro)
                }
            }
        }
        .buttonStyle(NeoNavButtonStyle(selected: selection.route == .activity))
        .accessibilityLabel(Text("Activity"))
        .accessibilityValue(activity.accessibilityValue)
        .accessibilityAddTraits(selection.route == .activity ? .isSelected : [])
    }
}
