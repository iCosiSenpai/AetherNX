import AppKit
import CoreSpotlight
import Observation
import SwiftUI
import UniformTypeIdentifiers

// What Studio shows and takes from the rest of the Mac: the games ready to play in Spotlight, the Dock menu and the build's progress in the
// Dock tile, and the aethernx-studio:// links. Nothing here polls: the index is written when the library changes, the Dock tile follows the job's
// observed state, and the menu is built when it opens.

// MARK: Spotlight

/// The games ready to play on this Mac, in Spotlight by name with their icon. Removed when a game stops being ready or leaves the library,
/// and all of them removed when the setting is off (Settings › Library). The index is written off the main thread.
@MainActor
enum SpotlightGames {
    nonisolated static let domain = "io.github.icosisenpai.aethernx.games"
    /// The identifiers last written, so a game that stopped being ready is removed. A list in the defaults, no dot in the key.
    nonisolated static let indexedKey = "spotlightIndexed"

    nonisolated static func identifier(titleID: String) -> String { "game:\(titleID.uppercased())" }

    /// The title ID an identifier names, when it is one of ours.
    nonisolated static func titleID(fromIdentifier identifier: String) -> String? {
        guard identifier.hasPrefix("game:") else { return nil }
        let id = String(identifier.dropFirst(5))
        return Game.isTitleID(id) ? id.uppercased() : nil
    }

    /// What a game offers in Spotlight: a built Mac app, and a title ID to name it by.
    nonisolated static func isReady(_ game: Game) -> Bool { game.macApp != nil && game.titleId.map(Game.isTitleID) == true }

    struct Entry: Sendable {
        let identifier: String
        let name: String
        let titleID: String
        let icon: String?
    }

    /// Writes the entries (their icons are decoded off the main thread) and removes the identifiers written before that are not among them.
    static func sync(_ entries: [Entry], enabled: Bool) {
        let defaults = UserDefaults.standard
        let previous = Set(defaults.stringArray(forKey: indexedKey) ?? [])
        guard enabled else {
            if !previous.isEmpty || defaults.object(forKey: indexedKey) != nil {
                Task.detached(priority: .utility) { try? await CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain]) }
            }
            defaults.removeObject(forKey: indexedKey)
            return
        }
        let current = Set(entries.map(\.identifier))
        let stale = previous.subtracting(current)
        defaults.set(entries.map(\.identifier).sorted(), forKey: indexedKey)
        Task.detached(priority: .utility) {
            let index = CSSearchableIndex.default()
            if !stale.isEmpty { try? await index.deleteSearchableItems(withIdentifiers: Array(stale)) }
            let items = entries.map(item(for:))
            if !items.isEmpty { try? await index.indexSearchableItems(items) }
        }
    }

    nonisolated static func item(for entry: Entry) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .application)
        attributes.title = entry.name
        attributes.displayName = entry.name
        attributes.contentDescription = String(localized: "AetherNX game, ready to play on this Mac")
        attributes.keywords = [entry.name, entry.titleID, "AetherNX"]
        attributes.thumbnailData = entry.icon.flatMap(pngThumbnail(at:))
        let item = CSSearchableItem(uniqueIdentifier: entry.identifier, domainIdentifier: domain, attributeSet: attributes)
        item.expirationDate = .distantFuture
        return item
    }

    /// A 256-pixel PNG of the picture at `path`, for the Spotlight result (nil when it cannot be read).
    nonisolated static func pngThumbnail(at path: String) -> Data? {
        guard let image = ThumbnailCache.decode(path: path, maxPixels: 256) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

extension AppModel {
    /// Brings Spotlight in line with the library and the setting: call after the library changes or the setting does.
    func syncSpotlight() {
        guard !Library.isReadOnly else { return }   // a snapshot run draws fictional games: they never reach this Mac's index
        let enabled = UserDefaults.standard.object(forKey: Pref.spotlightGames) as? Bool ?? true
        let ready = games.filter(SpotlightGames.isReady).map { game in
            SpotlightGames.Entry(identifier: SpotlightGames.identifier(titleID: game.titleId ?? ""), name: game.name, titleID: game.titleId ?? "",
                                 icon: artwork.icon(for: game))
        }
        SpotlightGames.sync(enabled ? ready : [], enabled: enabled)
    }
}

// MARK: The Dock

/// The Dock tile's progress while a build runs, drawn on the app icon, and removed when the build ends. It follows the job's observed state:
/// nothing is read on a timer, and a change is drawn only when the whole percentage moves.
@MainActor
final class DockTileProgress {
    private weak var model: AppModel?
    private var shownPercent: Int?
    private var indicator: NSProgressIndicator?

    func start(_ model: AppModel) {
        guard !Library.isReadOnly, self.model == nil else { return }
        self.model = model
        observe()
    }

    private func observe() {
        guard let model = self.model else { return }
        withObservationTracking {
            _ = model.job?.isRunning
            _ = model.job?.fraction
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refresh()
                self?.observe()
            }
        }
    }

    private func refresh() {
        guard let job = model?.job, job.isRunning, let fraction = job.fraction else {
            if shownPercent != nil { restore() }
            return
        }
        let percent = Int((fraction * 100).rounded(.down))
        guard percent != shownPercent else { return }
        shownPercent = percent
        let tile = NSApp.dockTile
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
        let icon = NSImageView(frame: view.bounds)
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        view.addSubview(icon)
        let bar = indicator ?? NSProgressIndicator(frame: NSRect(x: 12, y: 14, width: 104, height: 12))
        bar.style = .bar
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 100
        bar.doubleValue = Double(percent)
        indicator = bar
        view.addSubview(bar)
        tile.contentView = view
        tile.display()
    }

    private func restore() {
        shownPercent = nil
        indicator = nil
        NSApp.dockTile.contentView = nil
        NSApp.dockTile.display()
    }
}

