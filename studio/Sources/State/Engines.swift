import Foundation
import Observation

/// One engine as `aethernx engines --json` describes it (schema 1, docs/engines.md): what it is, what it can make, how far its
/// claims were checked, and whether this Mac can use it. Unknown fields are ignored; a record this app cannot read is skipped.
struct EngineRecord: Decodable, Identifiable, Equatable {
    struct Evidence: Decodable, Equatable {
        /// declared, compiled, launched, first frame, gameplay
        var level: String
        /// "this repository" or "source project"
        var by: String?
        var note: String?
    }

    struct Installed: Decodable, Equatable {
        var active: String?
        var previous: String?
        var versions: [String]?
    }

    var id: String
    var name: String
    var role: String
    /// built-in, a, a-gated, a-deferred, b (detected only), c (excluded)
    var verdict: String
    var status: String
    var reason: String?
    var license: String?
    var generations: [Int]?
    var platforms: [String]?
    var evidence: Evidence?
    /// The CLI arguments that build with it (`["build", "--engine", "nxkit"]`); nil for an engine Studio cannot build with.
    var build: [String]?
    var get: String?
    var installed: Installed?
    var saves: String?

    /// The reason given in the app's language when the engines command gave its code (`reason_i18n`).
    var reasonI18N: ToolMessage?
    var reasonText: String? { reason.map { ToolText.render($0, reasonI18N) } }

    /// Studio can build with it now.
    var isUsable: Bool { build != nil && (status == "built-in" || status == "installed") }
    var isBuiltIn: Bool { id == EngineRecord.builtIn }
    static let builtIn = "horizonnative"
}

/// The engines this Mac has, read from the engine folder's `aethernx engines --json` off the main thread.
@MainActor
@Observable
final class EngineCatalog {
    private(set) var records: [EngineRecord] = []
    private(set) var error: String?
    private(set) var isLoading = false

    var usable: [EngineRecord] { records.filter(\.isUsable) }
    func record(_ id: String) -> EngineRecord? { records.first { $0.id == id } }

    func load(engine: URL?) {
        guard let engine, !isLoading else { return }
        isLoading = true
        Task {
            let result = await CommandRunner.capture(executable: engine.appending(path: "aethernx"), arguments: ["engines", "--json"], directory: engine, timeout: 60)
            isLoading = false
            struct List: Decodable { var schema: Int?; var engines: [Lossy] }
            struct Lossy: Decodable {
                let record: EngineRecord?
                init(from decoder: Decoder) throws { record = try? EngineRecord(from: decoder) }
            }
            guard result.status == 0, let list = try? JSONDecoder.snakeCase.decode(List.self, from: result.stdout) else {
                // An engine folder older than the engines command: only the built-in engine
                error = result.status == 0 ? String(localized: "The list of engines could not be read.") : nil
                records = [EngineRecord(id: EngineRecord.builtIn, name: "HorizonNative", role: "built-in", verdict: "built-in", status: "built-in",
                                        build: ["build"])]
                return
            }
            error = nil
            records = list.engines.compactMap(\.record)
        }
    }
}

/// Which engine builds and plays a game at a destination, and why: an explicit choice for the game; else the engine of the build
/// that is already there (never a silent switch away from a working build); else the built-in engine when it supports the game;
/// else the first usable engine that does. Pure, so tests drive it.
enum EngineResolver {
    struct Choice: Equatable {
        var engine: String?
        var reason: String
        /// The Mac app of that engine, if one is built.
        var app: String?
    }

    static func resolve(_ game: Game, at destination: Destination, chosen: String?, usable: [EngineRecord]) -> Choice {
        let usableIDs = Set(usable.map(\.id))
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
        if let chosen, chosen != EngineResolver.automatic {
            if supports(chosen) { return Choice(engine: chosen, reason: String(localized: "Chosen for this game."), app: app(chosen)) }
            return Choice(engine: nil, reason: why(chosen) ?? String(localized: "The engine chosen for this game cannot make it for this destination: choose Automatic or another engine."), app: nil)
        }
        // A working build stays the one that plays: another engine is never picked behind the person's back
        if destination == .mac, app(EngineRecord.builtIn) == nil,
           let built = usable.first(where: { !$0.isBuiltIn && app($0.id) != nil && supports($0.id) }) {
            return Choice(engine: built.id, reason: String(localized: "Its \(built.name) build is the one on this Mac."), app: app(built.id))
        }
        if supports(EngineRecord.builtIn) {
            return Choice(engine: EngineRecord.builtIn, reason: String(localized: "The built-in engine makes this game for this destination."), app: app(EngineRecord.builtIn))
        }
        if let other = usable.first(where: { !$0.isBuiltIn && supports($0.id) }) {
            return Choice(engine: other.id, reason: String(localized: "The built-in engine cannot make it here (\(why(EngineRecord.builtIn) ?? "")); \(other.name) can, untested on this Mac until you play it."),
                          app: app(other.id))
        }
        return Choice(engine: nil, reason: why(EngineRecord.builtIn) ?? String(localized: "No engine on this Mac makes this game for this destination."), app: nil)
    }

    static let automatic = "automatic"
}
