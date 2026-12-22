import AppKit
import SwiftUI

// The pieces the four themes share where they mean the same thing: the brand mark, type at the boards' weights, pictures placed as the
// boards place them, the game's buttons (what they do, what they say to VoiceOver), the destination menu, the library's filters, and the
// window's own controls. Each theme decides where these go and how they look; none of these draws a bar, a sidebar or a grid.

// MARK: Brand

/// The AetherNX mark: a geometric A in two strokes (the boards' `icons.brand`, on a 24-point grid).
struct BrandGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let dx = rect.minX + (rect.width - 24 * scale) / 2, dy = rect.minY + (rect.height - 24 * scale) / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: dx + x * scale, y: dy + y * scale) }
        var path = Path()
        path.addLines([p(1, 21), p(11, 3), p(15, 3), p(5, 21)])
        path.closeSubpath()
        path.addLines([p(9, 21), p(15, 10), p(23, 21), p(18, 21), p(15, 16), p(12.4, 21)])
        path.closeSubpath()
        return path
    }
}

/// The mark and the name, as every board sets them: a 31 × 30 glyph, 9 points, the name at 22 points, weight 680, tracking −0.7.
struct BrandMark: View {
    var glyph: Color
    var text: Color
    var size: CGFloat = 22

    var body: some View {
        HStack(spacing: 9 * size / 22) {
            BrandGlyph().fill(glyph).frame(width: 31 * size / 22, height: 30 * size / 22)
                .brandAnchor(.theme)   // where the setup's brand glyph lands when it hands the window over
            Text(verbatim: "AetherNX")
                .font(ThemeFont.system(size, weight: 680))
                .tracking(-0.7 * size / 22)
                .foregroundStyle(text)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "AetherNX"))
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Type

/// The system font at a CSS weight (the boards use 540, 560, 580, 590, 610, 650, 680…): SF's weight axis takes any value from 1 to 1000,
/// as Chrome sets it. Named weights stay the system's own.
enum ThemeFont {
    static func system(_ size: CGFloat, weight: Int = 400) -> Font { Font(nsFont(size, weight: weight)) }

    static func nsFont(_ size: CGFloat, weight: Int) -> NSFont {
        let named: NSFont.Weight = switch weight {
        case ..<350: .light
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        case ..<750: .bold
        case ..<850: .heavy
        default: .black
        }
        let base = NSFont.systemFont(ofSize: size, weight: named)
        guard ![400, 500, 600, 700, 800, 900].contains(weight) else { return base }
        let axis = NSNumber(value: 0x7767_6874)   // 'wght'
        let descriptor = base.fontDescriptor.addingAttributes([.variation: [axis: NSNumber(value: weight)]])
        return NSFont(descriptor: descriptor, size: size) ?? base
    }

    /// Georgia, for Luxury Gaming's title; the system serif where it is missing.
    static func georgia(_ size: CGFloat) -> Font {
        NSFont(name: "Georgia", size: size) != nil ? .custom("Georgia", fixedSize: size) : .system(size: size, design: .serif)
    }

    /// A Japanese Mincho at bold, for Neo Japanese's setup counter: Hiragino Mincho ProN W6, else the system's.
    static func mincho(_ size: CGFloat) -> Font {
        NSFont(name: "HiraMinProN-W6", size: size) != nil ? .custom("HiraMinProN-W6", fixedSize: size) : .system(size: size, weight: .bold, design: .serif)
    }
}

// MARK: Pictures

/// A picture file decoded at the size it is drawn (`ThumbnailCache`), placed as CSS places a background: `cover` fills the frame and
/// keeps the picture's proportions, and `position` is where the spare part goes on each axis (0.5, 0.2 is CSS's `50% 20%`); `fit`
/// shows all of it. No decoding and no file reads while the view is drawn; a picture that changes never flashes the previous one.
struct ArtworkImage: View {
    enum Mode: Equatable { case cover, fit }

    let path: String?
    var mode: Mode = .cover
    var position: UnitPoint = .center
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    @State private var loadedKey: String?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let pixels = pixelSize(for: size)
            ZStack(alignment: .topLeading) {
                if let image {
                    let placed = place(CGSize(width: image.width, height: image.height), in: size)
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: placed.width, height: placed.height)
                        .offset(x: placed.minX, y: placed.minY)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .task(id: "\(path ?? "")|\(pixels / 64)") { await load(pixels: pixels) }
        }
        .accessibilityHidden(true)
    }

