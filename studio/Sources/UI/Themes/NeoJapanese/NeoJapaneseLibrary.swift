import SwiftUI

// Neo Japanese's library pages and covers: each route that lists games is an editorial section — a micro line, a heading, the
// filters, a rule — over a grid of the same covers as Home's row.

/// A game's cover with its caption: radius 3, the selected one ringed in vermilion 4 points outside with its caption in vermilion.
/// A click selects it, a double click runs its button, the context menu reaches Details and its sections. VoiceOver reads the full name.
struct NeoCoverTile: View {
    let game: Game
    let size: CGFloat
    let caption: String
    var homonym: String? = nil
    let selected: Bool
    /// The vermilion ring is on this cover now (it moves from cover to cover in `ringSpace`); without a space it follows `selected`.
    var ringed: Bool?
    var ringSpace: Namespace.ID?
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.themeMotion) private var motion
    @Environment(MotionGate.self) private var gate
    @State private var hovering = false

    var body: some View {
        let action = presentation.action(for: game)
        Button { selection.selectedID = game.id } label: {
            VStack(alignment: .leading, spacing: NeoMetrics.captionGap) {
                ThemeArtwork(game: game, kind: .square) { NeoCoverPlaceholder(game: game) }
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    // Under the pointer: a 2-point ink border, and the cover lifts a point
                    .overlay { RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(NeoPalette.ink, lineWidth: 2).opacity(hovering ? 1 : 0) }
                    .offset(y: hovering && gate.level == .full ? -1 : 0)
                    .overlay {
                        if ringed ?? selected {
                            // CSS `outline: 3px solid; outline-offset: 4px` around a radius of 3: the ring follows the corner
                            let ring = RoundedRectangle(cornerRadius: 3, style: .continuous).inset(by: -5.5).stroke(NeoPalette.vermilion, lineWidth: 3)
                            if let ringSpace { ring.matchedGeometryEffect(id: "neoRing", in: ringSpace) } else { ring }
                        }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: caption)
                        .font(NeoType.caption)
                        .tracking(-0.24)
                        .foregroundStyle(selected ? NeoPalette.vermilionText : NeoPalette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if Self.showsStatus(action) {
                        // A build running or waiting, or something to resolve: the state, in the micro line's vermilion
                        Text(verbatim: presentation.status(for: game).uppercased(with: .current))
                            .font(NeoType.micro)
                            .tracking(1)
                            .foregroundStyle(NeoPalette.vermilionText)
                            .lineLimit(2)   // "ERFORDERT DEINE SCHLÜSSEL" is wider than a cover: two lines, not a cut state
                            .truncationMode(.tail)
                    }
                    if let homonym {
                        Text(verbatim: homonym)
                            .font(ThemeFont.system(12))
                            .foregroundStyle(NeoPalette.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(width: size, alignment: .leading)
            }
        }
        .buttonStyle(NeoTileStyle())
        .onHover { inside in withAnimation(motion.quick) { hovering = inside } }
        .gameItem(game, presentation: presentation)
        .accessibilityLabel(Text(verbatim: homonym.map { "\(game.name), \($0)" } ?? game.name))
        .accessibilityValue(Text(verbatim: presentation.status(for: game)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(Text("Double-click: \(Text(action.title))"))
        .accessibilityAction(named: Text(action.title)) { presentation.perform(presentation.action(for: game), for: game) }
        .help(Text(verbatim: game.name))

    }
}

extension NeoCoverTile {
    /// The states a cover names under its caption: the ones that need a look (a build in progress, something to resolve). Ready and
    /// to-prepare games say nothing there; their button says it.
    static func showsStatus(_ action: GameAction) -> Bool {
        switch action {
        case .showProgress, .resolve: true
        default: false
        }
    }
}

/// A cover's states: a hover lifts the picture's tone a little, a press settles it; the system's focus ring marks keyboard focus,
/// apart from the vermilion selection.
struct NeoTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        NeoTileBody(configuration: configuration)
    }
}

private struct NeoTileBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false

    var body: some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.06 : hovering ? 0.03 : 0)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// A cover with no picture: deeper paper, the initials in ink, a thin rule — the page's own materials.
struct NeoCoverPlaceholder: View {
    let game: Game

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            NeoPalette.paperDeep
            Text(verbatim: ArtworkPlaceholder.initials(game.name))
                .font(ThemeFont.system(44, weight: 800))
                .tracking(-2)
                .foregroundStyle(NeoPalette.ink)
                .minimumScaleFactor(0.3)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(NeoPalette.vermilion).frame(width: 18, height: 3).padding(14)
        }
        .accessibilityHidden(true)
    }
}

