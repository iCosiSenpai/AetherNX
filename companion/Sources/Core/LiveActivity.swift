import Foundation

// What the Live Activity and the widgets show of a job on the Mac (docs/companion.md, Live Activities and widgets). Pure values and rules, with no
// ActivityKit, WidgetKit or UIKit: the app, the widget extension and the Mac's tests compile this file alike.

/// The kind of job the Mac runs for the phone: an install onto this device, or a build.
enum JobKind: String, Codable, Sendable, Hashable {
    case install, build
}

/// How a job stands. The raw values are the link's own (`running`, `succeeded`, `failed`, `cancelled`).
enum JobOutcome: String, Codable, Sendable, Hashable {
    case running, succeeded, failed, cancelled

    var isEnded: Bool { self != .running }
}

/// The dynamic part of a job: what its Live Activity shows and what the shared snapshot keeps of a job on the Mac. A few hundred bytes of
/// text, numbers and a date, so it stays well under the 4 KB an activity may carry: iOS drops an update over it, and a job that failed with a
/// long error would show as running until it went stale. The texts that come from the Mac are cut (`JobActivityState.short`).
struct JobActivityState: Codable, Hashable, Sendable {
    /// The longest text of the Mac's an activity takes: more than its two lines show.
    static let textLimit = 240

    static func short(_ text: String) -> String {
        text.count <= textLimit ? text : text.prefix(textLimit - 1) + "…"
    }

    var outcome: JobOutcome
    var kind: JobKind
    /// The stage the Mac is at, counted from 1, and how many stages the job has (0 before the first stage).
    var stageIndex: Int
    var stageCount: Int
    /// The stage in the phone's language (LinkText.stage); empty before the first stage.
    var stage: String
    /// Overall progress from 0 to 1; nil while the Mac does not say.
    var progress: Double?
    /// Minutes the current step still needs, when the Mac says it and it is at least a minute; nil otherwise.
    var minutesLeft: Int?
    /// Why it failed, in the phone's language; empty otherwise.
    var detail: String
    /// The device an install is for, as this phone names itself; nil for a build.
    var device: String?
    /// The last time the Mac said anything about the job, on the phone's clock.
    var updatedAt: Date
}

/// When a job's last word stops being current, and how long a finished job stays on the Lock Screen. The views read the stale state from these
/// dates, never from a timer of their own.
enum JobFreshness {
    /// A running job with no word from the Mac for this long is shown as last seen: its stage, no progress bar, and the time of its last word.
    static let staleAfter: TimeInterval = 120
    /// A finished job stays on the Lock Screen this long before the system removes it: long enough to be seen by a person who was away.
    static let lingerAfterEnd: TimeInterval = 900
    /// A finished job stays in the library's banner this long: an older one is only on the Mac's page, as the last job.
    static let bannerAfterEnd: TimeInterval = 900

    static func staleDate(after updatedAt: Date) -> Date { updatedAt.addingTimeInterval(staleAfter) }

    /// Whether a running job's last word is older than the stale window at `now`.
    static func isStale(updatedAt: Date, now: Date) -> Bool { now.timeIntervalSince(updatedAt) > staleAfter }

    /// Whether the job shows as running now: it runs, and what the phone knows of it is current.
    static func isLive(_ state: JobActivityState, now: Date) -> Bool {
        state.outcome == .running && !isStale(updatedAt: state.updatedAt, now: now)
    }

    /// Whether a finished job is still news in the library's banner.
    static func isRecent(_ state: JobActivityState, now: Date) -> Bool {
        state.outcome.isEnded && now.timeIntervalSince(state.updatedAt) <= bannerAfterEnd
    }
}

/// What the shared snapshot keeps of the library and the link: written by the app, read by the widgets. Nothing in it is a secret: names, title
/// IDs, the time of each game's last save, the Mac's name and the job's words.
struct CompanionSnapshot: Codable, Equatable, Sendable {
    /// The layout of this file. A reader that finds another value reads nothing.
    static let format = 1
    /// How many games the widgets are given, the most recently saved first.
    static let gameLimit = 12

