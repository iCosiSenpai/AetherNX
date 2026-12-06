import AppKit
import SwiftUI

/// Settings, as a page of the main window: the groups in a list beside them when the window has room, as tabs above them when it is narrow.
/// The iPhone and iPad settings are on the Devices page.
struct SettingsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layoutWidth) private var layoutWidth
    @Environment(\.studioLook) private var look

    var body: some View {
        @Bindable var model = model
        Group {
            if layoutWidth == .compact {
                VStack(spacing: 0) {
                    Picker("Settings", selection: $model.settingsPane) {
                        ForEach(SettingsPane.allCases) { pane in
                            Text(pane.title).tag(pane)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(12)
                    Divider()
                    pane(model.settingsPane)
                }
            } else {
                HStack(spacing: 0) {
                    List(selection: model.snapshotMode ? .constant(nil) : Binding<SettingsPane?>(get: { model.settingsPane }, set: { if let pane = $0 { model.settingsPane = pane } })) {
                        ForEach(SettingsPane.allCases) { pane in
                            Label(pane.title, systemImage: pane.systemImage).tag(pane)
                        }
                        Section {
                            Button {
                                model.sidebarSelection = .page(.devices)
                            } label: {
                                Label("iPhone & iPad…", systemImage: "iphone.gen3")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.sidebar)
                    .scrollContentBackground(look.effects ? .hidden : .automatic)
                    .plainForSnapshots(model.snapshotMode)
                    .frame(width: 220)
                    Divider()
                    pane(model.settingsPane)
                        .frame(maxWidth: 860)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle("Settings")
        .measuringLayoutWidth()
    }

    @ViewBuilder
    private func pane(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralSettings()
        case .appearance: AppearanceSettings()
        case .library: LibrarySettings()
        case .keys: KeysSettings()
        case .building: BuildingSettings()
        case .cloud: CloudSettings()
        case .online: OnlineSettings()
        }
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Pref.notifyBuilds) private var notifyBuilds = true
    @AppStorage(Pref.checkUpdatesAtLaunch) private var checkUpdatesAtLaunch = true
    @AppStorage(Pref.showsMenuBarItem) private var showsMenuBarItem = true

    var body: some View {
        Form {
            Section {
                LabeledContent("Folder") {
                    HStack {
                        Text(model.engine.map { abbreviated($0.path) } ?? String(localized: "Not set"))
                            .lineLimit(1)
                            .truncationMode(.head)
                            .foregroundStyle(model.engine == nil ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        Button("Choose…") { model.chooseEngineFolder() }
                    }
                }
                if let version = model.engineVersion {
                    LabeledContent("Version", value: version)
                }
                HStack {
                    Button("Check Setup…") { model.showsSetupCheck = true }
                        .disabled(model.engine == nil)
                    Button("Updates…") { model.sidebarSelection = .page(.updates) }
                    if model.engine == nil {
                        Button("Download") { model.downloadEngine() }
                            .disabled(model.isJobBusy)
                    }
                }
            } header: {
                Text("AetherNX Engine")
            } footer: {
                Text("The folder with the aethernx command, the build scripts and the HorizonNative engine. The app runs the builds from there, and updates it on its own, without a new version of the app (Updates).")
            }

            Section {
                Toggle("Check for updates at launch", isOn: $checkUpdatesAtLaunch)
                Toggle("Show AetherNX in the menu bar", isOn: $showsMenuBarItem)
                Toggle("Notify me when a build finishes", isOn: $notifyBuilds)
                    .onChange(of: notifyBuilds) { _, on in if on { Notifier.requestPermission() } }
            } header: {
                Text("App")
            }

            Section {
                Button("Open Setup Assistant…") { model.showsSetupAssistant = true }
            } footer: {
                Text("The assistant checks what the builds need on this Mac (Xcode, Python, Git and the rest), says what each one is for, and installs what it can.")
            }
        }
        .studioForm()
    }
}

// MARK: - Appearance

/// The theme, light or dark, and how much moves: Studio's own window and Console Mode (the game apps keep their launcher's look).
private struct AppearanceSettings: View {
    @AppStorage(Pref.theme) private var themeName = Theme.aether.rawValue
    @AppStorage(Pref.appearance) private var appearance = Appearance.system.rawValue
    @AppStorage(Pref.themeEffects) private var effects = true
    @AppStorage(Pref.animations) private var animations = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.studioLook) private var look

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14)], alignment: .leading, spacing: 16) {
                    ForEach(Theme.allCases) { theme in
                        ThemeSwatch(theme: theme, isSelected: themeName == theme.rawValue) {
                            withAnimation(look.animation(.easeOut(duration: 0.3))) { themeName = theme.rawValue }
                        }
                    }
                }
                .padding(.vertical, 6)
            } header: {
                Text("Theme")
            } footer: {
                Text("A theme colours the buttons and switches and puts its lights and motif behind the pages. Classic keeps the system's colours.")
            }

            Section {
                Picker("Light or Dark", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Toggle(isOn: $effects) {
                    Text("Background effects")
                    Text("The theme's lights and motif behind the pages, and frosted cards over them.")
                }
                .disabled(themeName == Theme.classic.rawValue)
                Toggle(isOn: $animations) {
                    Text("Animations")
                    Text("The motif moving, one page fading into the next, cards rising under the pointer, icons that answer.")
                }
                if reduceMotion {
                    Label("Reduce Motion is on in System Settings › Accessibility › Display, so nothing moves.", systemImage: "figure.walk.motion")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Effects")
            } footer: {
                Text("With effects or animations off, AetherNX keeps the theme's colours and stays still. The motif also stops while AetherNX is not the app in front, so a game you play gets the whole Mac.")
            }
        }
        .studioForm()
    }
}

// MARK: - Library

private struct LibrarySettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Pref.downloadArtwork) private var downloadArtwork = true

    var body: some View {
        Form {
            Section {
                if model.libraryFolders.isEmpty {
                    Text("No folders yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.libraryFolders, id: \.self) { folder in
                    HStack {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(abbreviated(folder))
                            .lineLimit(1)
                            .truncationMode(.head)
                            .help(folder)
                        Spacer()
                        Button {
                            model.removeLibraryFolder(folder)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove from the library (the folder stays on disk)")
                        .accessibilityLabel("Remove \(folder)")
                    }
                }
                Button("Add Folder…") { model.chooseLibraryFolder() }
            } header: {
                Text("Library Folders")
            } footer: {
                Text("Choose a game folder, a library of game folders or the game's files: Switch games as .nsp, .xci, .nsz or .xcz packages, Switch 2 games as a .nup, or a dump of the game's files.")
            }

            BuildsFolderSection()

            Section {
                Toggle("Download game artwork", isOn: $downloadArtwork)
                HStack {
                    Text("\(model.artwork.art.values.filter { $0.source != nil }.count) games have artwork")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Download Again") { model.artwork.clear() }
                        .help("Forget the saved pictures; each game is looked up again when it shows")
                }
            } header: {
                Text("Game Artwork")
            } footer: {
                Text("Icons and banners of Switch games come from nlib.cc by title ID; other games, Switch 2 ones among them, get their box art from Wikipedia by name. Only the title ID or the name is sent. Without a picture online, the icon in the game's own files is used.")
            }

        }
        .studioForm()
    }
}

/// Where builds and Mac apps go: beside each game, or in a folder on another disk, so they take no room on this Mac.
private struct BuildsFolderSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let elsewhere = Binding(get: { !model.buildsFolder.isEmpty },
                                set: { on in if on { model.chooseBuildsFolder() } else { model.buildsFolder = "" } })
        Section {
            Picker("Builds and Mac apps", selection: elsewhere) {
                Text("Beside each game").tag(false)
                Text("In a folder on another disk").tag(true)
            }
            if !model.buildsFolder.isEmpty {
                let volume = Storage.volume(of: model.buildsFolder)
                LabeledContent("Folder") {
                    HStack {
                        Text(abbreviated(model.buildsFolder))
                            .lineLimit(1)
                            .truncationMode(.head)
                            .help(model.buildsFolder)
                        Button("Change…") { model.chooseBuildsFolder() }
                    }
                }
                LabeledContent("Disk") {
                    if !volume.isConnected {
                        Label("\(volume.name) is not connected", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    } else if let space = Storage.space(at: model.buildsFolder) {
                        Text("\(volume.name): \(space.free.fileSize) free")
                    } else {
                        Text(volume.name)
                    }
                }
                if volume.isNetwork {
                    Label("A network share: builds take longer there, and a game played from it reads its files over the network.", systemImage: "network")
                        .foregroundStyle(.secondary)
                }
                let movable = model.games.filter { $0.workMovesTo != nil }
                if !movable.isEmpty {
                    Label("\(movable.count) game(s) keep their build on this Mac: Move to \(volume.name) on each game's page.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Builds and Mac Apps")
        } footer: {
            Text("A game's build folder holds its extracted files, shaders and Xcode project, tens of GB for a large game, and its Mac app is written beside it. In a folder on an external drive or a network share they take no room on this Mac; keep the games themselves there too by adding a folder of that disk to the library. A build already on this Mac stays where it is until you move it from the game's page.")
        }
    }
}

// MARK: - Saves, mods and cheats

private struct CloudSettings: View {
    var body: some View {
        Form {
            CloudSavesSettings()
            Section {
                Label("Mods: a folder per mod in the game's Mods folder, with a romfs folder inside. Turn them on and off, and order them, on the game's page. No rebuild: they apply at the game's next start.",
                      systemImage: "puzzlepiece.extension")
                Label("Cheats: Atmosphère cheat files named by the game's build ID, in its Cheats folder. Turn single cheats on and off while playing, from the game's Cheats menu.",
                      systemImage: "wand.and.stars")
            } header: {
                Text("Mods and Cheats")
            } footer: {
                Text("Both folders sit next to the game's save: in iCloud Drive › AetherNX › the game's name when the cloud is on, so every Mac, iPhone and iPad of yours plays with the same ones (an iPhone or iPad app reads them when that folder is its Cloud saves); else on this Mac. Code mods (exefs) and mods that need a loader do not work with the engine.")
            }
        }
        .studioForm()
    }
}

// MARK: - Online

/// Online play through Nextendo Network (NextendoAccount.swift, docs/online.md): the switch that lets AetherNX contact it, the account, and which
/// games of the library its servers take at the version this Mac has.
private struct OnlineSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let account = model.nextendo
        Form {
            Section {
                Toggle("Play online with Nextendo Network", isOn: Binding(get: { account.isOn }, set: { account.setOn($0) }))
            } footer: {
                Text("Nextendo Network is a free online service run by its community, not by Nintendo. While this is off, AetherNX contacts no online service for its games. While it is on, a game Nextendo takes at its version starts with your account, so it can go online, without its mods and cheats; the others start offline.")
            }
            if account.isOn {
                NextendoAccountSection()
                NextendoGamesSection()
            }
        }
        .studioForm()
        .task(id: account.isOn) {
            await account.refresh()
            await account.loadCatalog()
        }
    }
}