// MARK: Pages

/// The library, the favorites or the recent games, as a section of the page: its micro line and heading, the search in use, the filters
/// and Add Games, a rule, then the grid. Arrows move in the grid; the selection is kept in view.
struct NeoLibraryPage: View {
    let route: StudioRoute
    /// The window's size: the grid's columns, and whether the selected cover is in view without scrolling.
    let size: CGSize
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.themeMotion) private var motion
    @Namespace private var ringSpace
    /// The cover the vermilion ring is on: it follows the selection and moves from cover to cover.
    @State private var ringID: Game.ID?

    var body: some View {
        let games = ThemeLibrary.games(for: route, model: model, selection: selection, presentation: presentation)
        let inner = size.width - 2 * NeoMetrics.margin
        let columns = NeoMetrics.columns(width: inner)
        let captions = NeoCaptions(model: model, selection: selection, presentation: presentation)
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    NeoPageHeader(route: route, count: games.count)
                    NeoRule().padding(.top, 22)
                    if games.isEmpty {
                        emptyState
                            .padding(.top, 34)
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(columns.size), spacing: NeoMetrics.coverGap, alignment: .top), count: columns.count),
                                  alignment: .leading, spacing: 34) {
                            ForEach(games) { game in
                                NeoCoverTile(game: game, size: columns.size, caption: captions.caption(for: game), homonym: captions.homonyms[game.id],
                                             selected: game.id == selection.selectedID, ringed: game.id == (ringID ?? selection.selectedID),
                                             ringSpace: ringSpace)
                                    .id(game.id)
                            }
                        }
                        .padding(.top, 34)
                    }
                    // The library's disk and the folders the scan did not recognise, under the section's closing rule
                    if !model.libraryFolders.isEmpty || !model.scanErrors.isEmpty {
                        NeoRule().padding(.top, 44)
                        LibraryStatusFooter(showsProblems: !games.isEmpty || !LibraryPageState.of(route, model: model, selection: selection, presentation: presentation).showsScanProblems)
                            .foregroundStyle(NeoPalette.ink)
                            .tint(NeoPalette.ink)
                            .padding(.top, 14)
                    }
                }
                .padding(.horizontal, NeoMetrics.margin)
                .padding(.bottom, 48)
            }
            .scrollContentBackground(.hidden)
            .onChange(of: selection.selectedID) { _, id in
                withAnimation(motion.standard) { ringID = id }
                guard let id, games.contains(where: { $0.id == id }) else { return }
                withAnimation(motion.standard) { proxy.scrollTo(id) }
            }
            .onAppear {
                // The selected game in view: left where it is when the first screen shows it; just under the first screen, the page
                // moves only as far as it must (the heading stays as visible as it can); further down, it comes to the middle
                guard let id = selection.selectedID, let index = games.firstIndex(where: { $0.id == id }) else { return }
                let rowPitch = columns.size + NeoMetrics.captionGap + NeoMetrics.captionHeight + 34
                let bottom = Self.gridTop + CGFloat(index / columns.count + 1) * rowPitch
                let viewport = size.height - NeoMetrics.navHeight
                if bottom > viewport { proxy.scrollTo(id, anchor: bottom - viewport < viewport / 2 ? .bottom : .center) }
            }
        }
    }

    /// Where the grid starts under the navigation: the section's head, its rule and the space under it.
    static let gridTop: CGFloat = 200

    /// A page with nothing to show: the shared states in the page's ink, with its near-black button.
    private var emptyState: some View {
        LibraryEmptyPage(state: LibraryPageState.of(route, model: model, selection: selection, presentation: presentation), route: route,
                         style: WelcomeStyle(titleFont: ThemeFont.system(24, weight: 700), titleTracking: -0.6, accent: NeoPalette.button,
                                             accentLabel: .white, text: NeoPalette.ink, buttonRadius: 4))
    }
}

