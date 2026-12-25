import SwiftUI

/// Neo Japanese: a magazine. Each game is a spread to turn, with its number, its name set very large and its picture pinned askew on a vermilion sun, in the
/// moving shade of leaves; under the spreads, an index of words alone between rules.
struct NeoLibrary: View {
    let games: [GameFolder]
    @Binding var current: GameFolder.ID?
    let open: OpenGame
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Namespace private var mark

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                JobLine().padding(.horizontal, 20).padding(.bottom, 12)
                rule
                spreads
                rule
                index
            }
            .padding(.vertical, 8)
            // Over the pages that turn, as the light of a room: from above the screen's top, and gone before the index
            .overlay(alignment: .top) {
                AmbientLight()
                    .frame(height: 720)
                    .mask { LinearGradient(stops: [.init(color: .black, location: 0.72), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                    .padding(.top, -160)
                    .padding(.horizontal, -90)   // to the screen's edges, on a phone on its side too
            }
        }
        .scrollEdgeEffectHidden(true, for: .top)
        .background { palette.window.ignoresSafeArea() }
    }

    private var rule: some View { Rectangle().fill(palette.ink).frame(height: 1.5).padding(.horizontal, 20) }

    private var spreads: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                    NeoSpread(game: game, number: index + 1, of: games.count, open: open)
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $current)
        .scrollIndicators(.hidden)
    }

    private var index: some View {
        VStack(alignment: .leading, spacing: 0) {
            ThemedHeading("Library").padding(.top, 22).padding(.bottom, 10)
            ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                let isCurrent = game.id == (current ?? games.first?.id)
                Button { open(game.id, .cover) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(verbatim: (index + 1).formatted(.number.precision(.integerLength(2))))
                            .font(palette.headingFont).foregroundStyle(palette.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: game.name).font(.title3.weight(.bold)).foregroundStyle(palette.ink)
                            Text(verbatim: game.saveLine).font(.caption).foregroundStyle(palette.secondary)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        if let version = game.manifest?.version {
                            Text(verbatim: version).font(.caption.monospaced()).foregroundStyle(palette.secondary)
                        }
                    }
                    .padding(.vertical, 14)
                    .contentShape(.rect)
                    .overlay(alignment: .bottomLeading) {
                        ZStack(alignment: .leading) {
                            Rectangle().fill(palette.separator).frame(height: 1)
                            if isCurrent { Rectangle().fill(palette.accent).frame(width: 64, height: 3).matchedGeometryEffect(id: "mark", in: mark) }
                        }
                    }
                    .animation(motion.animation(.select), value: isCurrent)
                    .zoomSource(GameRoute(id: game.id).sourceID)
                }
                .buttonStyle(CoverPress())
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text("Opens the game's page"))
            }
            LibrarySummary().padding(.top, 18)
        }
        .padding(.horizontal, 20)
    }
}

/// One spread: the number and the name above, the picture on its sun, the buttons.
private struct NeoSpread: View {
    let game: GameFolder
    let number: Int
    let of: Int
    let open: OpenGame
    @Environment(GamePlayer.self) private var player
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height

    /// The words beside the picture: an iPad, or a phone on its side.
    private var isWide: Bool { width == .regular || height == .compact }

    var body: some View {
        let layout = isWide ? AnyLayout(HStackLayout(alignment: .center, spacing: 32)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
        let isFull = motion.level == .full
        layout {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 18) {
                    NumberLabel(number: number, of: of)
                    Text(game.stateText(player)).font(palette.headingFont).textCase(.uppercase).tracking(1.2).foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // The words move ahead of the picture as the page turns
                Text(verbatim: game.name)
                    .font(.system(.largeTitle, weight: .black))
                    .tracking(-1)
                    .foregroundStyle(palette.ink)
                    .lineLimit(4)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .visualEffect { words, geometry in
                        words.offset(x: isFull ? geometry.frame(in: .scrollView(axis: .horizontal)).minX * 0.25 - 5 : 0)
                    }
                if isWide { HeroActions(game: game, open: open).padding(.top, 12) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            NeoPicture(game: game, turns: true)
                .frame(maxWidth: height == .compact ? 230 : 380)
                .frame(maxWidth: .infinity)
            if !isWide { HeroActions(game: game, open: open) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .zoomSource(GameRoute(id: game.id, source: .feature).sourceID)
        .accessibilityElement(children: .contain)
    }
}

/// The picture pinned askew on the sun: as its page comes in, the sun grows and the picture turns to its place.
struct NeoPicture: View {
    let game: GameFolder
    /// In a page that turns: outside one there is nothing to turn with, and the picture is in its place.
    var turns = false
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion

    var body: some View {
        let isFull = turns && motion.level == .full
        ZStack {
            Circle().fill(palette.accent)
                .padding(8)
                .offset(x: -14, y: 20)
                .scrollTransition(.interactive, axis: .horizontal) { sun, phase in sun.scaleEffect(isFull ? 1 - abs(phase.value) * 0.45 : 1) }
            GameIcon(game: game, cornerScale: 0.012)
                .background { Rectangle().fill(.black.opacity(0.16)).offset(x: 7, y: 7) }
                .padding(30)
                .rotationEffect(.degrees(5))
                .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
                .scrollTransition(.interactive, axis: .horizontal) { picture, phase in
                    picture.rotationEffect(.degrees(isFull ? phase.value * 14 : 0)).offset(y: isFull ? abs(phase.value) * 26 : 0)
                }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