    /// Where the picture goes in a frame of `size`, as CSS `background-size: cover|contain` with `background-position`.
    func place(_ picture: CGSize, in size: CGSize) -> CGRect {
        guard picture.width > 0, picture.height > 0 else { return .zero }
        let scale = mode == .cover ? max(size.width / picture.width, size.height / picture.height)
                                   : min(size.width / picture.width, size.height / picture.height)
        let width = picture.width * scale, height = picture.height * scale
        return CGRect(x: (size.width - width) * position.x, y: (size.height - height) * position.y, width: width, height: height)
    }

    /// The decoded size: the picture's longer side as drawn, in pixels (a cover of a square picture in a wide frame is as wide as tall).
    private func pixelSize(for size: CGSize) -> Int {
        let side = max(size.width, size.height)
        return Int((side * displayScale).rounded(.up))
    }

    private func load(pixels: Int) async {
        let key = "\(path ?? "")|\(pixels)"
        guard key != loadedKey else { return }
        guard let path, pixels > 0 else { image = nil; loadedKey = key; return }
        let decoded = await ThumbnailCache.shared.image(at: path, maxPixels: max(pixels, 64))
        guard !Task.isCancelled else { return }
        image = decoded
        loadedKey = key
    }
}

extension GameArtwork {
    /// The game's square picture as a path (online icon or box art, else the game's own icon); nil when it has none.
    @MainActor static func squarePath(_ game: Game, model: AppModel) -> String? { model.artwork.icon(for: game) }
    /// The game's wide picture (a banner when a service had one), else the square one.
    @MainActor static func widePath(_ game: Game, model: AppModel) -> String? { model.artwork.banner(for: game) ?? model.artwork.icon(for: game) }
}

/// A game's picture for a theme: the wide one (heroes, backdrops) or the square one (covers), placed at `position`, over `placeholder`
/// while it loads and when there is none. It asks the artwork store for the game once, as `GameArtwork` does.
struct ThemeArtwork<Placeholder: View>: View {
    let game: Game
    var kind: ArtworkKind = .square
    var position: UnitPoint = .center
    @ViewBuilder var placeholder: () -> Placeholder
    @Environment(AppModel.self) private var model

    var body: some View {
        let path = kind == .wide ? GameArtwork.widePath(game, model: model) : GameArtwork.squarePath(game, model: model)
        ZStack {
            if path == nil { placeholder() }
            ArtworkImage(path: path, mode: .cover, position: position)
        }
        .accessibilityHidden(true)
        .task(id: model.artwork.lookupKey(for: game)) { model.artwork.request(game) }
    }
}

extension ThemeArtwork where Placeholder == ArtworkPlaceholder {
    init(game: Game, kind: ArtworkKind = .square, position: UnitPoint = .center) {
        self.init(game: game, kind: kind, position: position) { ArtworkPlaceholder(game: game) }
    }
}

/// The boards' focal points as CSS positions (`background-position: 50% 20%` and the like).
extension UnitPoint {
    static func css(_ x: CGFloat, _ y: CGFloat) -> UnitPoint { UnitPoint(x: x / 100, y: y / 100) }
}

// MARK: The game's buttons

/// The game's one primary action, for its state at the chosen destination (`StudioPresentation.action`): the same decision on every
/// surface of every theme. The theme draws the label and the button style; this does the work, Return, and what VoiceOver says.
struct GamePrimaryButton<Label: View>: View {
    @Environment(StudioPresentation.self) private var presentation
    let game: Game
    var isDefault = true
    @ViewBuilder var label: (GameAction) -> Label

    var body: some View {
        let action = presentation.action(for: game)
        Button { presentation.perform(presentation.action(for: game), for: game) } label: { label(action) }
            .keyboardShortcut(isDefault && presentation.popover == nil ? .defaultAction : nil)   // a panel of the bar hands its Return to this window too
            .accessibilityLabel(Self.accessibilityLabel(action))
            .accessibilityHint(Self.accessibilityHint(action, game: game))
            .help(Self.accessibilityHint(action, game: game))
    }

    static func accessibilityLabel(_ action: GameAction) -> Text {
        if case .unavailable(let blocker) = action { return Text("Not available: \(blocker.status)") }
        return Text(action.title)
    }

