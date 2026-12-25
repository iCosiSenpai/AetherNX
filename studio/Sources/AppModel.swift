import AppKit
import Foundation
import Observation
import os
import UniformTypeIdentifiers
import UserNotifications

/// Keys of the settings the app keeps in UserDefaults.
enum Pref {
    static let enginePath = "enginePath"
    static let libraryFolders = "libraryFolders"
    static let buildsFolder = "buildsFolder"
    static let keysPath = "keysPath"
    static let language = "language"
    static let keepExtracted = "keepExtracted"
    static let pipelineArchive = "pipelineArchive"
    static let showFPS = "showFPS"
    /// Games ready to play are offered in Spotlight (on unless switched off in Settings › Library). A key with no dot.
    static let spotlightGames = "spotlightGames"
    static let macSigningIdentity = "macSigningIdentity"
    static let extraArguments = "extraArguments"
    static let setupCompleted = "setupCompleted"
    /// The last version of AetherNX this Mac has seen What's New for (WhatsNewPolicy): absent before 2.2.0, and at a first run.
    static let whatsNewSeen = "whatsNewSeen"
    /// Where a first run that was quit goes on (a SetupStep raw value), and the artwork choice it holds until Done.
    static let setupStep = "setupStep"
    static let setupArtwork = "setupArtwork"
    static let downloadArtwork = "downloadArtwork"
    static let notifyBuilds = "notifyBuilds"
    /// Prepare shows what it will make, and with which options, before it starts (Settings › Building).
    static let asksBeforeBuild = "asksBeforeBuild"
    /// The build options kept for single games (BuildOptions), as JSON by title ID.
    static let gameBuildOptions = "gameBuildOptions"
    /// The Mac does not go to sleep while a job runs (Settings › Building).
    static let keepsAwake = "keepsAwake"
    static let checkUpdatesAtLaunch = "checkUpdatesAtLaunch"
    static let showsMenuBarItem = "showsMenuBarItem"
    static let seenUpdates = "seenUpdates"
    static let installDevice = "installDevice"
    static let signingTeam = "signingTeam"
    static let installSeparateFiles = "installSeparateFiles"
    static let installFiles = "installFiles"
    static let installPlace = "installPlace"
    static let installLaunch = "installLaunch"
    static let ascKeyPath = "ascKeyPath"
    static let ascKeyID = "ascKeyID"
    static let ascIssuer = "ascIssuer"
    static let iCloudContainer = "iCloudContainer"
    static let cloudSavesFolder = "cloudSavesFolder"
    static let cloudSavesGoogleDrive = "cloudSavesGoogleDrive"
    static let cloudSavesFallback = "cloudSavesFallback"
    static let companionLink = "companionLink"
    /// Settings › Online: off until the person turns it on, and nothing contacts Nextendo before.
    static let onlinePlay = "onlinePlay"
    /// A Nextendo client ID in place of the one in Info.plist (docs/online.md, Registering AetherNX), set with `defaults write`; no setting shows it.
    static let nextendoClientID = "nextendoClientID"

    static func register() {
        UserDefaults.standard.register(defaults: [
            keepExtracted: true,
            pipelineArchive: true,
            showFPS: false,
            downloadArtwork: true,
            notifyBuilds: true,
            asksBeforeBuild: true,
            keepsAwake: true,
            checkUpdatesAtLaunch: true,
            showsMenuBarItem: true,
            EngineAutoUpdate.settingKey: true,
        ])
    }
}

/// The prod.keys file the builds use, checked without ever showing a key.
struct KeysStatus: Equatable {
    enum State: Equatable {
        case notSet, missing, unreadable, invalid, ok(count: Int)
    }

    var path: String
    var isAutomatic: Bool
    var state: State

    static var standardLocation: String {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".switch/prod.keys").path
    }

    static func current() -> KeysStatus {
        let saved = UserDefaults.standard.string(forKey: Pref.keysPath) ?? ""
        if saved.isEmpty {
            let standard = standardLocation
            guard FileManager.default.fileExists(atPath: standard) else { return KeysStatus(path: "", isAutomatic: true, state: .notSet) }
            return KeysStatus(path: standard, isAutomatic: true, state: check(standard))
        }
        return KeysStatus(path: saved, isAutomatic: false, state: check(saved))
    }

    /// The most a keys file may weigh to be read: prod.keys is a few kilobytes. A file chosen or dropped by mistake (a game package) is
    /// refused from its size, not read whole on the main thread.
    static let maxFileSize = 1 << 20

    static func check(_ path: String) -> State {
        guard FileManager.default.fileExists(atPath: path) else { return .missing }
        let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.intValue ?? 0
        guard size <= maxFileSize else { return .invalid }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return .unreadable }
        var count = 0
        var hasHeaderKey = false
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].hasPrefix(";"), !parts[0].hasPrefix("#"),
                  !parts[1].isEmpty, parts[1].allSatisfy(\.isHexDigit) else { continue }
            count += 1
            if parts[0] == "header_key" { hasHeaderKey = true }
        }
        return hasHeaderKey ? .ok(count: count) : .invalid
    }

    var isUsable: Bool { if case .ok = state { true } else { false } }
}

struct LogLine: Identifiable, Equatable {
    enum Kind { case output, error, info, command }
    let id: Int
    let text: String
    let kind: Kind
}

struct JobOutcome: Equatable {
    var title: String
    var succeeded: Bool
    var message: String
    var date: Date
}

struct Confirmation: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var actionTitle: String
    /// It deletes, or replaces what is there: its button is red.
    var isDestructive = false
    var action: @MainActor () -> Void
}

/// A run that reads this Mac's library and writes none of it. studio/tools/snapshots.swift sets it before it makes the model; Studio never does.
/// What a start and a scan otherwise write is then left as it is: the cloud folders (a game's folder, its Mods and Cheats, its note, its game.json and
/// picture, a folder named by its title ID renamed after the game), the settings of the games' apps (cloud saves, mods, cheats), and the artwork
/// store, which also asks nothing of the internet. Each function that writes one of them returns at once.
enum Library {
    static var isReadOnly = false
}

@MainActor
@Observable
final class AppModel {
    var engine: URL?
    var engineVersion: String?
    var libraryFolders: [String] {
        didSet { UserDefaults.standard.set(libraryFolders, forKey: Pref.libraryFolders) }
    }
    /// Where new builds and their Mac apps go (Settings › Library): empty beside each game, else a folder, on an external drive or a network share,
    /// handed to every `aethernx` run as AETHERNX_BUILDS (docs/frontends.md, Builds in another folder).
    var buildsFolder: String {
        didSet {
            guard buildsFolder != oldValue else { return }
            UserDefaults.standard.set(buildsFolder, forKey: Pref.buildsFolder)
            rescan()
        }
    }
    /// The builds folder and the player's prod.keys, for every `aethernx` run: the scan reads with the keys the packages that do not name their game by themselves
    /// (a base game NSP with no ticket), as the build does. Only the file's path goes out, never its contents.
    var toolEnvironment: [String: String] {
        var env: [String: String] = [:]
        if !buildsFolder.isEmpty { env["AETHERNX_BUILDS"] = buildsFolder }
        if keys.isUsable { env["AETHERNX_KEYS"] = keys.path }
        env["AETHERNX_JSON_ERRORS"] = "1"   // a command that stops on an error says why with its code too (docs/frontends.md, Messages in the player's language)
        return env
    }
    private(set) var games: [Game] = []
    private(set) var scanErrors: [ScanError] = []
    private(set) var scanFailure: String?
    private(set) var isScanning = false
    @ObservationIgnored private var rescanPending = false
    @ObservationIgnored private var importedFolders: Set<String> = []
    private(set) var hasScanned = false
    /// The selected game (StudioSelection keeps it, by its ID, for the views; the menus, the companion and an import read it here).
    var selectedGameID: Game.ID?
    private(set) var job: Job?
    private(set) var outcomes: [Game.ID: JobOutcome] = [:]
    /// The last job of each game that ended well, for the game's page ("Built 12 Nov, 18:42, in 37 min").
    private(set) var lastSuccess: [Game.ID: JobOutcome] = [:]
    /// Raised when a game's mods or cheats changed, so their sections read their folders again.
    var extrasRevision = 0
    /// Raised when Studio changed a save (a backup made or restored), so the Saves section reads it again.
    var savesRevision = 0
    /// studio/tools/snapshots.swift draws a synthetic library: no tool runs and nothing is written (with Library.isReadOnly).
    @ObservationIgnored var snapshotMode = false

    /// studio/tools/snapshots.swift: shows a scan the tool read from a file (a synthetic library), and optionally a job fed with recorded
    /// events, without running the engine.
    func loadSnapshot(_ result: ScanResult, job: Job? = nil) {
        snapshotMode = true
        games = result.games
        scanErrors = result.errors
        scanFailure = nil
        isScanning = false
        hasScanned = true
        if let job { self.job = job }
    }
    private(set) var activity: [LogLine] = []
    private var nextLineID = 0
    private(set) var setupReport: SetupReport?
    /// When `setupReport` was made: Settings › Requirements runs the check again only when the report is old (Check Again always does).
    private(set) var setupCheckedAt: Date?
    /// Why the last setup check gave no report (no JSON from `doctor`: a Python that cannot run, say), shown where the report would be.
    private(set) var setupError: String?
    private(set) var isCheckingSetup = false
    private(set) var prerequisites: [SetupReport.Check] = []
    /// The last install of the setup, checked again after it ended: shown under the setup check until the next install.
    private(set) var installCheck: InstallCheck?
    /// Parts of games to bring together, one folder per game, once the person says so (GatherPlanSheet).
    var gatherRequest: GatherRequest?
    var keys = KeysStatus.current()
    /// A question waiting for an answer. The build queue waits while one is up (a queued build may have raised it), and goes on once it
    /// is answered either way.
    var confirmation: Confirmation? {
        didSet {
            guard confirmation == nil, oldValue != nil else { return }
            Task { @MainActor [weak self] in self?.startNextQueued() }   // after the answer's own action ran
        }
    }
    var errorMessage: String? {
        didSet { if errorMessage == nil { errorSettingsPane = nil } }
    }
    /// The pane of Settings that fixes `errorMessage`, when there is one: the message's alert offers Open Settings.
    var errorSettingsPane: PreferencesPane?

    /// A message for the window's alert, with the pane of Settings that fixes what it says.
    func fail(_ message: String, settings pane: PreferencesPane?) {
        errorMessage = message
        errorSettingsPane = pane
    }
    /// The setup on screen (SetupStage): a first run until it ends, or a walk through it again. Nil: the window shows its theme.
    var setup: SetupFlow?
    /// What's New due at this launch (WhatsNewPolicy): shown by the window once it is free (WhatsNewTrigger), then recorded as seen.
    var whatsNewDue: WhatsNewPlan?
    /// Game controller input, which the main window turns into moves and actions (StudioRootView.installGamepad).
    let gamepad = Gamepad()
    @ObservationIgnored var consoleHandler: (@MainActor (Gamepad.Event) -> Void)?
    let artwork = ArtworkStore()
    let updates = UpdateCenter()
    let playLog = PlayLog()
    /// Why a job or a run failed, in plain words (State/Diagnosis.swift), and what the player says of each game (State/PlayerVerdict.swift).
    let diagnoses = DiagnosisCenter()
    let verdicts = PlayerVerdicts()
    /// What takes space for the library (Settings › Disk Space), computed on a background task and kept for a few minutes.
    let space = SpaceStore()
    let devices = DeviceCenter()
    /// The live link with AetherNX Companion on the local network (CompanionLink.swift); off until the person turns it on.
    let companion = CompanionHost()
    /// The install of AetherNX Companion on a device (the guide, and Renew in Settings › Companion): it goes on when their view closes.
    let companionInstall = CompanionInstallRun()
    /// The Nextendo Network account (NextendoAccount.swift); off until the person turns online play on in Settings › Online.
    let nextendo = NextendoAccount()
    /// The engines this Mac can build with (`aethernx engines --json`), read with the engine folder.
    let engines = EngineCatalog()
    /// The engines' updates and the automatic path (State/EngineAutoUpdate.swift).
    let engineUpdates = EngineUpdates()
    /// What each game takes on disk, by kind, for its Danger Zone; measured when its page opens, forgotten at each scan.
    private(set) var removalPlans: [Game.ID: RemovalPlan] = [:]
    @ObservationIgnored private var measuring: Set<Game.ID> = []
    /// Counts the library's reads: a measure that started before the last one is of files that may have changed since, and is made again.
    @ObservationIgnored private var planGeneration = 0
    private(set) var removingGameID: Game.ID?

