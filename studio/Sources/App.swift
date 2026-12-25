import AppKit
import CoreSpotlight
import SwiftUI

@main
struct AetherNXApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @State private var selection: StudioSelection
    @State private var presentation: StudioPresentation
    @State private var motion: MotionGate
    @AppStorage(Pref.showsMenuBarItem) private var showsMenuBarItem = true
    @Environment(\.openWindow) private var openWindow

    init() {
        AppFolders.adopt()   // before anything reads a game's save, log or screenshots
        // The two ambient switches of 2.1.0 become the one ambient-light setting, once (AmbientLight.migrate)
        AmbientLight.migrate()
        let model = AppModel()
        let selection = StudioSelection()
        _model = State(initialValue: model)
        _selection = State(initialValue: selection)
        _presentation = State(initialValue: StudioPresentation(model: model, selection: selection))
        _motion = State(initialValue: MotionGate(playLog: model.playLog))
    }

    var body: some Scene {
        Window("AetherNX", id: "main") {
            StudioRootView()
                .environment(model)
                .environment(selection)
                .environment(presentation)
                .environment(motion)
                .onAppear {
                    appDelegate.model = model
                    appDelegate.presentation = presentation
                    appDelegate.selection = selection
                    appDelegate.openMainWindow = { openWindow(id: "main") }
                    if appDelegate.dockProgress == nil { appDelegate.dockProgress = DockTileProgress() }
                    appDelegate.dockProgress?.start(model)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 860)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: ["*"])   // a link or a Spotlight pick opens this window when it is closed (StudioSystemHooks receives it)
        .commands {
            StudioCommands(model: model, selection: selection, presentation: presentation, motion: motion)
        }

        MenuBarExtra(isInserted: $showsMenuBarItem) {
            StudioMenuBarContent()
                .environment(model)
                .environment(presentation)
        } label: {
            StudioMenuBarLabel()
                .environment(model)
        }
    }
}