    static func accessibilityHint(_ action: GameAction, game: Game) -> Text {
        switch action {
        case .play, .playing: Text("Starts \(game.name)")
        case .prepare: Text("Builds \(game.name) for this destination")
        case .exportIPA: Text("Saves a copy of the IPA")
        case .showProgress: Text("Opens Activity")
        case .resolve(let blocker), .unavailable(let blocker): Text(blocker.explanation)
        }
    }
}

/// The words and the symbol of a primary action, as the boards set them: the play triangle, then the word.
struct GameActionLabel: View {
    let action: GameAction
    var iconSize: CGFloat = 15
    var spacing: CGFloat = 10

    var body: some View {
        HStack(spacing: spacing) {
            if let image = action.systemImage { Image(systemName: image).font(.system(size: iconSize, weight: .bold)).accessibilityHidden(true) }
            if case .unavailable(let blocker) = action { Text(verbatim: blocker.status) } else { Text(action.title) }
        }
        .lineLimit(1)
    }
}

/// Details (⌘I), for the theme's own label.
struct GameDetailsButton<Label: View>: View {
    @Environment(StudioPresentation.self) private var presentation
    let game: Game
    @ViewBuilder var label: () -> Label

    var body: some View {
        Button { presentation.open(.details(game.id)) } label: { label() }
            .accessibilityLabel(Text("Details"))
            .accessibilityHint(Text("Versions, builds, saves and settings of \(game.name)"))
            .help(Text("Details (⌘I)"))
    }
}

/// Add to or remove from Favorites (⌘D); `label` draws the heart filled when it is one.
struct GameFavoriteButton<Label: View>: View {
    @Environment(StudioSelection.self) private var selection
    let game: Game
    @ViewBuilder var label: (_ isFavorite: Bool) -> Label

    var body: some View {
        let isFavorite = selection.isFavorite(game.id)
        Button { selection.toggleFavorite(game.id) } label: { label(isFavorite) }
            .accessibilityLabel(isFavorite ? Text("Remove from Favorites") : Text("Add to Favorites"))
            .accessibilityAddTraits(isFavorite ? .isSelected : [])
            .help(isFavorite ? Text("Remove from Favorites (⌘D)") : Text("Add to Favorites (⌘D)"))
    }
}

/// A game's context menu, the same in every theme (G27): its primary action (or why it cannot run), Details and three of its sections,
/// the favorite, and Show in Finder. Choosing an item selects the game first, so the page and the menus agree on which game it was.
struct GameContextMenu: View {
    let game: Game
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        let action = presentation.action(for: game)
        Button {
            selection.selectedID = game.id
            presentation.perform(presentation.action(for: game), for: game)
        } label: {
            if case .unavailable(let blocker) = action { Text(verbatim: blocker.status) } else { Text(action.title) }
        }
        Divider()
        Button("Details") { selection.selectedID = game.id; presentation.open(.details(game.id)) }
        Button(DetailsSection.saves.title) { selection.selectedID = game.id; presentation.open(.detailsSection(game.id, .saves)) }
        Button(DetailsSection.playOptions.title) { selection.selectedID = game.id; presentation.open(.detailsSection(game.id, .playOptions)) }
        Button(DetailsSection.builds.title) { selection.selectedID = game.id; presentation.open(.detailsSection(game.id, .builds)) }
        Divider()
        Button(selection.isFavorite(game.id) ? "Remove from Favorites" : "Add to Favorites") { selection.toggleFavorite(game.id) }
        Divider()
        Button("Show in Finder") { Finder.reveal(game.kind == .archives ? game.id : game.folder) }
    }
}

extension View {
    /// A game's cover or row: its context menu, and a double click that runs its primary action, the same in every theme (G27).
    func gameItem(_ game: Game, presentation: StudioPresentation) -> some View {
        simultaneousGesture(TapGesture(count: 2).onEnded { presentation.perform(presentation.action(for: game), for: game) })
            .contextMenu { GameContextMenu(game: game) }
    }
}

/// The heart of the boards: outlined, filled when the game is a favorite.
struct FavoriteHeart: View {
    let isFavorite: Bool
    var size: CGFloat = 19

    var body: some View {
        Image(systemName: isFavorite ? "heart.fill" : "heart").font(.system(size: size, weight: .regular)).accessibilityHidden(true)
    }
}

// MARK: Window-wide controls

