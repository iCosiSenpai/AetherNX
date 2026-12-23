import AppKit
import Foundation
import Observation

/// How long and when each game was played: its Mac app's runs while AetherNX is open, from AetherNX, Finder or the Dock.
/// `seconds` is every second counted, as before this version. `days` splits the seconds counted since then by the local day they were
/// played on (`PlayDays.key`); the rest of `seconds` is the time before the day log ("before" in PlayStatistics): nothing is given a day it
/// does not have.
struct PlayRecord: Codable, Equatable {
    var seconds: Double = 0
    var sessions = 0
    var lastPlayed: Date?
    var days: [String: Double] = [:]

    init(seconds: Double = 0, sessions: Int = 0, lastPlayed: Date? = nil, days: [String: Double] = [:]) {
        self.seconds = seconds
        self.sessions = sessions
        self.lastPlayed = lastPlayed
        self.days = days
    }

    /// A record written before the day log has no `days`: it decodes with none, so its whole time is "before".
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seconds = try c.decodeIfPresent(Double.self, forKey: .seconds) ?? 0
        sessions = try c.decodeIfPresent(Int.self, forKey: .sessions) ?? 0
        lastPlayed = try c.decodeIfPresent(Date.self, forKey: .lastPlayed)
        days = try c.decodeIfPresent([String: Double].self, forKey: .days) ?? [:]
    }

    /// The seconds counted before the day log existed: the total less what the days hold (never negative).
    var beforeSeconds: Double { max(0, seconds - days.values.reduce(0, +)) }
}

@MainActor
@Observable
final class PlayLog {
    private(set) var records: [String: PlayRecord]
    /// Mac app bundle path → the key of its game (title ID, else the game's folder); kept current by each scan.
    @ObservationIgnored var knownApps: [String: String] = [:]
    @ObservationIgnored private var running: [pid_t: (key: String, start: Date)] = [:] {
        didSet { if isPlaying != !running.isEmpty { isPlaying = !running.isEmpty } }
    }
    /// A game of the library is running now (motion pauses: MotionGate).
    private(set) var isPlaying = false
    /// A game closed (its key), once none of its processes runs any more: its last run can be looked at (DiagnosisCenter).
    @ObservationIgnored var onEnd: (@MainActor (String) -> Void)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    private static let defaultsKey = "playLog"

    /// The log as it was found when some of it could not be read, kept aside: the next save would have written over it.
    static let unreadableKey = "playLogUnreadable"

    /// The records kept under `playLog`. One that cannot be read (a later version's, a damaged one) leaves out itself only, and the whole is then
    /// kept under `unreadableKey` as it was: before, the first game played after it replaced every game's hours with one record.
    static func stored(in defaults: UserDefaults) -> [String: PlayRecord] {
        guard let data = defaults.data(forKey: defaultsKey) else { return [:] }
        let read = try? JSONDecoder().decode([String: GameCompatibility.Lossy<PlayRecord>].self, from: data)
        let records = (read ?? [:]).compactMapValues(\.value)
        if read == nil || records.count != read?.count { defaults.set(data, forKey: unreadableKey) }
        return records
    }