    struct Game: Codable, Equatable, Sendable, Identifiable {
        var titleId: String
        var name: String
        /// The time of the game's last save, nil when the game has none yet.
        var lastSaved: Date?
        /// Whether a copy of the game's icon is in the shared container (SnapshotStore.coverURL).
        var hasCover: Bool
        var id: String { titleId }
    }

    struct Mac: Codable, Equatable, Sendable {
        /// The name of the Mac this phone is paired with.
        var name: String
        var connected: Bool
        /// The job the phone last followed on this Mac, running or ended.
        var job: JobActivityState?
    }

    var format = CompanionSnapshot.format
    /// When the app wrote this snapshot.
    var written: Date
    /// The look the phone shows (CompanionTheme's raw value); nil when none is chosen yet.
    var theme: String?
    /// nil when no Mac is paired.
    var mac: Mac?
    var games: [Game]

    /// The games the widgets show: the most recently saved first, then by name, at most `gameLimit`.
    var recentGames: [Game] {
        Array(games.sorted { a, b in
            switch (a.lastSaved, b.lastSaved) {
            case let (x?, y?): return x != y ? x > y : a.name.localizedStandardCompare(b.name) == .orderedAscending
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }.prefix(Self.gameLimit))
    }

    func game(titleId: String) -> Game? { games.first { $0.titleId.caseInsensitiveCompare(titleId) == .orderedSame } }

    /// The snapshot without what changes with every progress tick, for deciding whether the widgets must reload at all.
    var shape: CompanionSnapshot {
        var copy = self
        copy.written = .distantPast
        copy.mac?.job?.progress = nil
        copy.mac?.job?.minutesLeft = nil
        copy.mac?.job?.updatedAt = .distantPast
        return copy
    }
}

/// The shared container of the app and the widget extension: the App Group named in Info.plist (AetherNXAppGroup) and the files in it. Without
/// the group (an unsigned build, or a build the team did not sign with it) there is no container: nothing is written, nothing is read, and every
/// reader shows its neutral state.
struct SnapshotStore {
    static let groupKey = "AetherNXAppGroup"
    static let fileName = "companion-snapshot.json"
    static let coversFolder = "covers"

    /// The container's folder, or nil when there is none.
    let root: URL?

    /// The store of the App Group named in the bundle's Info.plist, when this process is signed with that group.
    static func shared(bundle: Bundle = .main) -> SnapshotStore {
        guard let group = bundle.object(forInfoDictionaryKey: groupKey) as? String, !group.isEmpty else { return SnapshotStore(root: nil) }
        return SnapshotStore(root: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group))
    }

    var isAvailable: Bool { root != nil }

    /// Writes the snapshot. false when there is no container, or the write failed.
    @discardableResult
    func write(_ snapshot: CompanionSnapshot) -> Bool {
        guard let root, let data = try? JSONEncoder().encode(snapshot) else { return false }
        return (try? data.write(to: root.appending(path: Self.fileName), options: .atomic)) != nil
    }

    /// The last snapshot written, or nil: no container, no file, or another layout.
    func read() -> CompanionSnapshot? {
        guard let root, let data = try? Data(contentsOf: root.appending(path: Self.fileName)),
              let snapshot = try? JSONDecoder().decode(CompanionSnapshot.self, from: data), snapshot.format == CompanionSnapshot.format else { return nil }
        return snapshot
    }

