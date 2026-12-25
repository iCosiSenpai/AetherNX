import Foundation

/// A game the Companion holds and runs inside itself (docs/companion.md, Games inside the Companion): its code is a framework the Mac built, and its
/// files, saves and log are in a folder of its own.
struct HeldGame: Identifiable, Equatable, Sendable {
    var titleId: String
    var name: String
    var version: String?
    /// `<title ID>.framework`: from the Mac's copy in Documents, else packed in the app.
    var framework: URL
    /// `Documents/Games/<title ID>`: the game's files, saves and log.
    var home: URL
    var iconURL: URL?
    /// Whether the game's files are here. Without them the game opens and says how far their copy is.
    var hasFiles: Bool
    var id: String { titleId }

    /// The library that dlopen takes.
    var library: URL { framework.appending(path: "DmIOS") }
}

enum HeldGames {
    static let folder = "Games"

    /// The games in `Documents/Games` and the ones packed in the app's Frameworks (an IPA with games inside), by name. A game in both runs from Documents,
    /// which the Mac updates without installing the app again.
    static func scan(documents: URL, frameworks: URL?) -> [HeldGame] {
        let fm = FileManager.default
        var found: [String: HeldGame] = [:]
        if let frameworks {
            for name in (try? fm.contentsOfDirectory(atPath: frameworks.path)) ?? [] {
                if let game = read(frameworks.appending(path: name), documents: documents) { found[game.titleId] = game }
            }
        }
        let games = documents.appending(path: folder)
        for title in (try? fm.contentsOfDirectory(atPath: games.path)) ?? [] where TitleID.isValid(title) {
            if let game = read(games.appending(path: title).appending(path: title + ".framework"), documents: documents) { found[game.titleId] = game }
        }
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// One framework, or nil for one that is not a game's: its Info.plist names the title, and the folder is named by it.
    static func read(_ framework: URL, documents: URL) -> HeldGame? {
        guard framework.pathExtension == "framework", let data = try? Data(contentsOf: framework.appending(path: "Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let title = (info["DMTitleID"] as? String)?.uppercased(), TitleID.isValid(title),
              framework.deletingPathExtension().lastPathComponent.uppercased() == title else { return nil }
        let fm = FileManager.default
        guard fm.fileExists(atPath: framework.appending(path: "DmIOS").path) else { return nil }
        let home = documents.appending(path: folder).appending(path: title), icon = framework.appending(path: "dm/icon.jpg")
        let files = [home.appending(path: "romfs.img"), framework.appending(path: "romfs.img"), framework.appending(path: "romfs")]
        return HeldGame(titleId: title, name: info["CFBundleDisplayName"] as? String ?? title, version: info["CFBundleShortVersionString"] as? String,
                        framework: framework, home: home, iconURL: fm.fileExists(atPath: icon.path) ? icon : nil,
                        hasFiles: files.contains { fm.fileExists(atPath: $0.path) })
    }

    /// What the player made with a game, beside its saves: screenshots, the SD card, Miis and amiibo (`system`), mods and cheats. The Mac carries the same over from the
    /// game's own app (scripts/game_module.py, PLAYER_MADE; a test compares the two lists).
    static let playerMade: Set<String> = ["album", "sdmc", "system", "Mods", "Cheats", "Backups"]

    /// Everything of a save starts with its name: user 1's (`save`), users 2 to 8 (`save_user2` …), the device's (`save_device`), the list of users (`save.users`), and each
    /// one's backups and state of its cloud copy (docs/frontends.md).
    static func isKept(_ name: String) -> Bool { name.hasPrefix("save") || playerMade.contains(name) }

    /// The held games as the phone tells its Mac: with the bytes each takes. Reads the folders: off the main thread.
    static func told(_ games: [HeldGame], documents: URL) -> [LinkGame] {
        games.prefix(LinkGame.limit).map { game in
            let inside = game.framework.path.hasPrefix(documents.path)
            let parts = [game.framework, game.home.appending(path: "romfs.img"), game.home.appending(path: "aoc")]
            return LinkGame(titleId: game.titleId, name: game.name, version: game.version, size: parts.reduce(0) { $0 + bytes($1) }, fixed: inside ? nil : true)
        }
    }

    /// The Mac asked to take a game out, at `asked`: what became of it (LinkLine.state of `removed`).
    static func remove(_ title: String, asked: Date, among games: [HeldGame], documents: URL) -> String {
        guard let game = games.first(where: { $0.titleId == title.uppercased() }) else { return "absent" }
        guard game.framework.path.hasPrefix(documents.path) else { return "fixed" }
        // The folder's own date: the Mac made it again if it installed the game since
        let made = (try? FileManager.default.attributesOfItem(atPath: game.framework.path)[.modificationDate] as? Date) ?? .distantPast
        guard made <= asked else { return "newer" }
        return remove(game) ? "done" : "failed"
    }

    private static func bytes(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey]
        func size(_ url: URL) -> Int64 {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? 0)
        }
        guard let inside = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return size(url) }
        return inside.reduce(size(url)) { total, item in total + ((item as? URL).map(size) ?? 0) }
    }

    /// Takes a game out of the Companion: its code and files go, what the player made stays for the next time.
    @discardableResult
    static func remove(_ game: HeldGame) -> Bool {
        let fm = FileManager.default
        var ok = true
        for name in (try? fm.contentsOfDirectory(atPath: game.home.path)) ?? [] where !isKept(name) {
            if (try? fm.removeItem(at: game.home.appending(path: name))) == nil { ok = false }
        }
        return ok
    }

    /// The library's games, and the held ones it has no folder for: those keep their mods, cheats and backups in the game's own folder.
    static func merge(_ library: [GameFolder], held: [HeldGame]) -> [GameFolder] {
        let known = Set(library.compactMap { $0.titleId?.uppercased() })
        let extra = held.filter { !known.contains($0.titleId) }.map { game in
            var folder = LibraryReader.readGame(game.home) ?? GameFolder(url: game.home)
            folder.manifest = GameManifest(format: GameManifest.format, name: game.name, titleId: game.titleId, version: game.version, icon: nil, bundleId: nil)
            folder.titleId = game.titleId
            folder.iconURL = game.iconURL
            return folder
        }
        return (library + extra).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
