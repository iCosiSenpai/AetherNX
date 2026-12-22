import AppKit
import SwiftUI

/// Neo Japanese's Home: the featured game as an editorial composition (a vermilion disc, the game's figure or its picture, the title
/// stacked at the left, the Japanese title set vertically at the right), a rule, then the recent games as one row of covers.
struct NeoHome: View {
    let featured: Game
    let row: [Game]
    let size: CGSize
    var onSeeAll: () -> Void

    var body: some View {
        let width = size.width - 2 * NeoMetrics.margin
        let heroHeight = NeoMetrics.heroHeight(windowHeight: size.height)
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                NeoHero(game: featured, width: width, height: heroHeight)
                NeoRule()
                NeoShelf(featured: featured, row: row, width: width, onSeeAll: onSeeAll)
                    .padding(.top, 27)
                    .padding(.bottom, 40)
            }
            .padding(.horizontal, NeoMetrics.margin)
        }
        .scrollIndicators(.automatic)
        .scrollContentBackground(.hidden)
    }
}

// MARK: The hero

/// The composition between the navigation and the rule (the board's `div.hero`): the text block at the left; at the right the disc,
/// and over it the game's transparent figure when its metadata has one, else its picture as a tilted cover, else a monogram of its
/// name; the Japanese title when the metadata knows it. All of it is clipped by the hero, as the board clips the figure's head and feet.
/// On a narrow or short window the disc and what stands on it shrink towards the right and never reach the title; on a tall window
/// they grow. A new featured game turns the page (it comes in from the right as the old one leaves to the left), the disc stamps itself
/// in as a hanko does, and the Japanese title is revealed from the top down; a cross-fade with less motion, nothing without it.
struct NeoHero: View {
    let game: Game
    let width: CGFloat
    let height: CGFloat
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.themeMotion) private var motion
    @Environment(MotionGate.self) private var gate

    var body: some View {
        let inner = height - NeoMetrics.rule
        MotionStack(key: game.id) { id in
            if let shown = id == game.id ? game : model.games.first(where: { $0.id == id }) {
                layers(shown, inner: inner)
            }
        }
        .frame(width: width, height: inner, alignment: .topLeading)
        .clipped()
    }

    private func layers(_ game: Game, inner: CGFloat) -> some View {
        let facts = presentation.facts(for: game)
        let status = NeoHeroText.showsStatus(presentation.action(for: game)) ? presentation.status(for: game) : nil
        let geometry = NeoHeroGeometry(width: width, height: height, facts: facts, status: status, detailsWidth: Self.detailsWidth)
        return ZStack(alignment: .topLeading) {
            // The light moving over the paper (AmbientLight; Neo Japanese's own, behind the hero's figures)
            if motion.ambient == .dappledLight {
                AmbientBackdrop(kind: .dappledLight, gain: motion.ambientGain, running: gate.themeAmbientRuns)
                    .frame(width: width, height: inner)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            NeoComposition(game: game, facts: facts, geometry: geometry)
                .allowsHitTesting(false)
            if let japanese = facts.japaneseTitle, !japanese.isEmpty {
                NeoVerticalText(text: japanese, maxHeight: max(120, inner - 57 - 24))
                    .modifier(NeoReveal())
                    .frame(width: geometry.japaneseColumn, alignment: .topTrailing)
                    .offset(x: width - 16 - geometry.japaneseColumn, y: 57)
                    .accessibilitySortPriority(-1)   // after the title, not before it (G29): it is the same name, in Japanese
            }
            NeoHeroText(game: game, facts: facts, title: geometry.title, measure: geometry.measure)
                .offset(x: 15, y: geometry.articleTop)
        }
        .frame(width: width, height: inner, alignment: .topLeading)
    }

    /// Details' button as wide as its word (16 points, weight 600, 25 points each side), for the room the text block takes.
    static var detailsWidth: CGFloat {
        let word = String(localized: "Details")
        return ceil(NSAttributedString(string: word, attributes: [.font: ThemeFont.nsFont(16, weight: 600)]).size().width) + 50
    }
}

