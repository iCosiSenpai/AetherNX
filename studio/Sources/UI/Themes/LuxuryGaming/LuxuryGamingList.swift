import SwiftUI

/// The games Luxury Gaming's list shows on a route, in its order: Home (and the service pages beside it) the whole collection, the
/// games played latest first; Library the collection with the search, the filters and the order; Favorites and Recents their own.
@MainActor
enum LuxuryCollection {
    static func games(for route: StudioRoute, model: AppModel, selection: StudioSelection, presentation: StudioPresentation) -> [Game] {
        switch route {
        case .library, .favorites, .recents:
            ThemeLibrary.games(for: route, model: model, selection: selection, presentation: presentation)
        case .home, .activity, .devices, .engines, .settings:
            ThemeLibrary.recent(model: model, selection: selection, limit: .max)
        }
    }

    /// The list's name in its header ("LIBRARY / 10").
    static func title(for route: StudioRoute) -> String {
        switch route {
        case .favorites: String(localized: "Favorites")
        case .recents: String(localized: "Recents")
        default: String(localized: "Library")
        }
    }

    /// Short titles two of these games share ("Definitive Edition" after two series): those rows show the full name instead. Only the
    /// name and the metadata's subtitle are read, not the play log or the engines.
    static func sharedShortTitles(_ games: [Game], presentation: StudioPresentation) -> Set<String> {
        var seen = Set<String>(), shared = Set<String>()
        for game in games {
            let short = presentation.metadata(game).subtitle ?? game.name
            if !seen.insert(short).inserted { shared.insert(short) }
        }
        return shared
    }

    /// The list's routes: the ones whose card shows the selected game.
    static func showsCard(_ route: StudioRoute) -> Bool { route.showsGames }

    /// The window went to another place (the bar, the menus, a controller, the profile's panel; not a theme change): when the selected game
    /// is not in the place's list, the list's first game is selected, so the card beside the list is one of its rows.
    static func arrived(at route: StudioRoute, model: AppModel, selection: StudioSelection, presentation: StudioPresentation) {
        guard showsCard(route) else { return }
        let games = games(for: route, model: model, selection: selection, presentation: presentation)
        if let first = games.first, !games.contains(where: { $0.id == selection.selectedID }) { selection.selectedID = first.id }
    }
}