    init() {
        records = Self.stored(in: .standard)
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { self?.launched(app) }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { self?.ended(pid: pid) }
        })
    }

    nonisolated static func key(for game: Game) -> String { game.titleId ?? game.id }

    func record(for game: Game) -> PlayRecord? { records[Self.key(for: game)] }

    /// After the scan: games already running are followed from here.
    func setKnownApps(_ apps: [String: String]) {
        knownApps = apps
        for app in NSWorkspace.shared.runningApplications where running[app.processIdentifier] == nil { launched(app) }
    }

    /// The game a running app is: the library's app at that path; else a copy of it kept elsewhere (dragged to Applications, say), told by its own
    /// Info.plist, a bundle ID AetherNX gives and the title ID of a game in the library. The copy plays the same save: not followed, a game that
    /// was open could have its save restored or removed under it, and its time was not counted.
    nonisolated static func key(ofAppAt bundle: URL, bundleID: String?, known: [String: String]) -> String? {
        if let key = known[bundle.standardizedFileURL.path] ?? known[bundle.resolvingSymlinksInPath().standardizedFileURL.path] { return key }
        guard CloudSaves.gameAppDomain(bundleID) != nil, let info = NSDictionary(contentsOf: bundle.appending(path: "Contents/Info.plist")),
              let id = (info["DMTitleID"] as? String)?.uppercased(), Game.isTitleID(id) else { return nil }
        return known.values.first { $0.uppercased() == id }
    }

    /// Every Mac app of these games, by its path, with the game's key: HorizonNative's, and the ones other engines made (the scan lists those
    /// under the engine, not among the game's own).
    nonisolated static func apps(of games: [Game]) -> [String: String] {
        var apps: [String: String] = [:]
        for game in games {
            for app in game.macApps + (game.capabilities?.engines.values.flatMap { $0.apps ?? [] } ?? []) {
                let url = URL(filePath: app)
                apps[url.standardizedFileURL.path] = key(for: game)
                apps[url.resolvingSymlinksInPath().standardizedFileURL.path] = key(for: game)
            }
        }
        return apps
    }

    func launched(_ app: NSRunningApplication) {
        guard running[app.processIdentifier] == nil, let bundle = app.bundleURL,
              let key = Self.key(ofAppAt: bundle, bundleID: app.bundleIdentifier, known: knownApps) else { return }
        var record = records[key] ?? PlayRecord()
        let start = Self.start(launch: app.launchDate, lastCounted: record.lastPlayed, now: .now)
        running[app.processIdentifier] = (key, start.from)
        if start.isNewSession { record.sessions += 1 }
        record.lastPlayed = .now
        records[key] = record
        save()
    }

    /// Where the count of a running game starts, and whether it is a new session. A game that was already running when AetherNX quit and
    /// opened again was counted up to the quit (`flush` set its last-played date then): it goes on from there and is not a new session.
    nonisolated static func start(launch: Date?, lastCounted: Date?, now: Date) -> (from: Date, isNewSession: Bool) {
        let launch = launch ?? now
        guard let lastCounted, lastCounted > launch else { return (launch, true) }
        return (min(lastCounted, now), false)
    }

    private func ended(pid: pid_t) {
        guard let run = running.removeValue(forKey: pid) else { return }
        add(from: run.start, to: .now, key: run.key)
        if !running.values.contains(where: { $0.key == run.key }) { onEnd?(run.key) }
    }

    /// AetherNX quits while games run: their time so far is kept.
    func flush() {
        for (_, run) in running { add(from: run.start, to: .now, key: run.key) }
        running.removeAll()
    }

    /// The statistics as of now, the time of the games running now included (nothing is counted again: the running ones are only read).
    func statistics(now: Date = .now, calendar: Calendar = .current, game: Game? = nil) -> PlayStatistics {
        let live = running.values.map { (key: $0.key, start: $0.start) }
        return PlayStatistics.make(records: records, running: live, now: now, calendar: calendar, only: game.map(Self.key(for:)))
    }

    func isRunning(_ game: Game) -> Bool { running.values.contains { $0.key == Self.key(for: game) } }

    func forget(_ game: Game) {
        records[Self.key(for: game)] = nil
        save()
    }

    /// Counts the time from `start` to `end` for `key`: the total, and each local day's share of it (a session over midnight is two days).
    private func add(from start: Date, to end: Date, key: String, calendar: Calendar = .current) {
        let seconds = end.timeIntervalSince(start)
        guard seconds > 0 else { return }
        var record = records[key] ?? PlayRecord()
        record.seconds += seconds
        for (day, part) in PlayDays.split(from: start, to: end, calendar: calendar) { record.days[day, default: 0] += part }
        record.lastPlayed = end
        records[key] = record
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
    }
}

extension PlayRecord {
    /// "3 h 20 min played · last played yesterday"
    var summary: String {
        var parts: [String] = []
        if seconds >= 60 {
            let time = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
            parts.append(String(localized: "\(time) played"))
        }
        if let lastPlayed {
            let when = lastPlayed.formatted(.relative(presentation: .named))
            parts.append(String(localized: "last played \(when)"))
        }
        return parts.joined(separator: " · ")
    }
}