/// The destination (Mac, iPhone, iPad): the theme draws the button, which opens a panel in the theme's clothes (`DestinationPanel`). It says
/// its name and value to VoiceOver.
struct DestinationMenu<Label: View>: View {
    @Environment(StudioSelection.self) private var selection
    @ViewBuilder var label: (Destination) -> Label

    var body: some View {
        PopoverButton(popover: .destination) { label(selection.destination) } panel: { DestinationPanel() }
            .accessibilityLabel(Text("Destination"))
            .accessibilityValue(Text(selection.destination.title))
            .help(Text("Where you play: each game's button prepares and plays for this destination"))
    }
}

/// The destination as items of a menu, for a bar too narrow to show it (Apple Premium's More menu).
struct DestinationItems: View {
    @Environment(StudioSelection.self) private var selection

    var body: some View {
        @Bindable var selection = selection
        Picker(selection: $selection.destination) {
            ForEach(Destination.allCases) { destination in SwiftUI.Label(destination.title, systemImage: destination.systemImage).tag(destination) }
        } label: { Text("Destination") }
        .pickerStyle(.inline)
    }
}

/// The person at this Mac: the theme draws their picture (`ProfileChip`), which opens their panel (`ProfilePanel`).
struct ProfileButton<Label: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @ViewBuilder var label: () -> Label

    var body: some View {
        PopoverButton(popover: .profile) { label() } panel: { ProfilePanel() }
            .accessibilityLabel(Text("Your profile"))
            .accessibilityValue(value)
            .help(Text("Your profile: play time, the last games, saves and accounts"))
    }

    /// The name, then what the picture's ring and dot show.
    private var value: Text {
        let signal = ProfileSignal(model)
        var parts = [presentation.person.name]
        if signal.running { parts.append(signal.progress.formatted(.percent.precision(.fractionLength(0)))) }
        if signal.connected { parts.append(String(localized: "Connected now")) }
        return Text(verbatim: parts.joined(separator: ", "))
    }
}

/// A button of the bar with a panel hanging from it, in the clothes of the theme on screen.
private struct PopoverButton<Label: View, Panel: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(MotionGate.self) private var gate
    @Environment(\.studioPalette) private var palette
    let popover: StudioPopover
    @ViewBuilder var label: () -> Label
    @ViewBuilder var panel: () -> Panel

    var body: some View {
        Button { presentation.popover = presentation.popover == popover ? nil : popover } label: { label() }
            .buttonStyle(BarButtonStyle(open: presentation.popover == popover))
            .fixedSize()
            .popover(isPresented: Binding(get: { presentation.popover == popover },
                                          set: { if !$0, presentation.popover == popover { presentation.popover = nil } }), arrowEdge: .bottom) {
                panel()
                    .environment(model)
                    .environment(selection)
                    .environment(presentation)
                    .environment(gate)
                    .studioSheet(palette)
            }
    }
}

/// Search (⌘K): the search palette, from a field-like button or a magnifying glass.
struct SearchButton<Label: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @ViewBuilder var label: () -> Label

    var body: some View {
        Button { presentation.open(.search) } label: { label() }
            .disabled(model.games.isEmpty)
            .accessibilityLabel(Text("Search"))
            .help(Text("Search the library (⌘K)"))
    }
}

/// Add Games (⌘O): the folder or files to add, with the plan shown before anything moves.
struct AddGamesButton<Label: View>: View {
    @Environment(AppModel.self) private var model
    @ViewBuilder var label: () -> Label

    var body: some View {
        Button { model.chooseLibraryFolder(selectsGames: true) } label: { label() }
            .disabled(model.engine == nil)
            .accessibilityLabel(Text("Add Games…"))
            .help(Text("Add games (⌘O); you can also drop files on the window"))
    }
}

/// How many jobs run or wait, and whether the last one failed: what an Activity entry shows when there is something to show.
struct ActivityCount {
    let running: Int
    let failed: Bool

    @MainActor init(_ model: AppModel) {
        running = (model.job?.isRunning == true ? 1 : 0) + model.buildQueue.count
        failed = model.job?.state == .failed
    }

    var accessibilityValue: Text {
        running > 0 ? Text("\(running) running or waiting") : failed ? Text("The last job failed") : Text("Nothing running")
    }
}

// MARK: The library's lists