/// The list on the left: a header that stays (the list's name and count, the filters), then one row per game that scrolls on its own.
/// The list never moves when the selection changes unless the selected row is out of sight, and then only as far as it takes.
/// `rail`: covers only, for a narrow window; the header's button shows the titles again.
struct LuxuryGamingList: View {
    let games: [Game]
    let route: StudioRoute
    let rail: Bool
    /// The header's button that switches between the full list and covers only; nil when the window is wide enough for the full list.
    let toggle: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.themeMotion) private var motion
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var markSpace
    /// The row the gold mark is on: it follows the selection with the theme's curve and glides from row to row.
    @State private var markedID: Game.ID?
    @State private var position = ScrollPosition(idType: Game.ID.self)
    /// What the list shows of its rows, kept out of the view's state: scrolling does not redraw the list.
    @State private var viewport = LuxuryViewport()

    var body: some View {
        let homonyms = LibraryQuery.homonyms(model.games)
        let shared = LuxuryCollection.sharedShortTitles(games, presentation: presentation)
        VStack(alignment: .leading, spacing: 0) {
            header
            if route == .library || route == .favorites, !selection.query.isEmpty { searchLine }
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(games) { game in
                        let facts = presentation.facts(for: game)
                        LuxuryGamingRow(game: game, facts: facts, title: shared.contains(facts.shortTitle) ? facts.title : facts.shortTitle,
                                        note: homonyms[game.id], rail: rail,
                                        isSelected: game.id == selection.selectedID, marked: game.id == (markedID ?? selection.selectedID),
                                        markSpace: markSpace) { choose(game) }
                    }
                }
                .padding(.horizontal, rail ? 6 : 25)
                .padding(.bottom, 24)
                if !rail {
                    // Free space on the library's disk, and the folders the scan did not take as games (with Show in Finder)
                    LibraryStatusFooter()
                        .font(ThemeFont.system(13))
                        .foregroundStyle(Luxury.muted(Luxury.rowDetail, contrast))
                        .tint(Luxury.gold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 36)
                        .padding(.bottom, 28)
                }
            }
            .scrollIndicators(.automatic)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in
                let first = viewport.rect.height == 0 && rect.height > 0
                viewport.rect = rect
                if first { reveal(animated: false, centred: true) }   // a new structure, or a theme change: the selection is in sight
            }
            .onChange(of: selection.selectedID) { _, id in
                withAnimation(motion.standard) { markedID = id }
                reveal(animated: motion.quick != nil, centred: false)
            }
            .onChange(of: rail) { _, _ in reveal(animated: false, centred: true) }
            .onChange(of: route) { _, _ in
                // Another list: its selected row in sight, or its top when the selection is not in it
                if games.contains(where: { $0.id == selection.selectedID }) { reveal(animated: false, centred: true) } else { position.scrollTo(edge: .top) }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Luxury.listGround)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Luxury.hairline(0.078, contrast)).frame(width: 1).allowsHitTesting(false)
        }
    }

    // MARK: Header

    private var header: some View {
        let title = LuxuryCollection.title(for: route)
        return HStack(spacing: 0) {
            if !rail {
                Luxury.micro("\(title)\u{3000} /\u{3000} \(games.count)")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: title))
                    .accessibilityValue(Text(verbatim: "\(games.count)"))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
            }
            if let toggle {
                Button(action: toggle) {
                    LuxuryIcon(name: "sidebar.left", size: 16)
                }
                .buttonStyle(LuxuryPlainButtonStyle())
                .accessibilityLabel(rail ? Text("Show the Full List") : Text("Show Covers Only"))
                .help(rail ? Text("Show the Full List") : Text("Show Covers Only"))
                .padding(.trailing, rail ? 0 : 18)
            }
            if rail, !model.scanErrors.isEmpty || model.scanFailure != nil, let toggle {
                // Covers only: the library's problems are under the full list, so the rail says there are some (G13)
                Button(action: toggle) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(Luxury.warning)
                }
                .buttonStyle(LuxuryPlainButtonStyle())
                .accessibilityLabel(Text("Folders not recognised as games: \(model.scanErrors.count)"))
                .help(Text("Folders not recognised as games: \(model.scanErrors.count)"))
                .padding(.leading, 8)
            }
            if !rail, route != .recents, !model.games.isEmpty {
                // On Home the list is the whole collection in its own order: a filter or an order chosen here opens the Library. Recents
                // takes no filter (G25)
                LibraryFilterMenu(offersFavoritesOnly: route != .favorites) { isFiltering in
                    LuxuryLineIcon(kind: .sliders)
                        .foregroundStyle(isFiltering && (route == .library || route == .favorites) ? Luxury.gold : Luxury.ivory)
                        .contentShape(Rectangle())
                }
                .padding(.trailing, 1)   // the menu's button sits a point right of a plain view
            }
        }
        .foregroundStyle(Luxury.ivory)
        .frame(maxWidth: .infinity, alignment: rail ? .center : .leading)
        .frame(height: 21)
        .padding(.horizontal, rail ? 0 : 11)
        .padding(.top, 16)
        .padding(.bottom, 22)
        .padding(.horizontal, rail ? 0 : 25)
        .padding(.top, 17)
    }

    /// The search the library shows (from ⌘K's Show All), with the one button that clears it.
    private var searchLine: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).accessibilityHidden(true)
            Text(verbatim: "“\(selection.query)”").lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Button { selection.query = "" } label: { LuxuryIcon(name: "xmark.circle.fill", box: 16, size: 13) }
                .buttonStyle(LuxuryPlainButtonStyle())
                .accessibilityLabel(Text("Clear Search"))
                .help(Text("Clear Search"))
        }
        .font(ThemeFont.system(13))
        .foregroundStyle(Luxury.muted(Luxury.rowDetail, contrast))
        .padding(.horizontal, rail ? 13 : 36)
        .padding(.bottom, 12)
    }

    // MARK: Selection

    private func choose(_ game: Game) {
        selection.selectedID = game.id
        // Beside a service page the list still leads to the games: a row shows its card
        if !LuxuryCollection.showsCard(route) { selection.route = .home }
    }

    /// Scrolls only when the selected row is not wholly in sight, and only as far as it takes (`centred`: to the middle, for a list
    /// that has just appeared).
    private func reveal(animated: Bool, centred: Bool) {
        let visible = viewport.rect
        guard visible.height > 0, let id = selection.selectedID, let index = games.firstIndex(where: { $0.id == id }) else { return }
        let height = rail ? Luxury.railRowHeight : Luxury.rowHeight
        let top = CGFloat(index) * height, bottom = top + height - 1
        guard top < visible.minY || bottom > visible.maxY else { return }
        let target: CGFloat
        if centred { target = max(0, top - (visible.height - height) / 2) } else if top < visible.minY { target = top } else { target = bottom - visible.height + 1 }
        if animated {
            withAnimation(motion.quick) { position.scrollTo(y: target) }
        } else {
            position.scrollTo(y: target)
        }
    }
}

