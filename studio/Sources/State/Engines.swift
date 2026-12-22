import Foundation
import Observation

/// One engine as `aethernx engines --json` describes it (schema 1, docs/engines.md, The contract): what it is, what it can make, how far its
/// claims were checked, where it is downloaded from and how it is checked, and whether this Mac has it. Unknown fields are ignored; a record
/// this app cannot read is skipped.
struct EngineRecord: Decodable, Identifiable, Equatable {
    struct Evidence: Decodable, Equatable {
        /// declared, compiled, launched, first frame, gameplay
        var level: String
        /// "this repository" or "source project"
        var by: String?
        var note: String?
    }

    struct Source: Decodable, Equatable {
        var url: String?
        var revision: String?
        var tag: String?
        var note: String?
    }

    struct Installed: Decodable, Equatable {
        var active: String?
        var previous: String?
        var versions: [String]?
        /// The engine's folder in the engines home (its version folders are in it).
        var folder: String?
    }

    /// Where `aethernx engines install` gets it and how a copy is checked.
    struct Download: Decodable, Equatable {
        struct Telemetry: Decodable, Equatable {
            var env: [String: String]?
            var files: [String]?
            var note: String?
        }

        var repo: String
        /// release or git
        var kind: String?
        /// nxkit, ed25519-manifest, sparkle, sha256, digest or git
        var verify: String?
        /// The version (or the commit, for a git engine) it installs by default.
        var version: String?
        var telemetry: Telemetry?
        /// The bytes of that version's download (a git engine's tree before compression); nil from an engine folder older than it.
        var size: Int64?
    }

    var id: String
    var name: String
    var role: String
    /// built-in, a, a-pinned, a-gated, a-deferred, b (detected only), c (excluded)
    var verdict: String
    var status: String
    var reason: String?
    var license: String?
    var licenseNote: String?
    var source: Source?
    var generations: [Int]?
    var platforms: [String]?
    /// Per generation ("1", "2"): "mac-app", "ipa".
    var outputs: [String: [String]]?
    var macosMin: String?
    /// What it needs, in the command's words (English).
    var requirements: [String]?
    /// What it sends and what switches it off, in the command's words (English).
    var telemetry: String?
    var evidence: Evidence?
    /// The CLI arguments that build with it (`["build", "--engine", "nxkit"]`); nil for an engine Studio cannot build with.
    var build: [String]?
    var get: String?
    /// How a game is built with it: nxkit, nxnative, bowshot, recomp, open (its own window builds), none.
    var adapter: String?
    var download: Download?
    var installed: Installed?
    /// A detected install's paths (verdict b).
    var found: [String]?
    /// The games the engine covers (`engines --json`, additive to schema 1): named, with each check; `gamesOffered` counts the ones the adapter offers it for.
    var games: [EngineGame]?
    var gamesCount: Int?
    var gamesOffered: Int?
    var saves: String?

    /// The reason given in the app's language when the engines command gave its code (`reason_i18n`).
    var reasonI18N: ToolMessage?
    var reasonText: String? { reason.map { ToolText.render($0, reasonI18N) } }

    /// Studio can build with it now.
    var isUsable: Bool { build != nil && (status == "built-in" || status == "installed") }
    var isBuiltIn: Bool { id == EngineRecord.builtIn }
    /// `aethernx engines install` downloads, checks and installs it from its official repository.
    var isDownloadable: Bool { download != nil }
    var isInstalled: Bool { status == "installed" || status == "unsupported here" || status == "wrong revision" || !(installed?.versions ?? []).isEmpty }
    /// The version in use, else the newest one installed.
    var installedVersion: String? { installed?.active ?? installed?.versions?.last }
    /// An installed engine whose catalogued version is a newer one: Install brings that version. A commit is installed under its first digits and
    /// catalogued whole, so the two are compared as versions, not as texts; a release past the catalogued one (its own project's update,
    /// installed since) is not older for that.
    var hasUpdate: Bool {
        guard let active = installed?.active, let wanted = download?.version, !EngineAutoUpdate.isSameVersion(active, wanted) else { return false }
        return Self.shortVersion(wanted) != wanted || UpdateCenter.isVersion(wanted, newerThan: active)   // of two commits only the update check knows the newer
    }
    /// The row's Update brings the catalogued version: only while the update check (`row`) was not read, or could not tell. What it says otherwise
    /// (up to date, kept, not verified) is the answer.
    func offersCatalogued(_ row: EngineUpdateRow?) -> Bool { hasUpdate && (row == nil || row?.key == "unknown") }
    var makesMacApps: Bool { outputs?.values.contains { $0.contains("mac-app") } ?? (platforms?.contains("macos") ?? false) }
    var makesIPAs: Bool { outputs?.values.contains { $0.contains("ipa") } ?? (platforms?.contains("ios") ?? false) }
    /// An nxnative-family engine: the only ones whose Xcode project `aethernx install` signs for a device.
    var installsOnDevices: Bool { isBuiltIn || adapter == "nxnative" }
    /// A short form of a version: a git commit's first 8 digits.
    static func shortVersion(_ version: String) -> String {
        version.count == 40 && version.allSatisfy(\.isHexDigit) ? String(version.prefix(8)) : version
    }