// MARK: Links from outside, and Spotlight

/// The window's hooks into the system: Spotlight follows the library, and links that came before the library was read are opened once it is.
struct StudioSystemHooks: ViewModifier {
    let model: AppModel
    let presentation: StudioPresentation
    let selection: StudioSelection
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content
            .onAppear(perform: deliver)
            .onChange(of: model.games) { _, _ in model.syncSpotlight() }
            .onChange(of: model.hasScanned && !model.isScanning) { _, _ in deliver() }
            .onChange(of: model.setup == nil) { _, _ in deliver() }
            // SwiftUI brings the window's links and search activities here, and opens the window for them first. The app delegate must not take the
            // links as well (application(_:open:)): with it, an app started by a link shows no window
            .onOpenURL { url in
                // A link that is not valid is refused here; one that is waits, if the library is not read yet (StudioLinks.receive)
                guard let link = StudioLink.parse(url) else { return }
                StudioLinks.receive(.link(link), model: model, presentation: presentation, selection: selection) { showWindow() }
            }
            // A Spotlight result, chosen by the person
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                guard let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                      let titleID = SpotlightGames.titleID(fromIdentifier: identifier) else { return }
                StudioLinks.receive(.spotlight(titleID), model: model, presentation: presentation, selection: selection) { showWindow() }
            }
    }

    /// Not through NSApp.delegate: under SwiftUI that is SwiftUI's own delegate, which only forwards to AppDelegate.
    private func showWindow() {
        openWindow(id: "main")
        NSApp.activate()
    }

    /// What arrived before the library was read, or while setup was on screen, opens now if it may.
    private func deliver() {
        StudioLinks.deliverPending(model: model, presentation: presentation, selection: selection) { showWindow() }
    }
}

/// Opens what a link or Spotlight asks for. A link from outside asks before it starts a game; a Spotlight result is a choice the person made in
/// Spotlight, so it starts a game that is ready, and otherwise opens the game's page. A link that comes before the library is read waits.
@MainActor
enum StudioLinks {
    /// What arrived from outside before it could be shown: a link, or Spotlight's title ID. Kept until the library is scanned and setup is gone.
    enum Entry {
        case link(StudioLink)
        case spotlight(String)
    }

    @MainActor static var pending: [(entry: Entry, since: Date)] = []
    /// A Spotlight pick starts its game while the pick is fresh (the app opens and reads the library). One that waited longer, for instance behind
    /// the setup, opens the game's page: a game never starts by itself minutes later
    static let freshPick: TimeInterval = 30

    /// A link or Spotlight pick. It opens now, or waits in `pending` while the library is read or setup is on screen. A read-only run
    /// (snapshots) never acts on one.
    @MainActor static func receive(_ entry: Entry, model: AppModel?, presentation: StudioPresentation?, selection: StudioSelection?, showWindow: () -> Void) {
        guard !Library.isReadOnly else { return }
        guard let model, let presentation, let selection, model.hasScanned, model.setup == nil else {
            pending.append((entry, Date()))
            return
        }
        perform(entry, model: model, presentation: presentation, selection: selection, showWindow: showWindow)
    }

