import SwiftUI

/// The main window's coordinator: one theme's structure on screen (`ThemeRoot`), and around it what every theme shares — the sheets
/// and alerts, files dropped on the window, the keyboard and a game controller, the setup and the update notice. The services
/// live in `AppModel`; the selection, the route, the search and the filters in `StudioSelection`; the actions in `StudioPresentation`.
/// None of them is made or reset by a theme, so changing theme keeps a running build, the selection and an open sheet.
///
/// While the setup is up (`AppModel.setup`), its stage covers the window and takes the keyboard and the controller; the theme under it
/// is drawn, at a first run only from the Theme step on, and takes no input.
struct StudioRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(MotionGate.self) private var gate
    @AppStorage(StudioTheme.key) private var storedTheme: String?
    @FocusState private var windowFocused: Bool

    var body: some View {
        let theme = StudioTheme.effective(storedTheme)
        let palette = StudioPalette.of(theme)
        let flow = model.setup
        ZStack {
            if flow?.showsTheme ?? true {
                themeLayer(theme, under: flow)
            }
            if let flow {
                SetupStage(flow: flow)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .overlayPreferenceValue(BrandAnchorKey.self) { anchors in
            if let flow = model.setup, flow.isHandingOff, gate.level == .full {
                SetupHandoffFlight(anchors: anchors, color: SetupSkin.theme(theme).brand)
            }
        }
        .frame(minWidth: 960, minHeight: 640)
        .onAppear {
            windowFocused = model.setup == nil
            installGamepad()
            settleSelection()
            if presentation.entersFullScreenOnAppear {   // Couch Mode chosen while the window was closed
                presentation.entersFullScreenOnAppear = false
                DispatchQueue.main.async { FullScreen.toggleMainWindow() }
            }
        }
        .background(WindowSizer())
        .background(MotionGate.WindowProbe(gate: gate))
        .studioPalette(palette)
        .studioUpdateNotice()
        .studioWhatsNew()
        .studioCompanionRequests()
        .onChange(of: model.setup == nil) { _, gone in if gone { windowFocused = true } }
        .onChange(of: model.setup.map { !$0.isHandingOff } ?? false, initial: true) { _, covers in gate.setThemeCovered(covers) }
        .onChange(of: model.hasScanned) { _, _ in settleSelection() }
        .onChange(of: model.games.map(\.id)) { _, ids in
            settleSelection()
            closeSheetOfMissingGame(Set(ids))
        }
        .onChange(of: selection.hiddenGames) { _, _ in settleSelection() }   // a hidden selection is replaced at once (G10)
        .onChange(of: selection.selectedID) { _, id in if model.selectedGameID != id { model.selectedGameID = id } }
        .onChange(of: model.selectedGameID) { _, id in if let id, selection.selectedID != id { selection.selectedID = id } }
        .onChange(of: presentation.focusReturn) { _, _ in windowFocused = true }
        .modifier(StudioSystemHooks(model: model, presentation: presentation, selection: selection))
        .onChange(of: storedTheme) { _, _ in if model.setup == nil { windowFocused = true } }   // the new structure takes the keys where the old one had them
        .sheet(item: sheetBinding) { sheet in
            sheetContent(sheet)
                .studioCompanionRequests()
                .themeMotion(theme)
                .environment(model)
                .environment(selection)
                .environment(presentation)
                .environment(gate)
                .studioSheet(palette)
        }
        .sheet(item: gatherBinding) { request in
            GatherPlanSheet(request: request)
                .modifier(SheetAlerts(model: model))
                .studioCompanionRequests()
                .themeMotion(theme)
                .environment(model)
                .environment(selection)
                .environment(presentation)
                .environment(gate)
                .studioSheet(palette)
        }
        .alert(model.confirmation?.title ?? "", isPresented: confirmationShown, presenting: model.confirmation) { confirmation in
            Button(confirmation.actionTitle, role: confirmation.isDestructive ? .destructive : nil) { confirmation.action() }
            Button("Cancel", role: .cancel) {}
        } message: { confirmation in
            Text(verbatim: confirmation.message)
        }
        .alert(Text("AetherNX"), isPresented: errorShown) {
            if let pane = model.errorSettingsPane, presentation.canOpenSettings {
                Button("Open Settings") { presentation.openSettings(pane) }
            }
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

    /// The theme's structure with the window's keys. Under the setup it is drawn behind the stage's veil, out of focus and a little
    /// closer, and takes no input; at the setup's hand-off it comes into focus and settles.
    private func themeLayer(_ theme: StudioTheme, under flow: SetupFlow?) -> some View {
        let covered = flow != nil && flow?.isHandingOff != true
        return ThemeRoot(theme: theme)
            .overlay { if flow == nil { LaunchCurtain(theme: theme) } }   // the theme's launch motion while a game starts
            .animation(gate.animation(.easeInOut(duration: 0.18), reduced: .easeInOut(duration: 0.15)), value: theme)
            .focusable(flow == nil)
            .focused($windowFocused)
            .focusEffectDisabled()
            .onMoveCommand { direction in move(direction) }
            .onKeyPress(.return) { presentation.navigate(.primary) ? .handled : .ignored }
            .onKeyPress(.escape) { back() ? .handled : .ignored }
            .onKeyPress(.space) {   // Details, as Quick Look; never starts a game
                guard presentation.sheet == nil, presentation.popover == nil, let id = selectedOnScreen else { return .ignored }
                presentation.open(.details(id))
                return .handled
            }
            .onKeyPress(characters: ["."]) { _ in   // favorite, as in Photos
                guard presentation.sheet == nil, presentation.popover == nil, let id = selectedOnScreen else { return .ignored }
                selection.toggleFavorite(id)
                return .handled
            }
            .allowsHitTesting(flow == nil)
            .accessibilityHidden(flow != nil)
            // Under the stage's opaque backdrop (its ambient motion held, MotionGate.themeCovered), a little closer, and settling at the
            // hand-off. Still drawn: the stage fades in over it, and a theme taken away at once showed the bare window for that moment.
            // No blur: a blurred copy of the whole window took a picture the size of the screen for as long as the setup was up
            .scaleEffect(covered ? 1.03 : 1)
    }

    @ViewBuilder
    private func sheetContent(_ sheet: StudioSheet) -> some View {
        switch sheet {
        case .details(let id), .detailsSection(let id, _):
            if let game = model.games.first(where: { $0.id == id }) { GameDetailsSheet(game: game) } else { MissingGameSheet() }
        case .activity:
            ActivitySheet().modifier(SheetAlerts(model: model))
        case .statistics:
            StatisticsSheet().modifier(SheetAlerts(model: model))
        case .captures:
            CapturesSheet().modifier(SheetAlerts(model: model))
        case .search:
            SearchPalette().modifier(SheetAlerts(model: model))
        case .prepare(let id, _):
            if let game = model.games.first(where: { $0.id == id }), let draft = presentation.draft {
                PrepareSheet(draft: draft, game: game).modifier(SheetAlerts(model: model))
            } else { MissingGameSheet() }
        case .resolve(let id, let blocker), .unavailable(let id, let blocker):
            if let game = model.games.first(where: { $0.id == id }) { ResolveSheet(game: game, blocker: blocker).modifier(SheetAlerts(model: model)) } else { MissingGameSheet() }
        case .whatsNew(let versions):
            WhatsNewSheet(releases: WhatsNewCatalog.releases(for: versions)).modifier(SheetAlerts(model: model))
        }
    }

    // MARK: Selection and input

    /// The selected game when the page on screen shows it: Home (it features the selection), or a list that holds it. On a service page
    /// (Activity, Devices, Engines), or when a filter leaves it out, nothing: Return, Space and a controller act on nothing unseen.
    private var selectedOnScreen: Game.ID? {
        guard selection.route.showsGames else { return nil }
        // Home features the selection, else the game played last: that is the game on screen (G10)
        if selection.route == .home { return ThemeLibrary.featured(model: model, selection: selection)?.id }
        guard let id = selection.selectedID else { return nil }
        return ThemeLibrary.games(for: selection.route, model: model, selection: selection, presentation: presentation).contains { $0.id == id } ? id : nil
    }

    /// A sheet about a game that left the library (removed from it, or its folder gone at a rescan) closes, instead of saying it is gone.
    private func closeSheetOfMissingGame(_ ids: Set<Game.ID>) {
        guard model.hasScanned, !model.isScanning, let sheet = presentation.sheet else { return }
        switch sheet {
        case .details(let id), .detailsSection(let id, _), .prepare(let id, _), .resolve(let id, _), .unavailable(let id, _):
            if !ids.contains(id) { presentation.close() }
        case .activity, .search, .statistics, .captures, .whatsNew:
            break
        }
    }

    private func settleSelection() {
        guard model.hasScanned, !model.isScanning else { return }
        selection.settle(in: LibraryQuery.visible(model.games, hidden: selection.hiddenGames)) { model.playLog.record(for: $0)?.lastPlayed }
        // The menus, ⌘R, ⌘I, the companion and a controller read the model's selection: it is set at launch too, not only on a change
        if model.selectedGameID != selection.selectedID { model.selectedGameID = selection.selectedID }
    }

    private func move(_ direction: MoveCommandDirection) {
        let mapped: LibraryQuery.MoveDirection
        switch direction {
        case .left: mapped = .left
        case .right: mapped = .right
        case .up: mapped = .up
        case .down: mapped = .down
        @unknown default: return
        }
        step(mapped)
    }

    /// The theme moves the selection its way; a theme that leaves a direction to the window gets a step along the route's list.
    private func step(_ direction: LibraryQuery.MoveDirection) {
        guard presentation.sheet == nil, !presentation.navigate(.move(direction)) else { return }
        guard direction == .left || direction == .right else { return }
        let list = selection.route.showsGames ? ThemeLibrary.games(for: selection.route, model: model, selection: selection, presentation: presentation) : []
        guard !list.isEmpty else { return }
        guard let index = list.firstIndex(where: { $0.id == selection.selectedID }) else { selection.selectedID = list[0].id; return }
        selection.selectedID = list[LibraryQuery.move(from: index, count: list.count, columns: list.count, direction: direction)].id
    }

    /// Esc or B: the theme's own level first (a focus zone, a panel), then Settings back to where it was opened from, then a search to
    /// clear, then back to Home.
    private func back() -> Bool {
        if presentation.sheet != nil { return false }
        if presentation.popover != nil { presentation.popover = nil; return true }
        if model.diagnoses.notice != nil { model.diagnoses.dismissNotice(); return true }   // the notice of a run that ended badly (RunNotice)
        if presentation.navigate(.back) { return true }
        if selection.route == .settings { selection.leaveSettings(); return true }
        if !selection.query.isEmpty { selection.query = ""; return true }
        if selection.route != .home { selection.route = .home; return true }
        return false
    }

    /// A controller: the directions move, A runs the primary action (or what the theme's focus is on), B goes back, X opens Details,
    /// Y adds or removes the favorite, ≡ switches full screen, the shoulder buttons go to the previous and the next place, the view button
    /// opens Search. Input reaches the window only while AetherNX is the active app and the main window (or a sheet of its own) is in
    /// front: never behind an open panel, another window, the gather sheet or a sheet a page opened (G07).
    private func installGamepad() {
        let gate = gate
        model.consoleHandler = { event in
            gate.noteInput()   // a press wakes the theme's ambient motion, as a key or a click does
            guard NSApp.isActive, let main = FullScreen.mainWindow, let key = NSApp.keyWindow, !(key is NSSavePanel) else { return }
            let ownSheet = key !== main && key.sheetParent === main
            // The chooser of two saves, over a sheet: its own input takes every event while it is shown
            if let input = presentation.saveChoiceInput { input(event); return }
            guard key === main || ownSheet || (presentation.popover != nil && key.parent === main) else { return }
            // A message on screen: A or B closes it (a person with only a controller is never stuck behind it)
            if model.errorMessage != nil, event == .primary || event == .back { model.errorMessage = nil; return }
            // The setup on screen takes the controller: the whole walk can be done with a pad. Nothing behind an alert or a plan to accept
            if let flow = model.setup {
                guard !ownSheet, model.companion.request == nil, model.confirmation == nil, model.gatherRequest == nil else { return }
                flow.input?(event)
                return
            }
            // Nothing behind an alert, nor before the setup ended: A would run the selected game's action under it
            guard model.companion.request == nil, model.confirmation == nil, model.errorMessage == nil,
                  UserDefaults.standard.bool(forKey: Pref.setupCompleted) else { return }
            // The plan of an Add: B cancels it; nothing else reaches the page under it (moving files stays a click or Return)
            if model.gatherRequest != nil {
                if event == .back { model.gatherRequest = nil }
                return
            }
            if let sheet = presentation.sheet {
                sheetInput(event, sheet)
                return
            }
            // A panel of the bar (where to play, the profile): up and down along its rows, A chooses, B closes
            if presentation.popover != nil {
                switch event {
                case .up: presentation.movePopover(-1)
                case .down: presentation.movePopover(1)
                case .primary: presentation.choosePopover()
                case .back: presentation.popover = nil
                case .destinationPanel: presentation.popover = presentation.popover == .destination ? nil : .destination
                case .profilePanel: presentation.popover = presentation.popover == .profile ? nil : .profile
                default: break
                }
                return
            }
            // A sheet a page opened (pairing a phone, a removal plan): it answers its own keys, the controller leaves it alone
            guard !ownSheet else { return }
            switch event {
            case .left: step(.left)
            case .right: step(.right)
            case .up: step(.up)
            case .down: step(.down)
            case .primary:
                if presentation.navigate(.primary) { return }
                // Only a game the page shows: never one hidden by the page (Activity, Devices, Engines, Settings) or by its list's filter
                guard let id = selectedOnScreen, let game = model.games.first(where: { $0.id == id }) else { return }
                presentation.perform(presentation.action(for: game), for: game)
            case .back:
                _ = back()
            case .secondary:
                guard let id = selectedOnScreen else { return }
                presentation.open(.details(id))
            case .favorite:
                guard let id = selectedOnScreen else { return }
                selection.toggleFavorite(id)
            case .menu:   // ≡: full screen on and off (the couch mode); the theme stays the one the person chose
                FullScreen.toggleMainWindow()
            case .previousPlace, .nextPlace:
                let places = StudioRoute.allCases
                let index = places.firstIndex(of: selection.route) ?? 0
                selection.route = places[(index + (event == .nextPlace ? 1 : places.count - 1)) % places.count]
            case .search:
                if !model.games.isEmpty { presentation.open(.search) }
            case .destinationPanel: presentation.popover = .destination   // the triggers: the bar's two panels, in every theme
            case .profilePanel: presentation.popover = .profile
            }
        }
    }

    /// A controller over one of the window's sheets: B closes it; in Details up and down change the section; in Search up and down move
    /// along the results and A chooses one; in Prepare up and down move along the choices, left and right change one, A starts.
    private func sheetInput(_ event: Gamepad.Event, _ sheet: StudioSheet) {
        switch (event, sheet) {
        case (.back, _):
            presentation.close()
        case (_, .whatsNew):
            presentation.whatsNewInput?(event)   // the page's own: its steps and its Next, Back and Done (WhatsNewSheet)
        case (.up, .details), (.up, .detailsSection), (.down, .details), (.down, .detailsSection):
            let all = DetailsSection.allCases
            let index = all.firstIndex(of: presentation.detailsSection) ?? 0
            presentation.detailsSection = all[min(max(index + (event == .down ? 1 : -1), 0), all.count - 1)]
        case (.left, .details(let id)), (.right, .details(let id)), (.left, .detailsSection(let id, _)), (.right, .detailsSection(let id, _)):
            // Details › Engine: left and right change the engine for the window's destination
            guard presentation.detailsSection == .engine, let game = model.games.first(where: { $0.id == id }) else { return }
            presentation.stepEngine(for: game, by: event == .right ? 1 : -1)
        case (.up, .prepare), (.down, .prepare):
            presentation.draft?.moveRow(event == .down ? 1 : -1)
        case (.left, .prepare), (.right, .prepare):
            presentation.draft?.change(by: event == .right ? 1 : -1)
        case (.primary, .prepare):
            presentation.draft?.start()
        case (.up, .search), (.down, .search):
            presentation.moveSearchHighlight(event == .down ? 1 : -1)
        case (.primary, .search):
            presentation.chooseSearchResult(presentation.searchHighlight ?? presentation.searchResults.first?.id)
        default:
            break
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

/// The theme's structure: one of four roots, the only one alive. Each draws its own navigation, Home, library pages, service pages
/// and empty states, from the same model, selection and actions.
struct ThemeRoot: View {
    let theme: StudioTheme

    var body: some View {
        switch theme {
        case .applePremium: ApplePremiumRoot()
        case .nextGenConsole: NextGenConsoleRoot()
        case .luxuryGaming: LuxuryGamingRoot()
        case .neoJapanese: NeoJapaneseRoot()
        }
    }
}

/// The model's questions and messages, shown over a sheet: the window's own alert cannot show while a sheet is up, and a message
/// raised from a sheet (a refused build, the Time Machine question) must be seen where the person is.
struct SheetAlerts: ViewModifier {
    let model: AppModel
    var enabled = true
    @Environment(StudioPresentation.self) private var presentation

    func body(content: Content) -> some View {
        content
            .alert(model.confirmation?.title ?? "", isPresented: Binding(get: { enabled && model.confirmation != nil }, set: { if !$0 { model.confirmation = nil } }),
                   presenting: model.confirmation) { confirmation in
                Button(confirmation.actionTitle, role: confirmation.isDestructive ? .destructive : nil) { confirmation.action() }
                Button("Cancel", role: .cancel) {}
            } message: { confirmation in
                Text(verbatim: confirmation.message)
            }
            .alert(Text(verbatim: "AetherNX"), isPresented: Binding(get: { enabled && model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                if let pane = model.errorSettingsPane, presentation.canOpenSettings {
                    Button("Open Settings") { presentation.openSettings(pane) }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text(verbatim: model.errorMessage ?? "")
            }
    }
}

private struct MissingGameSheet: View {
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette
    var body: some View {
        VStack(spacing: 16) {
            Text("This game is no longer in your library.").foregroundStyle(palette.ink)
            Button("Close") { presentation.close() }
                .buttonStyle(StudioControlButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
        .padding(32)
        .background(palette.window)
    }
}

extension View {
    /// A theme root's handler for the window's arrows, Return, Esc and a controller, there while the root is on screen.
    func themeNavigator(_ presentation: StudioPresentation, _ handle: @escaping @MainActor (ThemeNavigator.Input) -> Bool) -> some View {
        modifier(NavigatorInstaller(presentation: presentation, handler: ThemeNavigator(handle: handle)))
    }
}

private struct NavigatorInstaller: ViewModifier {
    let presentation: StudioPresentation
    let handler: ThemeNavigator
    @State private var token: UUID?

    func body(content: Content) -> some View {
        content
            .onAppear { token = presentation.installNavigator(handler) }
            .onDisappear { if let token { presentation.removeNavigator(token) } }
    }
}