    init() {
        Pref.register()
        libraryFolders = UserDefaults.standard.stringArray(forKey: Pref.libraryFolders) ?? []
        buildsFolder = UserDefaults.standard.string(forKey: Pref.buildsFolder) ?? ""
        engine = Engine.locate(saved: UserDefaults.standard.string(forKey: Pref.enginePath) ?? "")
        readEngineVersion()
        engines.load(engine: engine)
        rescan()
        // What's New: decided here, shown when the window is free (WhatsNewTrigger). A first run records the version as seen now.
        let current = ReleaseVersion.current ?? WhatsNewCatalog.versions[0]
        let lastSeen = UserDefaults.standard.string(forKey: Pref.whatsNewSeen).flatMap(ReleaseVersion.init)
        let whatsNew = WhatsNewPolicy.plan(current: current, lastSeen: lastSeen, setupCompleted: UserDefaults.standard.bool(forKey: Pref.setupCompleted),
                                           catalogue: WhatsNewCatalog.versions)
        if whatsNew.show.isEmpty {
            if let record = whatsNew.record { UserDefaults.standard.set(record.description, forKey: Pref.whatsNewSeen) }
        } else {
            whatsNewDue = whatsNew
        }
        // Not before the setup's end: its Start runs the check (D-6)
        if UserDefaults.standard.bool(forKey: Pref.setupCompleted) {
            if UserDefaults.standard.bool(forKey: Pref.checkUpdatesAtLaunch) { checkForUpdates(userInitiated: false) }
        } else {
            setup = SetupFlow(mode: .firstRun)
        }
        gamepad.onEvent = { [weak self] event in self?.consoleHandler?(event) }   // the main window installs the handler (StudioRootView)
        companion.attach(self)
        engineUpdates.start(host: self)
        diagnoses.attach(self)
        updates.isJobRunning = { [weak self] in (self?.holdsUpdates ?? false) || (self?.isFileWorkBusy ?? false) }   // an update found during a job or a removal waits for it
    }

    var selectedGame: Game? {
        guard let selectedGameID else { return nil }
        return games.first { $0.id == selectedGameID }
    }

    var isJobBusy: Bool { pendingDeviceBuild != nil || job?.isRunning == true }
    /// What Update Now waits for: a job, or the Companion's install, which builds from the engine folder an update changes and ends with the app.
    var holdsUpdates: Bool { isJobBusy || companionInstall.isRunning }
    /// Files being removed or copied outside a job: a game's removal, mods being added, a save being exported. Quitting and the app's own
    /// update wait for them to end (a removal cut off by a quit left half a game, its settings and its library folder behind).
    var isFileWorkBusy: Bool { removingGameID != nil || fileOperations > 0 }
    private(set) var fileOperations = 0

    /// Runs file work that quitting and the self-update wait for.
    func fileWork<T: Sendable>(_ body: () async throws -> T) async rethrows -> T {
        fileOperations += 1
        defer { fileOperations -= 1 }
        return try await body()
    }
    var canStartJob: Bool { engine != nil && !isJobBusy }
    /// Build and Install: start now, or wait in the build queue behind the running job.
    var canQueueBuild: Bool { engine != nil }

    /// Builds and installs waiting for the running job, in order (build: a Build or Install while a job runs).
    struct QueuedBuild: Identifiable, Hashable {
        let id = UUID()
        let gameID: String
        let gameName: String
        let target: BuildTarget
        /// The device an install goes to when it is not the one of Settings › iPhone & iPad: its UDID (an install a companion asked for).
        var device: String?
        /// Another engine than the built-in one (`--engine`), chosen or resolved when it was queued.
        var engine: String?
        /// Its question (a large engine download) was answered yes while a job ran: it is not asked again when it starts.
        var confirmed = false
        /// Its options, as they were chosen when it was queued.
        var options: BuildOptions?
    }
    private(set) var buildQueue: [QueuedBuild] = [] {
        didSet { if buildQueue.isEmpty, queuePaused { queuePaused = false } }   // the pause was of these builds: one queued later starts by itself
    }
    private var pendingDeviceBuild: Game.ID?
    /// A build the person said yes to waits for something first (Time Machine snapshots being removed, the engine just installed for it being
    /// read): the queue holds until it started.
    private var holdsQueue = false
    /// The queue waits after a job was stopped: the player stopped the work, so the next does not start by itself.
    private(set) var queuePaused = false

    func removeFromQueue(_ item: QueuedBuild) { buildQueue.removeAll { $0.id == item.id } }

    /// Continue: the queue runs again after a stop.
    func continueQueue() {
        queuePaused = false
        startNextQueued()
    }

    /// The next queued build that can start: one whose game is still in the library, and that build() accepts (keys, room, its disk). One it refuses
    /// says why, as a Build button would, in the activity log too (the alert holds one message: several refusals would show only the last), and
    /// the queue goes on. One that asks first (a large engine download, Time Machine snapshots) stops the queue until it is answered.
    private func startNextQueued() {
        while Self.queueMayStart(paused: queuePaused, pendingDevice: pendingDeviceBuild != nil, jobRunning: job?.isRunning == true,
                                 asking: confirmation != nil || holdsQueue, queued: buildQueue.count) {
            let next = buildQueue.removeFirst()
            guard let game = games.first(where: { $0.id == next.gameID }) else {
                log(String(localized: "\(next.gameName) is not in the library any more: its queued build is skipped."), kind: .error)
                continue
            }
            let before = errorMessage
            build(game, target: next.target, onDevice: next.device, engine: next.engine, confirmed: next.confirmed, options: next.options)
            if let refused = errorMessage, refused != before { log(refused, kind: .error) }
        }
    }

    /// Whether the queue starts its next build now: not after a stop, nor while a job, a device list or a question is pending.
    nonisolated static func queueMayStart(paused: Bool, pendingDevice: Bool, jobRunning: Bool, asking: Bool, queued: Int) -> Bool {
        !paused && !pendingDevice && !jobRunning && !asking && queued > 0
    }

    /// A build the person said yes to: it starts now, or, when a job started meanwhile, it waits at the head of the queue and is not asked
    /// again. Before, a yes given while a job ran was lost without a word.
    private func startConfirmed(_ game: Game, target: BuildTarget, onDevice udid: String?, engine engineID: String?, options: BuildOptions?) {
        if canStartJob {
            startBuild(game, target: target, onDevice: udid, engine: engineID, options: options)
        } else {
            buildQueue.removeAll { $0.gameID == game.id && $0.target == target && $0.device == udid }   // the same install on another device waits its own turn
            buildQueue.insert(QueuedBuild(gameID: game.id, gameName: game.name, target: target, device: udid, engine: engineID, confirmed: true, options: options), at: 0)
            log(String(localized: "Queued: \(game.name), \(String(localized: target.queueTitle)). It starts when the running job ends."), kind: .info)
        }
    }

    /// Takes a finished job off the screen: its card goes, and the page is as it was before the job started.
    func dismissJob() {
        guard let job, !job.isRunning else { return }
        if let id = job.gameID { outcomes[id] = nil }
        self.job = nil
    }

    func dismissOutcome(_ gameID: Game.ID) { outcomes[gameID] = nil }

    func jobFor(_ game: Game) -> Job? {
        guard let job, job.gameID == game.id else { return nil }
        return job
    }

    // MARK: Engine

    /// Installs a verified nxkit release the person downloaded (a folder or its ZIP): `aethernx engines install nxkit`, which checks the
    /// signature, the checksums and the manifest before anything is copied (docs/engines.md).
    func installNxkit(from url: URL) {
        guard let engine, canStartJob else { return }
        let job = Job(title: String(localized: "Installing nxkit"), gameID: nil, target: nil)
        job.engineID = "nxkit"
        startJob(job, executable: engine.appending(path: "aethernx"),
                 arguments: ["engines", "install", "nxkit", url.path, "--progress", "json"], directory: engine) { [weak self] _ in
            self?.engineChanged("nxkit")
        }
    }

    /// Downloads an engine from its official repository, checks it and installs it (`aethernx engines install <engine>`, docs/engines.md):
    /// the version the catalog pins, which is also how an installed engine is brought to that version. Nothing that failed a check, and
    /// nothing stopped, becomes an installed engine. `then` runs once it ended, with whether it did.
    /// `game` and `target`: the build it is installed for, whose page shows its progress (EngineInstallPlan).
    func installEngine(_ id: String, for game: Game? = nil, target: BuildTarget? = nil, then: (@MainActor (Bool) -> Void)? = nil) {
        guard let engine, canStartJob else { return }
        let name = engines.shortName(id)
        let job = Job(title: String(localized: "Installing \(name)"), gameID: game?.id, target: target)
        job.engineID = id
        if game != nil {
            job.notice = EngineWords.installFirst(name: name, download: engines.record(id)?.download)
        } else {
            job.notice = engines.record(id)?.download.map { download in
                download.size.map { String(localized: "About \(EngineWords.size($0)) from \(EngineWords.repository(download)), checked before it is installed.") }
                    ?? String(localized: "From \(EngineWords.repository(download)), checked before it is installed.")
            }
        }
        if let notice = job.notice { log(notice, kind: .info) }
        startJob(job, executable: engine.appending(path: "aethernx"), arguments: ["engines", "install", id, "--progress", "json"], directory: engine) { [weak self] ok in
            // The build it was installed for starts before the ones that wait: while the catalog was read, the next in the queue took its place
            if then != nil { self?.holdsQueue = true }
            self?.engineChanged(id) {   // what comes next reads the catalog with the engine in it
                then?(ok)
                guard then != nil else { return }
                self?.holdsQueue = false
                self?.startNextQueued()
            }
        }
    }

    /// Checks an installed engine again in place (`aethernx engines verify <engine> --json`): its files against the digests or the commit
    /// recorded at its install. The result stays on its row in Settings › Engines.
    func verifyEngine(_ id: String) {
        guard let engine, canStartJob else { return }
        let job = Job(title: String(localized: "Checking \(engines.shortName(id))"), gameID: nil, target: nil)
        job.engineID = id
        job.keepsOutput = true
        startJob(job, executable: engine.appending(path: "aethernx"), arguments: ["engines", "verify", id, "--json"], directory: engine) { [weak self, weak job] _ in
            guard let self, let job else { return }
            // Exit 1 is a check that failed, with its JSON all the same
            if let result = try? JSONDecoder.snakeCase.decode(EngineVerification.self, from: Data(job.output.joined(separator: "\n").utf8)) {
                engines.setVerification(result)
                if let failed = result.failed {
                    log(String(localized: "\(engines.shortName(id)) did not pass its check (\(failed.key)): \(failed.detail ?? "")"), kind: .error)
                } else {
                    log(String(localized: "\(engines.shortName(id)) passed every check."), kind: .info)
                }
            }
        }
    }

    /// Brings an installed engine to the newer version its update check names (`aethernx engines update <id>`, docs/engines.md, Updates): the
    /// version it replaces stays installed for Roll Back. `then` runs once it ended, with whether it installed.
    func startEngineUpdate(_ id: String, then: (@MainActor (Bool) -> Void)? = nil) {
        guard let engine, canStartJob else { then?(false); return }
        let job = Job(title: String(localized: "Updating \(engines.shortName(id))"), gameID: nil, target: nil)
        job.engineID = id
        startJob(job, executable: engine.appending(path: "aethernx"), arguments: ["engines", "update", id, "--progress", "json"], directory: engine) { [weak self] ok in
            guard let self else { return }
            guard let then else { engineChanged(id); return }
            engines.load(engine: self.engine) { then(ok) }   // the automatic path reads the updates again by itself
        }
    }

    /// Returns an engine to its previous version (`aethernx engines rollback <id>`), when that is whole and passes its check.
    func startEngineRollBack(_ id: String) {
        guard let engine, canStartJob else { return }
        let job = Job(title: String(localized: "Roll Back \(engines.shortName(id))"), gameID: nil, target: nil)
        job.engineID = id
        job.keepsOutput = true
        startJob(job, executable: engine.appending(path: "aethernx"), arguments: ["engines", "rollback", id], directory: engine) { [weak self] _ in self?.engineChanged(id) }
    }

