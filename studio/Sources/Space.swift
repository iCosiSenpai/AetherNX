import Foundation

/// What takes space for the whole library on this Mac, by kind, and what can be made again. Only folders AetherNX made are measured or
/// offered: a game's packages and saves are counted but never offered (their removal is Details › Storage and Removal, with its own
/// rules); a game's build folder is offered only for an unfinished build, its leftovers and its superseded outputs; engine versions only
/// when state.json has them recorded and they are neither active nor the previous one kept for a rollback. Built on a background task
/// by `SpaceReport.make` and cached by `SpaceStore`.
enum SpaceCategory: String, CaseIterable, Identifiable, Sendable {
    case packages, saves, builds, extracted, engines, downloads, artwork, logs
    var id: String { rawValue }
}

/// One thing the list shows: what it is, its size, and the action it offers (nil: shown only).
struct SpaceItem: Identifiable, Equatable, Sendable {
    /// What removing it costs or frees, in words the sheet shows.
    enum Reason: String, Sendable {
        /// A build that did not finish, of a game with no built app: the next build starts from scratch.
        case unfinishedBuild
        /// Partial copies and staging folders an unpack, a build or a download left, whose process is gone.
        case leftovers
        /// Outputs the build no longer uses (its obsolete folder): nothing is made again from them.
        case obsoleteOutputs
        /// The game's extracted files: the next build extracts them again from its packages.
        case extracted
        /// An engine version that is neither active nor the previous one: getting it back means downloading it again.
        case oldEngine
        /// An engine install that did not end.
        case interruptedEngine
        /// A game's log of its runs: Make Bug Report reads the latest one.
        case logs
        /// The download of an engine that did not end.
        case interruptedDownload
        /// The pictures the library shows, fetched again from their sources.
        case artwork
    }

    let id: String
    let category: SpaceCategory
    let title: String
    /// The game this belongs to (nil for the engines, downloads and artwork).
    let gameID: Game.ID?
    let paths: [String]
    let size: Int64
    /// nil: nothing is offered for it.
    let reason: Reason?
}

struct SpaceReport: Equatable, Sendable {
    struct Share: Identifiable, Equatable, Sendable {
        let category: SpaceCategory
        let size: Int64
        var id: SpaceCategory { category }
    }

    /// Every category, in the order the bar draws them (zero included, so the bar keeps its places).
    let shares: [Share]
    /// Every item, the largest first.
    let items: [SpaceItem]
    let computedAt: Date

    var total: Int64 { shares.reduce(0) { $0 + $1.size } }
    /// The space the offered items take.
    var offered: Int64 { items.filter { $0.reason != nil }.reduce(0) { $0 + $1.size } }

