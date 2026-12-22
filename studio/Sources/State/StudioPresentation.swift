import AppKit
import Foundation
import Observation

/// Which sheet or panel is open over the library. One at a time, so focus has one place to return to.
enum StudioSheet: Identifiable, Equatable {
    case details(Game.ID)
    /// Details open at one section (a theme's Saves, Play Options or Builds button).
    case detailsSection(Game.ID, DetailsSection)
    case activity
    case search
    /// The play statistics of the whole library (a game's are in its Details).
    case statistics
    /// The captures of every game (one game's are in its Details).
    case captures
    /// What a build will make and how, before it starts (`StudioPresentation.draft`).
    case prepare(Game.ID, BuildTarget)
    case resolve(Game.ID, ActionBlocker)
    case unavailable(Game.ID, ActionBlocker)
    /// What's New: the releases shown, newest first (Help › What's New, Settings › Updates, or after an update).
    case whatsNew([ReleaseVersion])

    var id: String {
        switch self {
        case .details(let id): "details:\(id)"
        case .detailsSection(let id, let section): "details:\(id):\(section.rawValue)"
        case .activity: "activity"
        case .search: "search"
        case .statistics: "statistics"
        case .captures: "captures"
        case .prepare(let id, _): "prepare:\(id)"
        case .resolve(let id, _): "resolve:\(id)"
        case .unavailable(let id, _): "unavailable:\(id)"
        case .whatsNew(let versions): "whatsnew:" + versions.map(\.description).joined(separator: ",")
        }
    }
}

/// A panel hanging from the theme's bar: where to play, or the person's own panel.
enum StudioPopover: Equatable {
    case destination, profile
}

/// The window's presentation state and the primary actions, apart from the views that draw them: the views ask this what a
/// game's button does and call `perform`, which hands the work to `AppModel` (the processes, the files, the library).
@MainActor
@Observable
final class StudioPresentation {
    var sheet: StudioSheet?
    /// The game whose two differing saves are being chosen (SaveChoiceSheet), over the Details sheet; its input takes the controller's events
    var saveChoice: Game.ID?
    var saveChoiceInput: ((Gamepad.Event) -> Void)?
    /// The What's New page's answer to a controller (its steps, Next and Back, Done): set while the sheet is on screen.
    var whatsNewInput: ((Gamepad.Event) -> Void)?
    /// The panel open from the theme's bar, and the row of it the arrow keys or a controller are on.
    var popover: StudioPopover? {
        didSet {
            guard popover != oldValue else { return }
            destinationHighlight = nil
            profileHighlight = nil
        }
    }
    var destinationHighlight: Destination?
    var profileHighlight: ProfileItem?
    /// The build being set up in Prepare's sheet, while it is open.
    private(set) var draft: PrepareDraft?
    /// The picture of the person's profile, when they chose one.
    let picture = ProfilePicture()
    /// The section Details shows: set when Details opens (Overview, or the section a theme's button asked for), then the sheet's own list
    /// and a controller's up and down move it.
    var detailsSection: DetailsSection = .overview
    /// The window is narrower than Apple Premium's full sidebar wants (`ApplePremium.fullSidebarMinWindow`): View › Show Sidebar says
    /// what it will do there.
    var windowIsNarrow = false
    /// Couch Mode asked while the window was closed: the window goes full screen once it is open (G20).
    @ObservationIgnored var entersFullScreenOnAppear = false
    /// Bumped when a sheet closes, so the view that opened it takes keyboard focus back.
    private(set) var focusReturn = 0
    /// The last game started from the window (Play), for the theme's launch motion: which game, and a count that changes at each start.
    /// The motion never waits for the start, nor the start for it.
    private(set) var launch: LaunchMoment?

    @ObservationIgnored let model: AppModel
    @ObservationIgnored let selection: StudioSelection
    /// What a source vouches for about a game beyond the scan (`GameMetadata`). The app has no such source yet: every field is nil and
    /// the themes leave those places out. The snapshot tool gives its fixture's.
    @ObservationIgnored var metadata: (Game) -> GameMetadata = { _ in .none }
    /// The clock the relative dates are written against ("Yesterday, 21:40"); the snapshot tool stops it.
    @ObservationIgnored var now: () -> Date = { Date() }
    /// The theme on screen moves the selection its own way (a row, a grid, a list, zones): it puts its handler here while it is on
    /// screen, and takes it away when it goes. The window's arrow keys and a controller's directions, A and B come through it first.
    @ObservationIgnored private var navigator: (token: UUID, handler: ThemeNavigator)?