    /// Asks, then removes an installed engine (`aethernx engines uninstall <engine> --json`): its version folders. The apps built with it
    /// and their saves stay.
    func confirmUninstallEngine(_ id: String) {
        guard canStartJob else { return }
        let name = engines.shortName(id)
        confirmation = Confirmation(title: String(localized: "Remove \(name)?"),
                                    message: String(localized: "Its downloaded files are deleted from this Mac. The apps built with it and their saves stay, and it can be installed again."),
                                    actionTitle: String(localized: "Remove"), isDestructive: true) { [weak self] in self?.uninstallEngine(id) }
    }

    private func uninstallEngine(_ id: String) {
        guard let engine, canStartJob else { return }
        let job = Job(title: String(localized: "Removing \(engines.shortName(id))"), gameID: nil, target: nil)
        job.engineID = id
        job.keepsOutput = true
        startJob(job, executable: engine.appending(path: "aethernx"), arguments: ["engines", "uninstall", id, "--json"], directory: engine) { [weak self] _ in self?.engineChanged(id) }
    }

    /// An engine was installed, updated, rolled back or removed here: the catalog is read again, then what was known of its updates (its row
    /// went on offering the update just installed, or saying "Up to date" of an engine removed). `then` runs once the catalog is read.
    private func engineChanged(_ id: String, then: (@MainActor () -> Void)? = nil) {
        engines.load(engine: engine) { [weak self] in
            then?()
            guard let self else { return }
            Task { await self.engineUpdates.engineChanged(id, engine: self.engine) }
        }
    }

    /// The job running for an engine of Settings › Engines (an install, a check, a removal, or a build that installs it first).
    func engineJob(_ id: String) -> Job? {
        guard let job, job.isRunning, job.engineID == id else { return nil }
        return job
    }

    /// Why the last work on an engine failed (`id`; nil: the download of AetherNX itself), for the place whose button started it: the row and
    /// the setup's step went back to Install and Download without a word, and only Activity, which the setup covers, said why.
    func engineFailure(_ id: String?) -> String? {
        guard let job else { return nil }
        return Self.engineFailure(of: job, engine: id).map { Redaction.redact($0) }
    }

    static func engineFailure(of job: Job, engine id: String?) -> String? {
        guard job.state == .failed, job.gameID == nil, job.engineID == id, id != nil || job.kind == .aethernx else { return nil }
        return job.failureMessage
    }

    func setEngine(_ url: URL) {
        guard Engine.isEngine(url) else {
            errorMessage = String(localized: "“\(url.lastPathComponent)” is not an AetherNX folder: it has no aethernx command and build scripts.")
            return
        }
        engine = url
        UserDefaults.standard.set(url.path, forKey: Pref.enginePath)
        readEngineVersion()
        engines.load(engine: engine)
        rescan()
    }

    func chooseEngineFolder() {
        let panel = StudioPanel.open(message: String(localized: "Choose the AetherNX folder (the one with the aethernx command)."))
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = String(localized: "Use Folder")
        StudioPanel.present(panel) { [weak self] urls in if let url = urls.first { self?.setEngine(url) } }
    }

    /// Downloads AetherNX into a hidden folder beside ~/AetherNX, checks it (Engine.downloadCheck) and only then moves it into place: a download that is
    /// stopped, cut off or incomplete never becomes the AetherNX folder, and what it left is removed.
    func downloadEngine() {
        guard !isJobBusy else { return }
        let fm = FileManager.default
        let destination = Engine.defaultCloneLocation
        if Engine.isEngine(destination) { setEngine(destination); return }
        if fm.fileExists(atPath: destination.path) {
            errorMessage = String(localized: "\(destination.path) already exists. Move it away or choose it as the AetherNX folder.")
            return
        }
        let parent = destination.deletingLastPathComponent()
        // What an earlier download that never ended left (Studio quit during it): only folders of this name, which nothing but this function makes
        for name in (try? fm.contentsOfDirectory(atPath: parent.path)) ?? [] where name.hasPrefix(Engine.downloadPrefix) {
            try? fm.removeItem(at: parent.appending(path: name))
        }
        let partial = parent.appending(path: Engine.downloadPrefix + UUID().uuidString.prefix(8))
        startJob(Job(title: String(localized: "Downloading AetherNX"), gameID: nil, target: nil),
                 executable: URL(filePath: "/usr/bin/git"),
                 arguments: ["clone", "--depth", "1", Links.engineGit, partial.path],
                 directory: fm.homeDirectoryForCurrentUser, environment: Self.gitEnvironment) { [weak self] ok in
            guard let self, ok else { try? FileManager.default.removeItem(at: partial); return }
            // The second check, a job of its own so that its failure shows in the progress card like the download's
            startJob(Job(title: String(localized: "Checking the download of AetherNX"), gameID: nil, target: nil),
                     executable: URL(filePath: "/bin/zsh"), arguments: ["-c", Engine.downloadCheck(partial, into: destination)], directory: partial) { [weak self] ok in
                try? FileManager.default.removeItem(at: partial)   // moved away when it passed
                if ok { self?.setEngine(destination) }
            }
        }
    }

    /// Brings the engine folder to its remote's newest version (a fast-forward pull); `then` runs once it ended, with whether it did.
    func updateEngine(then: (@MainActor (Bool) -> Void)? = nil) {
        guard let engine, canStartJob else { return }
        let job = Job(title: String(localized: "Updating the engine"), gameID: nil, target: nil)
        engineUpdateJobID = job.id
        startJob(job, executable: URL(filePath: "/usr/bin/git"), arguments: ["pull", "--ff-only"], directory: engine,
                 environment: Self.gitEnvironment) { [weak self] ok in
            self?.readEngineVersion()
            if let then { then(ok) } else { self?.checkForUpdates(userInitiated: true) }
        }
    }

    /// git with no prompt (no terminal, no askpass) and a transfer that stops when it stalls, as the update check runs it.
    static let gitEnvironment = ["GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": "/usr/bin/false", "SSH_ASKPASS": "/usr/bin/false",
                                 "GIT_HTTP_LOW_SPEED_LIMIT": "1000", "GIT_HTTP_LOW_SPEED_TIME": "60"]

    // MARK: Updates

    private var engineUpdateJobID: UUID?
    /// The engine's update is under way (the Updates page shows it as its own progress).
    var isUpdatingEngine: Bool { job.map { $0.id == engineUpdateJobID && $0.isRunning } ?? false }

    /// Update: everything there is to install, in one go. The engine first (a job, a few seconds), then the app, whose install ends by
    /// opening the new version. A copy of the app built on this Mac opens the release page for the app instead.
    func installUpdates() {
        let updates = updates
        guard updates.hasUpdates, UpdateCenter.canUpdateNow(isInstalling: updates.isInstalling, isChecking: updates.isChecking,
                                                             isUpdatingEngine: isUpdatingEngine, isJobBusy: holdsUpdates) else { return }
        let app = updates.appRelease != nil
        if updates.engineUpdateReady, canStartJob {
            updateEngine { [weak self] ok in
                guard let self else { return }
                if ok && app { self.updates.installApp() } else { self.checkForUpdates(userInitiated: true) }
            }
        } else if app {
            updates.installApp()
        }
    }

    /// Checks the app and the engine. At launch the window shows what turned up, once per new finding;
    /// asked for, it always shows.
    func checkForUpdates(userInitiated: Bool) {
        updates.check(engine: engine) {}   // the launch banner (UpdateNotice) and Settings › Updates show what it found
    }

    /// The window was closed: what it showed does not open it again at the next launch.
    func dismissUpdateNotice() {
        UserDefaults.standard.set(updates.findings, forKey: Pref.seenUpdates)
    }

    private func readEngineVersion() {
        guard let engine, let text = try? String(contentsOf: engine.appending(path: "VERSION"), encoding: .utf8) else {
            engineVersion = nil
            return
        }
        engineVersion = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Library

    func rescan() {
        keys = KeysStatus.current()
        guard !isScanning else {
            rescanPending = true
            return
        }
        guard let engine, !libraryFolders.isEmpty else {
            games = []
            scanErrors = []
            scanFailure = nil
            hasScanned = true
            return
        }
        isScanning = true
        let toPlay = playAfterScan   // this scan is the one that finds the app; a scan that fails opens nothing later
        playAfterScan = nil
        let folders = libraryFolders
        Task {
            let result = await CommandRunner.capture(executable: engine.appending(path: "aethernx"), arguments: ["scan", "--json"] + folders, directory: engine,
                                                     environment: toolEnvironment, timeout: Self.scanTimeout)
            // Decoded off the main thread: a large library's scan is megabytes of JSON. The scan is over only once its games are here: what waits for
            // the library (a link that started the app, the empty page) must not see it read and empty
            let data = result.stdout
            let decoded = result.status == 0
                ? await Task.detached(priority: .userInitiated) { Result { try JSONDecoder.snakeCase.decode(ScanResult.self, from: data) } }.value : nil
            isScanning = false
            if rescanPending {
                rescanPending = false
                playAfterScan = playAfterScan ?? toPlay
                rescan()
                return
            }
            switch decoded {
            case nil:
                scanFailure = ToolText.error(stderr: result.stderr)
                    ?? String(localized: "The library scan stopped with exit code \(result.status).")
            case .failure(let error):
                scanFailure = String(localized: "Could not read the scan result: \(error.localizedDescription)")
            case .success(let scan):
                games = scan.games
                scanErrors = scan.errors
                scanFailure = nil
                removalPlans = [:]   // measured again when shown (Details → Storage and Removal)
                planGeneration += 1
                playLog.setKnownApps(PlayLog.apps(of: games))
                applyCloudSavesFolder()   // a game built since the last scan takes the library's cloud folder
                if let id = selectedGameID, !games.contains(where: { $0.id == id }) { selectedGameID = nil }   // the game went away
            }
            hasScanned = true
            if case .success = decoded, let toPlay, let game = games.first(where: { $0.id == toPlay }) { playReady?(game) }
            finishLibraryImport()
        }
    }

    /// A scan reads every package's header: minutes on a slow network share, never for good.
    static let scanTimeout: TimeInterval = 900

    func addLibraryFolder(_ url: URL) {
        addLibraryFolders([url], selectsGames: false)
    }

    private func addLibraryFolders(_ urls: [URL], selectsGames: Bool) {
        let paths = urls.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
        var known = Set(libraryFolders.map { URL(filePath: $0).resolvingSymlinksInPath().path })
        libraryFolders += paths.filter { known.insert($0).inserted }
        if selectsGames { importedFolders.formUnion(paths) }
        rescan()
    }

    private func finishLibraryImport() {
        guard !importedFolders.isEmpty else { return }
        let folders = importedFolders
        importedFolders.removeAll()
        func isInImport(_ path: String) -> Bool {
            let url = URL(filePath: path)
            return folders.contains(url.path) || folders.contains(url.deletingLastPathComponent().path)
        }
        if let scanFailure {
            if !games.isEmpty { errorMessage = scanFailure }
            return
        }
        let imported = games.filter { isInImport($0.folder) }
        if imported.count == 1 { selectedGameID = imported[0].id }
        if imported.isEmpty && !games.isEmpty {
            errorMessage = scanErrors.first(where: { isInImport($0.folder) })?.message
                ?? String(localized: "No supported game files were found in the selected folders.")
        }
    }

    func removeLibraryFolder(_ path: String) {
        libraryFolders.removeAll { $0 == path }
        importedFolders.remove(URL(filePath: path).resolvingSymlinksInPath().path)
        rescan()
    }

    /// Back Up Now: a copy of the game's save in its backups (SaveBackups).
    func backUpSave(_ game: Game) {
        guard let dir = game.saveDir, !isOpen(game) else { return }
        do {
            let path = try SaveBackups.backUp(saveDir: dir)
            log(String(localized: "The save of \(game.name) is backed up: \((path as NSString).lastPathComponent)."), kind: .info)
        } catch {
            errorMessage = String(localized: "The save of \(game.name) could not be backed up: \(error.localizedDescription)")
        }
        savesRevision += 1
    }

    /// Restore: after a confirmation, the backup becomes the game's save, and the save it replaces goes to the backups.
    func confirmRestore(_ backup: SaveBackups.Backup, of game: Game) {
        guard let dir = game.saveDir else { return }
        let when = SaveBackups.Backup.backupLabel(backup)
        confirmation = Confirmation(
            title: String(localized: "Restore this save of \(game.name)?"),
            message: String(localized: "The save from \(when) takes the place of the one on this Mac, which is kept in the backups (set aside by a restore). With cloud saves on, the game sends it to iCloud Drive at its next start."),
            actionTitle: String(localized: "Restore"), isDestructive: true) { [weak self] in
            guard let self else { return }
            guard !self.isOpen(game) else {
                self.errorMessage = String(localized: "Quit \(game.name), then restore its save.")
                return
            }
            do {
                try SaveBackups.restore(backup, saveDir: dir)
                self.log(String(localized: "The save of \(game.name) is now the one from \(when)."), kind: .info)
            } catch {
                self.errorMessage = String(localized: "The save of \(game.name) could not be restored: \(error.localizedDescription)")
            }
            self.savesRevision += 1
        }
    }

    /// Settings › Library: a folder for builds and Mac apps, on another disk. Nothing changes when the panel is cancelled.
    func chooseBuildsFolder() {
        let panel = StudioPanel.open(message: String(localized: "Choose a folder for builds and Mac apps, on another disk."),
                                     detail: String(localized: "On an external drive or a network share, they take no room on this Mac. Each game gets a folder of its own in it."))
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Use Folder")
        StudioPanel.present(panel) { [weak self] urls in if let url = urls.first { self?.buildsFolder = url.standardizedFileURL.path } }
    }

    /// `aethernx move-build`: the game's build folder and the Mac apps beside it go to the builds folder, or back beside the game when none is set.
    func moveBuild(_ game: Game) {
        guard canStartJob, removingGameID != game.id, let engine, let target = game.workMovesTo else { return }
        if isOpen(game) {
            errorMessage = String(localized: "\(game.name) is open: quit it, then move its build.")
            return
        }
        let here = URL(filePath: target).deletingLastPathComponent().standardizedFileURL == URL(filePath: game.folder).standardizedFileURL   // back beside the game
        let volume = Storage.volume(of: target)
        startJob(Job(title: volume.isThisMac ? String(localized: "Moving the build of \(game.name) to this Mac") : String(localized: "Moving the build of \(game.name) to \(volume.name)"),
                     gameID: game.id, target: nil),
                 executable: engine.appending(path: "aethernx"), arguments: ["move-build", game.folder, "--progress", "json"] + (here ? ["--here"] : []),
                 directory: engine) { [weak self] _ in self?.rescan() }
    }

    func chooseLibraryFolder(selectsGames: Bool = false) {
        // A short message (the panel sizes itself to it); the rest in the note under the file list (StudioPanel)
        let panel = StudioPanel.open(message: String(localized: "Choose games to add: folders or packages."),
                                     detail: String(localized: "A game folder, a library of game folders or the game's files: Switch games as .nsp, .xci, .nsz or .xcz packages, Switch 2 games as a .nup, or a dump of the game's files.")
                                        + "\n" + String(localized: "When a game's base, updates and DLC are in different places, AetherNX shows how it puts them in one folder per game, and moves nothing before you say so."))
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.folder] + Self.packageTypes
        panel.allowsMultipleSelection = true
        panel.directoryURL = libraryFolders.last.map { URL(filePath: $0).deletingLastPathComponent() }
        panel.prompt = String(localized: "Add")
        StudioPanel.present(panel) { [weak self] urls in if !urls.isEmpty { self?.addGameLocations(urls, selectsGames: selectsGames) } }
    }

