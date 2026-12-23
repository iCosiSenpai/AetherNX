import SwiftUI

/// Apple Premium's Home: the banner of the featured game (the selection, else the game played last) and one row of the recent games
/// without it. `width` is the content's width between the margins; the row takes as many covers as fit at about the board's size.
struct ApplePremiumHome: View {
    let width: CGFloat
    /// The window's height, for the banner's.
    let windowHeight: CGFloat
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection

    var body: some View {
        let featured = ThemeLibrary.featured(model: model, selection: selection)
        let columns = ApplePremium.columns(for: width)
        let side = ApplePremium.coverSide(for: width, columns: columns)
        let recent = ThemeLibrary.recent(model: model, selection: selection, limit: columns + 1)
            .filter { $0.id != featured?.id }
            .prefix(columns)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let featured {
                    // Another featured game: the banner cross-fades to it (0.3 s), nothing moves
                    MotionStack(key: featured.id, move: { _ in PageMove(curve: .easeInOut, duration: 0.3, leaveDuration: 0.3) }) { id in
                        if let game = id == featured.id ? featured : model.games.first(where: { $0.id == id }) {
                            ApplePremiumBanner(game: game, height: ApplePremium.bannerHeight(width: width, windowHeight: windowHeight), width: width)
                        }
                    }
                }
                if !recent.isEmpty {
                    heading
                        .padding(.top, 34)
                    HStack(alignment: .top, spacing: ApplePremium.coverGap) {
                        ForEach(recent) { game in ApplePremiumTile(game: game, side: side) }
                    }
                    .padding(.top, 20)
                }
            }
            .padding(.horizontal, ApplePremium.margin)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
    }

    private var heading: some View {
        HStack(alignment: .center, spacing: 18) {
            Text("Recently Played")
                .font(ThemeFont.system(27, weight: 700))
                .tracking(-0.8)
                .foregroundStyle(ApplePremium.ink)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { selection.route = .recents } label: {
                HStack(spacing: 4) {
                    Text("See All").font(ThemeFont.system(15, weight: 540))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 15, height: 21)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(ApplePremium.blue)
            }
            .buttonStyle(ApplePremiumPlainStyle())
            .accessibilityLabel(Text("See All Recents"))
        }
        .frame(height: 31.5)
    }
}

/// The banner (1115 × 412 at the board's size, radius 25): the wide picture placed as CSS `cover` at 50 % 20 %, the veil from the left,
/// and over it the label, the title (series and subtitle on two lines when the game's data has them apart, else the full name),
/// the facts line and the three actions.
struct ApplePremiumBanner: View {
    let game: Game
    let height: CGFloat
    /// The banner's width: below the board's 1115 the title is set smaller, so it keeps clear of the picture's subject on the right.
    var width: CGFloat = 1115
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(AppModel.self) private var model
    @Environment(\.themeMotion) private var motion
    @Environment(MotionGate.self) private var gate
    /// The picture's colours, for the banner light (read off the main thread, cached: ArtworkTint).
    @State private var tint: ArtworkTint?
    private var lightPath: String? { motion.ambient == .bannerLight ? GameArtwork.widePath(game, model: model) : nil }

    private func isBlocked(_ action: GameAction) -> Bool {
        if case .resolve = action { return true }
        return false
    }

    var body: some View {
        let facts = presentation.facts(for: game)
        let action = presentation.action(for: game)
        VStack(alignment: .leading, spacing: 0) {
            Group {
                // Not "Start Playing" over a game that cannot be played yet (it needs keys, or its destination is not supported): the banner just features it
                if !action.isActionable || isBlocked(action) { Text("Featured") } else if facts.lastPlayedDay != nil { Text("Continue Playing") } else { Text("Start Playing") }
            }
            .font(ThemeFont.system(12, weight: 650))
            .tracking(2)
            .textCase(.uppercase)
            .lineLimit(1)
            .frame(height: 14, alignment: .leading)
            title(facts)
                .padding(.top, 19)
            let tagline = Self.tagline(facts: facts, action: action, status: presentation.status(for: game))
            Text(verbatim: tagline.joined(separator: "\u{3000} ·\u{3000} "))
                .font(ThemeFont.system(15))
                .accessibilityLabel(Text(verbatim: tagline.joined(separator: ", ")))
                .lineLimit(1)
                .help(Text(verbatim: tagline.joined(separator: " · ")))
                .opacity(0.9)
                .frame(height: 17.5)      // the board's line box; SF's own is 17.9
                .offset(y: -0.4)
                .padding(.top, 18)
            actions(action)
                .padding(.top, 28)
        }
        .foregroundStyle(.white)
        .padding(ApplePremium.bannerPadding)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
        .backgroundPreferenceValue(ApplePremiumGlassKey.self) { glass in
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    picture
                        .task(id: lightPath) {
                            guard let lightPath else { return tint = nil }   // no picture: the theme's own light, not the last game's colours
                            tint = await ArtworkTint.tint(for: lightPath)
                        }
                    // The banner light (Settings › Appearance: AmbientLight): a glow in the picture's colour and a band across it, played by
                    // the window server
                    if motion.ambient == .bannerLight {
                        AmbientBackdrop(kind: .bannerLight, gain: motion.ambientGain, tint: tint, running: gate.themeAmbientRuns)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    // The board's backdrop-filter: what is behind a translucent button, blurred, inside the button's capsule
                    if !reduceTransparency, !glass.isEmpty {
                        picture
                            .blur(radius: 20, opaque: true)
                            .mask(alignment: .topLeading) {
                                ZStack(alignment: .topLeading) {
                                    ForEach(glass.indices, id: \.self) { index in
                                        let rect = proxy[glass[index]]
                                        Capsule(style: .continuous)
                                            .frame(width: rect.width, height: rect.height)
                                            .offset(x: rect.minX, y: rect.minY)
                                    }
                                }
                                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                            }
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: ApplePremium.bannerRadius, style: .circular))
        .background {
            RoundedRectangle(cornerRadius: ApplePremium.bannerRadius, style: .circular)
                .fill(ApplePremium.bannerGround)
                .shadow(color: Color(hex: 0x2C4652, opacity: 0.1), radius: 9, x: 0, y: 7)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: facts.title))
    }