    init(model: AppModel, selection: StudioSelection) {
        self.model = model
        self.selection = selection
        model.playReady = { [weak self] game in self?.playPrepared(game) }
        model.deviceEngine = { [weak self] game in self?.engine(for: game, at: .iPhone).buildEngine }
    }

    // MARK: The theme on screen

    /// Installs the theme's handler; the returned token removes it, and only it (a theme that left late cannot remove its successor's).
    func installNavigator(_ handler: ThemeNavigator) -> UUID {
        let token = UUID()
        navigator = (token, handler)
        return token
    }

    func removeNavigator(_ token: UUID) {
        if navigator?.token == token { navigator = nil }
    }

    /// The theme's answer to a move or a button, or false when it leaves it to the window.
    func navigate(_ input: ThemeNavigator.Input) -> Bool {
        // An open panel of the bar takes the window's keys, whichever window they arrive in: Return under it never starts a game
        if popover != nil {
            switch input {
            case .move(.up): movePopover(-1)
            case .move(.down): movePopover(1)
            case .move: break
            case .primary: choosePopover()
            case .back: popover = nil
            }
            return true
        }
        guard sheet == nil, let navigator else { return false }
        return navigator.handler.handle(input)
    }

    // MARK: Facts

    /// The facts the themes write about a game: the scan, the play log, the engine and the metadata source; nil where nothing vouches.
    func facts(for game: Game) -> GameFacts {
        let extra = metadata(game)
        let record = model.playLog.record(for: game)
        let now = now()
        let engineID = engine(for: game).engine
        let engineName = engineID.map { id in model.engines.name(id, fallback: game.capabilities?.recommendation(for: selection.destination)?.name) }
        return GameFacts(title: game.name,
                         franchise: extra.franchise,
                         subtitle: extra.subtitle,
                         platform: game.platformName,
                         genre: extra.genre,
                         japaneseTitle: extra.japaneseTitle,
                         cutout: extra.cutout,
                         focus: extra.focus,
                         playTime: record.flatMap { GameFacts.playTime(seconds: $0.seconds) },
                         lastPlayedDay: record?.lastPlayed.map { GameFacts.day($0, now: now, withTime: false) },
                         lastPlayed: record?.lastPlayed.map { GameFacts.day($0, now: now, withTime: true) },
                         engine: engineName,
                         version: game.displayVersion)
    }

    /// The name a theme shows on its profile (Settings › Appearance); empty: the Mac account's name. Kept on this Mac, never sent.
    var profileName: String = UserDefaults.standard.string(forKey: StudioPresentation.profileNameKey) ?? "" {
        didSet { if profileName != oldValue { UserDefaults.standard.set(profileName, forKey: Self.profileNameKey) } }
    }
    static let profileNameKey = "studioProfileName"

    /// The person at this Mac, for the themes that show a profile: the chosen name, else the account's full name; and its initials.
    var person: (name: String, initials: String) {
        let chosen = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = !chosen.isEmpty ? chosen : NSFullUserName().isEmpty ? NSUserName() : NSFullUserName()
        return (name, Self.initials(name))
    }