    static let packageTypes = ["nsp", "xci", "nsz", "xcz", "nup"].compactMap { UTType(filenameExtension: $0) }

    /// What the person chose to add: folders, and packages from anywhere. When the parts of a game are apart (an update or a DLC in a folder beside its game's,
    /// the packages of several games loose in one folder, a package outside the library), `./aethernx gather --dry-run` says how they come together, one
    /// folder per game, and the gather sheet asks before anything moves; otherwise the folders join the library as they are. `into` is the library folder
    /// they gather in: by default the one folder chosen, else the first library folder, else ~/Games.
    func addGameLocations(_ urls: [URL], into: URL? = nil, selectsGames: Bool) {
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        guard let engine, !urls.isEmpty else {
            // With no engine yet, folders join the library (they are read once it is in place); packages need the engine's plan first
            if folders.count != urls.count {
                errorMessage = String(localized: "Game packages need the engine first: add them again once it is in place.")
            }
            addLibraryFolders(folders, selectsGames: selectsGames)
            return
        }
        let library = into ?? (urls.count == 1 && folders.count == 1 ? folders[0]
            : libraryFolders.first.map { URL(filePath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Games"))
        Task {
            let result = await CommandRunner.capture(executable: engine.appending(path: "aethernx"), arguments: ["gather", "--dry-run", "--json", "--into", library.path] + urls.map(\.path),
                                                     directory: engine, environment: toolEnvironment)
            guard result.status == 0, let plan = try? JSONDecoder.snakeCase.decode(GatherPlan.self, from: result.stdout) else {
                let detail = ToolText.error(stderr: result.stderr)
                errorMessage = String(localized: "AetherNX could not plan where these files go, so nothing was added: \(detail ?? String(localized: "Exit code \(result.status)"))")
                return
            }
            if plan.hasWork {
                gatherRequest = GatherRequest(plan: plan, paths: urls.map(\.path), selectsGames: selectsGames)
            } else {
                addLibraryFolders(folders, selectsGames: selectsGames)   // every package in its game's folder already: a package chosen is in the library
            }
        }
    }

    /// The gather sheet's OK: `./aethernx gather` as a job, its progress in the card; then its library folder joins the library, also after a stop (what moved is
    /// in its game's folder by then).
    func gather(_ request: GatherRequest, copy: Bool) {
        guard let engine else { return }
        guard !isJobBusy else {
            errorMessage = String(localized: "A job is running: add the games again when it has ended.")
            gatherRequest = nil
            return
        }
        gatherRequest = nil
        let library = URL(filePath: request.plan.library)
        // The run plans again (the tool has no plan file); the files may have changed since the preview, so the plan is made once more
        // and the gather starts only if it is the one the person accepted
        Task {
            let check = await CommandRunner.capture(executable: engine.appending(path: "aethernx"),
                                                    arguments: ["gather", "--dry-run", "--json", "--into", library.path] + request.paths,
                                                    directory: engine, environment: toolEnvironment, timeout: 300)
            guard check.status == 0, let now = try? JSONDecoder.snakeCase.decode(GatherPlan.self, from: check.stdout) else {
                errorMessage = String(localized: "The files changed or could not be read again, so nothing was moved. Add them again.")
                return
            }
            guard now == request.plan else {
                errorMessage = String(localized: "The files changed since the plan was shown. Here is the new plan: nothing has moved yet.")
                gatherRequest = GatherRequest(plan: now, paths: request.paths, selectsGames: request.selectsGames)
                return
            }
            runGather(request, copy: copy, library: library, engine: engine)
        }
    }

    private func runGather(_ request: GatherRequest, copy: Bool, library: URL, engine: URL) {
        guard !isJobBusy else {   // a job started while the plan was checked again: nothing moved, and the plan waits for it
            errorMessage = String(localized: "A job started while the files were checked again, so nothing moved yet. Add the games again when it has ended.")
            return
        }
        startJob(Job(title: String(localized: "Gathering game files"), gameID: nil, target: nil), executable: engine.appending(path: "aethernx"),
                 arguments: ["gather", "--into", library.path, "--progress", "json"] + (copy ? ["--copy"] : []) + request.paths, directory: engine) { [weak self] _ in
            guard let self, FileManager.default.fileExists(atPath: library.path) else { return }
            addLibraryFolders([library], selectsGames: request.selectsGames)
        }
    }

    // MARK: Jobs

    /// The engine a build installs before it starts, when this Mac does not have it: the recommended one (`engine` is `auto`), or the one
    /// chosen for the game. Nil when the build's engine is there (or built in).
    struct EngineInstallPlan: Equatable {
        var engine: String
        var name: String
        var download: EngineRecord.Download?
        /// From this size up the build asks before it downloads; below it, it says so in one line.
        var isLarge: Bool { (download?.size ?? 0) >= EngineWords.largeDownload }
    }

    func engineInstallPlan(for game: Game, target: BuildTarget, engine engineID: String?) -> EngineInstallPlan? {
        guard let engineID, engineID != EngineRecord.builtIn else { return nil }
        if engineID == EngineResolver.followRecommendation {
            guard let recommendation = game.capabilities?.recommendation(for: target == .mac ? .mac : .iPhone), recommendation.engine != EngineRecord.builtIn,
                  !recommendation.installed, engines.record(recommendation.engine)?.isUsable != true else { return nil }
            return EngineInstallPlan(engine: recommendation.engine, name: engines.shortName(recommendation.engine, fallback: recommendation.name),
                                     download: engines.record(recommendation.engine)?.download)
        }
        guard let record = engines.record(engineID), !record.isUsable, record.isDownloadable else { return nil }
        return EngineInstallPlan(engine: engineID, name: EngineWords.shortName(record.name), download: record.download)
    }

    /// `udid` names the device an install goes to, in place of the one of Settings › iPhone & iPad (an install a companion asked for).
    /// `engine`: nil for the built-in engine; `auto` for the engine the scan recommends for the game's version (`aethernx build --engine auto`,
    /// which installs it first when it is missing); else another engine (`--engine <id>`, docs/engines.md), installed first when it is not.
    /// `afterInstall`: the engine was just installed for this build; it is not installed again.
    /// `confirmed`: its question was answered yes already (a queued build that asked while a job ran).
    /// `options`: what Prepare's sheet chose; nil: the choices kept for the game, else Settings'.
    func build(_ game: Game, target: BuildTarget, onDevice udid: String? = nil, engine engineID: String? = nil, afterInstall: Bool = false, confirmed: Bool = false,
               options: BuildOptions? = nil) {
        guard let engine, game.isBuildable, removingGameID != game.id else { return }
        if let engineID, engineID != EngineResolver.followRecommendation, target != .mac, let record = engines.record(engineID), !record.isBuiltIn {
            if target == .device, !record.installsOnDevices {
                errorMessage = String(localized: "\(record.name) makes no app that AetherNX can install on an iPhone or iPad: choose Automatic or AetherNX for this game.")
                return
            }
            if !record.makesIPAs {
                errorMessage = String(localized: "\(record.name) makes Mac apps only.")
                return
            }
        }
        // The built-in engine makes Switch 2 games for the Mac only; another engine may make their iPhone and iPad app
        guard target == .mac || !game.isSwitch2 || (engineID.map { $0 != EngineRecord.builtIn } ?? false) else {
            errorMessage = String(localized: "\(game.name) is a Switch 2 game: it builds and plays on the Mac only.")
            return
        }
        if target == .device && pendingDeviceBuild == game.id { return }
        if job?.isRunning == true || pendingDeviceBuild != nil {
            let build = QueuedBuild(gameID: game.id, gameName: game.name, target: target, device: udid, engine: engineID, confirmed: confirmed, options: options)
            // Asked again with other choices: the build keeps its place in the queue and takes the new ones
            if let index = buildQueue.firstIndex(where: { $0.gameID == game.id && $0.target == target && $0.device == udid }) {
                buildQueue[index] = build
            } else {
                buildQueue.append(build)
            }
            log(String(localized: "Queued: \(game.name), \(String(localized: target.queueTitle)). It starts when the running job ends."), kind: .info)
            return
        }
        if target == .device, !devices.hasLoaded {   // the devices are read when first needed: an install started before Settings was ever opened
            pendingDeviceBuild = game.id
            devices.refresh(engine: engine) { [weak self] in
                guard let self else { return }
                pendingDeviceBuild = nil
                if let current = games.first(where: { $0.id == game.id }) { build(current, target: target, onDevice: udid, engine: engineID, confirmed: confirmed, options: options) }
                startNextQueued()
            }
            return
        }
        if !game.workReachable, let work = game.workDir {
            errorMessage = String(localized: "The build of \(game.name) is on \(Storage.volume(of: work).name), which is not connected. Connect it, then build again.")
            return
        }
        keys = KeysStatus.current()
        guard keys.isUsable || !game.requiresKeys else {
            fail(String(localized: "Choose your prod.keys in Settings › Library before building."), settings: .library)
            return
        }
        // The build stops at once without room for the game's image; say so here, with what can be done about it
        if !game.isExtracted, let space = Storage.space(at: game.workDir ?? game.folder), space.free < game.firstBuildSpace {
            let need = game.firstBuildSpace.fileSize, free = space.free.fileSize
            if space.withPurgeable >= game.firstBuildSpace {
                confirmation = Confirmation(
                    title: String(localized: "Free the space held by Time Machine snapshots?"),
                    message: String(localized: "The first build of \(game.name) needs about \(need) free, and the disk has \(free). macOS keeps \(space.purgeable.fileSize) more in local Time Machine snapshots of files deleted in the last 24 hours. Removing those snapshots frees it now; backups on other disks stay."),
                    actionTitle: String(localized: "Remove Snapshots and Build"), isDestructive: true) { [weak self] in
                    self?.holdsQueue = true   // the next queued build waits for this one, which the person chose to start
                    Task {
                        guard let self else { return }
                        defer {
                            self.holdsQueue = false
                            self.startNextQueued()
                        }
                        self.log(String(localized: "Removing local Time Machine snapshots…"), kind: .info)
                        let ok = await Storage.thinLocalSnapshots()
                        let after = Storage.space(at: game.workDir ?? game.folder)?.free ?? 0
                        self.log(String(localized: "\(after.fileSize) free now."), kind: ok ? .info : .error)
                        if after >= game.firstBuildSpace { self.startConfirmed(game, target: target, onDevice: udid, engine: engineID, options: options) } else {
                            self.errorMessage = String(localized: "There is still not enough room: \(after.fileSize) free of about \(need) needed.")
                        }
                    }
                }
            } else {
                errorMessage = String(localized: "The first build of \(game.name) needs about \(need) free on its disk, and there is \(free). Free some space, for example in Storage and Removal of a game you no longer play, or move the game to a disk with more room.")
            }
            return
        }
        // A large engine download is asked about first; a smaller one is said in one line when the job starts
        if !afterInstall, !confirmed, let plan = engineInstallPlan(for: game, target: target, engine: engineID), plan.isLarge, let download = plan.download, let size = download.size {
            confirmation = Confirmation(
                title: String(localized: "Download \(plan.name) first?"),
                message: String(localized: "Building \(game.name) with \(plan.name) first downloads about \(EngineWords.size(size)) from \(EngineWords.repository(download)). AetherNX checks it before installing it, then builds the game."),
                actionTitle: String(localized: "Download and Build")) { [weak self] in
                self?.startConfirmed(game, target: target, onDevice: udid, engine: engineID, options: options)
            }
            return
        }
        startBuild(game, target: target, onDevice: udid, engine: engineID, afterInstall: afterInstall, options: options)
    }

    private func startBuild(_ game: Game, target: BuildTarget, onDevice udid: String? = nil, engine engineID: String? = nil, afterInstall: Bool = false,
                            options chosen: BuildOptions? = nil) {
        guard canStartJob, let engine else { return }
        let options = chosen ?? BuildOptions.of(game)
        let defaults = UserDefaults.standard
        var install: InstallOptions?
        var deviceName = ""
        var environment: [String: String] = [:]
        if target == .device {
            // A device named by the caller is that one or none: an install asked for one device never lands on another
            guard let device = udid == nil ? devices.selectedDevice : devices.devices.first(where: { $0.udid == udid }) else {
                fail(devices.error ?? String(localized: "Choose the iPhone or iPad to install on in Settings › iPhone & iPad. Connect it with a cable, unlock it and choose Trust if it is not listed."), settings: .devices)
                return
            }
            guard device.isReachable else {
                errorMessage = String(localized: "\(device.name) is not connected now: connect it with a cable, or unlock it on the same network, then install again.")
                devices.refresh(engine: engine)
                return
            }
            guard let team = devices.selectedTeam else {
                fail(devices.teams.isEmpty
                     ? String(localized: "No Apple team to sign with: sign in with your Apple ID in Xcode › Settings › Apple Accounts, or type your team ID in Settings › iPhone & iPad.")
                     : String(localized: "Choose the team that signs the app in Settings › iPhone & iPad."), settings: .devices)
                return
            }
            install = InstallOptions(device: device.udid, team: team,
                                     files: defaults.string(forKey: Pref.installFiles) ?? (defaults.bool(forKey: Pref.installSeparateFiles) ? "separate" : "auto"),
                                     place: defaults.string(forKey: Pref.installPlace) ?? "auto",
                                     launch: defaults.bool(forKey: Pref.installLaunch), iCloudContainer: defaults.string(forKey: Pref.iCloudContainer) ?? "")
            deviceName = device.name
            environment = Self.signingEnvironment(keyPath: defaults.string(forKey: Pref.ascKeyPath) ?? "", keyID: defaults.string(forKey: Pref.ascKeyID) ?? "",
                                                  issuer: defaults.string(forKey: Pref.ascIssuer) ?? "")
        }
        let plan = afterInstall ? nil : engineInstallPlan(for: game, target: target, engine: engineID)
        // An engine chosen for the game and not on this Mac: its install, then the build (`--engine auto` does both in one run)
        if let plan, engineID != EngineResolver.followRecommendation {
            installEngine(plan.engine, for: game, target: target) { [weak self] ok in
                guard ok, let self, let current = self.games.first(where: { $0.id == game.id }) else { return }
                self.build(current, target: target, onDevice: udid, engine: engineID, afterInstall: true, options: options)
            }
            return
        }
        // The code patches of the mods that are on go into the app (CodePatches): the built-in engine bakes them in, another one has no such option.
        // One that is in iCloud Drive only is brought here first, off the main thread
        var code = GameExtras.CodeMods()
        if engineID == nil || engineID == EngineRecord.builtIn {
            guard !GameExtras.codeModsAreInCloud(for: game) else {
                fetchCodeMods(game) { [weak self] in self?.startConfirmed(game, target: target, onDevice: udid, engine: engineID, options: options) }
                return
            }
            code = GameExtras.codeMods(for: game)
        }
        guard let args = Self.buildArguments(folder: game.folder, target: target, keys: game.requiresKeys && keys.isUsable ? keys.path : nil,
                                             keepExtracted: options.keepExtracted, language: options.language,
                                             pipelineArchive: options.pipelineArchive, showFPS: options.showFPS,
                                             macSigningIdentity: defaults.string(forKey: Pref.macSigningIdentity), extra: defaults.string(forKey: Pref.extraArguments) ?? "",
                                             install: install, engine: engineID, codePatches: code.folders) else {
            fail(String(localized: "The extra build options in Settings › Building have a quote that is not closed."), settings: .building)
            return
        }
        let job = Job(title: target == .device ? String(localized: "Installing on \(deviceName)") : target.jobTitle, gameID: game.id, target: target)
        job.retry = { [weak self] in self?.build(game, target: target, onDevice: udid, engine: engineID, options: options) }
        if let plan {   // the recommended engine, installed first in the same run: its stages, then the build's
            job.engineID = plan.engine
            job.phaseCount = 2
            job.notice = EngineWords.installFirst(name: plan.name, download: plan.download)
            log(job.notice ?? "", kind: .info)
        }
        if defaults.bool(forKey: Pref.notifyBuilds) { Notifier.requestPermission() }
        let builder = engineID == EngineResolver.followRecommendation ? game.capabilities?.recommendation(for: target == .mac ? .mac : .iPhone)?.engine : engineID
        let began = ProcessInfo.processInfo.systemUptime   // stands still while the Mac sleeps
        startJob(job, executable: engine.appending(path: "aethernx"), arguments: args, directory: engine, environment: environment) { [weak self] ok in
            guard let self else { return }
            if ok, job.phaseCount == 1 {   // a build that downloaded its engine first says nothing of the next one
                BuildTimes.add(BuildTime(game: PlayLog.key(for: game), target: target.rawValue, engine: builder == EngineRecord.builtIn ? nil : builder,
                                         first: !game.isExtracted, input: game.buildInput, seconds: ProcessInfo.processInfo.systemUptime - began, date: .now))
            }
            if ok, target == .mac, let domain = CloudSaves.domain(for: game) {
                GameExtras.set(code.hashes.isEmpty ? nil : code.hashes.sorted(), for: GameExtras.offeredKey, domain: domain)
            }
            if ok, target == .mac { self.log(String(localized: "\(game.name) is ready: press Play."), kind: .info) }
            if ok, target == .mac, options.playWhenReady { self.playAfterScan = game.id }   // the scan after this job finds the new app
            if ok, target == .device {
                self.log(String(localized: "\(game.name) is on \(deviceName)."), kind: .info)
                self.companion.installed(game.titleId)
            }
            if defaults.bool(forKey: Pref.notifyBuilds) && !NSApp.isActive {
                let ready = target == .device ? String(localized: "\(game.name) is on \(deviceName)") : String(localized: "\(game.name) is ready")
                Notifier.post(title: ok ? ready : String(localized: "The build of \(game.name) stopped"),
                              body: ok ? (target == .mac ? String(localized: "Open AetherNX and press Play.") : job.title) : (job.failureMessage ?? ""))
            }
        }
    }

    /// Reads the mods' list and code patches that are in the cloud only, then starts the build; the queue waits for it. When they do not come, the
    /// build does not start without them: it would make an app that lacks what the person turned on.
    private func fetchCodeMods(_ game: Game, then start: @escaping @MainActor () -> Void) {
        holdsQueue = true
        log(String(localized: "Downloading the mods of \(game.name) from the cloud…"), kind: .info)
        Task {
            await GameExtras.run(within: .seconds(60)) { _ = GameExtras.codeMods(for: game) }
            holdsQueue = false
            if GameExtras.codeModsAreInCloud(for: game) {
                errorMessage = String(localized: "The mods of \(game.name) are still in the cloud and did not download. Check the connection and prepare the game again, or turn those mods off.")
            } else { start() }
            startNextQueued()
        }
    }

    /// A zip for a bug report: the game's logs, versions and settings, and never any game data (scripts/bug_report.py). It is shown in Finder.
    func makeBugReport(_ game: Game) {
        guard canStartJob, let engine, game.isBuildable else { return }
        let stamp = Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        let out = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Desktop/AetherNX-report-\(game.titleId ?? "game")-\(stamp).zip").path
        startJob(Job(title: String(localized: "Making a bug report"), gameID: game.id, target: nil),
                 executable: engine.appending(path: "aethernx"), arguments: ["report", game.folder, "--out", out], directory: engine) { ok in
            if ok { Finder.reveal(out) }
        }
    }

    // MARK: Cloud saves

    /// The library's cloud folder reaches every built game that has no choice of its own (CloudSaves.applyLibraryFolder).
    func applyCloudSavesFolder() {
        guard !Library.isReadOnly else { return }
        let defaults = UserDefaults.standard
        // Off until the person chooses (Settings › Saves, Mods & Cheats): nothing is written to iCloud Drive or a game's settings before that
        // Without the trailing slash an open panel gives a folder: with it, iCloud Drive › AetherNX chosen there was not known for what it is
        var folder = CloudSaves.plain(defaults.string(forKey: Pref.cloudSavesFolder) ?? "")
        // The library's folder before the one layout was the one before the layout (CloudFolders.legacyDrive): moved to AetherNX's root, once iCloud Drive is there
        if folder == CloudSaves.driveFolder(), !CloudSaves.preferredICloud().isEmpty {
            folder = CloudSaves.preferredICloud()
            defaults.set(folder, forKey: Pref.cloudSavesFolder)
        }
        let settings = CloudPlanInput(folder: folder, automatic: CloudSaves.preferredICloud(),
                                      googleBase: defaults.string(forKey: Pref.cloudSavesGoogleDrive) ?? "",
                                      fallbackOn: defaults.bool(forKey: Pref.cloudSavesFallback))
        let built = games.filter { $0.macApp != nil }
        // The library's cloud roots, made here: prepareRoot gives the folder its Finder icon through NSWorkspace, a main-thread API
        let google = CloudSaves.googleFolder(base: settings.googleBase)
        if [CloudSaves.automaticFolder(), CloudSaves.aetherFolder(), google].filter({ !$0.isEmpty }).contains(folder) {
            let fallback = settings.fallbackOn ? (folder == google ? settings.automatic : google) : ""
            if CloudFolders.accessible(URL(fileURLWithPath: folder)) { CloudSaves.prepareRoot(folder) }
            if !fallback.isEmpty, fallback != folder, CloudFolders.accessible(URL(fileURLWithPath: fallback)) { CloudSaves.prepareRoot(fallback) }
        }
        cloudApplyGeneration &+= 1
        let generation = cloudApplyGeneration
        // The folders are read, made and (for a legacy layout) moved off the main thread: iCloud Drive can be slow, and a folder that is
        // only in the cloud is downloaded when it is read. One plan at a time, and only the newest: two at once could give one game two folders,
        // and one of an older choice that ended last wrote its routes over the newer one's
        let earlier = cloudPlan
        let plan = Task { () -> [String: String]? in
            _ = await earlier?.value
            guard generation == cloudApplyGeneration else { return nil }
            return await Task.detached(priority: .utility) { Self.planCloudFolders(built, settings) }.value
        }
        cloudPlan = plan
        Task {
            guard let targets = await plan.value, generation == cloudApplyGeneration else { return }   // a newer apply (another scan, another choice) owns the result
            defer { publishManifests() }   // after the folders changed: each game folder of iCloud Drive › AetherNX says what the game is (docs/companion.md)
            guard !targets.isEmpty else { return }
            let changed = CloudSaves.applyLibraryFolders(targets)
            await refreshExtras(of: games.filter { $0.macApp != nil }, within: .seconds(120))
            if changed > 0 {
                log(folder.isEmpty ? String(localized: "Cloud saves: off for \(changed) games that followed the library's setting.")
                                   : String(localized: "Cloud saves: \(changed) games now sync through \(CloudSaves.displayName(folder))."), kind: .info)
            }
        }
    }

    @ObservationIgnored private var cloudApplyGeneration = 0
    @ObservationIgnored private var cloudPlan: Task<[String: String]?, Never>?

    struct CloudPlanInput: Sendable {
        var folder: String
        var automatic: String
        var googleBase: String
        var fallbackOn: Bool
        /// Whether the app of a preferences domain runs, asked as each game's turn comes: a plan can wait minutes for iCloud Drive, and a game
        /// started meanwhile had its save's folder moved while it played.
        var isRunning: @Sendable (String) -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    }

    /// Each built game's cloud folder under the library's choice, made where needed; the games' own routes are written here (CFPreferences is
    /// safe off the main thread). Nothing is made under a cloud service that is not there (D-C2): a stand-in folder would never sync.
    /// `domain` is the game app's preferences domain (a check passes throwaway ones).
    nonisolated static func planCloudFolders(_ games: [Game], _ input: CloudPlanInput,
                                             domain domainOf: (Game) -> String? = { CloudSaves.domain(for: $0) }) -> [String: String] {
        let folder = CloudSaves.plain(input.folder)
        let google = CloudSaves.googleFolder(base: input.googleBase)
        let managedRoots = [CloudSaves.automaticFolder(), CloudSaves.aetherFolder(), google].filter { !$0.isEmpty }
        let managed = managedRoots.contains(folder)
        let fallback = input.fallbackOn && managed ? (folder == google ? input.automatic : google) : ""
        let rootThere = !folder.isEmpty && CloudFolders.accessible(URL(fileURLWithPath: folder))
        var targets: [String: String] = [:]
        /// The game folders this plan gave out, by the title ID they went to: a second game of one name takes `<name> [<ID>]` (libraryTarget)
        var claimed: [String: String] = [:]
        // By title ID, so which of two games of one name keeps the plain name does not depend on the order of the scan
        for game in games.sorted(by: { ($0.titleId ?? "") < ($1.titleId ?? "") }) {
            guard let domain = domainOf(game), let id = game.titleId, !input.isRunning(domain) else { continue }
            // Its save's folder is not moved while its app is on its way up, and its app waits while the folder is being moved (`play`)
            guard SaveTurns.shared.beginSettling(domain) else { continue }
            defer { SaveTurns.shared.endSettling() }
            // The saves of the layout before, in the folder of this game and in the old the one before the layout (CloudFolders.legacyDrive) (one of the library's own)
            let legacy = CloudFolders.legacyFolders(titleID: id)
            let old = CloudSaves.setting(domain: domain)
            if old == .off { continue }
            if case .folder(let path, inherited: false) = old {
                // A folder chosen for this game stays as chosen (docs/frontends.md, The cloud saves folder). When it is a managed root itself
                // (iCloud Drive › AetherNX, My Drive › AetherNX), an app that finds its own folder there by its marker is routed through that root:
                // its save goes into its own folder of the root, and the choice is not rewritten into that folder
                let chosen = CloudSaves.plain(path)
                if managedRoots.contains(chosen), CloudSaves.supportsManagedFolders(game), CloudFolders.accessible(URL(fileURLWithPath: chosen)) {
                    CloudSaves.routes(domain: domain, primary: chosen, fallback: nil)
                }
                continue
            }
            if managed && CloudSaves.supportsManagedFolders(game) {
                guard rootThere else { continue }
                let root = URL(fileURLWithPath: folder, isDirectory: true)
                // No folder of its own can be made (its names are other games', or the service refused): the game keeps the route it has
                guard let destination = (try? CloudFolders.game(in: root, name: game.name, titleID: id))?.path else { continue }
                let settled = CloudFolders.settleGameFolder(URL(fileURLWithPath: destination, isDirectory: true), titleID: id, extra: legacy)
                CloudSaves.noteSettlement(settled, titleID: id, folder: destination)
                targets[domain] = destination
                CloudSaves.routes(domain: domain, primary: folder, fallback: fallback.isEmpty || fallback == folder ? nil : fallback)
                if CloudFolders.owns(URL(fileURLWithPath: destination), titleID: id) {
                    GameExtras.prepare(folder: destination, game: game)
                }
            } else {
                if managed && folder == google { continue }
                let target = CloudSaves.libraryTarget(folder, gameName: game.name, titleID: id, claimed: claimed)
                if target != folder { claimed[target] = id.uppercased() }
                if !target.isEmpty && rootThere && CloudSaves.makeFolder(target) {
                    // Only a game's own folder takes in the saves of its older places. A folder picked by hand is every game's, also one in a folder
                    // called AetherNX: the first game's saves were moved into it, and it was marked as that game's alone
                    if target != folder {
                        let settled = CloudFolders.settleGameFolder(URL(fileURLWithPath: target, isDirectory: true), titleID: id, extra: legacy)
                        CloudSaves.noteSettlement(settled, titleID: id, folder: target)
                    }
                    GameExtras.prepare(folder: target, game: game)
                }
                CloudSaves.routes(domain: domain, primary: nil, fallback: nil)
                targets[domain] = target
            }
        }
        return targets
    }

    func unpack(_ game: Game) {
        guard canStartJob, let engine, game.kind == .archives else { return }
        // A game's id is its archive when the archive sits straight in a library folder, else the game's folder.
        startJob(Job(title: String(localized: "Unpacking \(game.name)"), gameID: game.id, target: nil),
                 executable: engine.appending(path: "aethernx"), arguments: ["unpack", game.id], directory: engine)
    }

    func chooseArchiveToUnpack() {
        guard canStartJob, let engine else { return }
        let panel = StudioPanel.open(message: String(localized: "Choose an archive with a game's packages."),
                                     detail: String(localized: "It is extracted into a folder next to it."))
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = ["zip", "rar", "7z", "tar", "gz", "tgz", "xz", "zst", "001"].compactMap { UTType(filenameExtension: $0) }
        panel.prompt = String(localized: "Unpack")
        StudioPanel.present(panel) { [weak self] urls in
            guard let self, let url = urls.first, self.canStartJob else { return }
            let parent = url.deletingLastPathComponent().standardizedFileURL.path
            self.startJob(Job(title: String(localized: "Unpacking \(url.lastPathComponent)"), gameID: nil, target: nil),
                          executable: engine.appending(path: "aethernx"), arguments: ["unpack", url.path], directory: engine) { [weak self] ok in
                guard let self, ok, !self.libraryFolders.contains(parent) else { return }
                self.addLibraryFolder(URL(filePath: parent))
            }
        }
    }

    func generateFunctionTables(_ game: Game) {
        guard canStartJob, let engine else { return }
        startJob(Job(title: String(localized: "Making function tables"), gameID: game.id, target: nil),
                 executable: engine.appending(path: "aethernx"), arguments: ["decomp-init", game.folder], directory: engine)
    }

    func lift(_ game: Game) {
        guard canStartJob, let engine else { return }
        startJob(Job(title: String(localized: "Translating main to C"), gameID: game.id, target: nil),
                 executable: engine.appending(path: "aethernx"), arguments: ["lift", game.folder], directory: engine)
    }

    /// A game to open once the scan has found the app its build just made (BuildOptions.playWhenReady), and what opens it: the window's
    /// presentation, which knows the engine whose app it is.
    @ObservationIgnored private var playAfterScan: Game.ID?
    @ObservationIgnored var playReady: (@MainActor (Game) -> Void)?
    /// The engine an install on an iPhone or iPad builds a game with (`build`'s `engine`): the game's choice or the recommended one, as the
    /// Install button resolves it. The window's presentation, which keeps the choices, sets it; an install a phone asks for uses it.
    @ObservationIgnored var deviceEngine: (@MainActor (Game) -> String?)?

    private func startJob(_ job: Job, executable: URL, arguments: [String], directory: URL?, environment: [String: String] = [:],
                          completion: (@MainActor (Bool) -> Void)? = nil) {
        guard self.job?.isRunning != true else { completion?(false); return }
        self.job = job
        (job.kind, job.usesEngine) = JobKind.of(executable: executable, arguments: arguments, engineID: job.engineID)
        log("$ \(([executable.lastPathComponent] + arguments).map(Self.quoted).joined(separator: " "))", kind: .command)
        let runner = CommandRunner(executable: executable, arguments: arguments, directory: directory, environment: environment.merging(toolEnvironment) { own, _ in own })
        job.runner = runner
        // A job is work the person asked for: App Nap does not slow it down, and the Mac stays awake until it ends unless Settings › Building says no
        let awake = ProcessInfo.processInfo.beginActivity(options: UserDefaults.standard.bool(forKey: Pref.keepsAwake) ? .userInitiated : .userInitiatedAllowingIdleSystemSleep,
                                                          reason: "AetherNX job")
        do {
            try runner.start(onLine: { [weak self, weak job] line, isError in
                guard let self, let job else { return }
                if !isError { self.companion.forward(line, of: job) }   // a paired phone follows the same events (docs/companion.md)
                if let text = job.handle(line: line, isError: isError) { job.keep(text); self.log(text, kind: isError ? .error : .output) }
            }, onExit: { [weak self, weak job] status in
                ProcessInfo.processInfo.endActivity(awake)
                guard let self, let job else { return }
                job.finish(status: status)
                self.companion.jobEnded(job)
                let ok = job.state == .succeeded
                if let gameID = job.gameID {
                    // A failure stays on the game's page until it is dismissed; a success or a stop leaves nothing behind
                    self.outcomes[gameID] = job.state == .failed ? JobOutcome(title: job.title, succeeded: false, message: job.failureMessage ?? "", date: .now) : nil
                    if ok { self.lastSuccess[gameID] = JobOutcome(title: job.title, succeeded: true, message: job.lastMessage, date: .now) }
                }
                if job.state == .failed { self.diagnoses.jobFailed(job) }
                if job.state == .cancelled, !self.buildQueue.isEmpty { self.queuePaused = true }
                defer { Task { @MainActor [weak self] in self?.startNextQueued() } }   // after this job's own completion and its rescan request
                switch job.state {
                case .cancelled: if self.job === job { self.job = nil }
                case .succeeded:
                    // The card says "done" for a few seconds, then the page is as it was before the job
                    Task { @MainActor [weak self, weak job] in
                        try? await Task.sleep(for: .seconds(6))
                        guard let self, let job, self.job === job, !job.isRunning else { return }
                        self.job = nil
                    }
                default: break
                }
                self.log(job.state.summary(for: job.title), kind: ok ? .info : .error)
                if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
                completion?(ok)
                self.rescan()
            })
            companion.jobStarted(job)
        } catch {
            ProcessInfo.processInfo.endActivity(awake)
            job.state = .failed
            job.failureMessage = error.localizedDescription
            log(error.localizedDescription, kind: .error)
            completion?(false)   // a tool that could not start has ended too: what waits for it (the engines' daily look) goes on
        }
    }

    private static func quoted(_ s: String) -> String {
        s.contains(" ") || s.contains("'") ? "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" : s
    }

    func log(_ text: String, kind: LogLine.Kind) {
        nextLineID += 1
        activity.append(LogLine(id: nextLineID, text: text, kind: kind))
        if activity.count > 5000 { activity.removeFirst(activity.count - 5000) }
    }

    func clearActivity() { activity.removeAll() }

    // MARK: Game actions

    /// `app`: the Mac app of the engine chosen for the game (EngineResolver); the first Mac app by default.
    func play(_ game: Game, app chosenApp: String? = nil) {
        guard removingGameID != game.id, let app = chosenApp ?? game.macApp, !startingGameIDs.contains(game.id) else { return }
        // Its app is copied, then the original deleted: a game started meanwhile lost its app while it played
        if let job = jobFor(game), job.isRunning, job.kind == .move {
            errorMessage = String(localized: "The build of \(game.name) is being moved: play it once the move has ended.")
            return
        }
        // A game already open comes to the front as it is; one that starts plays online when online play is on and Nextendo takes it
        // (docs/online.md): what it needs goes into its environment only, which the app passes to the engine it starts.
        guard !playLog.isRunning(game) else { return open(app, environment: nil) }
        startingGameIDs.insert(game.id)
        let domain = CloudSaves.domain(for: game)
        Task {
            if let domain { await SaveTurns.shared.beginStart(domain) }
            await refreshExtras(of: [game], within: .seconds(5))   // the mods on and the cheats folder, as the game's folder holds them now
            var online = await nextendo.onlineStart(for: game)
            // Mods and cheats stay off online; code patches are part of the app and cannot be, so such an app starts offline
            if online.environment != nil, await Task.detached(operation: { !CodePatches.baked(inApp: app).isEmpty }).value {
                online = NextendoAccount.OnlineStart(notice: String(localized: "\(game.name) starts offline: its app has code patches of your mods in it, and Nextendo bans altered play. Turn those mods off and prepare the game again to play online."))
            }
            open(app, environment: online.environment) {
                self.startingGameIDs.remove(game.id)
                if let domain { SaveTurns.shared.endStart(domain) }
            }
            if online.environment != nil { let playLog = playLog; nextendo.follow(game) { playLog.isRunning(game) } }   // the presence loop holds the play log, not the model
            if let notice = online.notice { errorMessage = notice }
        }
    }

    /// Games whose start waits on Nextendo: a second Play does nothing meanwhile.
    private var startingGameIDs: Set<Game.ID> = []

    /// The game runs, or Play was pressed and its app is not up yet (its mods are read, Nextendo is asked): its save, its files and its build are
    /// left alone, as its app is about to use them.
    func isOpen(_ game: Game) -> Bool { playLog.isRunning(game) || startingGameIDs.contains(game.id) }

    /// `started`: the app is up, or could not be opened.
    private func open(_ app: String, environment: [String: String]?, started: (@MainActor () -> Void)? = nil) {
        let configuration = NSWorkspace.OpenConfiguration()
        if let environment { configuration.environment = environment }
        NSWorkspace.shared.openApplication(at: URL(filePath: app), configuration: configuration) { _, error in
            Task { @MainActor in
                started?()
                if let error { self.errorMessage = error.localizedDescription }
            }
        }
    }

    /// Updates and DLC for the selected game, as packages or the folders they are in: they go through the gather sheet into the game's folder (they gather in
    /// the folder that holds it, and the gather finds the game's folder there by its title ID).
    func importPackagesIntoSelectedGame() {
        guard let game = selectedGame, game.requiresKeys else { return }
        let panel = StudioPanel.open(message: String(localized: "Choose update or DLC packages for \(game.name)."),
                                     detail: String(localized: "Or the folders they are in. AetherNX shows where they go before moving anything."))
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.folder] + Self.packageTypes
        panel.prompt = String(localized: "Add")
        StudioPanel.present(panel) { [weak self] urls in
            guard let self, !urls.isEmpty else { return }
            // A game's folder is a library folder (one game's folder added as one) or a folder in one: the gather finds it among that folder's own
            let folder = URL(filePath: game.folder)
            self.addGameLocations(urls, into: self.libraryFolders.contains(game.folder) ? folder : folder.deletingLastPathComponent(), selectsGames: false)
        }
    }

    /// `of game`: what goes is that game's (its shader cache): the answer is checked again, since its build may have started from the queue
    /// while the question was open.
    func confirmMoveToTrash(_ path: String, of game: Game? = nil, title: String, message: String, then done: (@MainActor () -> Void)? = nil) {
        confirmation = Confirmation(title: title, message: message, actionTitle: String(localized: "Move to Trash"), isDestructive: true) { [weak self] in
            if let self, let game, self.jobFor(game)?.isRunning == true || self.isOpen(game) {
                self.errorMessage = String(localized: "While the game is open or its build runs, nothing of it can be removed.")
                return
            }
            NSWorkspace.shared.recycle([URL(filePath: path)]) { _, error in
                Task { @MainActor in
                    if let error { self?.errorMessage = error.localizedDescription }
                    done?()
                    self?.rescan()
                }
            }
        }
    }

    /// The prod.keys file, or the folder that holds it (a keys dump keeps prod.keys and title.keys together).
    func chooseKeysFile() {
        let panel = StudioPanel.open(message: String(localized: "Choose your prod.keys file, or the folder that holds it."))
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.showsHiddenFiles = true
        StudioPanel.present(panel) { [weak self] urls in if let url = urls.first { self?.useKeysFile(url) } }
    }

    /// A prod.keys file, or the folder that holds it, chosen in a panel or dropped on the setup's Keys step.
    func useKeysFile(_ url: URL) {
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        let file = isFolder.boolValue ? url.appending(path: "prod.keys") : url
        guard FileManager.default.fileExists(atPath: file.path) else {
            errorMessage = String(localized: "There is no prod.keys in “\(url.lastPathComponent)”.")
            return
        }
        UserDefaults.standard.set(file.path, forKey: Pref.keysPath)
        refreshKeys(KeysStatus.current())
    }

    /// The keys as read again (Settings › Library, the setup's Keys step, a file chosen or dropped): the library is read again when they
    /// became usable or stopped being, or another usable file took their place, since the scan names some packages only with them.
    func refreshKeys(_ status: KeysStatus) {
        let old = keys
        keys = status
        if Self.keysChangeNeedsScan(old: old, new: status) { rescan() }
    }

    nonisolated static func keysChangeNeedsScan(old: KeysStatus, new: KeysStatus) -> Bool {
        old.isUsable != new.isUsable || (new.isUsable && old.path != new.path)
    }

    // MARK: Setup

    /// The window shows What's New now: the releases due, and the version recorded as seen, which the plan says (nil: nothing is due).
    func takeWhatsNewDue() -> [ReleaseVersion]? {
        guard let plan = whatsNewDue else { return nil }
        whatsNewDue = nil
        if let record = plan.record { UserDefaults.standard.set(record.description, forKey: Pref.whatsNewSeen) }
        return plan.show
    }

    /// Help › Setup Assistant… and Settings: the setup again, each step from what is set now. Nothing is erased, and `setupCompleted`
    /// stays set, so the controller, artwork lookups and the update check keep working during the walk. A first run on screen stays as it is.
    /// An update never opens the setup: what it changed is reviewed in What's New.
    func runSetupAgain() {
        guard setup == nil else { return }
        setup = SetupFlow(mode: .again)
    }

    /// Start, on the Done step. At a first run, what the disclosure gated begins now (D-6): artwork lookups if the person turned them on,
    /// and the update check of this launch, unless it already ran. The stage stays for the hand-off; `closeSetup` removes it.
    func finishSetup(_ flow: SetupFlow) {
        let defaults = UserDefaults.standard
        let firstRun = !defaults.bool(forKey: Pref.setupCompleted)
        if flow.mode == .firstRun { defaults.set(flow.downloadsArtwork, forKey: Pref.downloadArtwork) }
        defaults.set(true, forKey: Pref.setupCompleted)
        SetupFlow.forgetWalk(in: defaults)
        guard firstRun else { return }
        if flow.downloadsArtwork {
            // The views ask for a game's artwork when they appear: those already on screen are asked for here
            for game in games { artwork.request(game) }
        }
        if defaults.bool(forKey: Pref.checkUpdatesAtLaunch), updates.lastChecked == nil, !updates.isChecking {
            checkForUpdates(userInitiated: false)
        }
    }

    /// The stage leaves: after the hand-off, or closed during a walk again (what was changed stays changed).
    func closeSetup() {
        guard let flow = setup, flow.mode != .firstRun || UserDefaults.standard.bool(forKey: Pref.setupCompleted) else { return }
        setup = nil
    }

    // MARK: Danger Zone

    /// Something of Settings › Disk Space went to the Trash: what the app keeps of it goes too. The pictures are forgotten, so each game asks for
    /// its own again (they stayed missing until the next start); after a build or extracted files the library is read again.
    func spaceFreed(_ category: SpaceCategory) {
        switch category {
        case .artwork: artwork.clear()
        case .builds, .extracted: rescan()
        case .engines: engines.load(engine: engine)
        case .packages, .saves, .downloads, .logs: break
        }
    }

    func measure(_ game: Game) {
        guard removalPlans[game.id] == nil, !measuring.contains(game.id) else { return }
        measuring.insert(game.id)
        let folders = libraryFolders, generation = planGeneration, others = games.filter { $0.id != game.id }
        Task {
            let plan = await Task.detached(priority: .utility) { RemovalPlan.make(for: game, libraryFolders: folders, others: others) }.value
            measuring.remove(game.id)
            if generation == planGeneration {
                removalPlans[game.id] = plan
            } else if let current = games.first(where: { $0.id == game.id }) {
                measure(current)   // the library was read again meanwhile (a job's end, a removal): its files as they are now
            }
        }
    }

    /// Removes the chosen parts of a game, to the Trash or for good. With the game files gone, its folder goes too when
    /// nothing else is left in it, and a library folder that was only this game leaves the library. When the library has another copy of the
    /// game, the one that goes leaves it the save, the log, the settings and the hours played, which the two share by their title ID.
    @discardableResult
    func remove(_ asked: [RemovalPlan.Item], of game: Game, permanently: Bool, forgetsGame: Bool) -> Bool {
        guard removingGameID == nil, pendingDeviceBuild != game.id, jobFor(game)?.isRunning != true else { return false }
        guard !RemovalPlan.needsConnectedBuildDisk(game, kinds: Set(asked.map(\.kind))) else {
            errorMessage = String(localized: "Connect the build disk to remove the selected items.")
            return false
        }
        guard !isOpen(game) else {   // its app runs from the extracted files and writes the saves
            errorMessage = String(localized: "\(game.name) is open: quit it before removing it.")
            return false
        }
        let hasCopy = Self.hasAnotherCopy(of: game, in: games)
        let items = forgetsGame && hasCopy ? asked.filter { !RemovalPlan.Kind.ofTitle.contains($0.kind) } : asked
        if items.count != asked.count {
            log(String(localized: "The library has another copy of \(game.name): its save, its log and its settings stay for it."), kind: .info)
        }
        let requested = items.flatMap(\.paths)
        let paths = requested.filter(Self.isSafeToRemove)
        if paths.count != requested.count {
            log(String(localized: "Left in place, outside what a game may remove: \(requested.filter { !Self.isSafeToRemove($0) }.map { Redaction.redact($0) }.joined(separator: ", "))"), kind: .error)
        }
        removingGameID = game.id
        let domains = items.flatMap(\.domains)
        let size = items.reduce(0) { $0 + $1.size }
        let folder = game.folder
        let ownsFolder = game.kind != .archives || game.id == game.folder
        log(permanently ? String(localized: "Deleting \(size.fileSize) of \(game.name)…") : String(localized: "Moving \(size.fileSize) of \(game.name) to the Trash…"), kind: .info)
        Task {
            var failures = await Self.discard(paths, permanently: permanently)
            // Clear cfprefsd after moving the preference files, so Trash retains their contents.
            // Only for a domain whose file went: one whose move to the Trash failed keeps its settings, as the failure says
            for domain in Self.domainsToForget(domains, fileExists: { FileManager.default.fileExists(atPath: RemovalPlan.preferencesFile($0)) }) {
                _ = await CommandRunner.capture(executable: URL(filePath: "/usr/bin/defaults"), arguments: ["delete", domain], directory: nil)
            }
            if failures.isEmpty && forgetsGame && ownsFolder && Self.isSafeToRemove(folder) && Self.holdsNoFiles(folder) {
                failures += await Self.discard([folder], permanently: permanently)
                if failures.isEmpty { libraryFolders.removeAll { RemovalPlan.canonical($0) == RemovalPlan.canonical(folder) } }
            }
            if failures.isEmpty && forgetsGame {
                if let id = game.titleId, !hasCopy {
                    artwork.forget(id)
                    failures += await Self.discard([artwork.directory.appending(path: id).path], permanently: permanently)
                }
                if failures.isEmpty {
                    if !hasCopy {
                        playLog.forget(game)
                        verdicts.set(nil, for: game)
                    }
                    lastSuccess[game.id] = nil
                    outcomes[game.id] = nil
                    buildQueue.removeAll { $0.gameID == game.id }
                    if selectedGameID == game.id { selectedGameID = nil }
                }
            }
            for failure in failures { log(failure, kind: .error) }
            if let first = failures.first {
                errorMessage = String(localized: "Some items could not be removed. \(first)")
            }
            log(failures.isEmpty ? String(localized: "\(game.name): \(size.fileSize) removed.") : String(localized: "\(game.name): some items could not be removed."), kind: failures.isEmpty ? .info : .error)
            removingGameID = nil
            removalPlans[game.id] = nil
            rescan()
        }
        return true
    }

    /// Whether another entry of the library is the same title: a second copy of the game in another folder.
    nonisolated static func hasAnotherCopy(of game: Game, in games: [Game]) -> Bool {
        guard let id = game.titleId?.uppercased() else { return false }
        return games.contains { $0.id != game.id && $0.titleId?.uppercased() == id }
    }

    /// The preference domains whose cached settings are cleared after a removal: those whose file in ~/Library/Preferences is gone (moved to the
    /// Trash or deleted). One whose file is still there was not removed, and `defaults delete` would erase it for good.
    nonisolated static func domainsToForget(_ domains: [String], fileExists: (String) -> Bool) -> [String] {
        domains.filter { !fileExists($0) }
    }

    private nonisolated static func discard(_ paths: [String], permanently: Bool) async -> [String] {
        let urls = Set(paths).map { URL(filePath: $0) }.filter { url in
            FileManager.default.fileExists(atPath: url.path) || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
        }
        guard !urls.isEmpty else { return [] }
        if permanently {
            return await Task.detached(priority: .userInitiated) {
                var failures: [String] = []
                for url in urls {
                    do { try FileManager.default.removeItem(at: url) } catch { failures.append("\(url.lastPathComponent): \(error.localizedDescription)") }
                }
                return failures
            }.value
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                NSWorkspace.shared.recycle(urls) { _, error in
                    continuation.resume(returning: error.map { [$0.localizedDescription] } ?? [])
                }
            }
        }
    }

    /// A folder that is not the home folder, a top-level folder, a volume, or one of the home folder's own (Downloads, Documents…) or a folder holding one.
    nonisolated static func isSafeToRemove(_ path: String) -> Bool {
        let fm = FileManager.default
        let target = URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL
        let kept: [FileManager.SearchPathDirectory] = [.desktopDirectory, .documentDirectory, .downloadsDirectory, .moviesDirectory, .musicDirectory, .picturesDirectory,
                                                      .libraryDirectory, .applicationDirectory, .sharedPublicDirectory]
        // Compared as paths: these URLs end in "/" and a URL made from a path does not, so as URLs they are never equal
        let own = ([fm.homeDirectoryForCurrentUser] + kept.compactMap { fm.urls(for: $0, in: .userDomainMask).first }).map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
        return target.pathComponents.count > 3 && !own.contains { $0 == target.path || $0.hasPrefix(target.path + "/") }
    }

    /// Whether a folder holds nothing but empty folders and Finder's own files.
    nonisolated static func holdsNoFiles(_ path: String) -> Bool {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        var couldNotRead = false
        guard let walker = FileManager.default.enumerator(at: URL(filePath: path), includingPropertiesForKeys: Array(keys),
                                                           errorHandler: { _, _ in couldNotRead = true; return false }) else { return false }
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true else { return false }
            if values.isDirectory == true { continue }
            let name = url.lastPathComponent
            if name == ".DS_Store" || name.hasPrefix("._") || name == "Icon\r" { continue }
            return false
        }
        return !couldNotRead
    }