/// A section's head: the count in the micro line, the heading, the search in use, the filters and Add Games.
struct NeoPageHeader: View {
    let route: StudioRoute
    var count: Int?
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let count {
                NeoMicroLine(figure: String(localized: "Games: \(count)").uppercased(with: .current))   // no plural form to get wrong ("1 games")
            }
            HStack(alignment: .lastTextBaseline, spacing: 24) {
                Text(route == .home ? "Featured" : route.title)
                    .font(NeoType.pageTitle)
                    .tracking(-1.6)
                    .foregroundStyle(NeoPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if route.showsGames, route != .home {
                    if !selection.query.isEmpty, route != .recents {   // Recents takes no search (G36)
                        Button { selection.query = "" } label: {
                            HStack(spacing: 8) {
                                Text(verbatim: "“\(selection.query)”")
                                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(NeoNavButtonStyle(selected: true))
                        .accessibilityLabel(Text("Clear the search “\(selection.query)”"))
                    }
                    if route != .recents, !model.games.isEmpty {
                        LibraryFilterMenu(offersFavoritesOnly: route != .favorites) { isFiltering in
                            HStack(spacing: 8) {
                                NeoGlyph(kind: .filter, size: 19)
                                Text("Filters")
                                if isFiltering { Circle().fill(NeoPalette.vermilion).frame(width: 6, height: 6) }
                            }
                            .font(NeoType.nav)
                            .foregroundStyle(isFiltering ? NeoPalette.vermilionText : NeoPalette.ink)
                            .contentShape(Rectangle())
                        }
                    }
                    AddGamesButton {
                        HStack(spacing: 8) {
                            NeoGlyph(kind: .plus, size: 17)
                            Text("Add Games…")
                        }
                    }
                    .buttonStyle(NeoButtonStyle(kind: .outline))
                }
            }
        }
        .padding(.top, 38)
    }
}

/// Activity, Devices and Engines in the page's frame: the section's head and rule, then the service's own content, which scrolls across
/// the whole page under the rule (its scroller at the window's edge), its rows in line with the heading.
struct NeoServicePage: View {
    let route: StudioRoute

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                NeoPageHeader(route: route)
                NeoRule().padding(.top, 22)
            }
            .padding(.horizontal, NeoMetrics.margin)
            ServicePage(route: route, layout: StudioFormLayout(leading: NeoMetrics.margin, trailing: NeoMetrics.margin, top: 22, bottom: 48, maxWidth: 860))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// Settings as a section of the page: its head and rule, then an index of the panes (numbered in the micro line's vermilion) beside the
/// open pane, whose groups sit on paper ruled in the page's warm grey.
struct NeoSettingsPage: View {
    let size: CGSize
    @Environment(StudioSelection.self) private var selection

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                NeoPageHeader(route: .settings)
                NeoRule().padding(.top, 22)
            }
            .padding(.horizontal, NeoMetrics.margin)
            HStack(alignment: .top, spacing: 0) {
                SettingsPaneList(numbered: true, rowHeight: 36)
                    .frame(width: size.width < 1100 ? 220 : 250)
                    .padding(.leading, NeoMetrics.margin - 10)
                    .padding(.top, 16)
                SettingsPaneContent(pane: selection.settingsPane,
                                    layout: StudioFormLayout(leading: 30, trailing: NeoMetrics.margin, top: 22, bottom: 48, maxWidth: 760))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}