    /// Two letters for an avatar: the first letters of the first two words; a single word written in two parts ("MacSenpai") gives its
    /// two capitals.
    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: \.isWhitespace)
        if words.count == 1, let word = words.first {
            let capitals = word.filter(\.isUppercase)
            if capitals.count >= 2 { return String(capitals.prefix(2)) }
        }
        return ArtworkPlaceholder.initials(name)
    }

    // MARK: Search (⌘K)

    /// The search palette's words and its highlighted result, kept here so a controller moves and chooses as the arrows and Return do.
    var searchText = ""
    var searchHighlight: Game.ID?

    /// The games the palette lists for its words: the visible ones whose name or title ID matches, by title.
    var searchResults: [Game] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return LibraryQuery.visible(model.games, hidden: selection.hiddenGames).filter { $0.matchesSearch(query) }.sorted(by: StudioSelection.titleOrder)
    }

    func moveSearchHighlight(_ step: Int) {
        let results = searchResults
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == searchHighlight } ?? -1
        searchHighlight = results[min(max(index + step, 0), results.count - 1)].id
    }

    /// A result chosen: it becomes the selection, and the window goes where the game is on screen — the library when the page on screen
    /// does not list it (a service page, Settings, a filter, Favorites or Recents without it), with the filters cleared.
    func chooseSearchResult(_ id: Game.ID?) {
        guard let id else { return }
        selection.selectedID = id
        let route = selection.route
        let listed = route == .home || (route.showsGames && ThemeLibrary.games(for: route, model: model, selection: selection, presentation: self).contains { $0.id == id })
        if !listed {
            selection.gallery.resetFilters()
            selection.query = ""
            selection.route = .library
        }
        close()
    }

    func open(_ sheet: StudioSheet) {
        if sheet == .search, self.sheet != .search { searchText = ""; searchHighlight = nil }
        popover = nil
        draft = nil
        switch sheet {
        case .prepare(let id, let target):
            guard let game = model.games.first(where: { $0.id == id }) else { return }
            draft = PrepareDraft(game: game, target: target, presentation: self)
        case .details(let id):   // right after a run that ended badly, Details opens where it says why
            let explains = model.diagnoses.notice == id
            detailsSection = explains ? .compatibility : .overview
            if explains { model.diagnoses.dismissNotice() }
        case .detailsSection(_, let section): detailsSection = section
        default: break
        }
        StudioPanel.sheetLeaves(false)
        self.sheet = sheet
    }

    /// What's New from Help or Settings: the releases still due at this launch when there are some (they waited for the window to be free),
    /// which are then not shown a second time; else this build's.
    func openWhatsNew() {
        open(.whatsNew(model.takeWhatsNewDue() ?? WhatsNewPolicy.reopen(current: ReleaseVersion.current ?? WhatsNewCatalog.versions[0], catalogue: WhatsNewCatalog.versions)))
    }

    /// Settings, a page of the main window, at `pane` (nil: where it was left). An open sheet closes first: Settings is a place,
    /// not something over the library. A caller in another window or the menu bar opens the main window first (`openWindow(id: "main")`).
    /// The setup covers the window: a walk again closes first (what it changed stays); the first run's setup cannot, and Settings waits
    /// for its end (the commands that open it are off meanwhile, and a message's Open Settings is not offered).
    func openSettings(_ pane: PreferencesPane? = nil) {
        guard canOpenSettings else { return }
        if model.setup != nil { model.closeSetup() }
        if sheet != nil { close() }
        popover = nil
        if let pane { selection.settingsPane = pane }
        selection.route = .settings
    }

    /// Settings can be shown now: not under the first run's setup.
    var canOpenSettings: Bool { model.setup?.mode != .firstRun }

    func close() {
        if sheet != nil { StudioPanel.sheetLeaves() }
        sheet = nil
        draft = nil
        focusReturn &+= 1
    }

    // MARK: What a game's button does

    /// The engine for this game at this destination, and why (EngineResolver over the scan's recommendation and the engines this Mac can use).
    func engine(for game: Game, at destination: Destination? = nil) -> EngineResolver.Choice {
        let destination = destination ?? selection.destination
        return EngineResolver.resolve(game, at: destination, chosen: selection.chosenEngine(for: game, at: destination), usable: model.engines.usable)
    }

    /// The engine for the window's destination one step along Details › Engine's choices (Automatic first), stopping at the ends: a
    /// controller's left and right there.
    func stepEngine(for game: Game, by step: Int) {
        let destination = selection.destination
        let ids = [EngineResolver.automatic] + EngineOptions.options(for: game, at: destination, catalog: model.engines.records).map(\.id)
        let current = ids.firstIndex(of: selection.chosenEngine(for: game, at: destination) ?? EngineResolver.automatic) ?? 0
        let next = min(max(current + step, 0), ids.count - 1)
        if next != current { selection.setEngine(ids[next], for: game, at: destination) }
    }

    func context(for game: Game, at destination: Destination? = nil) -> ActionContext {
        let job = model.jobFor(game)
        let engine = engine(for: game, at: destination)
        return ActionContext(engineReady: model.engine != nil,
                             keysUsable: model.keys.isUsable,
                             runningTarget: job?.isRunning == true ? job?.target : nil,
                             queuedTargets: model.buildQueue.filter { $0.gameID == game.id }.map(\.target),
                             isPlaying: model.playLog.isRunning(game),
                             usesEngineApp: !model.engines.records.isEmpty,
                             engineApp: engine.app,
                             noEngine: model.engines.records.isEmpty || engine.engine != nil ? nil : engine.reason,
                             mobileEngine: (destination ?? selection.destination).isMobile && engine.engine != nil && engine.engine != EngineRecord.builtIn)
    }

    func action(for game: Game) -> GameAction {
        GameAction.derive(for: game, at: selection.destination, context: context(for: game))
    }

    /// The progress of this game's running build, when the build counts it (nil: unknown, drawn as indeterminate).
    func progress(for game: Game) -> Double? {
        guard let job = model.jobFor(game), job.isRunning else { return nil }
        return job.fraction
    }

    func status(for game: Game) -> String {
        let action = action(for: game)
        // Said before anything is downloaded: Prepare gets the engine first (EngineResolver.Choice.needsInstall)
        if case .prepare(let target) = action {
            let choice = engine(for: game)
            if choice.needsInstall, let id = choice.engine {
                let name = model.engines.shortName(id, fallback: game.capabilities?.recommendation(for: selection.destination)?.name)
                return target == .mac ? String(localized: "Not prepared for Mac · gets \(name) first") : String(localized: "Not prepared for iPhone and iPad · gets \(name) first")
            }
        }
        return action.status(progress: progress(for: game))
    }

    func perform(_ action: GameAction, for game: Game) {
        switch action {
        case .play, .playing:
            if action == .play, !model.playLog.isRunning(game) { launch = LaunchMoment(gameID: game.id, serial: (launch?.serial ?? 0) + 1) }
            model.play(game, app: engine(for: game).app)
        case .prepare(let target):
            prepare(game, target: target)
        case .exportIPA(let path):
            exportIPA(at: path, of: game)
        case .showProgress:
            open(.activity)
        case .resolve(let blocker):
            open(.resolve(game.id, blocker))
        case .unavailable(let blocker):
            open(.unavailable(game.id, blocker))
        }
    }

    /// A build asked for with a button or a menu: Prepare's sheet first, with what it will make and how; at once, with the choices kept for
    /// the game, when the person turned the sheet off (Settings › Building).
    func prepare(_ game: Game, target: BuildTarget) {
        guard UserDefaults.standard.bool(forKey: Pref.asksBeforeBuild) else {
            let engine = engine(for: game, at: PrepareDraft.destination(target)).buildEngine
            startJob(for: game) { model.build(game, target: target, engine: engine) }
            return
        }
        open(.prepare(game.id, target))
    }

    /// The Mac app of `game` was just made and the person asked to play as soon as it is: it starts as Play does.
    private func playPrepared(_ game: Game) {
        guard case .play = GameAction.derive(for: game, at: .mac, context: context(for: game, at: .mac)) else { return }
        if sheet == .activity { close() }
        launch = LaunchMoment(gameID: game.id, serial: (launch?.serial ?? 0) + 1)
        model.play(game, app: engine(for: game, at: .mac).app)
    }

    /// Runs `start` (a build, an unpack, a move) and opens Activity only when a job of this game really started or joined the queue: a
    /// refusal leaves its message (or its question) on the window, not hidden behind Activity.
    func startJob(for game: Game, _ start: () -> Void) {
        let queuedBefore = model.buildQueue.count
        start()
        let started = model.jobFor(game)?.isRunning == true || model.buildQueue.count > queuedBefore
        if started, model.errorMessage == nil, model.confirmation == nil { open(.activity) }
    }

    /// Saves a copy of the IPA where the person chooses; the build's own stays in place for the next export or install.
    func exportIPA(at path: String, of game: Game) {
        let panel = StudioPanel.save(message: String(localized: "Save a copy of the IPA of \(game.name)."),
                                     detail: String(localized: "To install it with a sideloading tool."))
        panel.nameFieldStringValue = URL(filePath: path).lastPathComponent
        panel.allowedContentTypes = [.init(filenameExtension: "ipa") ?? .data]
        panel.prompt = String(localized: "Export")
        StudioPanel.present(panel) { [weak self] urls in if let url = urls.first { self?.copyIPA(from: path, to: url) } }
    }

    private func copyIPA(from path: String, to url: URL) {
        Task {
            do {
                // Gigabytes: quitting and the app's own update wait for the copy (AppModel.fileWork), which they cut off
                try await model.fileWork { try await Task.detached(priority: .userInitiated) { try Self.copyWhole(URL(filePath: path), to: url) }.value }
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                model.errorMessage = String(localized: "The IPA could not be exported: \(error.localizedDescription)")
            }
        }
    }

    /// Copies a file beside its destination under a hidden name, then renames it into place: a copy that fails leaves nothing.
    nonisolated static func copyWhole(_ source: URL, to url: URL) throws {
        let fm = FileManager.default
        let partial = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).partial")
        do {
            try? fm.removeItem(at: partial)
            try fm.copyItem(at: source, to: partial)
            if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: partial) } else { try fm.moveItem(at: partial, to: url) }
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
    }
}

/// How the theme on screen answers the window's arrow keys and a controller: it moves along its own rows, grids and zones, and runs
/// what its focus is on. `handle` returns false for an input the theme leaves to the window (which then does the shared thing).
struct ThemeNavigator {
    enum Input: Equatable {
        case move(LibraryQuery.MoveDirection)
        /// Return, or a controller's A.
        case primary
        /// Esc, or a controller's B.
        case back
    }

    var handle: @MainActor (Input) -> Bool
}

/// A start of a game from the window: the theme plays its launch motion once for each.
struct LaunchMoment: Equatable, Sendable {
    let gameID: Game.ID
    let serial: Int
}