/// The games a route shows, in its order: the library with the search and the filters, the favorites, the recents.
enum ThemeLibrary {
    @MainActor static func games(for route: StudioRoute, model: AppModel, selection: StudioSelection, presentation: StudioPresentation) -> [Game] {
        let visible = LibraryQuery.visible(model.games, hidden: selection.hiddenGames)
        var options = selection.gallery
        switch route {
        case .favorites: options.favoritesOnly = true
        case .recents:
            return LibraryQuery.recent(visible, limit: visible.count) { model.playLog.record(for: $0)?.lastPlayed }
                .filter { model.playLog.record(for: $0)?.lastPlayed != nil }
        default: break
        }
        return LibraryQuery.gallery(visible, options: options, query: selection.query, favorites: selection.favorites, destination: selection.destination,
                                    action: presentation.action(for:)) { model.playLog.record(for: $0)?.lastPlayed }
    }

    /// The recent games for a Home: played ones, the latest first, then the rest by title.
    @MainActor static func recent(model: AppModel, selection: StudioSelection, limit: Int) -> [Game] {
        LibraryQuery.recent(LibraryQuery.visible(model.games, hidden: selection.hiddenGames), limit: limit) { model.playLog.record(for: $0)?.lastPlayed }
    }

    /// The game a Home features: the selection, else the game played last.
    @MainActor static func featured(model: AppModel, selection: StudioSelection) -> Game? {
        let visible = LibraryQuery.visible(model.games, hidden: selection.hiddenGames)
        if let id = selection.selectedID, let game = visible.first(where: { $0.id == id }) { return game }
        return recent(model: model, selection: selection, limit: 1).first
    }
}

/// The library's filters and order in one menu (the theme draws its button): system, state, what runs here, favorites, the order,
/// and Clear Filters when one is on.
struct LibraryFilterMenu<Label: View>: View {
    @Environment(StudioSelection.self) private var selection
    /// Favorites lists only favorites already: its menu leaves the toggle out.
    var offersFavoritesOnly = true
    @ViewBuilder var label: (_ isFiltering: Bool) -> Label

    var body: some View {
        @Bindable var selection = selection
        Menu {
            Picker(selection: $selection.gallery.generation) {
                Text("All Systems").tag(GalleryOptions.Generation.all)
                Text(verbatim: "Switch 1").tag(GalleryOptions.Generation.switch1)
                Text(verbatim: "Switch 2").tag(GalleryOptions.Generation.switch2)
            } label: { Text("System") }
            Picker(selection: $selection.gallery.status) {
                Text("Any State").tag(GalleryOptions.Status.all)
                Text("Ready").tag(GalleryOptions.Status.ready)
                Text("To Prepare").tag(GalleryOptions.Status.needsBuild)
                Text("In Progress").tag(GalleryOptions.Status.inProgress)
                Text("Needs Attention").tag(GalleryOptions.Status.attention)
            } label: { Text("State") }
            Toggle(isOn: $selection.gallery.compatibleOnly) { Text("Only Games for This Destination") }
            if offersFavoritesOnly {
                Toggle(isOn: $selection.gallery.favoritesOnly) { Text("Only Favorites") }
            }
            Divider()
            Picker(selection: $selection.gallery.sort) {
                Text("Title").tag(GalleryOptions.Sort.title)
                Text("Recently Played").tag(GalleryOptions.Sort.recentlyPlayed)
                Text("Size").tag(GalleryOptions.Sort.size)
            } label: { Text("Sort By") }
            if selection.gallery.isFiltering || !selection.query.isEmpty {
                Divider()
                Button("Clear Filters") { selection.gallery.resetFilters(); selection.query = "" }
            }
        } label: {
            label(selection.gallery.isFiltering)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text("Filters and Order"))
        .accessibilityValue(selection.gallery.isFiltering ? Text("Filtering") : Text("All games"))
        .help(Text("Filters and order"))
    }
}

/// No game matches: what is on, and one button that clears it.
struct LibraryNoResults: View {
    @Environment(StudioSelection.self) private var selection
    var tint: Color = .accentColor
    /// The button's words over `tint`: white by default; a dark colour over a light tint, for contrast.
    var label: Color = .white

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(selection.query.isEmpty ? "No games match these filters." : "No game matches “\(selection.query)”.")
                .font(.system(size: 17, weight: .semibold))
            Button { selection.gallery.resetFilters(); selection.query = "" } label: { Text("Clear Filters").foregroundStyle(label) }
                .buttonStyle(.borderedProminent)
                .tint(tint)
        }
        .padding(.vertical, 24)
    }
}

