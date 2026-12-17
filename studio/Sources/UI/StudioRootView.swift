import SwiftUI

/// The main window: the toolbar over Cinema or the Gallery, or the welcome when there is nothing to show yet; the sheets
/// and alerts; the keyboard and a game controller moving the selection (one focusable region whose selection draws the ring:
/// lazy rows and grids do not create their off-screen tiles, so focus cannot move tile by tile).
struct StudioRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var libraryFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let games = visibleGames
            let shown = galleryGames(games)
            ZStack(alignment: .top) {
                (selection.view == .gallery ? StudioStyle.galleryBackground : StudioStyle.cinemaBackground)
                    .ignoresSafeArea()
                content(games: games, shown: shown, size: size, top: proxy.safeAreaInsets.top)
                    .frame(width: size.width, height: size.height, alignment: .top)
            }
            .foregroundStyle(selection.view == .gallery ? StudioStyle.galleryText : StudioStyle.cinemaText)
            .focusable()
            .focused($libraryFocused)
            .focusEffectDisabled()
            .onMoveCommand { direction in move(direction, games: games, shown: shown, width: size.width) }
            .onKeyPress(.escape) {
                guard selection.view == .gallery, !selection.query.isEmpty else { return .ignored }
                selection.query = ""
                return .handled
            }
            .onKeyPress(.space) {   // Details, as Quick Look; never starts a game
                guard presentation.sheet == nil, let id = selection.selectedID, !games.isEmpty else { return .ignored }
                presentation.open(.details(id))
                return .handled
            }
            .onKeyPress(characters: ["."]) { _ in   // favorite, as in Photos
                guard presentation.sheet == nil, let id = selection.selectedID else { return .ignored }
                selection.toggleFavorite(id)
                return .handled
            }
            .onAppear {
                libraryFocused = true
                installGamepad(width: size.width)
            }
            .onChange(of: size.width) { _, width in installGamepad(width: width) }
        }
        .frame(minWidth: 960, minHeight: 640)
        .toolbar { StudioToolbar(model: model, selection: selection, presentation: presentation) }
        .toolbarBackgroundVisibility(selection.view == .cinema || model.games.isEmpty ? .hidden : .automatic, for: .windowToolbar)
        .navigationTitle(selection.view == .cinema ? Text("Cinema") : Text("Gallery"))
        .background(WindowSizer())
        .preferredColorScheme(.dark)
        .studioUpdateNotice()
        .studioCompanionRequests()
        .studioFirstRun()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selection.view)
        .onChange(of: model.hasScanned) { _, _ in settleSelection() }
        .onChange(of: model.games.map(\.id)) { _, _ in settleSelection() }
        .onChange(of: selection.selectedID) { _, id in if model.selectedGameID != id { model.selectedGameID = id } }
        .onChange(of: model.selectedGameID) { _, id in if let id, selection.selectedID != id { selection.selectedID = id } }
        .onChange(of: presentation.focusReturn) { _, _ in libraryFocused = true }
        .onAppear { settleSelection() }
        .sheet(item: sheetBinding) { sheet in
            sheetContent(sheet)
                .studioCompanionRequests()
                .environment(model)
                .environment(selection)
                .environment(presentation)
        }
        .sheet(item: gatherBinding) { request in
            GatherPlanSheet(request: request)
                .modifier(SheetAlerts(model: model))
                .studioCompanionRequests()
                .environment(model)
        }
        .alert(model.confirmation?.title ?? "", isPresented: confirmationShown, presenting: model.confirmation) { confirmation in
            Button(confirmation.actionTitle) { confirmation.action() }
            Button("Cancel", role: .cancel) {}
        } message: { confirmation in
            Text(verbatim: confirmation.message)
        }
        .alert(Text("AetherNX"), isPresented: errorShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: model.errorMessage ?? "")
        }
        .dropDestination(for: URL.self) { urls, _ in
            let usable = urls.filter(\.isFileURL)
            guard !usable.isEmpty else { return false }
            model.addGameLocations(usable, selectsGames: true)   // a dry run first: nothing moves before the plan is accepted
            return true
        }
    }

    @ViewBuilder
    private func content(games: [Game], shown: [Game], size: CGSize, top: CGFloat) -> some View {
        if games.isEmpty {
            WelcomeView(size: size)
        } else {
            switch selection.view {
            case .cinema: CinemaView(games: games, size: size, topInset: top)
            case .gallery: GalleryView(games: games, shown: shown, size: size)
            }
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: StudioSheet) -> some View {
        switch sheet {
        case .details(let id):
            if let game = model.games.first(where: { $0.id == id }) { GameDetailsSheet(game: game) } else { MissingGameSheet() }
        case .activity:
            ActivitySheet().modifier(SheetAlerts(model: model))
        case .search:
            SearchPalette().modifier(SheetAlerts(model: model))
        case .resolve(let id, let blocker), .unavailable(let id, let blocker):
            if let game = model.games.first(where: { $0.id == id }) { ResolveSheet(game: game, blocker: blocker).modifier(SheetAlerts(model: model)) } else { MissingGameSheet() }
        }
    }

    // MARK: Lists and selection

    /// The library without the games the person hid (Details → Storage → Remove from Library → Hide).
    private var visibleGames: [Game] { LibraryQuery.visible(model.games, hidden: selection.hiddenGames) }

    private func galleryGames(_ games: [Game]) -> [Game] {
        LibraryQuery.gallery(games, options: selection.gallery, query: selection.query, favorites: selection.favorites,
                             destination: selection.destination, action: presentation.action(for:)) { model.playLog.record(for: $0)?.lastPlayed }
    }

    private func settleSelection() {
        guard model.hasScanned, !model.isScanning else { return }
        selection.settle(in: visibleGames) { model.playLog.record(for: $0)?.lastPlayed }
        // The menus, ⌘R, ⌘I, the companion and a controller read the model's selection: it is set at launch too, not only on a change
        if model.selectedGameID != selection.selectedID { model.selectedGameID = selection.selectedID }
    }

    /// The arrow keys: along Cinema's row, or across the Gallery's grid by rows and columns.
    private func move(_ direction: MoveCommandDirection, games: [Game], shown: [Game], width: CGFloat) {
        let mapped: LibraryQuery.MoveDirection
        switch direction {
        case .left: mapped = .left
        case .right: mapped = .right
        case .up: mapped = .up
        case .down: mapped = .down
        @unknown default: return
        }
        step(mapped, games: games, shown: shown, width: width)
    }

    private func step(_ direction: LibraryQuery.MoveDirection, games: [Game], shown: [Game], width: CGFloat) {
        let list: [Game], columns: Int
        switch selection.view {
        case .cinema:
            guard direction == .left || direction == .right else { return }
            list = CinemaView.row(games, selectedID: selection.selectedID, width: width) { model.playLog.record(for: $0)?.lastPlayed }
            columns = list.count
        case .gallery:
            list = shown
            columns = StudioStyle.galleryColumns(for: width, compact: selection.gallery.density == .compact)
        }
        guard !list.isEmpty else { return }
        guard let index = list.firstIndex(where: { $0.id == selection.selectedID }) else {
            selection.selectedID = list[0].id
            return
        }
        selection.selectedID = list[LibraryQuery.move(from: index, count: list.count, columns: columns, direction: direction)].id
    }

    /// A controller moves the selection, A runs the primary action, B closes a sheet, Y opens Details, Menu switches between
    /// Cinema and the Gallery. Input reaches the window only while AetherNX is the active app (a game in front keeps it).
    private func installGamepad(width: CGFloat) {
        model.consoleHandler = { event in
            guard NSApp.isActive else { return }
            // Nothing behind an alert or the first-run sheet: A would run the selected game's action under it
            // A message on screen: A or B closes it (a person with only a controller is never stuck behind it)
            if model.errorMessage != nil, event == .primary || event == .back { model.errorMessage = nil; return }
            guard model.companion.request == nil, model.confirmation == nil, model.errorMessage == nil,
                  UserDefaults.standard.bool(forKey: Pref.setupCompleted) else { return }
            switch event {
            case .left, .right, .up, .down:
                if presentation.sheet != nil { return }
                let direction: LibraryQuery.MoveDirection = event == .left ? .left : event == .right ? .right : event == .up ? .up : .down
                step(direction, games: visibleGames, shown: galleryGames(visibleGames), width: width)
            case .primary:
                guard presentation.sheet == nil, let game = model.selectedGame else { return }
                presentation.perform(presentation.action(for: game), for: game)
            case .back:
                if presentation.sheet != nil { presentation.close() } else if selection.view == .gallery { selection.view = .cinema }
            case .secondary:
                guard presentation.sheet == nil, let id = selection.selectedID else { return }
                presentation.open(.details(id))
            case .menu:   // ≡: the couch mode (Cinema, full screen); in it, switches between Cinema and the Gallery
                guard presentation.sheet == nil else { return }
                if FullScreen.isMainWindowFullScreen { selection.view = selection.view == .cinema ? .gallery : .cinema }
                else { selection.view = .cinema; FullScreen.toggleMainWindow() }
            }
        }
    }

    // MARK: Bindings

    private var sheetBinding: Binding<StudioSheet?> {
        Binding(get: { presentation.sheet }, set: { value in if value == nil { presentation.close() } else { presentation.sheet = value } })
    }

    private var gatherBinding: Binding<GatherRequest?> {
        Binding(get: { model.gatherRequest }, set: { model.gatherRequest = $0 })
    }

    private var confirmationShown: Binding<Bool> {
        Binding(get: { model.confirmation != nil && presentation.sheet == nil }, set: { if !$0 { model.confirmation = nil } })
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { model.errorMessage != nil && presentation.sheet == nil }, set: { if !$0 { model.errorMessage = nil } })
    }
}

/// The model's questions and messages, shown over a sheet: the window's own alert cannot show while a sheet is up, and a message
/// raised from a sheet (a refused build, the Time Machine question) must be seen where the person is.
struct SheetAlerts: ViewModifier {
    let model: AppModel
    var enabled = true

    func body(content: Content) -> some View {
        content
            .alert(model.confirmation?.title ?? "", isPresented: Binding(get: { enabled && model.confirmation != nil }, set: { if !$0 { model.confirmation = nil } }),
                   presenting: model.confirmation) { confirmation in
                Button(confirmation.actionTitle) { confirmation.action() }
                Button("Cancel", role: .cancel) {}
            } message: { confirmation in
                Text(verbatim: confirmation.message)
            }
            .alert(Text(verbatim: "AetherNX"), isPresented: Binding(get: { enabled && model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(verbatim: model.errorMessage ?? "")
            }
    }
}

private struct MissingGameSheet: View {
    @Environment(StudioPresentation.self) private var presentation
    var body: some View {
        VStack(spacing: 16) {
            Text("This game is no longer in your library.")
            Button("Close") { presentation.close() }.keyboardShortcut(.cancelAction)
        }
        .padding(32)
    }
}
