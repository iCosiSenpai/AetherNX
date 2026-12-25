import SwiftUI

/// Apple Premium: a shelf of banners to swipe, one game each, with light crossing the one in front, and under it every game as a cover on a white page.
struct AppleLibrary: View {
    let games: [GameFolder]
    let latest: [GameFolder]
    @Binding var current: GameFolder.ID?
    let open: OpenGame
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Environment(\.dynamicTypeSize) private var textSize
    /// The banner the shelf rests on: its own, since a game opened from the grid may have none.
    @State private var resting: GameFolder.ID?

    /// The banners are for the games last played, as Home on the Mac; every game is in the grid.
    private var banners: [GameFolder] { Array(latest.prefix(6)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                JobLine().padding(.horizontal, 20)
                shelf
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Library").font(.title2.weight(.bold)).foregroundStyle(palette.ink).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Text(games.count, format: .number).font(.subheadline.weight(.medium)).foregroundStyle(palette.secondary).accessibilityHidden(true)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 260 : 150), spacing: 18, alignment: .top)], alignment: .leading, spacing: 24) {
                        ForEach(games) { game in
                            Button { open(game.id, .cover) } label: { AppleCover(game: game) }
                                .buttonStyle(CoverPress())
                                .scrollTransition(.animated(motion.animation(.arrive) ?? .linear(duration: 0)), axis: .vertical) { [level = motion.level] cover, phase in
                                    cover.opacity(phase == .bottomTrailing ? 0 : 1).scaleEffect(phase == .bottomTrailing && level == .full ? 0.9 : 1)
                                }
                        }
                    }
                    LibrarySummary().padding(.top, 6)
                }
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 12)
        }
        .background {
            LinearGradient(stops: [.init(color: Color(hex: 0xDCEBF8), location: 0), .init(color: palette.window, location: 0.5)], startPoint: .topLeading, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    private var shelf: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 14) {
                ForEach(banners) { game in
                    AppleBanner(game: game, isFront: game.id == front, open: open)
                        .containerRelativeFrame(.horizontal) { width, _ in min(width - 40, 560) }
                        .scrollTransition(.interactive, axis: .horizontal) { [level = motion.level] banner, phase in
                            banner.scaleEffect(level == .full ? 1 - abs(phase.value) * 0.07 : 1).opacity(1 - abs(phase.value) * 0.35)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: Binding(get: { front }, set: { new in
            guard let new else { return }
            resting = new
            current = new
        }), anchor: .center)
        .onChange(of: current, initial: true) { _, game in if banners.contains(where: { $0.id == game }) { resting = game } }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    /// The banner in front: the one the shelf rests on, or the first.
    private var front: GameFolder.ID? {
        banners.contains { $0.id == resting } ? resting : banners.first?.id
    }
}

/// One game in large: its picture to the edges of a rounded card, its name and Play over the picture's foot.
private struct AppleBanner: View {
    let game: GameFolder
    let isFront: Bool
    let open: OpenGame
    @Environment(GamePlayer.self) private var player
    @Environment(\.motion) private var motion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer(minLength: height == .compact ? 40 : 150)
            Text(game.stateText(player))
                .font(.caption.weight(.bold)).textCase(.uppercase).tracking(1.4)
                .foregroundStyle(.white.opacity(0.85))
            Text(verbatim: game.name)
                .font(.title.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
            HeroActions(game: game, open: open, glass: true).padding(.top, 6)
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: height == .compact ? 250 : 400, alignment: .bottomLeading)
        .background {
            ZStack {
                // The picture is a little slower than its card while the shelf moves
                GamePicture(game: game)
                    .scaleEffect(1.12)
                    .visualEffect { [level = motion.level] picture, geometry in
                        picture.offset(x: level == .full ? -geometry.frame(in: .scrollView(axis: .horizontal)).minX * 0.08 + 1.6 : 0)
                    }
                AmbientLight(game: game, active: isFront)
                LinearGradient(stops: [.init(color: .black.opacity(0), location: textSize.isAccessibilitySize ? 0 : 0.3), .init(color: .black.opacity(0.55), location: textSize.isAccessibilitySize ? 0.3 : 0.62), .init(color: .black.opacity(0.82), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(.rect(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(isFront ? 0.2 : 0.08), radius: 18, y: 10)
        .zoomSource(GameRoute(id: game.id, source: .feature).sourceID)
        .accessibilityElement(children: .contain)
    }
}

/// A cover of the grid: the picture with its shadow, the name and what its save last did.
private struct AppleCover: View {
    let game: GameFolder
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GameIcon(game: game, cornerScale: 0.13)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.14), radius: 9, y: 5)
                .zoomSource(GameRoute(id: game.id).sourceID)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: game.name).font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink).lineLimit(2)
                Text(verbatim: game.saveLine).font(.caption).foregroundStyle(palette.secondary).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            GameChips(game: game)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Opens the game's page"))
    }
}