    /// Where a game's icon copy is, when it has one.
    func coverURL(titleId: String) -> URL? {
        guard let root else { return nil }
        let url = root.appending(path: Self.coversFolder).appending(path: titleId.uppercased() + ".jpg")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Keeps a copy of a game's icon for the widgets and the Live Activity. false when there is no container.
    @discardableResult
    func storeCover(_ data: Data, titleId: String) -> Bool {
        guard let root else { return false }
        let folder = root.appending(path: Self.coversFolder)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appending(path: titleId.uppercased() + ".jpg"), options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

/// What a widget shows of the Mac: the one line its state gives. `ready` and `notConnected` are the states without a job.
enum MacHeadline: Equatable, Sendable {
    case notPaired
    case notConnected(name: String)
    case ready(name: String)
    /// A job the Mac is running, live: stage and progress.
    case running(name: String, JobActivityState)
    /// The phone last heard of the Mac before the stale window (the app is closed, or the link is quiet): when, and nothing claimed as current.
    case lastSeen(name: String, at: Date)

    static func of(_ snapshot: CompanionSnapshot?, now: Date) -> MacHeadline {
        guard let mac = snapshot?.mac else { return .notPaired }
        guard mac.connected, let heard = heard(snapshot), now.timeIntervalSince(heard) <= forgottenAfter else { return .notConnected(name: mac.name) }
        guard !JobFreshness.isStale(updatedAt: heard, now: now) else { return .lastSeen(name: mac.name, at: heard) }
        guard let job = mac.job, job.outcome == .running else { return .ready(name: mac.name) }
        return .running(name: mac.name, job)
    }

    /// A Mac last heard of longer ago than this is just not connected: a time with no day would mislead.
    static let forgottenAfter: TimeInterval = 12 * 3600

    /// When the phone last knew the Mac to be there: the running job's last word, or the snapshot itself. An app that iOS suspends writes
    /// nothing more, so a snapshot that says "connected" is believed only for the stale window.
    private static func heard(_ snapshot: CompanionSnapshot?) -> Date? {
        guard let snapshot, let mac = snapshot.mac else { return nil }
        return mac.job.flatMap { $0.outcome == .running ? $0.updatedAt : nil } ?? snapshot.written
    }

    /// The moments after `now` at which the headline changes by itself: a widget's timeline has an entry at each.
    static func changes(_ snapshot: CompanionSnapshot?, after now: Date) -> [Date] {
        guard snapshot?.mac?.connected == true, let heard = heard(snapshot) else { return [] }
        return [JobFreshness.staleAfter, forgottenAfter].map { heard.addingTimeInterval($0 + 1) }.filter { $0 > now }
    }
}

/// The content a widget reads: the snapshot, or the neutral state when there is none (no App Group, or nothing written yet).
enum WidgetContent: Equatable, Sendable {
    case neutral
    case ready(CompanionSnapshot)

    static func of(_ snapshot: CompanionSnapshot?) -> WidgetContent {
        snapshot.map(WidgetContent.ready) ?? .neutral
    }
}

/// The companion's own links: `aethernx-companion://game/<title ID>`, `…/game/<title ID>/play`, and `…://mac`. Pairing links are LinkPairingLink's.
enum CompanionRoute: Equatable, Sendable {
    static let scheme = "aethernx-companion"

    case game(titleId: String)
    case play(titleId: String)
    case mac

    /// The Mac's page: the fallback of a link that cannot be built, and the link a widget opens when it names none.
    static let appURL = URL(string: "\(scheme)://mac")!

    /// Sixteen hex digits: a title ID as the library and the link write it.
    static func isTitleID(_ text: String) -> Bool {
        text.count == 16 && text.allSatisfy(\.isHexDigit)
    }

    static func url(_ route: CompanionRoute) -> URL? {
        switch route {
        case .game(let titleId): URL(string: "\(scheme)://game/\(titleId.uppercased())")
        case .play(let titleId): URL(string: "\(scheme)://game/\(titleId.uppercased())/play")
        case .mac: URL(string: "\(scheme)://mac")
        }
    }

    /// The route a link names, or nil for a link of another kind (pairing, or none).
    static func read(_ url: URL) -> CompanionRoute? {
        guard url.scheme == scheme else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.host {
        case "mac" where parts.isEmpty:
            return .mac
        case "game" where parts.count == 1 && CompanionRoute.isTitleID(parts[0]):
            return .game(titleId: parts[0].uppercased())
        case "game" where parts.count == 2 && parts[1] == "play" && CompanionRoute.isTitleID(parts[0]):
            return .play(titleId: parts[0].uppercased())
        default:
            return nil
        }
    }
}