/// Where the hero's layers go for a hero of `width` × `height`, from the board's values (hero 1332 × 510: disc 451 at 730, 37; figure
/// 535 tall, its right edge 26 inside the disc's, its feet 22 below the hero; text block at 15, 76 with a measure of 600).
struct NeoHeroGeometry {
    let title: NeoTitleLayout
    /// The text block's measure: the title wraps in it, and the micro line and the facts are cut to it.
    let measure: CGFloat
    /// The composition's scale against the board (1 at 1440 × 920).
    let scale: CGFloat
    let disc: CGRect
    let articleTop: CGFloat
    let japaneseColumn: CGFloat = 160

    /// `status`: the state in words when the facts line ends with it (NeoHeroText.showsStatus).
    init(width: CGFloat, height: CGFloat, facts: GameFacts, status: String?, detailsWidth: CGFloat) {
        let inner = height - NeoMetrics.rule
        // The disc's right edge sits 151 from the hero's on the board; it comes closer on a narrow window, keeping clear of the column
        // where the Japanese title stands
        let rightInset = min(151, max(96, 151 - (1332 - width) * 0.115))
        let minScale: CGFloat = 0.55
        measure = min(NeoTitleLayout.boardMeasure, max(280, width - 15 - 48 - 451 * minScale - rightInset))
        title = NeoTitleLayout.make(facts.subtitle ?? facts.title, measure: measure)
        let actions = 180 + 12 + detailsWidth + 12 + 52
        let meta = ceil(NSAttributedString(string: [NeoHeroText.meta(facts), status].compactMap { $0 }.joined(separator: NeoHeroText.separator), attributes: [.font: ThemeFont.nsFont(16, weight: 400)]).size().width)
        let article = max(title.width, actions, min(meta, measure))
        let byWidth = (width - rightInset - (15 + article + 48)) / 451
        let byHeight = height / NeoMetrics.heroHeight
        scale = min(max(min(byWidth, byHeight), minScale), 1.6)
        let diameter = 451 * scale
        // The figure stands on the rule: its feet 22 below the hero's bottom, the disc 493.5 above them (both in proportion)
        let discTop = inner + 22 * scale - 493.5 * scale
        disc = CGRect(x: width - rightInset - diameter, y: discTop, width: diameter, height: diameter)
        let blockHeight = 16.5 + 24 + title.height + 24 + 19 + 35 + 52
        articleTop = max(20, min(76 + (height - NeoMetrics.heroHeight) / 2, inner - blockHeight - 20))
    }
}

/// The disc and what stands on it. Decoration: VoiceOver reads the title in the text block.
private struct NeoComposition: View {
    let game: Game
    let facts: GameFacts
    let geometry: NeoHeroGeometry