    // MARK: Setup check

    /// Runs the commands that install missing pieces (Prerequisites.swift), then checks again: the second check says which of `checks`, the ones it
    /// installed for, are now in place and which are still missing (installCheck), whatever the commands' own exit status claimed.
    func startSetupJob(_ job: Job, script: String, for checks: [SetupReport.Check]) {
        installCheck = nil
        startJob(job, executable: URL(filePath: "/bin/zsh"), arguments: ["-c", script], directory: engine ?? FileManager.default.homeDirectoryForCurrentUser,
                 environment: ["HOMEBREW_NO_AUTO_UPDATE": "1", "NONINTERACTIVE": "1", "HOMEBREW_NO_ENV_HINTS": "1"]) { [weak self, weak job] ok in
            let stopped = job?.state == .cancelled
            Task { [weak self] in
                guard let self else { return }
                await refreshPrerequisitesNow()
                await setupCheckNow()
                let after = (setupReport?.checks ?? []) + prerequisites
                // A check is found again by its key in its own group (Python is in "This Mac" and in the engine's "Python"), and missing when the check no longer has it
                let missing = checks.filter { check in
                    let found = after.first(where: { $0.key == check.key && $0.group == check.group }) ?? after.first(where: { $0.key == check.key })
                    return found?.ok != true
                }
                installCheck = InstallCheck(outcome: stopped ? .stopped : ok ? .finished : .failed, names: checks.map(\.name), stillMissing: missing.map(\.name))
                if !missing.isEmpty { log(String(localized: "Checked again after the install, still missing: \(missing.map(\.name).joined(separator: ", "))"), kind: .error) }
            }
        }
    }