    /// Delivers what waited, once the library is read and setup is gone. Nothing is taken while either is not.
    @MainActor static func deliverPending(model: AppModel, presentation: StudioPresentation, selection: StudioSelection, showWindow: () -> Void) {
        guard !Library.isReadOnly, model.hasScanned, !model.isScanning, model.setup == nil, !pending.isEmpty else { return }
        let entries = pending
        pending = []
        for (entry, since) in entries {
            var entry = entry
            if case .spotlight(let titleID) = entry, Date().timeIntervalSince(since) > freshPick { entry = .link(.game(titleID: titleID)) }
            perform(entry, model: model, presentation: presentation, selection: selection, showWindow: showWindow)
        }
    }

    @MainActor private static func perform(_ entry: Entry, model: AppModel, presentation: StudioPresentation, selection: StudioSelection, showWindow: () -> Void) {
        switch entry {
        case .link(let link): handle(link, model: model, presentation: presentation, selection: selection, showWindow: showWindow)
        case .spotlight(let titleID): openFromSpotlight(titleID: titleID, model: model, presentation: presentation, selection: selection, showWindow: showWindow)
        }
    }

    @MainActor static func handle(_ link: StudioLink, model: AppModel, presentation: StudioPresentation, selection: StudioSelection, showWindow: () -> Void) {
        let titleID: String
        switch link {
        case .game(let id), .play(let id): titleID = id
        }
        guard let game = model.games.first(where: { $0.titleId?.uppercased() == titleID }) else {
            showWindow()
            model.errorMessage = String(localized: "This Mac has no game with that title ID in its library.")
            return
        }
        showWindow()
        selection.selectedID = game.id
        // A question of AetherNX's own on screen stays: a page that opens a link must not put its question in the place of the one being answered
        guard model.confirmation == nil else {
            model.log(String(localized: "A link asked for \(game.name) while AetherNX was asking you something: open the link again."), kind: .info)
            return
        }
        if case .play = link, presentation.action(for: game) == .play {
            model.confirmation = Confirmation(title: String(localized: "Start \(game.name)?"),
                                              message: String(localized: "A link from outside AetherNX asks to start this game. Nothing else is started."),
                                              actionTitle: String(localized: "Start Game")) {
                if presentation.action(for: game) == .play { presentation.perform(.play, for: game) }
            }
        } else {
            presentation.open(.details(game.id))
        }
    }

    /// Spotlight chose a result: a ready game starts, another opens its page. Spotlight is the person's own choice, so nothing is asked.
    @MainActor static func openFromSpotlight(titleID: String, model: AppModel, presentation: StudioPresentation, selection: StudioSelection, showWindow: () -> Void) {
        guard let game = model.games.first(where: { $0.titleId?.uppercased() == titleID }) else { return }
        showWindow()
        selection.selectedID = game.id
        if presentation.action(for: game) == .play {
            presentation.perform(.play, for: game)
        } else {
            presentation.open(.details(game.id))
        }
    }

    /// The Dock menu: the running build, the games played last, and the window.
    static func dockMenu(model: AppModel, target: AnyObject, action: Selector, showWindow: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu()
        if let job = model.job, job.isRunning {
            let percent = job.fraction.map { " " + $0.formatted(.percent.precision(.fractionLength(0))) } ?? ""   // as the menu bar item says it: the language's own percent sign
            let item = NSMenuItem(title: job.title + percent, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            menu.addItem(.separator())
        }
        let last = model.playLog.records.filter { $0.value.lastPlayed != nil }.sorted { ($0.value.lastPlayed ?? .distantPast) > ($1.value.lastPlayed ?? .distantPast) }
        let games = last.prefix(5).compactMap { key, _ in model.games.first { PlayLog.key(for: $0) == key } }
        if !games.isEmpty {
            let header = NSMenuItem(title: String(localized: "Last Played"), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for game in games {
                let item = NSMenuItem(title: game.name, action: action, keyEquivalent: "")
                item.target = target
                item.representedObject = game.id
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        let window = NSMenuItem(title: String(localized: "Show AetherNX"), action: action, keyEquivalent: "")
        window.target = target
        window.representedObject = NSNull()
        menu.addItem(window)
        return menu
    }
}