/// The list's visible rectangle, as its scroll view last reported it.
final class LuxuryViewport {
    var rect: CGRect = .zero
}

/// One game in the list: its cover, its short title and its play time (or its state when never played). The selected one has the
/// champagne tint, a 3-point champagne stroke on its left and a champagne title.
struct LuxuryGamingRow: View {
    let game: Game
    let facts: GameFacts
    /// The short title, or the full name where two rows would show the same short title.
    let title: String
    /// The folder's name, for two games with one name.
    let note: String?
    let rail: Bool
    let isSelected: Bool
    /// The gold mark at the row's edge is here now (it glides between rows in `markSpace`).
    var marked = false
    var markSpace: Namespace.ID?
    let action: () -> Void
    @Environment(StudioPresentation.self) private var presentation
    @Environment(StudioSelection.self) private var selection
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.themeMotion) private var motion
    @Environment(MotionGate.self) private var gate
    @State private var hovering = false

    var body: some View {
        let detail = facts.playTime ?? presentation.status(for: game)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2, bottomTrailingRadius: 10, topTrailingRadius: 10,
                                           style: .continuous)
        Button(action: action) {
            content(detail: detail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: (rail ? Luxury.railRowHeight : Luxury.rowHeight) - 1, alignment: .topLeading)
                .padding(.bottom, 1)
                .background {
                    if isSelected { shape.fill(Luxury.selectedRow) }
                }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Luxury.hairline(0.063, contrast)).frame(height: 1)
                }
                .clipShape(isSelected ? AnyShape(shape) : AnyShape(Rectangle()))   // only the selected row is rounded
                .overlay(alignment: .leading) {
                    // Outside the clip, so it is seen on its way from the row it leaves
                    if marked {
                        let mark = UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2, style: .continuous)
                            .fill(Luxury.gold)
                            .frame(width: 3)
                            .padding(.bottom, 1)
                        if let markSpace { mark.matchedGeometryEffect(id: "listMark", in: markSpace) } else { mark }
                    }
                }
        }
        .buttonStyle(LuxuryRowButtonStyle(isSelected: isSelected))
        .onHover { inside in withAnimation(motion.quick) { hovering = inside } }
        .focusable(false)   // the arrow keys move along the list; Tab goes to the card's buttons
        .gameItem(game, presentation: presentation)
        .accessibilityElement(children: .ignore)
        .accessibilityAction(.default, action)   // the button's own press, which a replaced element loses
        .accessibilityLabel(Text(verbatim: note.map { "\(game.name), \($0)" } ?? game.name))
        .accessibilityValue(Text(verbatim: detail))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .help(Text(verbatim: game.name))
    }

    @ViewBuilder
    private func content(detail: String) -> some View {
        if rail {
            cover.frame(maxWidth: .infinity).padding(.top, 7)
        } else {
            HStack(alignment: .top, spacing: 15) {
                cover.padding(.top, 11)
                VStack(alignment: .leading, spacing: 5) {
                    // Under the pointer the ivory brightens and the title moves four points right
                    Text(verbatim: title)
                        .font(ThemeFont.system(15, weight: 510))
                        .foregroundStyle(isSelected ? Luxury.gold : hovering ? Color.white : Luxury.ivory)
                        .offset(x: hovering && !isSelected && gate.level == .full ? 4 : 0)
                    Text(verbatim: note.map { "\(detail) · \($0)" } ?? detail)
                        .truncationMode(note == nil ? .tail : .middle)   // a folder's name differs at its end
                        .font(ThemeFont.system(13))
                        .foregroundStyle(Luxury.muted(Luxury.rowDetail, contrast))
                }
                .lineLimit(1)
                .padding(.top, 21)
            }
            .padding(.horizontal, 12)
        }
    }

    private var cover: some View {
        ThemeArtwork(game: game, kind: .square) { LuxuryCoverPlaceholder(game: game, fontSize: 20) }
            .frame(width: 58, height: 58)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Where a game has no picture: a dark square with its initials in Georgia, in champagne, and a hairline border.
struct LuxuryCoverPlaceholder: View {
    let game: Game
    var fontSize: CGFloat = 56

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x26262A), Color(hex: 0x1C1C1F)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(verbatim: ArtworkPlaceholder.initials(game.name))
                .font(ThemeFont.georgia(fontSize))
                .foregroundStyle(Luxury.gold.opacity(0.8))
                .minimumScaleFactor(0.4)
                .padding(6)
        }
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .accessibilityHidden(true)
    }
}
