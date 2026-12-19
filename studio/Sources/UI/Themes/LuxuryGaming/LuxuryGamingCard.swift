import CoreText
import SwiftUI

/// Where the card's pieces go for the space it has. At the board's size (1059 × 836) every value is the board's. A taller card grows
/// the artwork and keeps the footer on the lower edge; a shorter one shrinks the artwork and the gaps so the footer still fits down to
/// the smallest window; a narrower one sets a smaller cover and title and the facts two by two. When the content is still taller than
/// the card, the card scrolls as one column (the footer follows the buttons, never under them).
struct LuxuryCardLayout: Equatable {
    var width: CGFloat
    var height: CGFloat

    /// The column's side margin: the board's 50, less in a narrow card.
    var margin: CGFloat { width >= 760 ? 50 : 28 }
    /// The width of the column (cover, title, facts, buttons, footer), capped so a wide window does not stretch the facts apart.
    var content: CGFloat { max(min(width - 2 * margin, 1200), 240) }
    /// 1 at the board's height and above, 0 at the smallest window's (556 under the bar): how much of the board's vertical room there is.
    private var room: CGFloat { min(max((height - 556) / (836 - 556), 0), 1) }
    /// The artwork: 435 at the board's height, more in a taller card, down to 240 in the smallest.
    var artHeight: CGFloat { height >= 836 ? min(435 + (height - 836) * 0.7, 760) : 240 + 195 * room }
    var cover: CGFloat { content >= 760 ? 190 : content >= 560 ? 156 : 124 }
    var gap: CGFloat { content >= 760 ? 29 : 22 }
    var titleSize: CGFloat { content >= 760 ? 48 : content >= 560 ? 40 : 34 }
    /// The cover's top: its lower edge is 28 below the artwork's, as on the board (273 + 190 = 435 + 28).
    var headTop: CGFloat { artHeight + 28 - cover }
    /// The four facts in one row, or two by two.
    var factsInGrid: Bool { content < 780 }   // the four columns need about 780 points for English values; below, 2 × 2
    var footerStacked: Bool { content < 500 }

    /// The board's gaps (41 above the facts, 32 above the buttons, 31 under the footer), tighter in a short card.
    var statsGap: CGFloat { 28 + 13 * room }
    var actionsGap: CGFloat { 24 + 8 * room }
    var bottomMargin: CGFloat { 16 + 15 * room }
    var statsHeight: CGFloat { factsInGrid ? 179 : 98 }
    var footerHeight: CGFloat { footerStacked ? 23 + 3 * 21 + 2 * 14 : 44 }
    /// From the cover's top to the buttons' lower edge.
    var bodyHeight: CGFloat { cover + statsGap + statsHeight + actionsGap + 52 }
    /// Between the buttons and the footer: what is left above the footer and its bottom margin, at least 24 to 40.
    var footerGap: CGFloat { max(24 + 16 * room, height - headTop - bodyHeight - footerHeight - bottomMargin) }
}

/// The selected game's card: the wide artwork fading into the ground, the cover with the platform and the title, the four facts, the
/// game's buttons and the footer's links to Saves, Play Options and the builds.
struct LuxuryGamingCard: View {
    let game: Game
    let layout: LuxuryCardLayout
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        let facts = presentation.facts(for: game)
        let note = LibraryQuery.homonyms(model.games)[game.id]
        ScrollView(.vertical) {
            ZStack(alignment: .topLeading) {
                LuxuryCardArtwork(game: game)
                    .frame(width: layout.width, height: layout.artHeight)
                VStack(alignment: .leading, spacing: 0) {
                    LuxuryCardHead(game: game, facts: facts, note: note, layout: layout)
                    LuxuryGamingStats(facts: facts, width: layout.content, grid: layout.factsInGrid)
                        .padding(.top, layout.statsGap)
                    LuxuryCardActions(game: game)
                        .padding(.top, layout.actionsGap)
                    LuxuryCardFooter(game: game, stacked: layout.footerStacked)
                        .padding(.top, layout.footerGap)
                }
                .frame(width: layout.content, alignment: .leading)
                .padding(.leading, layout.margin)
                .padding(.top, layout.headTop)
                .padding(.bottom, layout.bottomMargin)
            }
            .frame(width: layout.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.automatic)
    }
}