    /// The library's space, read from `games` (each's folders), the engines' folder, the download folder and the artwork cache. Each folder
    /// is counted once, in its category; an item is a folder or some of its parts that is offered, and is counted in its category already.
    /// `running`: the games whose build or game runs now, whose folders are not offered. `downloading`: an engine download is under way.
    nonisolated static func make(games: [Game], running: Set<Game.ID>, engines: URL, downloads: URL?, artwork: URL?, downloading: Bool,
                                 now: Date = .now) -> SpaceReport {
        let fm = FileManager.default
        var sizes: [SpaceCategory: Int64] = [:]
        var items: [SpaceItem] = []
        // Every folder is counted once: a path already counted, or inside a counted folder, adds nothing (the shares then add up to the total)
        var counted: [String] = []
        func count(_ category: SpaceCategory, _ paths: [String]) {
            for path in paths {
                let standard = URL(filePath: path).standardizedFileURL.path
                guard !counted.contains(where: { standard == $0 || standard.hasPrefix($0 + "/") }) else { continue }
                counted.append(standard)
                sizes[category, default: 0] += Storage.size(of: path)
            }
        }
        // What no offer may ever take along, whatever folder it lies in: every game's packages, saves and built apps
        var kept: [String] = []
        for game in games {
            kept += [game.base?.path, game.saveDir].compactMap { $0 }
            kept += game.updates.map(\.path) + game.dlc.map(\.path) + game.archives.map(\.path)
            kept += game.compressed + game.macApps + game.ipas
        }
        kept = kept.map(RemovalPlan.canonical)
        func offer(_ category: SpaceCategory, title: String, game: Game.ID?, paths: [String], reason: SpaceItem.Reason) {
            let found = paths.filter { path in
                let canonical = RemovalPlan.canonical(path)
                let holdsKept = kept.contains { $0 == canonical || $0.hasPrefix(canonical + "/") }
                return !holdsKept && (fm.fileExists(atPath: path) || (try? fm.destinationOfSymbolicLink(atPath: path)) != nil)
            }
            guard !found.isEmpty else { return }
            let size = found.reduce(Int64(0)) { $0 + Storage.size(of: $1) }
            items.append(SpaceItem(id: "\(category.rawValue)|\(found[0])", category: category, title: title, gameID: game, paths: found, size: size, reason: reason))
        }

        for game in games {
            let isRunning = running.contains(game.id)

            // Game files and saves: counted, never offered
            count(.packages, ([game.base?.path].compactMap { $0 } + game.updates.map(\.path) + game.dlc.map(\.path) + game.compressed + game.archives.map(\.path)))
            if let saves = game.saveDir { count(.saves, [saves]) }
            let logs = [game.logFile, game.logFile.map { String($0.dropLast(4)) + ".prev.log" }].compactMap { $0 }.filter { $0.hasSuffix(".log") || $0.hasSuffix(".prev.log") }
            count(.logs, logs)
            if !isRunning, !logs.isEmpty { offer(.logs, title: game.name, game: game.id, paths: logs, reason: .logs) }

            // Built apps and installable packages outside the build's folder (the builds folder the person chose): counted as builds, never offered
            let inside = game.workDir.map { URL(filePath: $0).standardizedFileURL.path + "/" }
            count(.builds, (game.macApps + game.ipas).filter { path in !(inside.map { URL(filePath: path).standardizedFileURL.path.hasPrefix($0) } ?? false) })

            guard let work = game.workDir else { continue }
            let workURL = URL(filePath: work)
            let finished = !game.macApps.isEmpty || !game.ipas.isEmpty
            let names = (try? fm.contentsOfDirectory(atPath: work)) ?? []
            // The build's folder: its extracted files are a category of their own, so the build's share is the rest of the folder
            let extract = workURL.appending(path: "extract").path
            let extractSize = fm.fileExists(atPath: extract) ? Storage.size(of: extract) : 0
            if isRunning || !finished {
                // The build of a game that runs or is unfinished: the folder is what it holds, offered only when no job runs for it
                count(.builds, [work])
                if !isRunning { offer(.builds, title: game.name, game: game.id, paths: [work], reason: .unfinishedBuild) }
            } else {
                // A finished build: its extracted files and superseded outputs are offered; its leftovers too
                counted.append(work)
                sizes[.extracted, default: 0] += extractSize
                counted.append(extract)
                sizes[.builds, default: 0] += max(0, Storage.size(of: work) - extractSize)
                offer(.builds, title: game.name, game: game.id, paths: [workURL.appending(path: "obsolete").path], reason: .obsoleteOutputs)
                offer(.extracted, title: game.name, game: game.id, paths: [extract], reason: .extracted)
                offer(.builds, title: game.name, game: game.id, paths: names.filter { isLeftover($0) && !isInUse($0) }.map { workURL.appending(path: $0).path }, reason: .leftovers)
            }
        }

        // Engines: each engine folder counted once; its versions that are neither active nor the previous one, and the staging folders of an
        // install that did not end, are offered. Without a readable state.json nothing in an engine folder is offered, and a version set aside by a
        // reinstall (`.old-…`) never is: it can be the only copy of a version in use, which the engine commands put back (engine_adapters.leftovers)
        for name in ((try? fm.contentsOfDirectory(atPath: engines.path)) ?? []).sorted() where !name.hasPrefix(".") {
            let root = engines.appending(path: name, directoryHint: .isDirectory)
            count(.engines, [root.path])
            guard let state = engineState(root) else { continue }
            let kept = Set([state.active, state.previous].compactMap { $0 })
            for version in state.versions where !kept.contains(version) {
                offer(.engines, title: "\(name) \(version)", game: nil, paths: [root.appending(path: version).path], reason: .oldEngine)
            }
            let staged = ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).filter { ($0.hasPrefix(".staging-") || $0.hasPrefix(".trash-")) && !isInUse($0) }
            offer(.engines, title: name, game: nil, paths: staged.map { root.appending(path: $0).path }, reason: .interruptedEngine)
        }