    /// The picture and its veil, as the board layers them.
    private var picture: some View {
        ZStack {
            ApplePremium.bannerGround
            ThemeArtwork(game: game, kind: .wide, position: .css(50, 20)) { ApplePremiumBannerPlaceholder(game: game) }
            ApplePremium.bannerVeil
        }
    }

    private func title(_ facts: GameFacts) -> some View {
        let lines = if let franchise = facts.franchise, let subtitle = facts.subtitle { "\(franchise)\n\(subtitle)" } else { facts.title }
        let scale = min(1, max(0.72, width / 1115))
        return Text(verbatim: lines)
            .font(ThemeFont.system(51 * scale, weight: 700))
            .tracking(-1.9 * scale)
            .lineHeight(.exact(points: 53.04 * scale))
            .offset(y: -5.5 * scale)   // an exact line height puts its spare room above the first line; CSS shares it, so the board's baseline is 5.5 higher
            .lineLimit(3)
            .truncationMode(.tail)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: ApplePremium.titleMaxWidth * scale, alignment: .leading)
            .accessibilityLabel(Text(verbatim: facts.title))
            .accessibilityAddTraits(.isHeader)
    }

    private func actions(_ action: GameAction) -> some View {
        HStack(spacing: 12) {
            GamePrimaryButton(game: game, isDefault: false) { action in
                GameActionLabel(action: action, iconSize: 19, spacing: 10)
                    .font(ThemeFont.system(16, weight: 600))
                    .padding(.horizontal, 25)
                    .frame(minWidth: 145, minHeight: 52)
            }
            .buttonStyle(ApplePremiumCapsuleStyle(kind: action.isActionable ? .primary : .muted))
            .modifier(ApplePremiumGlassSource(isGlass: !action.isActionable))
            GameDetailsButton(game: game) {
                Text("Details")
                    .font(ThemeFont.system(16, weight: 600))
                    .lineLimit(1)
                    .padding(.horizontal, 25)
                    .frame(height: 52)
            }
            .buttonStyle(ApplePremiumCapsuleStyle(kind: .glass))
            .modifier(ApplePremiumGlassSource(isGlass: true))
            GameFavoriteButton(game: game) { isFavorite in
                FavoriteHeart(isFavorite: isFavorite, size: 19.5)
                    .offset(y: -1.5)   // the symbol sits on the text baseline; the board centres the drawing
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(ApplePremiumCapsuleStyle(kind: .glass))
            .modifier(ApplePremiumGlassSource(isGlass: true))
        }
        .fixedSize()
    }

    /// "Nintendo Switch · 32 h 18 min · Yesterday", the parts that are known; then the state when the game cannot simply be played.
    static func tagline(facts: GameFacts, action: GameAction, status: String) -> [String] {
        var parts = [facts.platform]
        if let time = facts.playTime { parts.append(time) }
        if let day = facts.lastPlayedDay { parts.append(day) }
        switch action {
        case .play: break
        default: parts.append(status)
        }
        return parts
    }
}

/// The translucent buttons of the banner, for the blur behind them.
struct ApplePremiumGlassKey: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value.append(contentsOf: nextValue()) }
}

private struct ApplePremiumGlassSource: ViewModifier {
    var isGlass: Bool

    func body(content: Content) -> some View {
        content.anchorPreference(key: ApplePremiumGlassKey.self, value: .bounds) { isGlass ? [$0] : [] }
    }
}