/// Asks before quitting while a job runs: quitting stops it, and waits for the tools to close their stage. Also the Dock menu and the Dock
/// tile's progress (SystemIntegration.swift).
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    weak var presentation: StudioPresentation?
    weak var selection: StudioSelection?
    /// Opens the main window, closed or not (the App's openWindow).
    var openMainWindow: (() -> Void)?
    /// The Dock tile's progress, made on the main actor when the window appears.
    var dockProgress: DockTileProgress?

    func applicationDidFinishLaunching(_ notification: Notification) {
        StudioPanel.forgetStoredSize()   // once: the 1313-point panel size an older Add Games panel stored (G01)
    }

    /// Shows the main window in front, reopened when it was closed.
    @MainActor func showMainWindow() {
        openMainWindow?()
        NSApp.activate()
    }

    @MainActor func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let model else { return nil }
        return StudioLinks.dockMenu(model: model, target: self, action: #selector(dockItemChosen(_:))) { [weak self] in self?.showMainWindow() }
    }

    @MainActor @objc private func dockItemChosen(_ sender: NSMenuItem) {
        guard let model, let presentation, let selection else { return }
        guard let gameID = sender.representedObject as? Game.ID, let game = model.games.first(where: { $0.id == gameID }) else {
            showMainWindow()
            return
        }
        showMainWindow()
        selection.selectedID = game.id
        if presentation.action(for: game) == .play { presentation.perform(.play, for: game) } else { presentation.open(.details(game.id)) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.playLog.flush() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        let job = model.job.flatMap { $0.isRunning ? $0 : nil }
        let companion = model.companionInstall
        guard job != nil || companion.isRunning || model.isFileWorkBusy else { return .terminateNow }
        if job != nil || companion.isRunning {
            // The updater quits to open the new version, which is already in place: that quit is not cancelled (D-P5)
            if !model.updates.isInstalling {
                let alert = NSAlert()
                alert.messageText = String(localized: "Stop “\(job?.title ?? String(localized: "Install AetherNX Companion"))” and quit?")
                alert.informativeText = job != nil ? String(localized: "The build stops where it is. The next build picks up the finished steps.")
                    : String(localized: "Stops the install. What was signed stays on this Mac; nothing is left on the device.")
                alert.addButton(withTitle: String(localized: "Stop and Quit"))
                alert.addButton(withTitle: String(localized: "Cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            }
            job?.cancel()
            companion.stop()
        }
        // Quit once the job has stopped (its tools close their stage and end their own children), or after the kill delay at most: quitting at
        // once left the build's tools running without their parent. A removal or a copy under way is finished first, however long it takes:
        // cut off, it left half a game, its settings and its library folder behind
        let deadline = Date().addingTimeInterval(CommandRunner.killDelay + 2)
        Task { @MainActor in
            while Self.waitsBeforeQuitting(jobRunning: job?.isRunning == true || companion.isRunning, beforeDeadline: Date() < deadline, fileWork: model.isFileWorkBusy) {
                try? await Task.sleep(for: .milliseconds(200))
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Whether a quit that was asked for still waits: for a job until it stopped or the kill delay passed, for file work until it ended.
    nonisolated static func waitsBeforeQuitting(jobRunning: Bool, beforeDeadline: Bool, fileWork: Bool) -> Bool {
        (jobRunning && beforeDeadline) || fileWork
    }
}

/// The menus: the theme (⌃⌘1–4), the places (⌘1–4, Activity, Devices, Engines), Search (⌘K), the selected game's actions, adding games, and Help.
struct StudioCommands: Commands {
    let model: AppModel
    let selection: StudioSelection
    let presentation: StudioPresentation
    let motion: MotionGate
    @Environment(\.openWindow) private var openWindow
    @AppStorage(StudioTheme.key) private var storedTheme: String?
    @AppStorage(ApplePremium.sidebarCollapsedKey) private var sidebarCollapsed = false
    @AppStorage(ApplePremium.sidebarExpandedKey) private var sidebarExpanded = false

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                model.checkForUpdates(userInitiated: true)
                showSettings(.updates)
            }
            // Not while a check or an install runs (G42), nor before the first run's setup ends: it would start before the disclosure (D-6)
            .disabled(model.updates.phase != .idle || model.isUpdatingEngine || isFirstRun)
        }

        // Settings is a page of the main window, drawn by the theme: ⌘, opens it there (the window is opened again if it was closed)
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { showSettings(nil) }
                .keyboardShortcut(",")
                .disabled(isFirstRun)
        }

        CommandGroup(replacing: .newItem) {
            Button("Add Games…") {
                openWindow(id: "main")
                presentation.close()   // the plan of the gather is a sheet of its own, and the window shows one at a time
                model.chooseLibraryFolder(selectsGames: true)
            }
            .keyboardShortcut("o")
            .disabled(model.engine == nil)
            Button("Unpack Archive…") {
                presentation.close()
                model.chooseArchiveToUnpack()
            }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!model.canStartJob)
            Divider()
            Button("Add Update or DLC…") {
                presentation.close()
                model.importPackagesIntoSelectedGame()
            }
                .keyboardShortcut("o", modifiers: [.command, .option])
                .disabled(model.selectedGame?.requiresKeys != true)
        }

        CommandGroup(replacing: .sidebar) {
            // Apple Premium's sidebar; the other themes have none
            // In a narrow window the sidebar shows its symbols unless the person asked for it whole: the item says and does what shows
            let shown = !sidebarCollapsed && (!presentation.windowIsNarrow || sidebarExpanded)
            Button(shown ? "Hide Sidebar" : "Show Sidebar") {
                if shown {
                    sidebarCollapsed = true
                    sidebarExpanded = false
                } else {
                    sidebarCollapsed = false
                    sidebarExpanded = presentation.windowIsNarrow
                }
            }
                .keyboardShortcut("s", modifiers: [.control, .command])
                .disabled(StudioTheme.effective(storedTheme) != .applePremium)
        }

        CommandGroup(before: .toolbar) {
            // While the setup is up: its steps, as a browser's Back and Forward (a controller's B and A do the same). They read no step, so
            // a step change does not rebuild the menus; the stage ignores what its step does not allow
            if model.setup != nil {
                Button("Previous Step") { model.setup?.input?(.back) }
                    .keyboardShortcut("[")
                Button("Next Step") { model.setup?.input?(.primary) }
                    .keyboardShortcut("]")
                Divider()
            }
            Menu("Theme") {
                ForEach(StudioTheme.allCases) { theme in
                    Toggle(isOn: Binding(get: { StudioTheme.effective(storedTheme) == theme },
                                         set: { on in if on, storedTheme != theme.rawValue { StudioTheme.choose(theme) } })) {
                        Text(verbatim: theme.displayName)
                    }
                    .keyboardShortcut(theme.shortcut, modifiers: [.control, .command])
                }
                Divider()
                Button("Appearance Settings…") { showSettings(.appearance) }
                    .disabled(isFirstRun)
            }
            Divider()
            ForEach([StudioRoute.home, .library, .favorites, .recents]) { route in
                Button(route.title) { openWindow(id: "main"); selection.route = route }
                    .keyboardShortcut(KeyEquivalent(Character(String(route.menuNumber))))
            }
            Button("Activity") { openWindow(id: "main"); selection.route = .activity }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Button("Devices") { openWindow(id: "main"); selection.route = .devices }
            Button("Engines") { openWindow(id: "main"); selection.route = .engines }
            Button("Couch Mode") {
                // A closed window opens first, and goes full screen once it is there (G20)
                if !FullScreen.toggleMainWindow() {
                    presentation.entersFullScreenOnAppear = true
                    openWindow(id: "main")
                }
            }
            .keyboardShortcut("c", modifiers: [.control, .command])
            Divider()
            Button("Search…") { openWindow(id: "main"); presentation.open(.search) }
                .keyboardShortcut("k")
                .disabled(model.games.isEmpty)
            Picker("Destination", selection: Binding(get: { selection.destination }, set: { selection.destination = $0 })) {
                ForEach(Destination.allCases) { Text($0.title).tag($0) }
            }
            // The library's filters and order from the menu bar too (G28): they apply to Library and Favorites
            Menu("Filter") {
                Picker("System", selection: Binding(get: { selection.gallery.generation }, set: { selection.gallery.generation = $0 })) {
                    Text("All Systems").tag(GalleryOptions.Generation.all)
                    Text(verbatim: "Switch 1").tag(GalleryOptions.Generation.switch1)
                    Text(verbatim: "Switch 2").tag(GalleryOptions.Generation.switch2)
                }
                Picker("State", selection: Binding(get: { selection.gallery.status }, set: { selection.gallery.status = $0 })) {
                    Text("Any State").tag(GalleryOptions.Status.all)
                    Text("Ready").tag(GalleryOptions.Status.ready)
                    Text("To Prepare").tag(GalleryOptions.Status.needsBuild)
                    Text("In Progress").tag(GalleryOptions.Status.inProgress)
                    Text("Needs Attention").tag(GalleryOptions.Status.attention)
                }
                Toggle("Only Games for This Destination", isOn: Binding(get: { selection.gallery.compatibleOnly }, set: { selection.gallery.compatibleOnly = $0 }))
                Toggle("Only Favorites", isOn: Binding(get: { selection.gallery.favoritesOnly }, set: { selection.gallery.favoritesOnly = $0 }))
                Divider()
                Button("Clear Filters") { selection.gallery.resetFilters(); selection.query = "" }
                    .disabled(!selection.gallery.isFiltering && selection.query.isEmpty)
            }
            .disabled(model.games.isEmpty)
            Picker("Sort By", selection: Binding(get: { selection.gallery.sort }, set: { selection.gallery.sort = $0 })) {
                Text("Title").tag(GalleryOptions.Sort.title)
                Text("Recently Played").tag(GalleryOptions.Sort.recentlyPlayed)
                Text("Size").tag(GalleryOptions.Sort.size)
            }
            .disabled(model.games.isEmpty)
            Divider()
        }

        CommandMenu("Game") {
            let game = model.selectedGame
            let action = game.map(presentation.action(for:))
            Button(action?.title ?? "Play") { if let game, let action { presentation.perform(action, for: game) } }
                .keyboardShortcut("r")
                .disabled(action?.isActionable != true)
            Button("Details") { if let id = selection.selectedID { presentation.open(.details(id)) } }
                .keyboardShortcut("i")
                .disabled(game == nil)
            Button(game.map { selection.isFavorite($0.id) } == true ? "Remove from Favorites" : "Add to Favorites") {
                if let game { selection.toggleFavorite(game.id) }
            }
            .keyboardShortcut("d")
            .disabled(game == nil)
            Divider()
            Menu("Build") {
                ForEach(BuildTarget.menuOrder) { target in
                    Button(target.commandTitle) {
                        if let game { presentation.prepare(game, target: target) }
                    }
                        .keyboardShortcut(target.shortcut.key, modifiers: target.shortcut.modifiers)
                        .disabled(game?.isBuildable != true || !model.canQueueBuild
                                  || (game.map { $0.isSwitch2 && target != .mac && presentation.engine(for: $0, at: .iPhone).buildEngine == nil } ?? false))
                }
            }
            Button("Unpack") { if let game { model.unpack(game) } }
                .disabled(game?.kind != .archives || !model.canStartJob)
            // Not while an alert is up: ⌘. is its Cancel (the companion's Don't Install), and the menu would take it first (G33)
            Button("Stop") { model.job?.cancel() }
                .keyboardShortcut(".")
                .disabled(model.job?.isRunning != true || model.companion.request != nil || model.confirmation != nil || model.errorMessage != nil)
            Divider()
            Button("Show in Finder") { if let game { Finder.reveal(game.kind == .archives ? game.id : game.folder) } }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(game == nil)
            Button("Read Library Again") { model.rescan() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
            Button("Play Statistics…") { openWindow(id: "main"); presentation.open(.statistics) }
            Button("Captures…") { openWindow(id: "main"); presentation.open(.captures) }
                .disabled(model.games.isEmpty)
            Button("Disk Space…") { showSettings(.space) }
                .disabled(isFirstRun)
        }

        CommandGroup(replacing: .help) {
            Button("Setup Assistant…") {
                openWindow(id: "main")
                withAnimation(motion.animation(.easeInOut(duration: 0.3))) { model.runSetupAgain() }
            }
            .disabled(model.setup != nil)
            Button("What's New in AetherNX") {
                openWindow(id: "main")
                presentation.openWhatsNew()
            }
            .disabled(isFirstRun || model.setup != nil)
            Button("Requirements…") { showSettings(.requirements) }
                .disabled(isFirstRun)
            Button("Make Bug Report") { if let game = model.selectedGame { model.makeBugReport(game) } }
                .disabled(model.selectedGame?.isExtracted != true || !model.canStartJob)
            Divider()
            Link("AetherNX on GitHub", destination: Links.repository)
            Link("Report a Problem", destination: Links.issues)
            Link("Release Notes", destination: Links.releases)
            Divider()
            Menu("Support AetherNX") {
                Link(destination: Links.coffee) { Text(verbatim: "Buy Me a Coffee") }
                Link(destination: Links.payPal) { Text(verbatim: "PayPal") }
            }
        }
    }

    /// The first run's setup is on screen: Settings is a page under it, which it cannot show yet (a walk again closes for it instead).
    private var isFirstRun: Bool { model.setup?.mode == .firstRun }

    /// The main window in front, at Settings (at `pane`, or where Settings was left).
    private func showSettings(_ pane: PreferencesPane?) {
        openWindow(id: "main")
        NSApp.activate()
        presentation.openSettings(pane)
    }
}

enum Links {
    static let repository = URL(string: "https://github.com/iCosiSenpai/AetherNX")!
    static let issues = URL(string: "https://github.com/iCosiSenpai/AetherNX/issues")!
    static let releases = URL(string: "https://github.com/iCosiSenpai/AetherNX/releases")!
    /// The maintainer's donation pages (also in README.md, .github/FUNDING.yml and dm/ios/Sources/SupportLinks.swift).
    static let coffee = URL(string: "https://buymeacoffee.com/icosisenpai")!
    static let payPal = URL(string: "https://paypal.me/AlessioCosi")!
    static let engineGit = "https://github.com/iCosiSenpai/AetherNX.git"
}