    var body: some View {
        let s = geometry.scale
        let disc = geometry.disc
        ZStack(alignment: .topLeading) {
            Circle()
                .fill(NeoPalette.vermilion)
                .frame(width: disc.width, height: disc.height)
                .modifier(NeoStamp())
                .offset(x: disc.minX, y: disc.minY)
            if let cutout = facts.cutout {
                // CSS: height 535, the right edge 26 inside the disc's, the feet 22 below the hero; the picture's own proportions
                // (a box wider than any upright figure, the picture placed at its bottom right as the board's `right`/`bottom` place it)
                let figureHeight = 535 * s, box = 535 * s * 1.2
                ArtworkImage(path: cutout, mode: .fit, position: UnitPoint(x: 1, y: 1))
                    .frame(width: box, height: figureHeight)
                    .shadow(color: NeoPalette.figureShadow, radius: 0, x: 7 * s, y: 5 * s)
                    .offset(x: disc.maxX - 26 * s - box, y: disc.minY - 41.5 * s)
            } else {
                // The board's `.bigalt`: the game's picture as a cover turned by 5°, 440 tall, 3 points inside the disc's right edge
                // and 8.5 above its top
                let side = 440 * s
                ZStack {
                    NeoPalette.paperDeep
                    ThemeArtwork(game: game, kind: .wide, position: facts.focus.map { UnitPoint(x: $0.x, y: $0.y) } ?? .center) {
                        NeoMonogram(facts: facts, scale: s)
                    }
                }
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .shadow(color: NeoPalette.figureShadow, radius: 0, x: 7 * s, y: 5 * s)
                .shadow(color: .black.opacity(34 / 255), radius: 16 * s, x: 0, y: 12 * s)
                .rotationEffect(.degrees(5))
                .offset(x: disc.maxX - 3 * s - side, y: disc.minY - 8.5 * s)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The disc arriving as a hanko is pressed: from 92 % and transparent to its place, 0.4 s, eased out. Only with full motion.
private struct NeoStamp: ViewModifier {
    @Environment(\.motionEntrance) private var entrance
    @State private var stamped: Bool?

    func body(content: Content) -> some View {
        let atRest = stamped ?? (entrance == nil)
        content
            .opacity(atRest ? 1 : 0)
            .scaleEffect(atRest ? 1 : 0.92)
            .onAppear {
                guard stamped == nil else { return }
                if entrance != nil { withAnimation(.easeOut(duration: 0.4)) { stamped = true } } else { stamped = true }
            }
    }
}

/// The vertical title shown from the top down, as a brush would write it: a mask that grows (0.35 s). Only with full motion.
private struct NeoReveal: ViewModifier {
    @Environment(\.motionEntrance) private var entrance
    @State private var revealed: Bool?

    func body(content: Content) -> some View {
        let atRest = revealed ?? (entrance == nil)
        content
            .mask { Rectangle().scaleEffect(x: 1, y: atRest ? 1 : 0, anchor: .top) }
            .onAppear {
                guard revealed == nil else { return }
                if entrance != nil { withAnimation(.easeOut(duration: 0.35).delay(0.1)) { revealed = true } } else { revealed = true }
            }
    }
}

/// A game with no picture at all: its initials set large on a paper card, its name in the micro line under a rule. Original type,
/// no stand-in illustration.
struct NeoMonogram: View {
    let facts: GameFacts
    var scale: CGFloat = 1

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(hex: 0xFBF9F3)
            Text(verbatim: ArtworkPlaceholder.initials(facts.subtitle ?? facts.title))
                .font(ThemeFont.system(170 * scale, weight: 800))
                .tracking(-8 * scale)
                .foregroundStyle(NeoPalette.ink)
                .minimumScaleFactor(0.4)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 40 * scale)
            VStack(alignment: .leading, spacing: 10 * scale) {
                Rectangle().fill(NeoPalette.ink).frame(height: 1.5)
                Text(verbatim: facts.title.uppercased(with: .current))
                    .font(NeoType.micro)
                    .tracking(NeoType.microTracking)
                    .foregroundStyle(NeoPalette.ink)
                    .lineLimit(2)
            }
            .padding(28 * scale)
        }
        .accessibilityHidden(true)
    }
}

/// The text block (the board's `article`): the position and the series in the micro line, the title, the facts, the actions.
struct NeoHeroText: View {
    let game: Game
    let facts: GameFacts
    let title: NeoTitleLayout
    let measure: CGFloat
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        let action = presentation.action(for: game)
        let recent = ThemeLibrary.recent(model: model, selection: selection, limit: Int.max)
        let position = (recent.firstIndex(where: { $0.id == game.id }) ?? 0) + 1
        VStack(alignment: .leading, spacing: 0) {
            NeoMicroLine(figure: NeoMicroLine.fraction(position, of: recent.count), words: facts.franchise ?? facts.platform)
                .frame(maxWidth: measure, alignment: .leading)
                .padding(.top, 1.5)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(position) of \(recent.count), \(facts.franchise ?? facts.platform)"))
            NeoTitleBlock(layout: title, accessibilityTitle: facts.title)
                .padding(.top, 24)   // the board's margin; the glyphs then land on the board's within a point (measured)
            metaLine(action: action)
                .frame(maxWidth: measure, alignment: .leading)
                .padding(.top, 25)
            actions(action: action)
                .fixedSize()
                .padding(.top, 35)
        }
        // As wide as the measure: the title's lines keep their own width, a long series or facts line ends in an ellipsis there
        .frame(width: measure, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func metaLine(action: GameAction) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: Self.meta(facts))
            if Self.showsStatus(action) {
                Text(verbatim: Self.separator)
                Text(verbatim: presentation.status(for: game)).foregroundStyle(NeoPalette.vermilionText)
            }
        }
        .font(NeoType.meta)
        .foregroundStyle(NeoPalette.ink)
        .lineLimit(1)
        .frame(height: 19)
        // VoiceOver reads the facts as a list, not the board's dots and spaces
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: ([facts.platform, facts.playTime, facts.lastPlayedDay].compactMap { $0 }
            + (Self.showsStatus(action) ? [presentation.status(for: game)] : [])).joined(separator: ", ")))
    }

    private func actions(action: GameAction) -> some View {
        HStack(spacing: 12) {
            GamePrimaryButton(game: game) { action in
                GameActionLabel(action: action, iconSize: 19, spacing: 10)
            }
            .buttonStyle(NeoButtonStyle(kind: action.isActionable ? .primary : .outline, minWidth: 180))
            GameDetailsButton(game: game) { Text("Details") }
                .buttonStyle(NeoButtonStyle(kind: .outline))
            GameFavoriteButton(game: game) { isFavorite in
                FavoriteHeart(isFavorite: isFavorite, size: 19.5)
                    .foregroundStyle(isFavorite ? NeoPalette.vermilionText : NeoPalette.ink)
            }
            .buttonStyle(NeoButtonStyle(kind: .outline, square: true))
        }
    }

    /// The board's separator: an ideographic space each side of a middle dot.
    static let separator = "\u{3000} ·\u{3000} "

    /// "Nintendo Switch · 32 h 18 min · Yesterday": what is known, in that order; nothing in place of what is not.
    static func meta(_ facts: GameFacts) -> String {
        [facts.platform, facts.playTime, facts.lastPlayedDay].compactMap { $0 }.joined(separator: separator)
    }

    /// The state in words joins the facts when it is not simply ready (preparing, waiting, a problem): the button says what it does,
    /// the line says why.
    static func showsStatus(_ action: GameAction) -> Bool {
        switch action {
        case .play, .playing: false
        default: true
        }
    }
}

