import AppKit
import SwiftUI

/// Library: the folders the library is read from, the games hidden from it, where builds and Mac apps go, the prod.keys file,
/// and the engine folder.
struct PreferencesLibraryPane: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @AppStorage(Pref.spotlightGames) private var spotlightGames = true
    @State private var disk: BuildsDisk?
    /// Bumped when a disk comes or goes, or the app comes to the front: the builds disk is read again.
    @State private var diskEvents = 0

    /// The builds folder's disk, read off the main thread (a network share can take a while to answer).
    private struct BuildsDisk: Equatable {
        var folder: String
        var volume: Storage.Volume
        var free: Int64?
    }

    var body: some View {
        Form {
            foldersSection
            hiddenSection
            buildsSection
            keysSection
            engineSection
            spotlightSection
        }
        .onChange(of: spotlightGames) { _, _ in model.syncSpotlight() }
        .task(id: "\(model.buildsFolder)|\(diskEvents)") { await readDisk() }
        .task { await readKeys() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in diskEvents += 1 }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in diskEvents += 1 }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            diskEvents += 1
            Task { await readKeys() }
        }
    }

    // MARK: Library folders

    private var foldersSection: some View {
        Section {
            if model.libraryFolders.isEmpty {
                Text("No folders yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.libraryFolders, id: \.self) { folder in
                HStack(spacing: 10) {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    PreferencePath(folder)
                    Spacer(minLength: 8)
                    PreferenceIconButton(title: "Show in Finder", systemImage: "magnifyingglass") { Finder.reveal(folder) }
                    PreferenceIconButton(title: "Remove from the List", systemImage: "minus.circle") { model.removeLibraryFolder(folder) }
                }
            }
            scanState
            HStack {
                Button("Add Games…") { model.chooseLibraryFolder() }
                Button("Read Library Again") { model.rescan() }
                    .disabled(model.libraryFolders.isEmpty || model.engine == nil)
            }
        } header: {
            Text("Library Folders")
        } footer: {
            Text("Add a game folder, a folder of game folders or the game's files. When a game's parts are in different places, the main window shows how AetherNX puts them in one folder per game, and nothing moves before you say so. Remove from the List leaves the folder and its files on disk.")
        }
    }

    @ViewBuilder
    private var scanState: some View {
        if model.isScanning {
            PreferenceNote(.working, "Reading your library…")
        } else if let failure = model.scanFailure {
            PreferenceNote(.problem, verbatim: Redaction.redact(failure))
        } else if let first = model.scanErrors.first {
            PreferenceNote(.warning, text: Text("Folders not recognised as games: \(model.scanErrors.count). The first one says: \(Redaction.redact(first.message))"))
        } else if model.engine != nil, !model.libraryFolders.isEmpty {
            PreferenceNote(.info, text: Text("Games in the library: \(model.games.count)"))
        }
    }

    // MARK: Hidden games

    /// The games hidden from the library's pages, by their stable key: those in the library by name, the others counted.
    private var hiddenSection: some View {
        let hidden = model.games.filter { selection.isHidden($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let present = Set(model.games.map(\.id))
        let gone = selection.hiddenGames.subtracting(present).count
        return Section {
            if selection.hiddenGames.isEmpty {
                Text("No hidden games.")
                    .foregroundStyle(.secondary)
            }
            ForEach(hidden) { game in
                HStack(spacing: 12) {
                    GameArtwork(game: game, kind: .square)
                        .frame(width: 26, height: 26)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Text(verbatim: game.name)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Button("Show Again") { selection.setHidden(false, game) }
                }
            }
            // While the library is read, a hidden game may not be listed yet: it is not counted as gone then
            if gone > 0, model.hasScanned, !model.isScanning {
                PreferenceNote(.info, text: Text("Hidden games that are no longer in the library: \(gone)"))
            }
            if !selection.hiddenGames.isEmpty {
                Button("Show All Again") { selection.showAllHidden() }
            }
        } header: {
            Text("Hidden Games")
        } footer: {
            Text("A hidden game is left out of Home, the library's pages and search. Its files, builds and saves stay where they are, and it comes back with Show Again.")
        }
    }

    // MARK: Builds and Mac apps

    private var buildsSection: some View {
        let elsewhere = Binding(get: { !model.buildsFolder.isEmpty },
                                set: { on in if on { model.chooseBuildsFolder() } else { model.buildsFolder = "" } })
        let movable = model.games.filter { $0.workMovesTo != nil }.count
        return Section {
            LabeledContent("Location") {
                Picker("Location", selection: elsewhere) {
                    Text("Beside each game").tag(false)
                    Text("In a folder on another disk").tag(true)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                .fixedSize()
            }
            if !model.buildsFolder.isEmpty {
                LabeledContent("Folder") {
                    HStack(spacing: 8) {
                        PreferencePath(model.buildsFolder)
                        Button("Change…") { model.chooseBuildsFolder() }
                    }
                }
                LabeledContent("Disk") {
                    if let disk, disk.folder == model.buildsFolder {
                        if !disk.volume.isConnected {
                            Text("\(disk.volume.name) is not connected")
                        } else if let free = disk.free {
                            Text("\(disk.volume.name): \(free.fileSize) free")
                        } else {
                            Text(verbatim: disk.volume.name)
                        }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                if let disk, disk.folder == model.buildsFolder {
                    if !disk.volume.isConnected {
                        PreferenceNote(.warning, "Connect the disk to build the games whose build is there, and to play their Mac apps.")
                    }
                    if disk.volume.isNetwork {
                        PreferenceNote(.info, "A network share: builds take longer there, and a game played from it reads its files over the network.")
                    }
                }
            }
            if movable > 0 {
                PreferenceNote(.info, text: model.buildsFolder.isEmpty
                               ? Text("Games whose build is in another folder and can move back beside the game: \(movable). Move each one with Move Build, in its Details under Builds.")
                               : Text("Games whose build is still elsewhere and can move to this folder: \(movable). Move each one with Move Build, in its Details under Builds."))
            }
        } header: {
            Text("Builds and Mac Apps")
        } footer: {
            Text("A game's build folder holds its extracted files, shaders and Xcode project, tens of GB for a large game, and its Mac app is written beside it. In a folder on an external drive or a network share they take no room on this Mac. A build already made stays where it is until you move it.")
        }
    }

    // MARK: prod.keys

    private var keysSection: some View {
        let keys = model.keys
        return Section {
            LabeledContent("File") {
                if keys.path.isEmpty {
                    Text("Not set")
                } else {
                    PreferencePath(keys.path)
                }
            }
            keysState(keys.state)
            HStack {
                Button("Choose…") { model.chooseKeysFile() }
                if !keys.isAutomatic {
                    Button("Use the Standard Location") {
                        UserDefaults.standard.removeObject(forKey: Pref.keysPath)
                        Task { await readKeys() }
                    }
                }
                if !keys.path.isEmpty {
                    Button("Show in Finder") { Finder.reveal(keys.path) }
                }
            }
        } header: {
            Text("Keys")
        } footer: {
            Text("prod.keys, dumped from your own Switch, decrypts the game packages. AetherNX passes it to the builds on this Mac; it is never uploaded or put into an app, and no key is ever shown. Game dumps and .nup packages need no keys. The standard location is ~/.switch/prod.keys.")
        }
    }

    @ViewBuilder
    private func keysState(_ state: KeysStatus.State) -> some View {
        switch state {
        case .ok(let count):
            PreferenceNote(.ok, "\(count) keys, including header_key")
        case .notSet:
            PreferenceNote(.warning, "No keys yet: builds cannot decrypt the games.")
        case .missing:
            PreferenceNote(.warning, "The file is not there any more.")
        case .unreadable:
            PreferenceNote(.warning, "The file cannot be read.")
        case .invalid:
            PreferenceNote(.warning, "This does not look like prod.keys: it has no header_key.")
        }
    }

    // MARK: Spotlight

    private var spotlightSection: some View {
        Section {
            Toggle(isOn: $spotlightGames) {
                Text("Show games ready to play in Spotlight")
                Text("Their names and icons are kept in Spotlight, and removed when a game stops being ready or leaves the library.")
            }
        } header: {
            Text("Spotlight")
        }
    }

    // MARK: Engine

    private var engineSection: some View {
        Section {
            LabeledContent("Folder") {
                if let engine = model.engine {
                    PreferencePath(engine.path(percentEncoded: false))
                } else {
                    Text("Not set")
                }
            }
            if model.engine != nil {
                LabeledContent("Version") {
                    Text(verbatim: model.engineVersion ?? "–")
                        .monospacedDigit()
                        .textSelection(.enabled)
                }
            } else {
                PreferenceNote(.warning, "Without the engine nothing can be built. Download it, or choose the folder you already have.")
            }
            if let job = model.job, job.isRunning, job.gameID == nil {
                PreferenceNote(.working, verbatim: job.title)
            }
            HStack {
                Button("Choose…") { model.chooseEngineFolder() }
                if model.engine == nil {
                    Button("Download") { model.downloadEngine() }
                        .disabled(model.isJobBusy)
                }
                if let engine = model.engine {
                    Button("Show in Finder") { Finder.reveal(engine.path(percentEncoded: false)) }
                }
            }
        } header: {
            Text("Engine")
        } footer: {
            Text("The AetherNX folder, with the aethernx command, the build scripts and the HorizonNative engine: builds run from there, and Updates keeps it current. Download puts it in ~/AetherNX.")
        }
    }

    // MARK: Reading

    private func readDisk() async {
        let folder = model.buildsFolder
        guard !folder.isEmpty else { disk = nil; return }
        disk = await Task.detached(priority: .userInitiated) {
            let volume = Storage.volume(of: folder)
            return BuildsDisk(folder: folder, volume: volume, free: volume.isConnected ? Storage.space(at: folder)?.free : nil)
        }.value
    }

    private func readKeys() async {
        model.refreshKeys(await Task.detached(priority: .userInitiated) { KeysStatus.current() }.value)   // a change of usable keys reads the library again
    }
}
