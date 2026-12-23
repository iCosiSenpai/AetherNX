import Foundation

/// `game.json` in a game's folder of iCloud Drive › AetherNX: what the iPhone and iPad companion lists the game by, its name and picture rather than
/// its title ID (docs/companion.md, game.json). Studio is its only writer: after every library scan and when a game's cloud folder is chosen.
enum GameManifest {
    static let fileName = "game.json"
    static let format = 1

    struct Contents: Codable, Equatable {
        var format: Int
        var name: String
        var titleId: String
        var version: String?
        var icon: String?
        var bundleId: String?
    }

    /// What one game's folder gets, taken on the main actor and written off it.
    struct Item: Sendable {
        var folder: String
        var contents: Contents
        /// The picture to copy beside it, as Studio shows it.
        var iconSource: String?
    }

    /// The game's folder in iCloud Drive › AetherNX, or nil when it has none. `macSetting` is its Mac app's cloud saves setting (nil when the game is
    /// not built for this Mac): that folder when it is in one of the cloud roots of the layout (CloudSaves.isProviderRoot). A folder picked by hand
    /// elsewhere gets nothing, whatever the folder above it is called: the engine's own is called AetherNX, and an `icon.png` of the person's there
    /// was removed for the game's `icon.jpg`. A game with no Mac app takes the folder the library's setting gives it.
    static func folder(macSetting: CloudSaves.Setting?, libraryFolder: String, gameName: String, titleID: String? = nil, claimed: [String: String] = [:],
                       home: String = NSHomeDirectory()) -> String? {
        let candidate: String
        if let macSetting {
            guard let folder = macSetting.folder else { return nil }
            candidate = folder
        } else {
            candidate = CloudSaves.libraryTarget(libraryFolder, gameName: gameName, titleID: titleID, claimed: claimed, home: home)
        }
        let path = (candidate as NSString).standardizingPath
        return !candidate.isEmpty && CloudSaves.isProviderRoot((path as NSString).deletingLastPathComponent, home: home) ? path : nil
    }

    /// The file's bytes: sorted keys, so two Macs with the same library write the same file.
    static func encode(_ contents: Contents) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return ((try? encoder.encode(contents)) ?? Data()) + Data("\n".utf8)
    }

    /// The picture's name in the game's folder: icon.jpg or icon.png, after the source's kind.
    static func iconName(for source: String) -> String {
        ["png"].contains((source as NSString).pathExtension.lowercased()) ? "icon.png" : "icon.jpg"
    }

    /// Writes the picture and the file where they changed; returns whether anything was written. Nothing is written when the content is the same,
    /// so iCloud carries nothing new while the library stays the same. The game's folder is made only where its parent is there (D-C2,
    /// CloudSaves.makeFolder). A picture that could not be written is not named, and the one before it stays (D-G6).
    @discardableResult
    static func write(_ item: Item) -> Bool {
        let fm = FileManager.default
        guard !Library.isReadOnly, CloudSaves.makeFolder(item.folder) else { return false }
        var contents = item.contents
        var changed = false
        if let source = item.iconSource, let picture = try? Data(contentsOf: URL(filePath: source)), !picture.isEmpty {
            let name = iconName(for: source)
            let dest = (item.folder as NSString).appendingPathComponent(name)
            var stored = (try? Data(contentsOf: URL(filePath: dest))) == picture
            if !stored {
                stored = (try? picture.write(to: URL(filePath: dest), options: .atomic)) != nil
                changed = stored || changed
            }
            if stored {
                for other in ["icon.jpg", "icon.png"] where other != name {
                    try? fm.removeItem(atPath: (item.folder as NSString).appendingPathComponent(other))
                }
                contents.icon = name
            } else {
                contents.icon = ["icon.jpg", "icon.png"].first { $0 != name && fm.fileExists(atPath: (item.folder as NSString).appendingPathComponent($0)) }
            }
        } else {
            contents.icon = nil
        }
        let data = encode(contents)
        let file = URL(filePath: (item.folder as NSString).appendingPathComponent(fileName))
        if (try? Data(contentsOf: file)) != data {
            changed = (try? data.write(to: file, options: .atomic)) != nil || changed
        }
        return changed
    }
}

extension AppModel {
    /// The game.json of every game with a folder in iCloud Drive › AetherNX, written off the main thread (a file iCloud has not downloaded yet makes
    /// its read wait).
    func publishManifests(_ only: [Game]? = nil) {
        guard !Library.isReadOnly else { return }
        let library = UserDefaults.standard.string(forKey: Pref.cloudSavesFolder) ?? ""
        var items: [GameManifest.Item] = []
        // The folders the Mac apps' settings give, first: a game known only on a device whose name one of them has takes `<name> [<ID>]`
        let settings: [String: CloudSaves.Setting] = Dictionary(games.compactMap { game in
            guard game.macApp != nil, let domain = CloudSaves.domain(for: game) else { return nil }
            return (game.id, CloudSaves.setting(domain: domain))
        }, uniquingKeysWith: { first, _ in first })
        var claimed: [String: String] = [:]
        /// Folders several games sync through (one picked by hand for all of them): no game's own, so no game.json says it is one's
        var shared: Set<String> = []
        for game in games {
            guard let id = game.titleId?.uppercased(), let folder = settings[game.id]?.folder.map({ ($0 as NSString).standardizingPath }) else { continue }
            if let other = claimed.updateValue(id, forKey: folder), other != id { shared.insert(folder) }
        }
        for game in (only ?? games).sorted(by: { ($0.titleId ?? "") < ($1.titleId ?? "") }) {
            guard let id = game.titleId, game.macApp != nil || game.deviceInstall != nil || !game.ipas.isEmpty else { continue }
            let setting = game.macApp == nil ? nil : settings[game.id]
            if game.macApp != nil && setting == nil { continue }
            guard let folder = GameManifest.folder(macSetting: setting, libraryFolder: library, gameName: game.name, titleID: id, claimed: claimed),
                  !shared.contains(folder) else { continue }
            if setting == nil { claimed[folder] = id.uppercased() }
            // A game installed only on a device: its folder, with Mods and Cheats, made the first time (applyCloudSavesFolder makes the Mac apps')
            if game.macApp == nil, !FileManager.default.fileExists(atPath: folder) {
                guard CloudSaves.makeFolder(folder) else { continue }   // its cloud root is not there now (iCloud Drive off): nothing to describe
                GameExtras.prepare(folder: folder, game: game)
            }
            let contents = GameManifest.Contents(format: GameManifest.format, name: game.name, titleId: id.uppercased(), version: game.displayVersion,
                                                 icon: nil, bundleId: game.deviceInstall?.bundleId)
            items.append(.init(folder: folder, contents: contents, iconSource: artwork.icon(for: game)))
        }
        guard !items.isEmpty else { return }
        Task.detached(priority: .utility) {
            for item in items { GameManifest.write(item) }
        }
    }
}