// MARK: The shelf

/// "Recently Played" and its covers: the featured game first, then the recent order, as many as the width holds at about the board's
/// size. A click selects (the hero recomposes), a double click runs the game's button, the arrows move the selection.
struct NeoShelf: View {
    let featured: Game
    let row: [Game]
    let width: CGFloat
    var onSeeAll: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.themeMotion) private var motion
    @Namespace private var ringSpace
    /// The cover the vermilion ring is on: it follows the featured game and moves from cover to cover.
    @State private var ringID: Game.ID?

    var body: some View {
        let columns = NeoMetrics.columns(width: width)
        let captions = NeoCaptions(model: model, selection: selection, presentation: presentation)
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 18) {
                Text("Recently Played")
                    .font(NeoType.heading)
                    .tracking(-0.8)
                    .foregroundStyle(NeoPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onSeeAll) {
                    HStack(spacing: 4) {
                        Text("See All")
                        NeoGlyph(kind: .chevronRight, size: 15)
                    }
                    .font(NeoType.seeAll)
                    .frame(height: 21)
                }
                .buttonStyle(NeoNavButtonStyle())
                .accessibilityLabel(Text("See All"))
                .accessibilityHint(Text("Opens your recent games"))
            }
            .frame(height: 27)
            HStack(alignment: .top, spacing: NeoMetrics.coverGap) {
                ForEach(row.prefix(columns.count)) { game in
                    NeoCoverTile(game: game, size: columns.size, caption: captions.caption(for: game), selected: game.id == featured.id,
                                 ringed: game.id == (ringID ?? featured.id), ringSpace: ringSpace)
                }
            }
        }
        .onChange(of: featured.id) { _, id in withAnimation(motion.standard) { ringID = id } }
    }
}

/// The caption under a cover: the series when the game is the only one of it in the library ("The Legend of Zelda"), else the name
/// without the series, else the name. Homonyms get their folder's name on a second line.
struct NeoCaptions {
    private let seriesCount: [String: Int]
    private let presentation: StudioPresentation
    let homonyms: [Game.ID: String]

    @MainActor init(model: AppModel, selection: StudioSelection, presentation: StudioPresentation) {
        let visible = LibraryQuery.visible(model.games, hidden: selection.hiddenGames)
        var counts: [String: Int] = [:]
        for game in visible {
            let series = presentation.metadata(game).franchise
            if let series { counts[series.lowercased(), default: 0] += 1 }
        }
        seriesCount = counts
        self.presentation = presentation
        homonyms = LibraryQuery.homonyms(visible)
    }

    @MainActor func caption(for game: Game) -> String {
        let facts = presentation.facts(for: game)
        if let series = facts.franchise, seriesCount[series.lowercased(), default: 0] == 1 { return series }
        return facts.shortTitle
    }
}
