import Foundation
import Observation

/// One installed engine as `aethernx engines updates --json` gives it (docs/engines.md, Updates): the version it runs, the catalogued one, the
/// newest upstream, whether an update may install by itself and why not, and the previous version a Roll Back returns to. An update that is
/// there but held (its game version is not the one the verified record covers) carries `hold`: it is shown as available, with that reason,
/// and waits for a click. Unknown fields are ignored.
struct EngineUpdateRow: Decodable, Identifiable, Equatable {
    /// Where the engine stands against its newest version, as the engines command decides it.
    enum State: Equatable {
        case upToDate
        /// An update is there and the engines command says it may install by itself (it may still be held: see `hold`).
        case available
        /// A newer version exists upstream that AetherNX has not verified: never installed by itself.
        case notVerified
        /// Kept (the version installed is newer than the one AetherNX would install), or it cannot be told: the reason says which.
        case other
    }

    var id: String
    var installed: String?
    var catalogued: String?
    var upstream: String?
    /// When the upstream was asked, as seconds since 1970.
    var checkedAt: Double?
    var cached: Bool?
    var updatable: Bool
    /// The version an update installs (a commit for a git engine).
    var target: String?
    var verify: String?
    /// update, up-to-date, kept, not-verified or unknown.
    var key: String?
    var reason: String?
    var reasonI18N: ToolMessage?
    var hold: String?
    var holdI18N: ToolMessage?
    /// The version Roll Back returns to, when its folder is still there.
    var previous: String?
    var upstreamError: String?
    var upstreamErrorI18N: ToolMessage?

    var reasonText: String? { reason.map { ToolText.render($0, reasonI18N) } }
    var holdText: String? { hold.map { ToolText.render($0, holdI18N) } }
    var upstreamErrorText: String? { upstreamError.map { ToolText.render($0, upstreamErrorI18N) } }

    var state: State {
        switch key {
        case "update": .available
        case "up-to-date": .upToDate
        case "not-verified": .notVerified
        default: .other
        }
    }

    /// The rows of the engines command's answer: each row this app cannot read is left out.
    static func decode(_ data: Data) -> [EngineUpdateRow]? {
        struct List: Decodable {
            struct Lossy: Decodable {
                let row: EngineUpdateRow?
                init(from decoder: Decoder) throws { row = try? EngineUpdateRow(from: decoder) }
            }
            var engines: [Lossy]
        }
        guard let list = try? JSONDecoder.snakeCase.decode(List.self, from: data) else { return nil }
        return list.engines.compactMap(\.row)
    }
}

/// The engine that the automatic path works through: AppModel. Its jobs are the same as the buttons of Settings › Engines.
@MainActor
protocol EngineAutoUpdateHost: AnyObject {
    var engineFolder: URL? { get }
    var autoUpdateEnabled: Bool { get }
    /// No job runs, no build waits, and no game plays.
    var isIdleForEngines: Bool { get }
    /// Runs `aethernx engines update <id>`; false when it did not install (or could not start).
    func runEngineUpdate(_ id: String) async -> Bool
}

/// The automatic path's rules, as pure functions so the Swift checks drive them (studio/tests/studio_check.swift).
enum EngineAutoUpdate {
    /// The setting's key in Settings › Engines (dot-less: a dotted key makes the redraws loop at full CPU).
    static let settingKey = "engineAutoUpdate"
    /// The check runs at most once a day.
    static let interval: TimeInterval = 24 * 3600
    /// The first look waits this long after launch, so the window is up and the catalogue is read.
    static let launchDelay: TimeInterval = 60
    /// How often the path looks whether a check is due.
    static let lookEvery: TimeInterval = 600

    /// Whether the daily check may run now: the setting is on, the Mac is idle, the library is not a read-only copy, and a day has passed since
    /// the last check (an attempt counts, a failed one included, so an offline Mac does not ask again every few minutes).
    static func checkDue(enabled: Bool, lastCheck: Date?, now: Date, idle: Bool, readOnly: Bool) -> Bool {
        guard enabled, idle, !readOnly else { return false }
        guard let lastCheck else { return true }
        let passed = now.timeIntervalSince(lastCheck)
        return passed >= interval || passed < 0   // a check of a day to come was made while the Mac's clock was wrong: it puts nothing off
    }

    /// The updates the automatic path installs: an update that is there, that the engines command says it may install by itself, and that
    /// nothing holds. Anything else waits for a click, in Settings › Engines.
    static func installs(_ rows: [EngineUpdateRow]) -> [EngineUpdateRow] {
        rows.filter { $0.state == .available && $0.updatable && $0.hold == nil && $0.target != nil }
    }

    /// The installed version is the target: the same release, or a commit whose folder is named by its first digits (0.2.1 is not 0.2.10).
    static func isSameVersion(_ installed: String, _ target: String) -> Bool {
        if installed == target { return true }
        return installed.count >= 7 && target.count == 40 && target.allSatisfy(\.isHexDigit) && target.hasPrefix(installed)
    }
}

/// The installed engines and when they were last checked, read with `aethernx engines updates --json`, and the automatic path that checks
/// once a day and installs what `installs` allows while the Mac is idle. Settings › Engines shows the rows; Check Now runs a check at once.
@MainActor
@Observable
final class EngineUpdates {
    private static let checkedKey = "engineCheckedAt"
    private static let lastUpdateKey = "engineLastUpdate"
    private static let lastLookKey = "engineLastLook"