    static let builtIn = "horizonnative"
}

/// What `aethernx engines verify <engine> --json` found: each check in order up to the first that failed.
/// One game an engine covers: its title ID and name, the versions and platforms it was verified on, the level and date of its best check, who recorded it,
/// and each check. `offered` is false for a game the engine's records name but its adapter does not offer.
struct EngineGame: Decodable, Identifiable, Equatable {
    struct Check: Decodable, Equatable {
        var version: String?
        var platforms: [String]?
        var level: String
        var date: String
        var by: String?
        var inheritedFrom: String?
    }

    var titleId: String
    var name: String
    var offered: Bool
    var versions: [String]?
    var platforms: [String]?
    var level: String?
    var date: String?
    var by: String?
    var checks: [Check]?

    var id: String { titleId }
}

struct EngineVerification: Decodable, Equatable {
    struct Check: Decodable, Equatable {
        var key: String
        var ok: Bool
        var detail: String?
    }

    var engine: String
    var ok: Bool
    var version: String?
    var checks: [Check]
    /// When this app read it (not in the JSON).
    var date = Date()

    private enum CodingKeys: String, CodingKey { case engine, ok, version, checks }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        engine = try c.decode(String.self, forKey: .engine)
        ok = try c.decode(Bool.self, forKey: .ok)
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        checks = (try? c.decodeIfPresent([Check].self, forKey: .checks)) ?? []
    }

    /// The first check that failed.
    var failed: Check? { checks.first { !$0.ok } }
}

/// The engines this Mac has, read with the engine folder's `aethernx engines --json` off the main thread, and the last verification of each.
@MainActor
@Observable
final class EngineCatalog {
    private(set) var records: [EngineRecord] = []
    /// How many repositories the command never suggests, links or downloads (its blocklist): never listed here.
    private(set) var blocklisted = 0
    private(set) var error: String?
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    /// The last `engines verify` of each engine this session, by its ID.
    private(set) var verifications: [String: EngineVerification] = [:]
    @ObservationIgnored private var reloadPending = false
    /// studio/tools/snapshots.swift's catalog: read from a file, never replaced by the command's answer.
    @ObservationIgnored private var isFrozen = false

    var usable: [EngineRecord] { records.filter(\.isUsable) }
    func record(_ id: String) -> EngineRecord? { records.first { $0.id == id } }
    /// An engine's name: the catalog's, else the one a recommendation gives, else its ID.
    func name(_ id: String, fallback: String? = nil) -> String {
        record(id)?.name ?? fallback ?? (id == EngineRecord.builtIn ? "HorizonNative" : id)
    }

    /// Its name without what the catalog adds in parentheses ("nxnative" for "nxnative (seedds, command line)"), for a name inside a sentence.
    func shortName(_ id: String, fallback: String? = nil) -> String { EngineWords.shortName(name(id, fallback: fallback)) }

    /// `then` runs once a list read after this call is in place (or at once when nothing can be read).
    func load(engine: URL?, then: (@MainActor () -> Void)? = nil) {
        if let then { waiting.append(then) }
        guard let engine, !isFrozen else { return finishWaiting() }
        guard !isLoading else { reloadPending = true; return }   // a load asked during one runs after it: an install's result is never lost
        isLoading = true
        Task {
            let result = await CommandRunner.capture(executable: engine.appending(path: "aethernx"), arguments: ["engines", "--json"], directory: engine, timeout: 60)
            isLoading = false
            hasLoaded = true
            defer { if reloadPending { reloadPending = false; load(engine: engine) } else { finishWaiting() } }
            guard result.status == 0, let list = Self.decode(result.stdout) else {
                // An engine folder older than the engines command: only the built-in engine
                error = result.status == 0 ? String(localized: "The list of engines could not be read.") : nil
                records = [Self.builtInOnly]
                blocklisted = 0
                return
            }
            error = nil
            records = list.records
            blocklisted = list.blocklisted
        }
    }