    /// What this Mac has of what AetherNX needs before its own check can run (MacPrerequisites).
    func refreshPrerequisites() {
        Task { await refreshPrerequisitesNow() }
    }

    func refreshPrerequisitesNow() async {
        guard !snapshotMode else { return }   // the snapshot tool runs no tool of this Mac
        prerequisites = await MacPrerequisites.check()
    }

    /// The engine's check again when its report is older than `maxAge` (or there is none): a page that shows it does not run
    /// `doctor` (xcodebuild, the Metal compiler) each time it appears.
    func runSetupCheckIfStale(maxAge: TimeInterval = 600) {
        guard engine != nil, !isCheckingSetup else { return }
        if let checked = setupCheckedAt, setupReport != nil, Date().timeIntervalSince(checked) < maxAge { return }
        runSetupCheck()
    }

    func runSetupCheck() {
        Task { await setupCheckNow() }
    }

    /// `./aethernx doctor --json`, to its end; one that is already running is waited for and then run again, so the report is from after the caller's change.
    func setupCheckNow() async {
        while isCheckingSetup { try? await Task.sleep(for: .milliseconds(200)) }
        guard let engine, !snapshotMode else { return }
        isCheckingSetup = true
        let result = await CommandRunner.capture(executable: engine.appending(path: "aethernx"), arguments: ["doctor", "--json"], directory: engine, timeout: 180)
        isCheckingSetup = false
        setupReport = try? JSONDecoder.snakeCase.decode(SetupReport.self, from: result.stdout)
        setupCheckedAt = Date()
        if setupReport == nil {   // shown in the setup check and the Setup Assistant themselves: an alert would come up behind their sheet
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            setupError = String(localized: "The setup check did not run: \(detail.isEmpty ? String(localized: "Exit code \(result.status)") : String(detail.suffix(300)))")
        } else {
            setupError = nil
        }
    }
}

