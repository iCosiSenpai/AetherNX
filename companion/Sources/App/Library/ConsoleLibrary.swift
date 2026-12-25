import SwiftUI

/// Next-Gen Console: one screen, filled by the current game's picture, which pans slowly under beams of its own colours. The covers are a row at its foot: the one
/// that comes to the front of the row is the game on screen, and the picture, the name and the light change with it.
struct ConsoleLibrary: View {
    let games: [GameFolder]
    @Binding var current: GameFolder.ID?
    let open: OpenGame
    @Environment(LibraryStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Environment(\.verticalSizeClass) private var height
    @State private var width: CGFloat = 390
    /// A phone on its side: the words and the covers take all of it.
    private var isShort: Bool { height == .compact }
    @ScaledMetric(relativeTo: .body) private var scaledCover: CGFloat = 118
    private var cover: CGFloat { min(scaledCover, isShort ? 92 : 150) }   // a picture, not words: past this it only pushes the others off the screen

    private var featured: GameFolder? { games.first { $0.id == current } ?? games.first }

    var body: some View {
        GeometryReader { page in
            ScrollView {
                VStack(alignment: .leading, spacing: isShort ? 10 : 18) {
                    JobLine().padding(.horizontal, 20)
                    Spacer(minLength: isShort ? 0 : page.size.height * 0.3)
                    if let featured {
                        ConsoleTitle(game: featured, open: open)
                            .padding(.horizontal, 20)
                            .id(featured.id)
                            .transition(motion.level == .full ? .asymmetric(insertion: .opacity.combined(with: .offset(x: 26)), removal: .opacity) : .opacity)
                    }
                    row
                }
                .frame(minHeight: page.size.height, alignment: .bottom)
                .animation(motion.animation(.select), value: featured?.id)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !isShort { ConsoleFooter(title: store.title) } }
        .background { ConsoleStage(game: featured).ignoresSafeArea() }
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    private var row: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .bottom, spacing: 12) {
                ForEach(games) { game in
                    let focused = game.id == featured?.id
                    Button {
                        if focused {
                            open(game.id, .cover)
                        } else {
                            withAnimation(motion.animation(.select)) { current = game.id }
                        }
                    } label: {
                        ConsoleCover(game: game, focused: focused, size: cover)
                    }
                    .buttonStyle(CoverPress())
                    .accessibilityHint(focused ? Text("Opens the game's page") : Text(verbatim: ""))
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 6)
        }
        .safeAreaPadding(.leading, 20)
        .safeAreaPadding(.trailing, max(20, width - cover - 30))   // the last cover can come to the front too
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $current, anchor: .leading)
        .scrollIndicators(.hidden)
        .frame(height: cover + 24)   // the row's own height: a lazy row says the height of what it has made so far
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// The picture of the current game behind everything. It is square, and a phone is tall: the picture keeps its shape at the top, and its own colours, out of focus, go
/// on under it to the foot of the screen.
struct ConsoleStage: View {
    let game: GameFolder?
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion

    var body: some View {
        GeometryReader { screen in
            let isWide = screen.size.width > screen.size.height
            let side = isWide ? screen.size.height : min(screen.size.width * 1.16, screen.size.height * 0.62)
            ZStack(alignment: isWide ? .topTrailing : .top) {
                palette.window
                if let game {
                    ZStack(alignment: isWide ? .topTrailing : .top) {
                        GamePicture(game: game, pixels: 32)
                            .frame(width: screen.size.width, height: screen.size.height)
                            .opacity(0.42)
                        PanningPicture(game: game)
                            .frame(width: isWide ? max(side, screen.size.width * 0.66) : screen.size.width, height: side)
                            .mask {
                                LinearGradient(stops: [.init(color: .black, location: 0.5), .init(color: .clear, location: 1)],
                                               startPoint: isWide ? .trailing : .top, endPoint: isWide ? .leading : .bottom)
                            }
                    }
                    .id(game.id)
                    .transition(.opacity)
                    AmbientLight(game: game)
                }
                LinearGradient(stops: [.init(color: palette.window.opacity(0.35), location: 0), .init(color: palette.window.opacity(0), location: 0.16),
                                       .init(color: palette.window.opacity(0.1), location: 0.4), .init(color: palette.window.opacity(0.78), location: 0.68),
                                       .init(color: palette.window, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .animation(motion.level == .off ? nil : .easeInOut(duration: 0.55), value: game?.id)
        }
        .accessibilityHidden(true)
    }
}

/// The current game's words over its picture.
private struct ConsoleTitle: View {
    let game: GameFolder
    let open: OpenGame
    @Environment(GamePlayer.self) private var player
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(game.stateText(player))
                .font(palette.headingFont).textCase(.uppercase).tracking(palette.headingTracking)
                .foregroundStyle(palette.ink.opacity(0.85))
            Text(verbatim: game.name)
                .font(.largeTitle.weight(.heavy))
                .foregroundStyle(palette.ink)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.45), radius: 12, y: 3)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                GameChips(game: game)
                Text(verbatim: game.saveLine).font(.footnote).foregroundStyle(palette.secondary).lineLimit(1)
            }
            HeroActions(game: game, open: open).padding(.top, 8)
        }
        .frame(maxWidth: 560, alignment: .leading)
        .zoomSource(GameRoute(id: game.id, source: .feature).sourceID)
    }
}

/// A cover of the row: larger, with the console's white ring, when it is the game on screen.
private struct ConsoleCover: View {
    let game: GameFolder
    let focused: Bool
    let size: CGFloat
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion

    var body: some View {
        let side = focused ? size : size * 0.8
        GameIcon(game: game)
            .frame(width: side, height: side)
            .padding(5)
            .overlay(RoundedRectangle(cornerRadius: side * 0.2, style: .continuous).strokeBorder(palette.focus, lineWidth: focused ? 3 : 0))
            .opacity(focused ? 1 : 0.72)
            .animation(motion.animation(.select), value: focused)
            .zoomSource(GameRoute(id: game.id).sourceID)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: game.name))
            .accessibilityAddTraits(focused ? [.isButton, .isSelected] : .isButton)
    }
}

/// The footer status bar: the Mac's state and the library, as a console shows its own.
private struct ConsoleFooter: View {
    let title: String
    @Environment(MacLink.self) private var link
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 10) {
            Label(link.isConnected ? String(localized: "Connected") : String(localized: "Not connected"),
                  systemImage: link.isConnected ? "macbook.and.iphone" : "macbook")
            Spacer(minLength: 8)
            Text(verbatim: title)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(palette.secondary)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background { if textSize.isAccessibilitySize { palette.window.ignoresSafeArea() } }   // the page scrolls under it there
        .overlay(alignment: .top) { Rectangle().fill(palette.separator).frame(height: 1).padding(.horizontal, 20) }
    }
}