/// The wide picture at the board's focus (50% 16%), with the board's two gradients: the ground rising from the bottom to 61%, and a
/// 52% shade from the left fading by 70%. Where the game has no picture, the board's dark teal ground.
private struct LuxuryCardArtwork: View {
    let game: Game

    var body: some View {
        ZStack {
            Luxury.artGround
            ThemeArtwork(game: game, kind: .wide, position: .css(50, 16)) { Color.clear }
            LinearGradient(stops: [.init(color: Luxury.ground.opacity(0.518), location: 0), .init(color: Luxury.ground.opacity(0), location: 0.7)],
                           startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [.init(color: Luxury.ground, location: 0), .init(color: Luxury.ground.opacity(0), location: 0.61)],
                           startPoint: .bottom, endPoint: .top)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// The cover and, beside it and level with its lower edge, the platform in champagne and the title in Georgia. A title with a series
/// and a subtitle sets them on two lines; any other wraps where the words fall. A title too tall for the cover grows upward, over the
/// artwork, so the facts below never move.
private struct LuxuryCardHead: View {
    let game: Game
    let facts: GameFacts
    /// The folder's name, for two games with one name: after the platform.
    let note: String?
    let layout: LuxuryCardLayout

    var body: some View {
        let size = layout.titleSize
        let title = facts.franchise.flatMap { franchise in facts.subtitle.map { "\(franchise)\n\($0)" } } ?? facts.title
        HStack(alignment: .bottom, spacing: layout.gap) {
            ThemeArtwork(game: game, kind: .square) { LuxuryCoverPlaceholder(game: game, fontSize: layout.cover * 0.3) }
                .frame(width: layout.cover, height: layout.cover)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .background { LuxuryBoxShadow(size: CGSize(width: layout.cover, height: layout.cover)) }   // the board's 0 14 28 #0006
            VStack(alignment: .leading, spacing: 0) {
                Luxury.micro(note.map { "\(facts.platform)\u{3000} /\u{3000} \($0)" } ?? facts.platform)
                    .frame(height: 14, alignment: .top)
                Text(verbatim: title)
                    .font(ThemeFont.georgia(size))
                    .tracking(-1.7 * size / 48)
                    .lineHeight(.exact(points: (size * 1.03).rounded(toPlaces: 2)))
                    .foregroundStyle(Luxury.ivory)
                    .lineLimit(4)
                    // With an exact line height SwiftUI sets the lines 7 points (at 48) lower in their box than CSS does
                    .offset(y: -7 * size / 48)
                    .padding(.top, 14)
                    .accessibilityLabel(Text(verbatim: facts.title))
                    .accessibilityAddTraits(.isHeader)
                    .help(Text(verbatim: facts.title))
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: max(120, min(727, layout.content - layout.cover - layout.gap)), alignment: .leading)
        }
        .frame(height: layout.cover, alignment: .bottomLeading)
    }
}

private extension CGFloat {
    func rounded(toPlaces places: Int) -> CGFloat {
        let factor = pow(10, CGFloat(places))
        return (self * factor).rounded() / factor
    }
}

/// Play time, last played, engine and version, from the game's real facts: one row of four (widths 1 : .95 : 1.22 : 1) between two
/// hairlines, or two by two in a narrow card. A fact that is not known shows a muted dash, never a made-up value.
struct LuxuryGamingStats: View {
    let facts: GameFacts
    let width: CGFloat
    let grid: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    private var items: [(label: LocalizedStringKey, value: String?)] {
        [("Play Time", facts.playTime), ("Last Played", facts.lastPlayed), ("Engine", facts.engine), ("Version", facts.version)]
    }

    var body: some View {
        let rule = Luxury.hairline(0.137, contrast)
        if grid {
            VStack(spacing: 0) {
                rule.frame(height: 1)
                HStack(spacing: 0) { cell(0, width: width / 2); cell(1, width: width / 2) }.frame(height: 88)
                rule.frame(height: 1)
                HStack(spacing: 0) { cell(2, width: width / 2); cell(3, width: width / 2) }.frame(height: 88)
                rule.frame(height: 1)
            }
            .frame(width: width)
        } else {
            let unit = width / 4.17
            let widths: [CGFloat] = [1, 0.95, 1.22, 1].map { $0 * unit }
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { index in cell(index, width: widths[index]) }
            }
            .frame(width: width, height: 98)
            .overlay(alignment: .top) { rule.frame(height: 1) }
            .overlay(alignment: .bottom) { rule.frame(height: 1) }
        }
    }

    private func value(_ value: String?, size: CGFloat) -> some View {
        Text(verbatim: value ?? "—")
            .font(ThemeFont.system(size, weight: 510))
            .foregroundStyle(value == nil ? Luxury.muted(Luxury.statLabel, contrast) : Luxury.ivory)
            .lineLimit(1)
    }

    private func cell(_ index: Int, width: CGFloat) -> some View {
        let item = items[index]
        let leading = grid ? index % 2 == 0 : index == 0
        return VStack(alignment: .leading, spacing: 9) {
            Text(item.label)
                .font(ThemeFont.system(14))
                .foregroundStyle(Luxury.muted(Luxury.statLabel, contrast))
            // The board's 19 points when the value fits; a longer one ("Yesterday, 10:10 PM") steps down to 17, then 15, before it is cut
            ViewThatFits(in: .horizontal) {
                value(item.value, size: 19)
                value(item.value, size: 17)
                value(item.value, size: 15)
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.leading, leading ? 0 : 26)
        .padding(.trailing, 25)
        .frame(width: width, height: 48, alignment: .topLeading)
        .overlay(alignment: .leading) {
            if !leading { Rectangle().fill(Luxury.hairline(0.137, contrast)).frame(width: 1) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.label))
        .accessibilityValue(item.value.map { Text(verbatim: $0) } ?? Text("Not known"))
    }
}

/// The game's one primary action in champagne (192 wide at least, radius 9), Details and the heart with a hairline border.
private struct LuxuryCardActions: View {
    let game: Game
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        let action = presentation.action(for: game)
        HStack(spacing: 12) {
            GamePrimaryButton(game: game) { action in
                LuxuryActionLabel(action: action)
                    .overlay(alignment: .bottom) { progress(action) }
            }
            .buttonStyle(LuxuryPrimaryButtonStyle(isActionable: action.isActionable))
            GameDetailsButton(game: game) { Text("Details") }
                .buttonStyle(LuxuryBorderedButtonStyle(padding: 26))
            GameFavoriteButton(game: game) { isFavorite in FavoriteHeart(isFavorite: isFavorite, size: 20.5) }
                .buttonStyle(LuxuryBorderedButtonStyle(width: 52))
        }
    }

    /// A build of this game that counts its progress: a thin rule under the words, as long as the part done.
    @ViewBuilder
    private func progress(_ action: GameAction) -> some View {
        if case .showProgress(queued: false) = action, let fraction = presentation.progress(for: game) {
            GeometryReader { proxy in
                Capsule().fill(Luxury.onGold.opacity(0.2))
                    .overlay(alignment: .leading) { Capsule().fill(Luxury.onGold.opacity(0.75)).frame(width: proxy.size.width * min(max(fraction, 0), 1)) }
            }
            .frame(height: 2)
            .offset(y: 9)
            .accessibilityHidden(true)
        }
    }
}

/// Saves, Play Options and the builds, each opening Details at its section; spread across the card's lower edge under a hairline.
private struct LuxuryCardFooter: View {
    let game: Game
    let stacked: Bool
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: 14) { links(spread: false) }
            } else {
                HStack(spacing: 0) { links(spread: true) }.frame(height: 21)
            }
        }
        .font(ThemeFont.system(15))
        .foregroundStyle(Luxury.muted(Luxury.footerText, contrast))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 23)
        .overlay(alignment: .top) { Rectangle().fill(Luxury.hairline(0.133, contrast)).frame(height: 1) }
        .padding(.horizontal, 1)
    }

    @ViewBuilder
    private func links(spread: Bool) -> some View {
        link(.saves) { LuxuryIcon(name: "cloud", size: 19) } title: { Text("Saves") }
        if spread { Spacer(minLength: 18) }
        link(.playOptions) { LuxuryLineIcon(kind: .sliders) } title: { Text("Play Options") }
        if spread { Spacer(minLength: 18) }
        link(.builds) { LuxuryIcon(name: "cube", size: 18.5) } title: { Text("Manage Builds") }
    }

    private func link(_ section: DetailsSection, @ViewBuilder icon: () -> some View, @ViewBuilder title: () -> Text) -> some View {
        Button { presentation.open(.detailsSection(game.id, section)) } label: {
            HStack(spacing: 10) {
                icon()
                title().fixedSize().offset(y: 1)
                LuxuryIcon(name: "chevron.right", size: 16.5)
            }
            .frame(height: 21)
        }
        .buttonStyle(LuxuryPlainButtonStyle())
    }
}

