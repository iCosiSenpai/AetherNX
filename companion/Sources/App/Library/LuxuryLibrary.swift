import SwiftUI

/// Luxury Gaming: a showroom. One game stands under a warm light with gold in the air, its cover in front of its picture, its figures between fine rules; the
/// collection is under it (beside it on a wide screen), and a gold bar slides to the game that is taken to the stage.
struct LuxuryLibrary: View {
    let games: [GameFolder]
    @Binding var current: GameFolder.ID?
    let open: OpenGame
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Namespace private var bar

    private var featured: GameFolder? { games.first { $0.id == current } ?? games.first }

    var body: some View {
        GeometryReader { page in
            if page.size.width > 700 {
                HStack(spacing: 0) {
                    ScrollView { collection(scroll: nil).padding(.vertical, 24).padding(.horizontal, 16) }
                        .frame(width: min(360, page.size.width * 0.38))
                    Rectangle().fill(palette.separator).frame(width: 1)
                    ScrollView { stage(height: page.size.height * 0.5) }
                }
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 30) {
                            stage(height: max(300, page.size.height * 0.42) + page.safeAreaInsets.top).id("stage")
                            collection(scroll: scroll).padding(.horizontal, 16)
                        }
                        .padding(.bottom, 24)
                    }
                    .scrollEdgeEffectHidden(true, for: .top)
                    .ignoresSafeArea(edges: .top)
                }
            }
        }
        .background(palette.window.ignoresSafeArea())
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    private func stage(height: CGFloat) -> some View {
        if let featured {
            VStack(alignment: .leading, spacing: 22) {
                LuxuryStage(game: featured, height: height)
                    .id(featured.id)
                    .transition(.opacity)
                VStack(alignment: .leading, spacing: 22) {
                    LuxuryFigures(game: featured)
                    HeroActions(game: featured, open: open)
                }
                .padding(.horizontal, 20)
            }
            .animation(motion.animation(.page), value: featured.id)
            .zoomSource(GameRoute(id: featured.id, source: .feature).sourceID)
        }
    }

    private func collection(scroll: ScrollViewProxy?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            JobLine().padding(.bottom, 16)
            HStack(spacing: 12) {
                ThemedHeading("Library")
                Text(verbatim: "/").foregroundStyle(palette.secondary)
                Text(games.count, format: .number).foregroundStyle(palette.headingInk)
            }
            .font(palette.headingFont)
            .padding(.bottom, 12)
            .padding(.leading, 12)
            ForEach(games) { game in
                let isCurrent = game.id == featured?.id
                Button {
                    if isCurrent { return open(game.id, .cover) }
                    withAnimation(motion.animation(.select)) {
                        current = game.id
                        scroll?.scrollTo("stage", anchor: .top)
                    }
                } label: {
                    LuxuryRow(game: game, isCurrent: isCurrent)
                        .background {
                            if isCurrent {
                                UnevenRoundedRectangle(bottomTrailingRadius: palette.radius, topTrailingRadius: palette.radius)
                                    .fill(palette.selection)
                                    .overlay(alignment: .leading) { Rectangle().fill(palette.accent).frame(width: 3) }
                                    .matchedGeometryEffect(id: "bar", in: bar)
                            }
                        }
                }
                .buttonStyle(CoverPress())
                .accessibilityHint(isCurrent ? Text("Opens the game's page") : Text(verbatim: ""))
                Rectangle().fill(palette.separator).frame(height: 1).opacity(isCurrent ? 0 : 1)
            }
            LibrarySummary().padding(.top, 18).padding(.leading, 12)
        }
    }
}

/// The picture of the stage, falling into the dark, with its light.
struct LuxuryBackdrop: View {
    let game: GameFolder
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @State private var isPlaced = false

