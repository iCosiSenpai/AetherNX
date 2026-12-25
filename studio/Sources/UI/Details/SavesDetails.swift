import AppKit
import SwiftUI

/// The game's saves: the one on this Mac, the folder it syncs through (its own choice or the library's), its backups, and a copy to keep
/// elsewhere. Every file is read off the main thread, and read again when the save may have changed: a backup or a restore
/// (`savesRevision`), the game starting or quitting, a job ending, the library's cloud folder changing, AetherNX coming to the front.
struct SavesDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette
    @AppStorage(Pref.cloudSavesFolder) private var libraryFolder = ""
    @AppStorage(Pref.cloudSavesGoogleDrive) private var googleDrive = ""
    let game: Game

    @State private var snapshot: SavesSnapshot?
    @State private var reloads = 0
    @State private var changingCloud = false
    @State private var cloudProblem: String?
    @State private var exporting = false
    @State private var exportNote: ExportNote?
    @State private var showsAllBackups = false

    private var isRunning: Bool { model.isOpen(game) }   // also while it is starting: the save is read then

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            onThisMac
            cloudSaves
            backups
            exportCopy
        }
        .task(id: ReloadKey(game: game, reloads: reloads, saves: model.savesRevision, running: isRunning,
                            jobRunning: model.job?.isRunning == true, library: libraryFolder, google: googleDrive)) {
            snapshot = await SavesSnapshot.read(game: game, googleBase: googleDrive)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reloads += 1 }
        .detailsAlerts(model)
        .sheet(isPresented: Binding(get: { presentation.saveChoice == game.id }, set: { if !$0 { presentation.saveChoice = nil } })) {
            if let folder = snapshot?.cloudSaveFolder, let id = snapshot?.titleID, !id.isEmpty {
                SaveChoiceSheet(game: game, titleID: id, gameFolder: URL(fileURLWithPath: (folder as NSString).deletingLastPathComponent, isDirectory: true),
                                extra: snapshot?.olderSaves ?? [], onChanged: { reloads += 1 })
                    .studioSheet(palette)
            }
        }
    }

    private struct ReloadKey: Equatable {
        let game: Game
        let reloads: Int
        let saves: Int
        let running: Bool
        let jobRunning: Bool
        let library: String
        let google: String
    }

    // MARK: On this Mac

    private var onThisMac: some View {
        DetailsGroup(title: "On this Mac") {
            if game.saveDir == nil {
                Text("AetherNX knows where the save goes once it has read the game's title ID: build the game once.")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            } else if let snapshot {
                DetailsItemRow(systemImage: "internaldrive", title: Text(localSummary(snapshot)), detail: snapshot.saveFolder.map { Text(verbatim: Redaction.redact($0)) }) {
                    if let folder = snapshot.saveFolder {
                        Button("Show in Finder") { Finder.reveal(folder) }
                    }
                }
                if snapshot.otherUsers > 0 {
                    Text("This save has \(snapshot.otherUsers) more local users on this Mac. Each user's save syncs on its own, and backups and exports here keep them all.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func localSummary(_ snapshot: SavesSnapshot) -> String {
        guard snapshot.saveFolder != nil else { return String(localized: "No save yet: the game writes one when it first saves.") }
        guard let date = snapshot.newest else { return String(localized: "An empty save folder.") }
        return String(localized: "Last saved \(date.formatted(date: .abbreviated, time: .shortened))")
    }

    // MARK: Cloud saves

    private var cloudSaves: some View {
        DetailsGroup(title: "Cloud saves") {
            if let snapshot {
                if let domain = snapshot.domain, snapshot.hasMacApp {
                    cloudRow(snapshot, domain: domain)
                } else {
                    Text("Cloud saves are set for the Mac app: build it first. An iPhone or iPad app chooses its folder in its own Cloud saves.")
                        .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func cloudRow(_ snapshot: SavesSnapshot, domain: String) -> some View {
        DetailsItemRow(systemImage: snapshot.setting.folder == nil ? "icloud.slash" : "icloud", title: Text(verbatim: settingTitle(snapshot.setting)),
                       detail: snapshot.cloudSaveFolder.map { Text(verbatim: CloudSaves.displayName($0)) }) {
            if changingCloud { ProgressView().controlSize(.small) }
            if let folder = snapshot.cloudSaveFolder {
                Button("Show in Finder") { Finder.reveal(folder) }
            }
            cloudMenu(snapshot, domain: domain)
        }
        if snapshot.setting.folder != nil {
            let quiet = snapshot.providerStatus == .ready && !snapshot.saveWaiting
            Text(verbatim: cloudState(snapshot)).font(.caption).foregroundStyle(quiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(.paletteWarning))
                .fixedSize(horizontal: false, vertical: true)
            if let note = CloudSaves.settlementNote(titleID: snapshot.titleID) {
                Text(verbatim: note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if snapshot.conflicts.count > 1, let folder = snapshot.cloudSaveFolder {
                Text("The game reads the save in \(CloudSaves.displayName(folder)) until you choose which one to keep.")
                    .font(.caption).foregroundStyle(.paletteWarning).fixedSize(horizontal: false, vertical: true)
                Button("Choose Which Save to Keep…") { presentation.saveChoice = game.id }
                    .buttonStyle(StudioControlButtonStyle())
                    .disabled(isRunning || changingCloud || Library.isReadOnly)
                if isRunning {
                    Text("Quit \(game.name), then choose the save to keep.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if let override = snapshot.envOverride {
            Label("This game's env.txt sets DM_SAVE_SYNC=\(override), which wins over this choice.", systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.paletteWarning).fixedSize(horizontal: false, vertical: true)
        } else if snapshot.setting.folder != nil {
            Group {
                if let date = snapshot.cloudDate {
                    Text("In the cloud since \(date.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    Text("Nothing in the cloud folder yet: the game sends its save after it next saves.")
                }
                if let last = snapshot.lastSync {
                    Text(verbatim: String(localized: "Last sync: \(snapshot.cloudSaveFolder.map { CloudSaves.shortened(last.text, folder: $0) } ?? last.text)"))
                        .foregroundStyle(last.isError ? AnyShapeStyle(.paletteProblem) : AnyShapeStyle(.secondary))
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        if isRunning {
            Text("Quit the game first: it reads the folder when it starts.").font(.caption).foregroundStyle(.paletteWarning)
        }
        if let cloudProblem {
            Text(verbatim: cloudProblem).font(.caption).foregroundStyle(.paletteProblem).fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Text("The library's folder is set in Settings › Saves, Mods & Cheats.").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Saves Settings…") { presentation.openSettings(.saves) }
        }
    }

    private func cloudMenu(_ snapshot: SavesSnapshot, domain: String) -> some View {
        Menu("Change") {
            Button {
                change(snapshot.supportsManaged ? .managed(root: CloudSaves.aetherFolder())
                                                : .folder(CloudSaves.libraryTarget(CloudSaves.aetherFolder(), gameName: game.name)), domain: domain)
            } label: {
                Text("iCloud Drive › AetherNX › \(CloudSaves.folderName(for: game.name)) (with Mods and Cheats)")
            }
            ForEach(snapshot.googleRoots, id: \.self) { root in
                Button { change(snapshot.supportsManaged ? .managed(root: root) : .folder(CloudSaves.libraryTarget(root, gameName: game.name)), domain: domain) } label: {
                    Text(verbatim: "\(CloudSaves.displayName(root)) (\(CloudSaves.googleAccountName(root)))")
                }
            }
            Divider()
            if snapshot.containerExists {
                Button("AetherNX iCloud container") {
                    change(snapshot.supportsManaged ? .managed(root: CloudSaves.automaticFolder()) : .folder(CloudSaves.automaticFolder()), domain: domain)
                }
            }
            Button("Choose a Folder…") { pickFolder(from: snapshot.setting.folder, domain: domain) }
            Divider()
            Button("Turn Off for This Game") { change(.off, domain: domain) }
                .disabled(snapshot.setting == .off)
            Button("Use the Library's Setting") { change(.library, domain: domain) }
                .disabled(snapshot.setting == .unset || { if case .folder(_, inherited: true) = snapshot.setting { true } else { false } }())
        }
        .fixedSize()
        .disabled(isRunning || changingCloud || Library.isReadOnly)
        .help(isRunning ? Text("Quit the game first: it reads the folder when it starts.") : Text("The game reads this at its next start."))
    }

    /// The state of the game's folder in words: the provider off or signed out, the folder not there, a save still downloading, or the last sync.
    private func cloudState(_ snapshot: SavesSnapshot) -> String {
        switch snapshot.providerStatus {
        case .iCloudOffOrSignedOut: return String(localized: "iCloud Drive is off or not signed in on this Mac, so the save does not sync now.")
        case .googleNotRunning: return String(localized: "Google Drive for desktop is not running, or not signed in, so the save does not sync now.")
        case .unreachable: return String(localized: "This folder is not there now: check that its cloud service is running and syncing.")
        case .ready:
            if snapshot.saveWaiting { return String(localized: "The save is still downloading from the cloud: the game waits for it at its next start.") }
            return String(localized: "Synced through the cloud folder.")
        }
    }

    private func settingTitle(_ setting: CloudSaves.Setting) -> String {
        switch setting {
        case .unset: String(localized: "Off")
        case .off: String(localized: "Off for this game")
        case .folder(let path, let inherited):
            inherited ? String(localized: "\(CloudSaves.displayName(path)) (the library's setting)") : CloudSaves.displayName(path)
        }
    }

    private func pickFolder(from current: String?, domain: String) {
        Task {
            let start = current.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
                ?? (FileManager.default.fileExists(atPath: CloudSaves.aetherFolder()) ? CloudSaves.aetherFolder() : nil)
            guard let url = await DetailsFolderPanel.chooseFolder(
                message: String(localized: "Choose the folder the saves sync through."),
                detail: String(localized: "The same one the iPhone or iPad app uses in its Cloud saves."),
                prompt: String(localized: "Use Folder"), startingAt: start) else { return }
            change(.folder(url.path), domain: domain)
        }
    }

    /// Writes the choice into the game app's preferences off the main thread, then refreshes what depends on the folder: the mods and
    /// cheats the app reads, the game.json the companion reads, and, for the library's setting, the routes the library gives.
    private func change(_ choice: CloudChoice, domain: String) {
        guard !Library.isReadOnly, !isRunning else { return }
        changingCloud = true
        cloudProblem = nil
        let game = game
        Task {
            let problem = await Task.detached(priority: .userInitiated) { CloudChoice.apply(choice, game: game, domain: domain) }.value
            if case .library = choice { model.applyCloudSavesFolder() }
            await model.refreshExtras(of: [game], within: .seconds(10))   // a folder just chosen: its files may still be in the cloud only
            model.publishManifests([game])
            cloudProblem = problem
            changingCloud = false
            reloads += 1
        }
    }

    // MARK: Backups

    private var backups: some View {
        DetailsGroup(title: "Backups") {
            if let snapshot, let dir = game.saveDir {
                HStack(alignment: .firstTextBaseline) {
                    Text(snapshot.backups.isEmpty ? String(localized: "None yet. Cloud saves keep one before they replace a save.")
                                                  : String(localized: "\(snapshot.backups.count) backups, newest first."))
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Back Up Now") { model.backUpSave(game) }
                        .disabled(isRunning || !snapshot.hasSave || Library.isReadOnly)
                        .help(isRunning ? Text("Quit the game first.") : Text("Copies the save into its backups; the save itself is not touched."))
                    Button("Show in Finder") { Finder.reveal(SaveBackups.folder(saveDir: dir)) }
                        .disabled(snapshot.backups.isEmpty)
                }
                if isRunning {
                    Text("Quit the game to back up or restore its save.").font(.caption).foregroundStyle(.paletteWarning)
                } else if snapshot.pullPending {
                    Text("A cloud sync of this save was cut off: start the game once, so it puts the save back, before restoring a backup.")
                        .font(.caption).foregroundStyle(.paletteWarning).fixedSize(horizontal: false, vertical: true)
                }
                let shown = showsAllBackups ? snapshot.backups : Array(snapshot.backups.prefix(6))
                ForEach(shown) { backup in
                    Divider()
                    backupRow(backup, snapshot: snapshot)
                }
                if snapshot.backups.count > 6 {
                    Button {
                        showsAllBackups.toggle()
                    } label: {
                        showsAllBackups ? Text("Show Fewer") : Text("Show All \(snapshot.backups.count)")
                    }
                    .buttonStyle(.link)
                }
                if !snapshot.backups.isEmpty {
                    Text("A restore keeps the save it replaces among the backups. Backups made by the cloud sync are kept ten at a time; the others stay until you delete them.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else if game.saveDir == nil {
                Text("No save folder yet.").font(.system(size: 13)).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func backupRow(_ backup: SaveBackups.Backup, snapshot: SavesSnapshot) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: backup.kindSymbol).frame(width: 20).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: backup.date?.formatted(date: .abbreviated, time: .shortened) ?? backup.name).font(.system(size: 13, weight: .medium))
                    Text(verbatim: backup.kindTitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button("Restore…") { model.confirmRestore(backup, of: game) }
                .disabled(isRunning || snapshot.pullPending || Library.isReadOnly)
                .help(isRunning ? Text("Quit the game first.") : Text("Puts this backup back as the save; the save it replaces is kept in the backups."))
            Button {
                Finder.reveal(backup.path)
            } label: {
                Image(systemName: "folder")
            }
            .accessibilityLabel(Text("Show in Finder"))
            .help("Show in Finder")
        }
        .font(.system(size: 13))
    }

    // MARK: Export a copy

    private var exportCopy: some View {
        DetailsGroup(title: "Export a copy") {
            HStack(alignment: .firstTextBaseline) {
                Text("Copies the save, with its device save and every local user, into a folder you choose. The copy is checked file by file.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if exporting { ProgressView().controlSize(.small) }
                Button("Export a Copy…") { exportSave() }
                    .disabled(exporting || isRunning || snapshot?.hasSave != true || game.saveDir == nil)
            }
            if isRunning {
                Text("Quit the game first: it may be writing its save.").font(.caption).foregroundStyle(.paletteWarning)
            } else if snapshot?.hasSave == false {
                Text("There is no save to export yet.").font(.caption).foregroundStyle(.secondary)
            }
            if let exportNote {
                switch exportNote {
                case .done(let folder, let files):
                    HStack(alignment: .firstTextBaseline) {
                        Label {
                            Text("Exported \(files) files to \(Redaction.redact(folder)), checked against the save.")
                        } icon: {
                            Image(systemName: "checkmark.circle").foregroundStyle(.paletteOK)
                        }
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Show in Finder") { Finder.reveal(folder) }
                    }
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.paletteProblem).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func exportSave() {
        guard let dir = game.saveDir, !isRunning else { return }
        let name = game.name
        Task {
            guard let parent = await DetailsFolderPanel.chooseFolder(
                message: String(localized: "Choose where the copy of the save goes."),
                detail: String(localized: "AetherNX makes a folder there named after the game and today's date."),
                prompt: String(localized: "Export Here")) else { return }
            exporting = true
            exportNote = nil
            do {
                let result = try await model.fileWork { try await SaveExport.run(saveDir: dir, gameName: name, into: parent) }   // quitting waits for it
                exportNote = .done(folder: result.folder.path, files: result.files)
                model.log(String(localized: "The save of \(name) is exported to \(Redaction.redact(result.folder.path))."), kind: .info)
            } catch {
                exportNote = .failed(String(localized: "The save was not exported: \(error.localizedDescription)"))
            }
            exporting = false
        }
    }

    private enum ExportNote: Equatable {
        case done(folder: String, files: Int)
        case failed(String)
    }
}

// MARK: - What the section reads

/// The files behind the Saves section, read in one pass off the main thread.
private struct SavesSnapshot {
    var saveFolder: String?
    var newest: Date?
    var hasSave = false
    var otherUsers = 0
    var pullPending = false
    var backups: [SaveBackups.Backup] = []
    var hasMacApp = false
    var domain: String?
    var setting: CloudSaves.Setting = .unset
    var envOverride: String?
    var cloudDate: Date?
    var supportsManaged = false
    var containerExists = false
    var googleRoots: [String] = []
    var titleID = ""
    /// The game's save folder in its cloud folder (`<game folder>/<title ID>`), and what the cloud service says of it.
    var cloudSaveFolder: String?
    var providerStatus = CloudSaves.ProviderStatus.ready
    var saveWaiting = false
    /// The saves of the game that differ, the one the game reads first (CloudFolders.conflictPlaces); more than one means a choice is due
    var conflicts: [CloudFolders.SavePlace] = []
    /// The copy-only folders of the layout before that a choice reads too (CloudFolders.legacyFolders)
    var olderSaves: [URL] = []
    var lastSync: CloudSaves.LogNote?

    static func read(game: Game, googleBase: String) async -> SavesSnapshot {
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            var snapshot = SavesSnapshot()
            if let dir = game.saveDir {
                let save = (dir as NSString).appendingPathComponent("save")
                if fm.fileExists(atPath: save) {
                    snapshot.saveFolder = save
                    snapshot.newest = newestChange(in: save)
                }
                snapshot.hasSave = SaveBackups.hasSave(saveDir: dir)
                snapshot.otherUsers = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { SaveBackups.userSaves.contains($0) }.count
                snapshot.pullPending = SaveBackups.syncInterrupted(saveDir: dir)
                snapshot.backups = SaveBackups.list(saveDir: dir)
            }
            snapshot.hasMacApp = game.macApp != nil
            if snapshot.hasMacApp, let domain = CloudSaves.domain(for: game) {
                snapshot.domain = domain
                snapshot.setting = CloudSaves.setting(domain: domain)
                snapshot.supportsManaged = CloudSaves.supportsManagedFolders(game)
                snapshot.containerExists = fm.fileExists(atPath: CloudSaves.automaticFolder())
                if let id = game.titleId {
                    snapshot.titleID = id.uppercased()
                    snapshot.envOverride = CloudSaves.envOverride(titleID: id)
                    // The cloud file's date only: a stat, which does not make iCloud download it
                    if let folder = snapshot.setting.folder {
                        let file = CloudSaves.cloudFile(folder: folder, titleID: id)
                        snapshot.cloudDate = (try? fm.attributesOfItem(atPath: file))?[.modificationDate] as? Date
                        snapshot.cloudSaveFolder = (file as NSString).deletingLastPathComponent
                        snapshot.providerStatus = CloudSaves.providerStatus(root: CloudSaves.providerRoot(of: folder))
                        snapshot.saveWaiting = CloudFolders.isWaiting(URL(fileURLWithPath: file))
                        if let saveFolder = snapshot.cloudSaveFolder {
                            // The older folder counts only for a game that follows the library: a folder picked for one game has no other places
                            if case .folder(_, inherited: true) = snapshot.setting { snapshot.olderSaves = CloudFolders.legacyFolders(titleID: id) }
                            snapshot.conflicts = CloudFolders.conflictPlaces(game: URL(fileURLWithPath: saveFolder, isDirectory: true).deletingLastPathComponent(),
                                                                             titleID: id, extra: snapshot.olderSaves)
                        }
                    }
                    if let log = game.logFile, let text = CloudSaves.tail(ofFile: log) {
                        snapshot.lastSync = CloudSaves.lastNote(inLog: text)
                    }
                }
                snapshot.googleRoots = CloudSaves.googleAccounts().map { CloudSaves.googleFolder(base: $0.myDrive) }
                    .filter { CloudFolders.accessible(URL(fileURLWithPath: ($0 as NSString).deletingLastPathComponent)) }
            }
            return snapshot
        }.value
    }

    /// The newest change of any file in a save folder.
    static func newestChange(in folder: String) -> Date? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: URL(filePath: folder), includingPropertiesForKeys: Array(keys)) else { return nil }
        var newest: Date?
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true, let date = values.contentModificationDate else { continue }
            if newest.map({ date > $0 }) ?? true { newest = date }
        }
        return newest
    }
}

/// A per-game cloud saves choice, as the game's Mac app reads it (docs/frontends.md, The cloud saves folder).
private enum CloudChoice {
    case off
    /// A folder of the person's: the game syncs through `<folder>/<title ID>`, or the folder itself when it is the game's own.
    case folder(String)
    /// A managed root: the game's own folder in it, found by its marker or made, and the root recorded for the launcher.
    case managed(root: String)
    /// No choice of the game's own: the library's setting reaches it (AppModel.applyCloudSavesFolder).
    case library

    /// Writes the choice. Returns why it could not, or nil. Never makes a folder whose parent is not there: with iCloud Drive off, a folder
    /// made under Mobile Documents would be a local stand-in that never syncs.
    static func apply(_ choice: CloudChoice, game: Game, domain: String) -> String? {
        guard !Library.isReadOnly else { return nil }
        switch choice {
        case .off:
            CloudSaves.choose(nil, domain: domain)
        case .library:
            CloudSaves.routes(domain: domain, primary: nil, fallback: nil)
            CloudSaves.followLibrary("", domain: domain)
        case .folder(let path):
            guard prepare(path) else { return unavailable(path) }
            GameExtras.prepare(folder: path, game: game)
            CloudSaves.choose(path, domain: domain)
        case .managed(let root):
            guard let titleID = game.titleId else { return nil }
            CloudSaves.prepareRoot(root)
            guard let folder = try? CloudFolders.game(in: URL(fileURLWithPath: root), name: game.name, titleID: titleID) else { return unavailable(root) }
            GameExtras.prepare(folder: folder.path, game: game)
            CloudSaves.choose(folder.path, domain: domain)
            CloudSaves.routes(domain: domain, primary: root, fallback: nil)
        }
        return nil
    }

    /// The folder exists, or is made in a parent that is there (iCloud Drive › AetherNX first, when that is the parent).
    private static func prepare(_ path: String) -> Bool {
        let fm = FileManager.default
        if CloudFolders.accessible(URL(fileURLWithPath: path)) { return true }
        let parent = (path as NSString).deletingLastPathComponent
        CloudSaves.prepareRoot(parent)
        guard CloudFolders.accessible(URL(fileURLWithPath: parent)) else { return false }
        return (try? fm.createDirectory(atPath: path, withIntermediateDirectories: false)) != nil
    }

    private static func unavailable(_ path: String) -> String {
        String(localized: "\(CloudSaves.displayName(path)) is not available on this Mac: check that its cloud service is signed in and syncing, then try again.")
    }
}

// MARK: - Backups as the person reads them

extension SaveBackups.Backup {
    /// A backup in one phrase, for the restore confirmation (AppModel.confirmRestore) and its log line.
    static func backupLabel(_ backup: SaveBackups.Backup) -> String {
        let when = backup.date?.formatted(date: .abbreviated, time: .shortened) ?? backup.name
        switch backup.kind {
        case .local: return String(localized: "\(when), this Mac's, before a sync")
        case .cloud: return String(localized: "\(when), iCloud Drive's, before a sync")
        case .manual: return String(localized: "\(when), made with Back Up Now")
        case .beforeRestore: return String(localized: "\(when), set aside by a restore")
        case .other: return backup.name
        }
    }

    /// What made the backup.
    var kindTitle: String {
        switch kind {
        case .local: String(localized: "This Mac's save, kept by a cloud sync before it replaced it")
        case .cloud: String(localized: "The cloud's save, kept by a cloud sync before it replaced it")
        case .manual: String(localized: "Made with Back Up Now")
        case .beforeRestore: String(localized: "This Mac's save, set aside by a restore")
        case .other: name
        }
    }

    var kindSymbol: String {
        switch kind {
        case .local: "internaldrive"
        case .cloud: "icloud"
        case .manual: "hand.tap"
        case .beforeRestore: "arrow.uturn.backward"
        case .other: "folder"
        }
    }
}

// MARK: - Export a copy of the save

/// A copy of a game's save in a folder the person chose: `<chosen folder>/<game name> <date>`, made beside the target as a hidden partial
/// folder, compared with the save file by file (names and sizes), and only then given its name. Used by Export a Copy… and before
/// Delete Saved Data… removes the save (StorageDetails).
enum SaveExport {
    enum Failure: LocalizedError {
        case noSave
        case differs(String)

        var errorDescription: String? {
            switch self {
            case .noSave: String(localized: "There is no save to export yet.")
            case .differs(let path): String(localized: "The copy does not match the save (\(path)). It was removed; try again with the game closed.")
            }
        }
    }

    struct Copy: Sendable {
        var folder: URL
        var files: Int
    }

    /// What makes up the save in a save folder (docs/frontends.md, Local users): the save and the device save with their size notes, the
    /// other local users' saves, and the users' registry. Not the sync state, the backups, or a transaction's `.work` / `.new` folders.
    static func parts(saveDir: String) -> [String] {
        SaveBackups.parts(saveDir: saveDir)   // the same parts a backup and a restore take
    }

    /// Exports off the main thread.
    static func run(saveDir: String, gameName: String, into parent: URL, now: Date = .now) async throws -> Copy {
        try await Task.detached(priority: .userInitiated) { try export(saveDir: saveDir, gameName: gameName, into: parent, now: now) }.value
    }

    static func export(saveDir: String, gameName: String, into parent: URL, now: Date = .now) throws -> Copy {
        let fm = FileManager.default
        let parts = parts(saveDir: saveDir)
        guard !parts.isEmpty, SaveBackups.hasSave(saveDir: saveDir) else { throw Failure.noSave }
        // A save half-way through a cut-off sync: a copy of it would be neither the old save nor the new, and an export before Delete Saved Data
        // would let that delete the folder holding the engine's way back
        guard !SaveBackups.syncInterrupted(saveDir: saveDir) else { throw SaveBackups.Failure.interruptedSync }
        let base = "\(CloudFolders.folderName(gameName)) \(SaveBackups.stamp.string(from: now))"
        var target = parent.appending(path: base, directoryHint: .isDirectory)
        var k = 2
        while fm.fileExists(atPath: target.path) {
            target = parent.appending(path: "\(base) \(k)", directoryHint: .isDirectory)
            k += 1
        }
        let partial = parent.appending(path: ".\(target.lastPathComponent).partial", directoryHint: .isDirectory)
        try? fm.removeItem(at: partial)
        try fm.createDirectory(at: partial, withIntermediateDirectories: false)
        do {
            for name in parts {
                try fm.copyItem(at: URL(filePath: saveDir).appending(path: name), to: partial.appending(path: name))
            }
            let source = inventory(root: URL(filePath: saveDir), names: parts)
            let copy = inventory(root: partial, names: parts)
            if source != copy {
                let first = Set(source.keys).symmetricDifference(copy.keys).sorted().first
                    ?? source.keys.sorted().first { source[$0] != copy[$0] } ?? ""
                throw Failure.differs(first)
            }
            try fm.moveItem(at: partial, to: target)
            return Copy(folder: target, files: source.values.filter { $0 >= 0 }.count)
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
    }

    /// Every file and folder under the parts, by path relative to `root`: a file's size in bytes, -1 for a folder.
    static func inventory(root: URL, names: [String]) -> [String: Int64] {
        let fm = FileManager.default
        var found: [String: Int64] = [:]
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        func record(_ relative: String) {
            guard let values = try? root.appending(path: relative).resourceValues(forKeys: keys) else { return }
            found[relative] = values.isDirectory == true && values.isSymbolicLink != true ? -1 : Int64(values.fileSize ?? 0)
        }
        for name in names {
            record(name)
            guard let walker = fm.enumerator(atPath: root.appending(path: name).path) else { continue }
            for case let inner as String in walker { record(name + "/" + inner) }
        }
        return found
    }
}

// MARK: - Shared by the Details sections

/// A row of a Details group: a symbol, a title with a line under it, and its controls at the end. The symbol and the texts read as one
/// element; the controls stay separate.
struct DetailsItemRow<Trailing: View>: View {
    let systemImage: String
    let title: Text
    var detail: Text?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: systemImage).frame(width: 20).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    title.font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        detail.font(.caption).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            trailing()
        }
        .font(.system(size: 13))
    }
}

/// Open panels for the Details sections: a sheet of the front window (the Details sheet, or a sheet over it), else app-modal.
@MainActor
enum DetailsFolderPanel {
    static func chooseFolder(message: String, detail: String? = nil, prompt: String, startingAt start: String? = nil) async -> URL? {
        let panel = StudioPanel.open(message: message, detail: detail)
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        if let start { panel.directoryURL = URL(filePath: start, directoryHint: .isDirectory) }
        return await run(panel).first
    }

    static func run(_ panel: NSOpenPanel) async -> [URL] {
        await StudioPanel.run(panel)
    }
}

extension View {
    /// The model's confirmations (a restore, a move to the Trash) and errors, shown over the Details sheet: the main window's own alerts
    /// would wait behind the sheet until it closes.
    func detailsAlerts(_ model: AppModel) -> some View { modifier(DetailsAlerts(model: model)) }
}

private struct DetailsAlerts: ViewModifier {
    let model: AppModel

    func body(content: Content) -> some View {
        content
            .alert(model.confirmation?.title ?? "", isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 { model.confirmation = nil } }),
                   presenting: model.confirmation) { confirmation in
                Button(confirmation.actionTitle, role: confirmation.isDestructive ? .destructive : nil) { confirmation.action() }
                Button("Cancel", role: .cancel) {}
            } message: { confirmation in
                Text(verbatim: confirmation.message)
            }
            .alert(Text(verbatim: "AetherNX"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(verbatim: model.errorMessage ?? "")
            }
    }
}