/// A service's page beside the list (Activity, Devices, Engines): its name in Georgia, then the same content as its sheet and pane, in the
/// card's margin; the content scrolls across the whole card's place, its scroller at the window's edge.
struct LuxuryServicePage: View {
    let route: StudioRoute
    var margin: CGFloat = 50

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(route.title)
                .font(ThemeFont.georgia(40))
                .tracking(-1.3)
                .foregroundStyle(Luxury.ivory)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, margin)
            ServicePage(route: route, layout: StudioFormLayout(leading: margin, trailing: margin, top: 14, bottom: 40, maxWidth: 860))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Settings' panes in the list's place: the list's micro header ("SETTINGS"), then a row per pane in the list's ivory, the open one in
/// champagne on the selected row's tint.
struct LuxurySettingsList: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Luxury.micro(String(localized: "Settings"))
                .accessibilityAddTraits(.isHeader)
                .frame(height: 21)
                .padding(.horizontal, 36)
                .padding(.top, 33)
                .padding(.bottom, 16)
            SettingsPaneList(rowHeight: 40)
                .padding(.horizontal, 25)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Luxury.listGround)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Luxury.hairline(0.078, contrast)).frame(width: 1).allowsHitTesting(false)
        }
    }
}

/// The open pane of Settings in the card's place: its name in Georgia, its groups on the list's ground.
struct LuxurySettingsPane: View {
    var margin: CGFloat = 50
    @Environment(StudioSelection.self) private var selection