    /// studio/tools/snapshots.swift: a catalog read from a file, without running the command.
    func loadSnapshot(_ data: Data) {
        guard let list = Self.decode(data) else { return }
        records = list.records
        blocklisted = list.blocklisted
        hasLoaded = true
        isFrozen = true
    }

    func setVerification(_ verification: EngineVerification) { verifications[verification.engine] = verification }

    @ObservationIgnored private var waiting: [@MainActor () -> Void] = []

    private func finishWaiting() {
        let done = waiting
        waiting.removeAll()
        for then in done { then() }
    }

    /// The records of `engines --json`, each one this app cannot read left out, and the blocklist's length.
    nonisolated static func decode(_ data: Data) -> (records: [EngineRecord], blocklisted: Int)? {
        struct List: Decodable { var schema: Int?; var engines: [Lossy]; var blocklist: [Blocked]? }
        struct Blocked: Decodable { var repo: String? }
        struct Lossy: Decodable {
            let record: EngineRecord?
            init(from decoder: Decoder) throws { record = try? EngineRecord(from: decoder) }
        }
        guard let list = try? JSONDecoder.snakeCase.decode(List.self, from: data) else { return nil }
        return (list.engines.compactMap(\.record), list.blocklist?.count ?? 0)
    }

    nonisolated static var builtInOnly: EngineRecord {
        EngineRecord(id: EngineRecord.builtIn, name: "HorizonNative", role: "built-in", verdict: "built-in", status: "built-in", build: ["build"])
    }
}

/// Which engine builds and plays a game at a destination, and why. A choice made for the game wins. Automatic plays a build that is there
/// (the recommended engine's first; never a silent switch away from a working build), else builds with the engine the scan recommends for
/// the folder's version (`capabilities.recommended`), which is installed first when this Mac does not have it. A scan older than the
/// recommendation: the built-in engine when it supports the game, else the first usable engine that does. Pure, so tests drive it.
enum EngineResolver {
    struct Choice: Equatable {
        enum Basis: Equatable {
            /// The engine chosen for this game.
            case chosen
            /// The engine of the build that is there.
            case build
            /// The scan's recommendation for this version.
            case recommended
            /// No recommendation (an older scan): the built-in engine, or another that makes the game.
            case fallback
            /// No engine makes it here.
            case none
        }

        var engine: String?
        var reason: String
        /// The Mac app of that engine, if one is built.
        var app: String?
        /// The engine is not on this Mac: Prepare downloads, checks and installs it first.
        var needsInstall = false
        var basis: Basis = .fallback

        /// What `AppModel.build` gets: nil for the built-in engine; `auto` to follow the recommendation (`--engine auto`, which installs the
        /// engine first when it is missing); else the engine.
        var buildEngine: String? {
            guard let engine, engine != EngineRecord.builtIn else { return nil }
            return basis == .recommended ? EngineResolver.followRecommendation : engine
        }
    }

