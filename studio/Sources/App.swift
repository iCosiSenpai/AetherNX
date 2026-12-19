import AppKit
import SwiftUI

@main
struct AetherNXApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @State private var selection: StudioSelection
    @State private var presentation: StudioPresentation
    @State private var motion: MotionGate
    @AppStorage(Pref.showsMenuBarItem) private var showsMenuBarItem = true

    init() {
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
                .onAppear { appDelegate.model = model }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 860)
        .windowResizability(.contentMinSize)
        .commands {
            StudioCommands(model: model, selection: selection, presentation: presentation)
        }

        Settings {
            PreferencesView()
                .environment(model)
                .environment(selection)
                .environment(presentation)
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

/// Asks before quitting while a job runs: quitting stops it, and waits for the tools to close their stage.
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.playLog.flush() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, let job = model.job, job.isRunning else { return .terminateNow }
        // The updater quits to open the new version, which is already in place: that quit is not cancelled (D-P5)
        if !model.updates.isInstalling {
            let alert = NSAlert()
            alert.messageText = String(localized: "Stop “\(job.title)” and quit?")
            alert.informativeText = String(localized: "The build stops where it is. The next build picks up the finished steps.")
            alert.addButton(withTitle: String(localized: "Stop and Quit"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        // Quit once the job has stopped (its tools close their stage and end their own children), or after the kill delay at most:
        // quitting at once left the build's tools running without their parent
        job.cancel()
        let deadline = Date().addingTimeInterval(CommandRunner.killDelay + 2)
        Task { @MainActor in
            while job.isRunning, Date() < deadline { try? await Task.sleep(for: .milliseconds(200)) }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// The menus: the theme (⌃⌘1–4), the places (⌘1–4, Activity, Devices, Engines), Search (⌘K), the selected game's actions, adding games, and Help.
struct StudioCommands: Commands {
    let model: AppModel
    let selection: StudioSelection
    let presentation: StudioPresentation
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage(StudioTheme.key) private var storedTheme: String?
    @AppStorage(ApplePremium.sidebarCollapsedKey) private var sidebarCollapsed = false

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                model.checkForUpdates(userInitiated: true)
                PreferencesPane.show(.updates)
                openSettings()
            }
        }

        CommandGroup(replacing: .newItem) {
            Button("Add Games…") {
                openWindow(id: "main")
                model.chooseLibraryFolder(selectsGames: true)
            }
            .keyboardShortcut("o")
            .disabled(model.engine == nil)
            Button("Unpack Archive…") { model.chooseArchiveToUnpack() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!model.canStartJob)
            Divider()
            Button("Add Update or DLC…") { model.importPackagesIntoSelectedGame() }
                .keyboardShortcut("o", modifiers: [.command, .option])
                .disabled(model.selectedGame?.requiresKeys != true)
        }

        CommandGroup(replacing: .sidebar) {
            // Apple Premium's sidebar; the other themes have none
            Button(sidebarCollapsed ? "Show Sidebar" : "Hide Sidebar") { sidebarCollapsed.toggle() }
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
                Button("Appearance Settings…") {
                    PreferencesPane.show(.appearance)
                    openSettings()
                }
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
                if !FullScreen.toggleMainWindow() { openWindow(id: "main") }
            }
            .keyboardShortcut("c", modifiers: [.control, .command])
            Divider()
            Button("Search…") { openWindow(id: "main"); presentation.open(.search) }
                .keyboardShortcut("k")
                .disabled(model.games.isEmpty)
            Picker("Destination", selection: Binding(get: { selection.destination }, set: { selection.destination = $0 })) {
                ForEach(Destination.allCases) { Text($0.title).tag($0) }
            }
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
                        guard let game else { return }
                        let engine = target == .mac ? presentation.engine(for: game, at: .mac).engine : nil
                        presentation.startJob(for: game) { model.build(game, target: target, engine: engine == EngineRecord.builtIn ? nil : engine) }
                    }
                        .keyboardShortcut(target.shortcut.key, modifiers: target.shortcut.modifiers)
                        .disabled(game?.isBuildable != true || !model.canQueueBuild || (game?.isSwitch2 == true && target != .mac))
                }
            }
            Button("Unpack") { if let game { model.unpack(game) } }
                .disabled(game?.kind != .archives || !model.canStartJob)
            Button("Stop") { model.job?.cancel() }
                .keyboardShortcut(".")
                .disabled(model.job?.isRunning != true)
            Divider()
            Button("Show in Finder") { if let game { Finder.reveal(game.kind == .archives ? game.id : game.folder) } }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(game == nil)
            Button("Read Library Again") { model.rescan() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .help) {
            Button("Setup Assistant…") {
                openWindow(id: "main")
                withAnimation(.easeInOut(duration: 0.3)) { model.runSetupAgain() }
            }
            .disabled(model.setup != nil)
            Button("Requirements…") {
                PreferencesPane.show(.requirements)
                openSettings()
            }
            Button("Make Bug Report…") { if let game = model.selectedGame { model.makeBugReport(game) } }
                .disabled(model.selectedGame?.isExtracted != true || !model.canStartJob)
            Divider()
            Link("AetherNX on GitHub", destination: Links.repository)
            Link("Report a Problem", destination: Links.issues)
            Link("Release Notes", destination: Links.releases)
        }
    }
}

enum Links {
    static let repository = URL(string: "https://github.com/iCosiSenpai/AetherNX")!
    static let issues = URL(string: "https://github.com/iCosiSenpai/AetherNX/issues")!
    static let releases = URL(string: "https://github.com/iCosiSenpai/AetherNX/releases")!
    static let engineGit = "https://github.com/iCosiSenpai/AetherNX.git"
}