    var body: some View {
        ZStack {
            GamePicture(game: game).scaleEffect(isPlaced || motion.level != .full ? 1 : 1.1)
            AmbientLight(game: game)
            LinearGradient(stops: [.init(color: palette.window.opacity(0.5), location: 0), .init(color: palette.window.opacity(0.08), location: 0.28),
                                   .init(color: palette.window.opacity(0.7), location: 0.72), .init(color: palette.window, location: 1)], startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .onAppear { withAnimation(motion.animation(.arrive)) { isPlaced = true } }
    }
}

/// The game on the stage: the cover with the serif name in front of its picture (`LuxuryBackdrop`; a game's page has it behind the whole page).
struct LuxuryStage: View {
    let game: GameFolder
    let height: CGFloat
    var hasBackdrop = true
    @Environment(GamePlayer.self) private var player
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @ScaledMetric(relativeTo: .body) private var scaledCover: CGFloat = 122
    private var cover: CGFloat { min(scaledCover, 150) }
    @State private var isPlaced = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 16) { words }
            VStack(alignment: .leading, spacing: 12) { words }
        }
        .padding(.horizontal, 20)
        .padding(.top, hasBackdrop ? 116 : 0)   // clear of the bar the picture goes under
        .frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
        .background {
            if hasBackdrop {
                LuxuryBackdrop(game: game)
                    // Pulled down, the picture grows with the page instead of leaving its top edge
                    .visualEffect { [level = motion.level] picture, geometry in
                        let pull = level == .full ? max(0, geometry.frame(in: .scrollView).minY) : 0
                        return picture.scaleEffect(1 + pull / max(1, geometry.size.height), anchor: .bottom)
                    }
            }
        }
        .onAppear { withAnimation(motion.animation(.arrive)) { isPlaced = true } }
    }

    @ViewBuilder
    private var words: some View {
        GameIcon(game: game, cornerScale: 0.07)
            .frame(width: cover, height: cover)
            .overlay(RoundedRectangle(cornerRadius: cover * 0.07, style: .continuous).strokeBorder(palette.accent.opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(0.6), radius: 18, y: 12)
            .offset(y: isPlaced || motion.level != .full ? 0 : 22)
        VStack(alignment: .leading, spacing: 8) {
            Text(game.stateText(player))
                .font(palette.headingFont).textCase(.uppercase).tracking(palette.headingTracking)
                .foregroundStyle(palette.headingInk)
            Text(verbatim: game.name)
                .font(palette.titleFont)
                .foregroundStyle(palette.ink)
                .lineLimit(4)
                .minimumScaleFactor(0.7)
                .frame(minWidth: 150, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        }
        .opacity(isPlaced || motion.level == .off ? 1 : 0)
    }
}

/// The game's figures between two rules, with a fine line from one to the next.
struct LuxuryFigures: View {
    let game: GameFolder
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let cells: [(LocalizedStringKey, String)] = [
            ("Version", game.manifest?.version ?? "–"),
            ("Saves", game.save == nil ? String(localized: "None") : String(localized: "In iCloud")),
            ("Mods", "\(game.modsOn)"),
            ("Cheats", "\(game.cheatsOnCount)"),
        ]
        VStack(spacing: 0) {
            Rectangle().fill(palette.separator).frame(height: 1)
            if textSize >= .xxLarge {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 0) {
                    GridRow { cell(cells[0]); cell(cells[1]) }
                    GridRow { cell(cells[2]); cell(cells[3]) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 0) {
                    ForEach(cells.indices, id: \.self) { index in
                        cell(cells[index]).frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .leading) { if index > 0 { Rectangle().fill(palette.separator).frame(width: 1).padding(.vertical, 12).offset(x: -10) } }
                    }
                }
            }
            Rectangle().fill(palette.separator).frame(height: 1)
        }
    }

    private func cell(_ cell: (LocalizedStringKey, String)) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(cell.0).font(.caption).foregroundStyle(palette.secondary)
            Text(verbatim: cell.1).font(.subheadline.weight(.medium)).foregroundStyle(palette.ink)
        }
        .fixedSize()
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

private struct LuxuryRow: View {
    let game: GameFolder
    let isCurrent: Bool
    @Environment(\.palette) private var palette
    @ScaledMetric(relativeTo: .body) private var art: CGFloat = 46

    var body: some View {
        HStack(spacing: 14) {
            GameIcon(game: game, cornerScale: 0.12).frame(width: art, height: art)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: game.name).font(.body.weight(.medium)).foregroundStyle(isCurrent ? palette.accent : palette.ink)
                Text(verbatim: game.saveLine).font(.caption).foregroundStyle(palette.secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .contentShape(.rect)
        .zoomSource(GameRoute(id: game.id).sourceID)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}