    private(set) var rows: [EngineUpdateRow] = []
    /// The engines' updates were read since the app started.
    @ObservationIgnored private var hasRead = false
    /// When the engines' projects were last asked, and what the automatic path last updated, with its time.
    private(set) var checkedAt: Date?
    /// The automatic path's own last check: Check Now, or the page opened, does not put its next one off.
    @ObservationIgnored private var lastLook: Date?
    private(set) var lastUpdate: String?
    private(set) var isChecking = false
    private(set) var error: String?

    @ObservationIgnored private weak var host: EngineAutoUpdateHost?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults

    /// `defaults`: where the time of the last check and the quiet line are kept (the app's own; the checks pass a suite of their own).
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        checkedAt = defaults.object(forKey: Self.checkedKey) as? Date
        lastLook = defaults.object(forKey: Self.lastLookKey) as? Date
        lastUpdate = defaults.string(forKey: Self.lastUpdateKey)
    }

    func row(_ id: String) -> EngineUpdateRow? { rows.first { $0.id == id } }

    /// Reads the engines' updates: `refresh` asks the upstreams again (Check Now), else the engines command answers from its 24-hour cache.
    func check(engine: URL?, refresh: Bool) async {
        guard let engine, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let arguments = ["engines", "updates", "--json"] + (refresh ? ["--refresh"] : [])
        let result = await CommandRunner.capture(executable: engine.appending(path: "aethernx"), arguments: arguments, directory: engine, timeout: 180)
        guard result.status == 0, let list = EngineUpdateRow.decode(result.stdout) else {
            error = String(localized: "The engine updates could not be read.")
            return
        }
        rows = list
        hasRead = true
        error = nil
        // When the projects were asked, not when the command answered from its cache; with nothing to ask about, now
        checkedAt = list.compactMap(\.checkedAt).min().map { Date(timeIntervalSince1970: $0) } ?? Date()
        defaults.set(checkedAt, forKey: Self.checkedKey)
    }

    /// An engine was installed, updated, rolled back or removed by a button: what was read of it is old, so its row goes and all are read again,
    /// from the engines command's own answer of the day. Nothing is read when nothing was before (the page reads them when it opens).
    func engineChanged(_ id: String, engine: URL?) async {
        guard hasRead else { return }
        rows.removeAll { $0.id == id }
        while isChecking { try? await Task.sleep(for: .milliseconds(100)) }   // a check that started before the change says how it was
        rows.removeAll { $0.id == id }
        await check(engine: engine, refresh: false)
    }

    /// Gives the automatic path its host (AppModel) without starting the loop.
    func attach(_ host: EngineAutoUpdateHost) { self.host = host }

    /// Starts the automatic path: a look every ten minutes, from a minute after launch. Stopped by nothing: it lives as long as the app.
    func start(host: EngineAutoUpdateHost) {
        attach(host)
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(EngineAutoUpdate.launchDelay))
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: .seconds(EngineAutoUpdate.lookEvery))
            }
        }
    }

    /// One look: the daily check when it is due, then the installs it allows, one job at a time. The idle test is made before each install, so a
    /// job or a game that started in the meantime waits for the next look.
    func look() async {
        guard let host else { return }
        guard !isChecking else { return }   // Check Now is reading them: its rows are not in yet, and the ones here are of an earlier look
        let idle = host.isIdleForEngines
        guard EngineAutoUpdate.checkDue(enabled: host.autoUpdateEnabled, lastCheck: lastLook, now: Date(), idle: idle, readOnly: Library.isReadOnly) else { return }
        lastLook = Date()
        defaults.set(lastLook, forKey: Self.lastLookKey)
        await check(engine: host.engineFolder, refresh: false)
        // A check that failed leaves the rows of an earlier look: they may predate a rollback or a removal, so nothing is installed from them
        guard error == nil else { return }
        var installed = false
        var updated: [String] = []   // every update this look made: the quiet line names all of them, not only the last
        for row in EngineAutoUpdate.installs(rows) {
            guard host.isIdleForEngines, let target = row.target else { break }
            installed = true
            guard await host.runEngineUpdate(row.id) else { continue }
            // The command also ends well with nothing to do: only a version that is there now is said
            await check(engine: host.engineFolder, refresh: false)
            if let now = self.row(row.id)?.installed, EngineAutoUpdate.isSameVersion(now, target) {
                updated.append(String(localized: "Updated \(row.id) to \(EngineRecord.shortVersion(target)) on \(Date().formatted(date: .abbreviated, time: .shortened))."))
                lastUpdate = updated.joined(separator: " ")
                defaults.set(lastUpdate, forKey: Self.lastUpdateKey)
            }
        }
        if installed { await check(engine: host.engineFolder, refresh: false) }   // the rows show what is installed now, after a failure too
    }
}

extension AppModel: EngineAutoUpdateHost {
    var engineFolder: URL? { engine }
    var autoUpdateEnabled: Bool { UserDefaults.standard.bool(forKey: EngineAutoUpdate.settingKey) }
    /// No job runs, no build waits for the job, no game plays, and the first run's setup is over (what goes to the internet is said there, D-6).
    var isIdleForEngines: Bool { canStartJob && buildQueue.isEmpty && !playLog.isPlaying && setup?.mode != .firstRun }
    func runEngineUpdate(_ id: String) async -> Bool {
        await withCheckedContinuation { continuation in startEngineUpdate(id) { continuation.resume(returning: $0) } }
    }
}