        // Downloads: the partial downloads of an engine, in the folder beside AetherNX; not offered while one runs
        if let downloads {
            let partials = ((try? fm.contentsOfDirectory(atPath: downloads.path)) ?? []).filter { $0.hasPrefix(Engine.downloadPrefix) }.map { downloads.appending(path: $0).path }
            count(.downloads, partials)
            if !downloading { offer(.downloads, title: String(localized: "Engine download"), game: nil, paths: partials, reason: .interruptedDownload) }
        }

        // Artwork: the pictures the library shows, in the app's Caches folder
        if let artwork {
            count(.artwork, [artwork.path])
            offer(.artwork, title: String(localized: "Artwork"), game: nil, paths: [artwork.path], reason: .artwork)
        }

        let shares = SpaceCategory.allCases.map { Share(category: $0, size: sizes[$0] ?? 0) }
        return SpaceReport(shares: shares, items: items.sorted { $0.size != $1.size ? $0.size > $1.size : $0.id < $1.id }, computedAt: now)
    }

    /// A leftover of a build, an unpack, a download or an install: a partial copy, a staging or swap folder, or an unpack's staging folder.
    nonisolated static func isLeftover(_ name: String) -> Bool {
        name.hasSuffix(".partial") || name.hasPrefix(".aethernx-unpack-") || name.hasPrefix(".staging-") || name.hasPrefix(".old-") || name.hasPrefix(".trash-")
    }

    /// Whether the process that made a staging folder still runs: the tools name theirs `.staging-<pid>-<random>`, an install from Terminal included.
    nonisolated static func isInUse(_ name: String) -> Bool {
        for prefix in [".staging-", ".old-", ".trash-", ".aethernx-unpack-"] where name.hasPrefix(prefix) {
            guard let pid = pid_t(name.dropFirst(prefix.count).prefix { $0.isNumber }), pid > 0 else { return false }
            return kill(pid, 0) == 0 || errno == EPERM
        }
        return false
    }

    /// The versions an engine's state.json records, and the active and previous ones; nil when there is no readable state file.
    nonisolated static func engineState(_ root: URL) -> (active: String?, previous: String?, versions: [String])? {
        guard let data = try? Data(contentsOf: root.appending(path: "state.json")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let versions = (object["versions"] as? [String: Any])?.keys.sorted() ?? []
        // Only a version folder that exists and whose name is a plain label is ever offered (no path separators, no leading dot)
        let safe = versions.filter { !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("/") && !$0.contains("\\") && $0.count <= 64 }
        return (object["active"] as? String, object["previous"] as? String, safe)
    }
}

/// What a measurement reads.
struct SpaceInputs: Sendable {
    var games: [Game]
    /// The games whose build or game runs now.
    var running: Set<Game.ID>
    var engines: URL
    var downloads: URL?
    var artwork: URL?
    /// An engine download is under way.
    var downloading: Bool

    nonisolated func measure() -> SpaceReport {
        SpaceReport.make(games: games, running: running, engines: engines, downloads: downloads, artwork: artwork, downloading: downloading)
    }
}

/// The report cached for the window: computed on a background task when asked, never at launch and never on a timer.
@MainActor
@Observable
final class SpaceStore {
    private(set) var report: SpaceReport?
    private(set) var isComputing = false
    @ObservationIgnored private var run = 0

    /// Computes the report off the main thread. Without `force`, a report less than five minutes old, or one being computed, is kept.
    func refresh(_ inputs: SpaceInputs, force: Bool = false) {
        if isComputing && !force { return }
        if !force, let report, Date.now.timeIntervalSince(report.computedAt) < 300 { return }
        Task { await measure(inputs) }
    }

    /// Measures now and keeps the report; when two run, the one asked last is kept.
    @discardableResult
    func measure(_ inputs: SpaceInputs) async -> SpaceReport {
        run += 1
        let mine = run
        isComputing = true
        let fresh = await Task.detached(priority: .utility) { inputs.measure() }.value
        if mine == run {
            report = fresh
            isComputing = false
        }
        return fresh
    }

    /// The item as it is now, measured again just before it goes to the Trash: nil when it is no longer offered for the same reason (its build has
    /// finished since, or something uses it).
    func current(_ item: SpaceItem, _ inputs: SpaceInputs) async -> SpaceItem? {
        await measure(inputs).items.first { $0.id == item.id && $0.reason == item.reason }
    }
}