/// The page of a route that is a service, not a list of games: Activity, Devices, Engines, as in their sheet and Settings panes. It fills
/// the space it is given (its scroller at that space's edge); `layout` puts its content in line with the theme's page title.
struct ServicePage: View {
    let route: StudioRoute
    var layout = StudioFormLayout()
    @Environment(\.studioPalette) private var palette

    var body: some View {
        switch route {
        case .activity: ActivityContent(layout: layout)
        case .devices: PreferencesDevicesPane().studioForm(layout, palette: palette)
        case .engines: PreferencesEnginesPane().studioForm(layout, palette: palette)
        default: EmptyView()
        }
    }
}

// MARK: The window

/// Puts the window's own close, minimize and full-screen buttons where the theme's board has them (`origin`: the first button's top left,
/// in points from the window's top left), and keeps them there through resizes and full screen. They stay the system's buttons.
struct TrafficLights: NSViewRepresentable {
    var origin: CGPoint

    func makeNSView(context: Context) -> TrafficLightView { TrafficLightView() }

    func updateNSView(_ view: TrafficLightView, context: Context) {
        view.origin = origin
        view.place()
    }

    final class TrafficLightView: NSView {
        var origin = CGPoint(x: 20, y: 20)
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didExitFullScreenNotification,
                         NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.place() }
                })
            }
            DispatchQueue.main.async { [weak self] in self?.place() }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        func place() {
            guard let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let mini = window.standardWindowButton(.miniaturizeButton),
                  let zoom = window.standardWindowButton(.zoomButton),
                  let titlebar = close.superview, let container = titlebar.superview else { return }
            let buttons = [close, mini, zoom]
            let height = close.frame.height
            // The title bar grows to hold the buttons where the board puts them, so they are still clicked as the system's buttons
            let barHeight = origin.y + height + max(0, origin.y - 4)
            var frame = container.frame
            frame.size.height = barHeight
            frame.origin.y = window.frame.height - barHeight
            container.frame = frame
            let spacing = mini.frame.minX - close.frame.minX
            for (index, button) in buttons.enumerated() {
                button.setFrameOrigin(NSPoint(x: origin.x + CGFloat(index) * (spacing > 0 ? spacing : 20), y: barHeight - origin.y - height))
            }
        }
    }
}

extension View {
    /// The window's own buttons at the board's place, and the theme's background areas dragging the window.
    func themeWindow(trafficLights origin: CGPoint) -> some View {
        background(TrafficLights(origin: origin).frame(width: 0, height: 0))
    }

    /// A bar's empty space moves the window, as a title bar does.
    func windowDragArea() -> some View {
        gesture(WindowDragGesture())
    }
}

/// Under a library page: the space left on the library's disk, and the folders the scan could not read as games, each with its reason and
/// Show in Finder. Every theme's library page ends with it, in the theme's colours (`.foregroundStyle` from outside; secondary text
/// follows the colour scheme).
struct LibraryStatusFooter: View {
    /// false under a page that already shows the scan's problems (an empty page's `LibraryScanProblems`): only the free space then.
    var showsProblems = true
    @Environment(AppModel.self) private var model
    @State private var free: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let free, let first = model.libraryFolders.first {
                Text("\(free.fileSize) free on \(Storage.volumeName(of: first))")
                    .font(.system(size: 12)).opacity(0.7)
            }
            // The last read failed as a whole: the games listed are those of the read before (G12)
            if showsProblems, let failure = model.scanFailure {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("The library could not be read again: the games listed are those of the last read.").font(.system(size: 13, weight: .medium))
                        Text(verbatim: Redaction.redact(failure)).font(.system(size: 11)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.paletteWarning)
                }
            }
            if showsProblems, !model.scanErrors.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(model.scanErrors, id: \.self) { error in
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: URL(filePath: error.folder).lastPathComponent).font(.system(size: 13, weight: .medium))
                                        .help(Text(verbatim: Redaction.redact(error.folder)))
                                    Text(verbatim: Redaction.redact(error.message)).font(.system(size: 11)).opacity(0.7)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer()
                                Button("Show in Finder") { Finder.reveal(error.folder) }
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text("Folders not recognised as games: \(model.scanErrors.count)").font(.system(size: 13))
                }
            }
        }
        .task(id: model.libraryFolders.first) {
            guard let first = model.libraryFolders.first else { free = nil; return }
            free = await Task.detached(priority: .utility) { Storage.space(at: first)?.free }.value
        }
    }
}