extension JSONDecoder {
    static var snakeCase: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

/// A game's start and the move of its save's folder, one at a time: the plan of the cloud folders looks whether a game runs, and an app takes a moment to be seen.
final class SaveTurns: Sendable {
    static let shared = SaveTurns()

    private struct State {
        var starting: Set<String> = []
        var settling: String?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Before a game's folder is touched; false while its app is being started.
    func beginSettling(_ domain: String) -> Bool {
        state.withLock { state in
            guard !state.starting.contains(domain) else { return false }
            state.settling = domain
            return true
        }
    }

    func endSettling() { state.withLock { $0.settling = nil } }

    /// Before a game's app is opened: waits for a move of its folder that is under way, at most `limit` (a copy that waits for iCloud Drive).
    func beginStart(_ domain: String, limit: Duration = .seconds(20)) async {
        state.withLock { _ = $0.starting.insert(domain) }
        let end = ContinuousClock.now + limit
        while state.withLock({ $0.settling == domain }), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(100)) }
    }

    func endStart(_ domain: String) { state.withLock { _ = $0.starting.remove(domain) } }
}

extension AppModel {
    /// `./aethernx build` with the settings of Settings › Building, for one target; nil when the extra options have a quote that is not closed.
    nonisolated static func buildArguments(folder: String, target: BuildTarget, keys: String?, keepExtracted: Bool, language: String?, pipelineArchive: Bool, showFPS: Bool,
                                           macSigningIdentity: String?, extra: String, install: InstallOptions? = nil, engine: String? = nil, codePatches: [String] = []) -> [String]? {
        guard let extraWords = splitArguments(extra) else { return nil }
        if let engine, !engine.isEmpty, engine != EngineRecord.builtIn {
            // Another engine, or the recommended one (`auto`, docs/engines.md): its own build, output and work folder; the built-in engine's
            // options stay out, since an engine refuses an option it does not know
            let keyWords = keys.map { ["-k", $0] } ?? []
            if target == .device {
                guard let install else { return nil }
                var args = ["install", folder, "--engine", engine, "--progress", "json", "--device", install.device, "--team", install.team, "--files", install.files]
                if install.place != "app" { args += ["--place", install.place] }
                if install.launch { args.append("--launch") }
                if !install.iCloudContainer.isEmpty { args += ["--icloud-container", install.iCloudContainer] }
                return args + keyWords + extraWords
            }
            return ["build", folder] + (target == .mac ? [] : ["--target", target.rawValue]) + ["--engine", engine, "--progress", "json"] + keyWords + extraWords
        }
        var args: [String]
        if target == .device {
            // `./aethernx install` builds the game's Xcode project itself, from the extracted files it keeps, then signs and installs it
            guard let install else { return nil }
            args = ["install", folder, "--progress", "json", "--device", install.device, "--team", install.team, "--files", install.files]
            if install.place != "app" { args += ["--place", install.place] }
            if install.launch { args.append("--launch") }
            if !install.iCloudContainer.isEmpty { args += ["--icloud-container", install.iCloudContainer] }
            if let keys { args += ["-k", keys] }
        } else {
            args = ["build", folder, "--target", target.rawValue, "--progress", "json"]
            if let keys { args += ["-k", keys] }
            // Xcode builds from the extracted files, and a build with the game files separate keeps them for the copy to the phone: the build refuses either without them
            args.append(keepExtracted || target == .xcode || target == .iosSlim ? "--keep-extracted" : "--no-keep-extracted")
        }
        if let language, !language.isEmpty { args += ["--language", language] }
        if !pipelineArchive { args += ["--gpu", "none"] }
        if target == .ios || target == .iosSlim || target == .device { args.append(showFPS ? "--show-fps" : "--no-show-fps") }
        if target == .mac, let macSigningIdentity, !macSigningIdentity.isEmpty { args += ["--mac-sign", macSigningIdentity] }
        for folder in codePatches { args += ["--exefs-patches", folder] }
        return args + extraWords
    }