    static func resolve(_ game: Game, at destination: Destination, chosen: String?, usable: [EngineRecord]) -> Choice {
        let usableIDs = Set(usable.map(\.id))
        let recommendation = game.capabilities?.recommendation(for: destination)
        func supports(_ id: String) -> Bool {
            guard usableIDs.contains(id) else { return false }
            guard let support = game.capabilities?.engines[id] else { return id == EngineRecord.builtIn && (destination == .mac || !game.isSwitch2) }
            return destination == .mac ? support.mac : support.ios
        }
        func why(_ id: String) -> String? { game.capabilities?.engines[id]?.reason }
        let otherApps = Set(game.capabilities?.engines.filter { $0.key != EngineRecord.builtIn }.flatMap { $0.value.apps ?? [] } ?? [])
        func app(_ id: String) -> String? {
            guard destination == .mac else { return nil }
            if id == EngineRecord.builtIn { return game.macApps.first { !otherApps.contains($0) } }
            return game.capabilities?.engines[id]?.apps?.first
        }
        func installed(_ id: String) -> Bool { usableIDs.contains(id) || id == EngineRecord.builtIn }
        func name(_ id: String) -> String {
            usable.first { $0.id == id }?.name ?? recommendation?.candidates.first { $0.engine == id }?.name
                ?? (recommendation?.engine == id ? recommendation?.name : nil) ?? (id == EngineRecord.builtIn ? "HorizonNative" : id)
        }

        if let chosen, chosen != automatic {
            let candidate = recommendation?.candidates.first { $0.engine == chosen }
            if supports(chosen) {
                return Choice(engine: chosen, reason: String(localized: "Chosen for this game."), app: app(chosen), basis: .chosen)
            }
            // An engine the recommendation offers for this version, installed first when this Mac does not have it
            if recommendation?.engine == chosen || candidate?.offered == true {
                return Choice(engine: chosen, reason: String(localized: "Chosen for this game."), app: nil, needsInstall: !installed(chosen), basis: .chosen)
            }
            return Choice(engine: nil, reason: why(chosen) ?? candidate?.reason
                          ?? String(localized: "The engine chosen for this game cannot make it for this destination: choose Automatic or another engine."),
                          app: nil, basis: .none)
        }
        if destination == .mac {
            // A working build stays the one that plays: the recommended engine's when it has one, else the one that is there
            if let id = recommendation?.engine, let built = app(id), supports(id) {
                return Choice(engine: id, reason: Self.recommendedReason(recommendation), app: built, basis: .recommended)
            }
            if let built = app(EngineRecord.builtIn), supports(EngineRecord.builtIn), recommendation.map({ $0.engine != EngineRecord.builtIn }) ?? false {
                return Choice(engine: EngineRecord.builtIn, reason: String(localized: "Its HorizonNative build is the one on this Mac."), app: built, basis: .build)
            }
            if app(EngineRecord.builtIn) == nil, let other = usable.first(where: { !$0.isBuiltIn && app($0.id) != nil && supports($0.id) }),
               recommendation.map({ app($0.engine) == nil }) ?? true {
                return Choice(engine: other.id, reason: String(localized: "Its \(other.name) build is the one on this Mac."), app: app(other.id), basis: .build)
            }
        }
        if let recommendation {
            return Choice(engine: recommendation.engine, reason: Self.recommendedReason(recommendation), app: app(recommendation.engine),
                          needsInstall: !(recommendation.installed || installed(recommendation.engine)), basis: .recommended)
        }
        if supports(EngineRecord.builtIn) {
            return Choice(engine: EngineRecord.builtIn, reason: String(localized: "The built-in engine makes this game for this destination."), app: app(EngineRecord.builtIn),
                          basis: .fallback)
        }
        if let other = usable.first(where: { !$0.isBuiltIn && supports($0.id) }) {
            return Choice(engine: other.id, reason: String(localized: "The built-in engine cannot make it here (\(why(EngineRecord.builtIn) ?? "")); \(name(other.id)) can, untested on this Mac until you play it."),
                          app: app(other.id), basis: .fallback)
        }
        return Choice(engine: nil, reason: why(EngineRecord.builtIn) ?? String(localized: "No engine on this Mac makes this game for this destination."), app: nil, basis: .none)
    }

    private static func recommendedReason(_ recommendation: GameCapabilities.Recommendation?) -> String {
        recommendation?.level == nil
            ? String(localized: "No engine has a record of this version: the built-in engine builds it from its profile, untested.")
            : String(localized: "It has the best recorded verification of this version.")
    }

    /// The per-game choice that follows the recommendation (kept as no choice at all).
    static let automatic = "automatic"
    /// `aethernx build --engine auto`: the engine the scan recommends, installed first when it is missing.
    static let followRecommendation = "auto"
}

/// The engines a game can be given at a destination, for its Details: the recommended one, the others its scan offers for this version (even
/// when not installed), and the installed ones that can make it.
enum EngineOptions {
    struct Option: Identifiable, Equatable {
        var id: String
        var name: String
        var installed: Bool
    }

    static func options(for game: Game, at destination: Destination, catalog: [EngineRecord]) -> [Option] {
        var out: [Option] = []
        func add(_ id: String, _ name: String?, installed: Bool) {
            guard !out.contains(where: { $0.id == id }) else { return }
            out.append(Option(id: id, name: catalog.first { $0.id == id }?.name ?? name ?? id, installed: installed))
        }
        let usable = Set(catalog.filter(\.isUsable).map(\.id))
        let builtInMakes = game.capabilities?.engines[EngineRecord.builtIn].map { destination == .mac ? $0.mac : $0.ios } ?? (destination == .mac || !game.isSwitch2)
        if builtInMakes { add(EngineRecord.builtIn, "HorizonNative", installed: true) }
        if let recommendation = game.capabilities?.recommendation(for: destination) {
            add(recommendation.engine, recommendation.name, installed: recommendation.installed || usable.contains(recommendation.engine))
            for candidate in recommendation.candidates where candidate.offered {
                add(candidate.engine, candidate.name, installed: candidate.installed || usable.contains(candidate.engine))
            }
        }
        for (id, support) in (game.capabilities?.engines ?? [:]).sorted(by: { $0.key < $1.key }) where usable.contains(id) && (destination == .mac ? support.mac : support.ios) {
            add(id, nil, installed: true)
        }
        return out
    }
}