private struct NextendoAccountSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let account = model.nextendo
        Section {
            if account.isSignedIn {
                let name = account.profile?.name ?? ""
                LabeledContent("Account", value: name.isEmpty ? String(localized: "Signed in") : name)
                if let code = account.profile?.friendCode, !code.isEmpty {
                    LabeledContent("Friend code") {
                        Text(verbatim: code)
                            .textSelection(.enabled)
                    }
                }
                if let status = account.status {
                    if status.allow {
                        Label(status.message, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label(status.message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                HStack {
                    Button("Check Again") { Task { await account.refresh(force: true) } }
                    Button("Sign Out") { Task { await account.signOut() } }
                    if account.isBusy { ProgressView().controlSize(.small) }
                }
                .disabled(account.isBusy)
            } else {
                HStack {
                    Button("Sign In with Nextendo…") { Task { await account.signIn() } }
                        .disabled(account.isBusy || account.clientID == nil)
                    if account.isBusy { ProgressView().controlSize(.small) }
                }
            }
            if let problem = account.problem ?? (account.clientID == nil ? NextendoError.notConfigured : nil) {
                Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Nextendo Account")
        } footer: {
            Text("You sign in on Nextendo's own page: your password goes to Nextendo, never to AetherNX, which keeps only the sign-in it gets back, in this Mac's Keychain. Online play needs a Nextendo account with a confirmed e-mail address and a linked Discord account, and is open on one device at a time.")
        }
    }
}

/// The library's games that Nextendo's servers take, each with whether this Mac's version is the one they speak.
private struct NextendoGamesSection: View {
    @Environment(AppModel.self) private var model

    private struct Row: Identifiable {
        let game: Game
        let availability: NextendoAvailability
        var id: Game.ID { game.id }
    }

    var body: some View {
        let account = model.nextendo
        let rows = model.games.compactMap { game in
            account.availability(of: game).flatMap { $0 == .notListed ? nil : Row(game: game, availability: $0) }
        }
        Section {
            if account.catalog == nil, let problem = account.catalogProblem {
                Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else if account.catalog == nil {
                HStack {
                    Text("Reading Nextendo's list of games…")
                        .foregroundStyle(.secondary)
                    ProgressView().controlSize(.small)
                }
            } else if rows.isEmpty {
                Text("None of the games in your library is on Nextendo Network.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(rows) { row in
                    LabeledContent(row.game.name) {
                        if row.availability == .ready {
                            Label(row.availability.summary, systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Label(row.availability.summary, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
        } header: {
            Text("Your Games")
        } footer: {
            Text("Nextendo's servers take each game at one version only, the one they speak. AetherNX reads the list of games Nextendo signs, checks its signature, and compares it with the version of each of your games, which its page shows too. The version of a game shows after its first build.")
        }
    }
}

// MARK: - Keys

private struct KeysSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Pref.keysPath) private var keysPath = ""

    var body: some View {
        Form {
            Section {
                LabeledContent("prod.keys") {
                    HStack {
                        Text(model.keys.path.isEmpty ? String(localized: "Not set") : abbreviated(model.keys.path))
                            .lineLimit(1)
                            .truncationMode(.head)
                            .foregroundStyle(.secondary)
                        Button("Choose…", action: choose)
                    }
                }
                status
                if !keysPath.isEmpty {
                    HStack {
                        Button("Show in Finder") { Finder.reveal(keysPath) }
                        Button("Use ~/.switch/prod.keys") {
                            keysPath = ""
                            model.keys = KeysStatus.current()
                        }
                    }
                }
            } footer: {
                Text("Dump the keys from your own Switch. AetherNX passes this file to the build on this Mac; it is never uploaded or put into the apps. Without a choice here, ~/.switch/prod.keys is used.")
            }
        }
        .studioForm()
        .onAppear { model.keys = KeysStatus.current() }
    }

    @ViewBuilder
    private var status: some View {
        switch model.keys.state {
        case .ok(let count):
            Label("\(count) keys, including header_key", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .notSet:
            Label("No keys yet: builds cannot decrypt the games.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .missing:
            Label("The file is not there any more.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .unreadable:
            Label("The file cannot be read.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .invalid:
            Label("This does not look like prod.keys: it has no header_key.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.message = String(localized: "Choose your prod.keys file.")
        if panel.runModal() == .OK, let url = panel.url {
            keysPath = url.path
            model.keys = KeysStatus.current()
        }
    }
}

// MARK: - Building

private struct BuildingSettings: View {
    @AppStorage(Pref.defaultTarget) private var defaultTarget = BuildTarget.mac.rawValue
    @AppStorage(Pref.language) private var language = ""
    @AppStorage(Pref.keepExtracted) private var keepExtracted = true
    @AppStorage(Pref.pipelineArchive) private var pipelineArchive = true
    @AppStorage(Pref.macSigningIdentity) private var signingIdentity = ""
    @AppStorage(Pref.extraArguments) private var extraArguments = ""

    var body: some View {
        Form {
            Section {
                Picker("Build button makes", selection: $defaultTarget) {
                    ForEach(BuildTarget.menuOrder) { target in
                        Text(target.title).tag(target.rawValue)
                    }
                    Divider()
                    Text("Ask Each Time").tag(BuildTarget.askEachTime)
                }
                Picker("Game language", selection: $language) {
                    Text("Game default").tag("")
                    Divider()
                    ForEach(GameLanguage.all, id: \.code) { language in
                        Text(verbatim: language.name).tag(language.code)
                    }
                }
            } footer: {
                Text(BuildTarget.buttonDetail(defaultTarget))
            }

            Section {
                Toggle("Keep extracted game files", isOn: $keepExtracted)
                Toggle("Include pre-built shader pipelines", isOn: $pipelineArchive)
            } header: {
                Text("Speed and Disk Space")
            } footer: {
                Text("Kept files make the next build much faster and take about as much space as the game. Pre-built pipelines avoid stutters the first time a scene appears, at the cost of a longer build and a bigger app.")
            }

            Section {
                TextField("Signing identity", text: $signingIdentity, prompt: Text("Ad-hoc"))
                TextField("Extra build options", text: $extraArguments, prompt: Text(verbatim: "--allow-damaged"))
            } header: {
                Text("Advanced")
            } footer: {
                Text("A Developer ID identity lets the Mac app open on other Macs. Extra options go to scripts/build_ipa_from_nsp.py as written.")
            }
        }
        .studioForm()
    }
}

private func abbreviated(_ path: String) -> String {
    (path as NSString).abbreviatingWithTildeInPath
}