    var body: some View {
        SettingsPaneContent(pane: selection.settingsPane, layout: StudioFormLayout(leading: margin, trailing: margin, top: 40, bottom: 40, maxWidth: 760))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The card's place when the list has nothing to show: no favorites yet, nothing played yet, or nothing that matches the search and
/// the filters (with the one button that clears them).
struct LuxuryEmptyCard: View {
    let route: StudioRoute
    var margin: CGFloat = 50
    @Environment(StudioSelection.self) private var selection

    var body: some View {
        let filtered = selection.gallery.isFiltering || !selection.query.isEmpty
        VStack(alignment: .leading, spacing: 16) {
            if route == .favorites, selection.favorites.isEmpty {
                title(Text("No favorites yet."))
                note(Text("Add a game with the heart on its card, or with ⌘D."))
            } else if route == .recents {
                title(Text("No game played yet."))
                note(Text("The games you play appear here, the latest first."))
            } else {
                title(selection.query.isEmpty ? Text("No games match these filters.") : Text("No game matches “\(selection.query)”."))
                if filtered {
                    Button { selection.gallery.resetFilters(); selection.query = "" } label: { Text("Clear Filters") }
                        .buttonStyle(LuxuryPrimaryButtonStyle(minWidth: 0))
                        .padding(.top, 8)
                }
            }
        }
        .padding(.horizontal, margin)
        .padding(.top, 120)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func title(_ text: Text) -> some View {
        text.font(ThemeFont.georgia(34)).tracking(-1).foregroundStyle(Luxury.ivory).fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ text: Text) -> some View {
        text.font(ThemeFont.system(15)).foregroundStyle(Luxury.footerText).fixedSize(horizontal: false, vertical: true)
    }
}
