import AppKit
import SwiftUI

/// Everything one game puts on the Mac, grouped by what removing it costs. Built off the main thread: folder sizes walk the trees.
struct RemovalPlan: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case gameFiles, buildFolder, apps, saves, iCloudSaves, logsAndSettings
        var id: String { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .gameFiles: "Game files"
            case .buildFolder: "Build folder"
            case .apps: "Built apps"
            case .saves: "Saves and pipeline cache"
            case .iCloudSaves: "iCloud saves"
            case .logsAndSettings: "Log, caches and launcher settings"
            }
        }

        var detail: LocalizedStringKey {
            switch self {
            case .gameFiles: "The base game, updates and DLC, or the archive or dump they came in."
            case .buildFolder: "Extracted game files and the shader cache. The next build starts from scratch."
            case .apps: "The Mac app and the IPAs built from the game."
            case .saves: "Everything AetherNX keeps for the game on this Mac: your progress, the shader pipelines it made while you played, its env.txt and DLC added after the build."
            case .iCloudSaves: "The game's folder in iCloud Drive: its saves, and the mods and cheats kept there. Removed from every device."
            case .logsAndSettings: "The game's log, its caches and the choices made in its launcher."
            }
        }

        var systemImage: String {
            switch self {
            case .gameFiles: "shippingbox"
            case .buildFolder: "hammer"
            case .apps: "app.badge"
            case .saves: "externaldrive"
            case .iCloudSaves: "icloud"
            case .logsAndSettings: "doc.text"
            }
        }

        /// Ticked when the whole game goes; iCloud saves reach other devices, so they are left unless chosen.
        var inEverything: Bool { self != .iCloudSaves }

        /// What a game has by its title ID and not by its folder: two copies of a game in the library share it.
        static let ofTitle: Set<Kind> = [.saves, .iCloudSaves, .logsAndSettings]

        var removalTitle: LocalizedStringKey {
            switch self {
            case .gameFiles: "Remove Game Files…"
            case .buildFolder: "Remove Build…"
            case .apps: "Remove Built Apps…"
            case .saves: "Remove Local Saves…"
            case .iCloudSaves: "Remove iCloud Saves…"
            case .logsAndSettings: "Remove Logs and Settings…"
            }
        }
    }

    struct Item: Identifiable, Equatable {
        var kind: Kind
        var paths: [String]
        var size: Int64
        /// Preference domains (the game app's bundle IDs) to forget with the logs and settings.
        var domains: [String] = []
        var id: Kind { kind }
    }

    var items: [Item]
    var gameFolder: String

    func item(_ kind: Kind) -> Item? { items.first { $0.kind == kind } }
    var total: Int64 { items.reduce(0) { $0 + $1.size } }

    nonisolated static func needsConnectedBuildDisk(_ game: Game, kinds: Set<Kind>) -> Bool {
        guard !game.workReachable, let work = game.workDir, !kinds.isDisjoint(with: [.gameFiles, .buildFolder, .apps]) else { return false }
        let pointer = URL(filePath: game.folder).appending(path: ".aethernx-build")
        return (try? String(contentsOf: pointer, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == work
    }

    /// What removing the game takes. `libraryFolders`: a game whose folder is a library folder itself (its packages at the top of it) shares that folder with
    /// other things, so only what is the game's own goes: its packages, and the apps that name its title ID; no archive or IPA merely lying there.
    /// `others`: the library's other games. An IPA one of them lists too is in nobody's plan: two game folders of one name share a folder of the
    /// builds folder, and the IPA there may be the other's.
    nonisolated static func make(for game: Game, libraryFolders: [String], others: [Game] = []) -> RemovalPlan {
        let fm = FileManager.default
        let folder = URL(filePath: game.folder)
        let isLibraryFolder = libraryFolders.contains { canonical($0) == canonical(game.folder) }
        func existing(_ paths: [String]) -> [String] {
            var seen = Set<String>()
            return paths.filter { path in
                (fm.fileExists(atPath: path) || (try? fm.destinationOfSymbolicLink(atPath: path)) != nil)
                    && seen.insert(URL(filePath: path).standardizedFileURL.path).inserted
            }
        }
        func item(_ kind: Kind, _ paths: [String], domains: [String] = []) -> Item? {
            let found = existing(paths)
            guard !found.isEmpty || !domains.isEmpty else { return nil }
            return Item(kind: kind, paths: found, size: found.reduce(0) { $0 + Storage.size(of: $1) }, domains: domains)
        }

        // Game files: the packages, or a dump's version folders, or the archive with all its parts. Archives in a game's own folder are the ones
        // it came in; at the top of a library folder they may be anything
        var files: [String] = game.kind == .archives || !isLibraryFolder ? game.archives.flatMap { archiveParts($0.path) } : []
        switch game.kind {
        case .packages:
            let packages = [game.base?.path].compactMap { $0 } + game.updates.map(\.path) + game.dlc.map(\.path) + game.compressed
            files += packages.flatMap { path in
                let url = URL(filePath: path)
                guard ["xci", "xcz"].contains(url.pathExtension.lowercased()) else { return [path] }
                return [path, url.deletingPathExtension().path + " (Initial Area).bin"]
            }
        case .dump:
            if let container = game.container {
                files.append(container.path)
            } else {
                files += ["base", "updates", "dlc", "exefs", "romfs"].map { folder.appending(path: $0).path }
            }
        case .archives:
            if game.archives.isEmpty, game.id != game.folder { files += archiveParts(game.id) }
        }

        // The build folder, and the survey a build without a profile writes beside it
        var builds: [String] = [game.workDir].compactMap { $0 }
        if let id = game.titleId {
            builds += [folder.appending(path: "\(id)_survey").path, folder.appending(path: "\(id)-work").path]
        }
        if game.workReachable { builds.append(folder.appending(path: ".aethernx-build").path) }

        // Built apps: only bundles whose Info.plist names this game's title ID (DMTitleID, written by dm/mac/pack_app.py). Another app in the folder
        // is not removed, and neither are its settings
        let appFolders = Set([folder.path, game.workDir.map { URL(filePath: $0).deletingLastPathComponent().path }].compactMap { $0 })
        let stagedApps = appFolders.flatMap { path in
            ((try? fm.contentsOfDirectory(at: URL(filePath: path), includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasSuffix(".app.partial") || $0.lastPathComponent.hasSuffix(".app.old") }.map(\.path)
        }
        let builtApps = (game.macApps + stagedApps).compactMap { app -> (path: String, bundleID: String?)? in
            guard let info = NSDictionary(contentsOf: URL(filePath: app).appending(path: "Contents/Info.plist")),
                  let id = game.titleId, (info["DMTitleID"] as? String)?.uppercased() == id.uppercased() else { return nil }
            return (app, CloudSaves.gameAppDomain(info["CFBundleIdentifier"] as? String))   // another app's settings are never in the plan
        }
        var apps: [String] = []
        for app in builtApps {
            let output = app.path.hasSuffix(".app") ? app.path : URL(filePath: app.path).deletingPathExtension().path
            apps += [app.path, output + ".key", output + ".key.partial"]
        }
        let foreign = Set(others.filter { $0.titleId?.uppercased() != game.titleId?.uppercased() }.flatMap(\.ipas))
        if !isLibraryFolder { for ipa in game.ipas where !foreign.contains(ipa) { apps += [ipa, ipa + ".idx"] } }

        var domains: [String] = builtApps.compactMap(\.bundleID)
        if let id = game.titleId { domains.append("io.github.icosisenpai.horizonnative.\(id.lowercased())") }
        domains = Array(NSOrderedSet(array: domains)) as? [String] ?? domains
        let home = fm.homeDirectoryForCurrentUser
        var logs: [String] = [game.logFile].compactMap { $0 }
        if let log = game.logFile, log.hasSuffix(".log") { logs.append(String(log.dropLast(4)) + ".prev.log") }   // the run before the last (dm/mac/launcher.c)
        for domain in domains {
            logs.append(preferencesFile(domain, home: home))
            logs.append(home.appending(path: "Library/Saved Application State/\(domain).savedState").path)
            logs.append(home.appending(path: "Library/Caches/\(domain)").path)
            if let cache = Storage.userCacheDirectory { logs.append(cache.appending(path: domain).path) }
        }
        let knownDomains = domains.filter { fm.fileExists(atPath: preferencesFile($0, home: home)) }

        var cloud: [String] = []
        if let id = game.titleId {
            let roots = Set(domains.flatMap(CloudSaves.savedRoots(domain:))
                + [CloudSaves.automaticFolder(home: home.path), CloudSaves.aetherFolder(home: home.path)])
            cloud = cloudFolders(in: roots, titleID: id)
        }

        let items = [
            item(.gameFiles, files),
            game.kind == .archives ? nil : item(.buildFolder, builds),
            item(.apps, apps),
            item(.saves, [game.saveDir].compactMap { $0 }),
            item(.iCloudSaves, cloud),
            item(.logsAndSettings, logs, domains: knownDomains),
        ].compactMap { $0 }
        return RemovalPlan(items: items, gameFolder: game.folder)
    }

    /// A game's folders in the cloud roots. Of a folder other games sync through too (CloudSaves.holdsOtherTitles), only this game's part: whole,
    /// it took every game's save away from every device.
    nonisolated static func cloudFolders(in roots: Set<String>, titleID id: String) -> [String] {
        roots.flatMap { CloudFolders.knownGameFolders(in: URL(fileURLWithPath: $0), titleID: id).map(\.path) }
            .map { CloudSaves.holdsOtherTitles($0, titleID: id) ? $0 + "/" + id.uppercased() : $0 }.sorted()
    }

    /// A preferences domain's file: ~/Library/Preferences/<domain>.plist.
    nonisolated static func preferencesFile(_ domain: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        home.appending(path: "Library/Preferences/\(domain).plist").path
    }

    /// A path with its links resolved, to compare folders named in different ways (`/tmp` and `/private/tmp`).
    nonisolated static func canonical(_ path: String) -> String { URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL.path }

    /// An archive and the rest of its volumes: Game.part1.rar → Game.part2.rar…, Game.rar → Game.r00…, Game.7z.001 → Game.7z.002…
    nonisolated static func archiveParts(_ path: String) -> [String] {
        let url = URL(filePath: path)
        let name = url.lastPathComponent
        let folder = url.deletingLastPathComponent()
        let patterns: [String]
        if let range = name.range(of: #"\.part\d+\.rar$"#, options: [.regularExpression, .caseInsensitive]) {
            patterns = ["^" + NSRegularExpression.escapedPattern(for: String(name[..<range.lowerBound])) + #"\.part\d+\.rar$"#]
        } else if let range = name.range(of: #"\.\d{3}$"#, options: .regularExpression) {
            patterns = ["^" + NSRegularExpression.escapedPattern(for: String(name[..<range.lowerBound])) + #"\.\d{3}$"#]
        } else if let range = name.range(of: #"\.rar$"#, options: [.regularExpression, .caseInsensitive]) {
            patterns = ["^" + NSRegularExpression.escapedPattern(for: String(name[..<range.lowerBound])) + #"\.r(ar|\d{2})$"#]
        } else {
            return [path]
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let parts = names.filter { n in patterns.contains { n.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil } }
        return ([name] + parts.filter { $0 != name }).map { folder.appending(path: $0).path }
    }
}