    /// The App Store Connect API key of Settings › iPhone & iPad, for `./aethernx install`: in its environment, so that neither the key's path nor the
    /// account's issuer ID is written to the activity log with the command. Nothing without a key file.
    nonisolated static func signingEnvironment(keyPath: String, keyID: String, issuer: String) -> [String: String] {
        guard !keyPath.isEmpty else { return [:] }
        var env = ["AETHERNX_ASC_KEY": keyPath]
        if !keyID.isEmpty { env["AETHERNX_ASC_KEY_ID"] = keyID }
        if !issuer.isEmpty { env["AETHERNX_ASC_ISSUER"] = issuer }
        return env
    }

    /// The words of the extra build options as a shell would split them, without running one: spaces separate them, quotes keep a value with spaces
    /// together ('…' takes everything as written, "…" takes \" and \\ as one character), and a backslash outside quotes keeps the next character.
    /// nil when a quote is not closed.
    nonisolated static func splitArguments(_ text: String) -> [String]? {
        var words: [String] = [], word = "", inWord = false
        var quote: Character?, escaped = false
        for c in text {
            if escaped {
                if quote == "\"" && c != "\"" && c != "\\" { word.append("\\") }   // inside "…", a backslash is kept before any other character
                word.append(c); escaped = false; inWord = true
            } else if c == "\\" && quote != "'" {
                escaped = true
            } else if let open = quote {
                if c == open { quote = nil } else { word.append(c) }
            } else if c == "'" || c == "\"" {
                quote = c; inWord = true
            } else if c.isWhitespace {
                if inWord { words.append(word); word = ""; inWord = false }
            } else {
                word.append(c); inWord = true
            }
        }
        if quote != nil { return nil }
        if escaped { word.append("\\"); inWord = true }
        if inWord { words.append(word) }
        return words
    }
}

/// macOS notifications when a build ends while AetherNX is in the background.
enum Notifier {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
