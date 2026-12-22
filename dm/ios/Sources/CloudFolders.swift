import Foundation

/// The cloud save layout shared by Studio, the Mac launcher and the iPhone and iPad launcher (docs/frontends.md, The cloud saves folder):
///
///     <root>/AetherNX/<game name>/                 the game's folder (game.json, Mods, Cheats, Backups, the picture)
///     <root>/AetherNX/<game name>/<title ID>/save.dmsync
///
/// `<root>` is iCloud Drive's container or com~apple~CloudDocs, or a Google Drive My Drive. A second game of one name takes
/// `<game name> [<title ID>]`. The engine syncs through `<game folder>/<title ID>/save.dmsync` (dm/host/save_sync.c).
///
/// Older layouts are moved into it here, by `settle`: `<root>/<title ID>/`, a managed `<game name>/save.dmsync` (with the marker), and a
/// `save.dmsync` that another device's older app still writes beside them. A move happens only into a vacant place, and never over a save:
/// where both places hold one, both stay where they are and the report says so. A file iCloud or Google Drive has not brought to this Mac
/// yet is waiting, not absent: it is neither moved nor replaced.
enum CloudFolders {
    static let containerID = "iCloud.io.github.icosisenpai.horizonnative"
    static let marker = ".aethernx-title"
    /// The folder every cloud root has for AetherNX: its name and icon are the app's in the Finder.
    static let rootName = "AetherNX"

    static func drive(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }

    static func native(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Mobile Documents/iCloud~io~github~icosisenpai~horizonnative/Documents", isDirectory: true)
    }

    /// iCloud Drive › HorizonNative Saves: where the engine's `icloud` value and older builds' Studio kept the saves (`DM_SAVE_SYNC=icloud`).
    static func legacyDrive(home: String = NSHomeDirectory()) -> URL {
        drive(home: home).appendingPathComponent("HorizonNative Saves", isDirectory: true)
    }

    static func accessible(_ root: URL, fileManager: FileManager = .default) -> Bool {
        var directory: ObjCBool = false
        return fileManager.fileExists(atPath: root.path, isDirectory: &directory)
            && directory.boolValue && fileManager.isReadableFile(atPath: root.path) && fileManager.isWritableFile(atPath: root.path)
    }

    /// Whether a folder is a cloud root of AetherNX: the app's container, or a folder named AetherNX (iCloud Drive, My Drive, a mirror).
    static func isRoot(_ folder: URL, home: String = NSHomeDirectory()) -> Bool {
        let path = folder.standardizedFileURL.path
        return path == native(home: home).standardizedFileURL.path || folder.lastPathComponent == rootName
    }

    static func folderName(_ name: String) -> String {
        let separators = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:"))
        let cleaned = name.components(separatedBy: separators).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var length = 0
        let bounded = cleaned.prefix { character in
            length += String(character).utf8.count
            return length <= 180
        }
        return bounded.isEmpty ? "Game" : String(bounded)
    }

    static func owns(_ folder: URL, titleID: String) -> Bool {
        let value = try? String(contentsOf: folder.appendingPathComponent(marker), encoding: .utf8)
        return value == titleID.uppercased() + "\n"
    }

    static func existingLegacyContents(in folder: URL, titleID: String, fileManager fm: FileManager = .default) -> Bool {
        if fm.fileExists(atPath: folder.appendingPathComponent(titleID).path) { return true }
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("game.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return (manifest["titleId"] as? String)?.uppercased() == titleID
    }

    static func destinations(primary: String, fallback: String?, name: String, titleID: String) -> (primary: URL?, fallback: URL?) {
        func resolve(_ path: String?) -> URL? {
            guard let path, !path.isEmpty else { return nil }
            return try? game(in: URL(fileURLWithPath: path, isDirectory: true), name: name, titleID: titleID)
        }
        return (resolve(primary), fallback == primary ? nil : resolve(fallback))
    }

    static func knownGameFolders(in root: URL, titleID: String) -> [URL] {
        (try? gameFolders(in: root, titleID: titleID.uppercased(), fileManager: .default)) ?? []
    }

    private static func gameFolders(in root: URL, titleID: String, fileManager fm: FileManager) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let entries = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        return try entries.compactMap { entry in
            let values = try entry.resourceValues(forKeys: keys)
            guard values.isDirectory == true, values.isSymbolicLink != true else { return nil }
            let name = entry.lastPathComponent
            guard name == titleID || owns(entry, titleID: titleID) || existingLegacyContents(in: entry, titleID: titleID, fileManager: fm) else { return nil }
            return root.appendingPathComponent(name, isDirectory: true)
        }
    }

    // MARK: Files that are not here yet

    /// The save file names the engine writes in a title's folder: `save.dmsync` and the other local users' `save_userN.dmsync`.
    static func isSaveName(_ name: String) -> Bool {
        name == "save.dmsync" || (name.hasPrefix("save_user") && name.hasSuffix(".dmsync") && name.count > "save_user.dmsync".count)
    }

    /// The name iCloud Drive gives a file it has not downloaded: `.name.icloud`, beside where the file is.
    static func placeholder(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
    }

    /// A file is waiting when its contents are not on this Mac: an iCloud placeholder stands for it, or the file is dataless (a Google Drive
    /// stream, or an iCloud file that is not downloaded). Such a file is not absent: nothing is moved or made in its place.
    static func isWaiting(_ url: URL) -> Bool {
        if FileManager.default.fileExists(atPath: placeholder(for: url).path) { return true }
        if let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus,
           status == .notDownloaded { return true }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return info.st_flags & 0x4000_0000 != 0   // SF_DATALESS: the contents are not local
    }

    /// Something is in this place: the file, its iCloud placeholder, or a folder.
    static func present(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) || FileManager.default.fileExists(atPath: placeholder(for: url).path)
    }

    /// Whether a folder has its own icon in the Finder (the custom-icon flag of its FinderInfo, which NSWorkspace.setIcon sets): the icon is
    /// given once, so a folder that has one is not given it again at each start.
    static func hasCustomIcon(_ url: URL) -> Bool {
        var info = [UInt8](repeating: 0, count: 32)
        let size = getxattr(url.path, "com.apple.FinderInfo", &info, info.count, 0, XATTR_NOFOLLOW)
        guard size >= 10 else { return false }
        return (UInt16(info[8]) << 8 | UInt16(info[9])) & 0x0400 != 0   // kHasCustomIcon, in fdFlags (big-endian)
    }

    // MARK: Moves

    /// One file or folder `settle` moved: its old and new path.
    struct Move: Equatable {
        let from: String
        let to: String
    }

    /// What `settle` did. A save in `kept` is still in its own place, and so is any file in `waiting` or `failed`: nothing is replaced or lost.
    struct Settlement: Equatable {
        var moved: [Move] = []
        var kept: [String] = []
        var waiting: [String] = []
        var failed: [String] = []

        var changed: Bool { !moved.isEmpty }
        var needsAttention: Bool { !kept.isEmpty || !waiting.isEmpty || !failed.isEmpty }
    }

    /// Renames one file or folder in place, coordinated so iCloud Drive does not sync it half-renamed. `moveItem` never replaces: the caller
    /// checked the place is vacant.
    private static func move(_ from: URL, to: URL, _ fm: FileManager) throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?, moveError: Error?
        coordinator.coordinate(writingItemAt: from, options: .forMoving, writingItemAt: to, options: [], error: &coordinationError) { source, destination in
            do { try fm.moveItem(at: source, to: destination) } catch { moveError = error }
        }
        if let error = coordinationError ?? moveError { throw error }
    }

    /// Copies one file or folder to a vacant place, coordinated, and checks the copy against the original. `copyItem` never replaces. A copy
    /// that does not match is removed (it is this run's own, and would otherwise be read as a save); the original is never touched.
    private static func copy(_ from: URL, to: URL, _ fm: FileManager) throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?, copyError: Error?
        coordinator.coordinate(readingItemAt: from, options: [], writingItemAt: to, options: [], error: &coordinationError) { source, destination in
            do { try fm.copyItem(at: source, to: destination) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
        guard identical(from, to, fm) else {
            try? fm.removeItem(at: to)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// Two files with the same bytes, or two folders with the same entries, all the same; a placeholder that is not downloaded is not the same.
    static func identical(_ a: URL, _ b: URL, _ fm: FileManager = .default) -> Bool {
        var aIsFolder: ObjCBool = false, bIsFolder: ObjCBool = false
        guard fm.fileExists(atPath: a.path, isDirectory: &aIsFolder), fm.fileExists(atPath: b.path, isDirectory: &bIsFolder),
              aIsFolder.boolValue == bIsFolder.boolValue, !isWaiting(a), !isWaiting(b) else { return false }
        if aIsFolder.boolValue {
            guard let names = try? fm.contentsOfDirectory(atPath: a.path), let other = try? fm.contentsOfDirectory(atPath: b.path),
                  names.sorted() == other.sorted() else { return false }
            return names.allSatisfy { identical(a.appendingPathComponent($0), b.appendingPathComponent($0), fm) }
        }
        guard let x = fm.contents(atPath: a.path), let y = fm.contents(atPath: b.path) else { return false }
        return x == y
    }

    /// The name an old copy is set aside under: the same folder, `<name>.migrated-<time>`, never an existing name. Such a name is not a save and
    /// is never migrated again, so a second run finds nothing to do.
    private static func asideURL(_ url: URL, _ fm: FileManager) -> URL {
        let stamp = String(Int(Date().timeIntervalSince1970))
        var candidate = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".migrated-" + stamp)
        var number = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".migrated-" + stamp + "-\(number)")
            number += 1
        }
        return candidate
    }

    /// Whether a name is one the migration already set aside.
    static func isSetAside(_ name: String) -> Bool { name.contains(".migrated-") }

    /// The name of a file iCloud Drive has not downloaded (`.save.dmsync.icloud`), as the file itself is named; any other name as it is.
    private static func realName(_ name: String) -> String {
        guard name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > 8 else { return name }
        return String(name.dropFirst().dropLast(7))
    }

    /// Brings the saves and the folder contents of a title's other places into its game folder, by the layout above. `sources` are the title's
    /// other folders in the same root (`<root>/<title ID>`, a duplicate `<game name> [<title ID>]`, a managed `<game name>` holding the save
    /// directly), and any extra folder (the old iCloud Drive › HorizonNative Saves). Idempotent: a second run finds nothing to move. Never
    /// throws: what could not be done is in the result, and the save stays where it is.
    @discardableResult
    static func settle(game: URL, titleID: String, sources: [URL] = [], fileManager fm: FileManager = .default) -> Settlement {
        var result = Settlement()
        let id = titleID.uppercased()
        guard isTitleID(id), accessible(game.deletingLastPathComponent(), fileManager: fm) else { return result }
        let target = game.standardizedFileURL
        let titleFolder = target.appendingPathComponent(id, isDirectory: true)
        var pending: [(from: URL, to: URL)] = []   // saves of any place, then a title-ID folder's other entries
        var emptied: [URL] = []                    // title-ID folders of the layout before this one: removed once empty
        for source in sources.map(\.standardizedFileURL) where source.path != target.path && source.path != titleFolder.path {
            guard let names = try? fm.contentsOfDirectory(atPath: source.path) else { continue }
            let titleNamed = source.lastPathComponent == id
            if titleNamed { emptied.append(source) }
            for name in names.sorted() {
                let real = realName(name)
                if isSaveName(real) {
                    pending.append((source.appendingPathComponent(real), titleFolder.appendingPathComponent(real)))
                } else if titleNamed, !name.hasPrefix("."), name != "Icon\r", !isSetAside(name) {
                    pending.append((source.appendingPathComponent(name), target.appendingPathComponent(name)))
                }
            }
        }
        // A managed folder kept its save directly in the game folder
        for name in ((try? fm.contentsOfDirectory(atPath: target.path)) ?? []).sorted() where isSaveName(realName(name)) {
            pending.append((target.appendingPathComponent(realName(name)), titleFolder.appendingPathComponent(realName(name))))
        }
        for (from, to) in pending {
            if isWaiting(from) { result.waiting.append(from.path); continue }
            guard present(from) else { continue }
            do {
                if present(to) {
                    // The copy of an earlier run that stopped before the set-aside: the same bytes, so only the old one is set aside. Another
                    // save there: both stay (a title's own place wins, and nothing is picked by date).
                    guard identical(from, to, fm) else { result.kept.append(from.path); continue }
                    try move(from, to: asideURL(from, fm), fm)
                    result.moved.append(Move(from: from.path, to: to.path))
                    continue
                }
                if !fm.fileExists(atPath: to.deletingLastPathComponent().path) {
                    try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: false)
                }
                try copy(from, to: to, fm)                     // copied and checked first
                try move(from, to: asideURL(from, fm), fm)     // then the old one is set aside, never deleted
                result.moved.append(Move(from: from.path, to: to.path))
            } catch {
                result.failed.append(from.path)
            }
        }
        for folder in emptied where ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty {
            try? fm.removeItem(at: folder)
        }
        if !result.moved.isEmpty, !owns(target, titleID: id), fm.fileExists(atPath: target.path) {
            try? Data((id + "\n").utf8).write(to: target.appendingPathComponent(marker), options: .atomic)
        }
        return result
    }

    /// The same, for the folder a game's cloud folder is (its own folder in a root, or a picked one): the title's other places in its root.
    /// Only the folders of AetherNX's layout are taken: a folder picked by hand is never moved from or into (`isRoot`).
    @discardableResult
    static func settleGameFolder(_ game: URL, titleID: String, extra: [URL] = [], fileManager fm: FileManager = .default) -> Settlement {
        let root = game.deletingLastPathComponent()
        // A title-ID folder is a folder of the layout before, never a game folder: the folder the engine takes as the title's own
        guard isRoot(root), game.lastPathComponent.uppercased() != titleID.uppercased() else { return Settlement() }
        let others = knownGameFolders(in: root, titleID: titleID).filter { $0.standardizedFileURL.path != game.standardizedFileURL.path }
        return settle(game: game, titleID: titleID, sources: others + extra, fileManager: fm)
    }

    static func isTitleID(_ id: String) -> Bool {
        id.utf8.count == 16 && id.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) })
    }

    /// Find a managed folder even after a game is renamed, and make its game folder (`<root>/<name>`, or `<name> [<title ID>]`) where it is not.
    /// The folder is found by its marker or its `game.json`; the layouts before this one are settled into it (`settleGameFolder`). A folder with
    /// the same name that is not the game's own is left alone: the game takes the `[<title ID>]` name instead.
    static func game(in root: URL, name: String, titleID: String, fileManager fm: FileManager = .default) throws -> URL {
        let root = root.resolvingSymlinksInPath()
        let id = titleID.uppercased()
        guard isTitleID(id), accessible(root, fileManager: fm) else { throw CocoaError(.fileWriteNoPermission) }
        let title = folderName(name)
        let named = root.appendingPathComponent(title, isDirectory: true)
        let alternate = root.appendingPathComponent("\(title) [\(id)]", isDirectory: true)
        let known = try gameFolders(in: root, titleID: id, fileManager: fm)
        let owned = known.filter { $0.lastPathComponent != id }
        let target: URL
        if let existing = owned.first(where: { $0 == named || $0 == alternate }) ?? owned.sorted(by: { $0.path < $1.path }).first {
            target = existing
        } else if !fm.fileExists(atPath: named.path) {
            target = named
        } else if !fm.fileExists(atPath: alternate.path) {
            target = alternate
        } else {
            throw CocoaError(.fileWriteFileExists)
        }
        if !fm.fileExists(atPath: target.path) {
            guard (try? fm.createDirectory(at: target, withIntermediateDirectories: false)) != nil else { throw CocoaError(.fileWriteNoPermission) }
        }
        if !owns(target, titleID: id) {
            try Data((id + "\n").utf8).write(to: target.appendingPathComponent(marker), options: .atomic)
        }
        // The root is the one the caller gave (a provider's folder, or a test's): its title's other places are settled into the game folder
        let others = known.filter { $0.standardizedFileURL.path != target.standardizedFileURL.path }
        settle(game: target, titleID: id, sources: others, fileManager: fm)
        return target
    }

    /// The `<game folder>/<title ID>` folder the engine syncs through.
    static func saveFolder(gameFolder: URL, titleID: String) -> URL {
        gameFolder.appendingPathComponent(titleID.uppercased(), isDirectory: true)
    }
}

#if os(iOS)
// The iOS launcher passes its own signed container's Documents directory.
@_cdecl("dm_cloud_named_game")
func dmCloudNamedGame(_ root: UnsafePointer<CChar>, _ name: UnsafePointer<CChar>, _ id: UnsafePointer<CChar>,
                      _ out: UnsafeMutablePointer<CChar>, _ capacity: Int32) -> Int32 {
    do {
        let folder = try CloudFolders.game(in: URL(fileURLWithPath: String(cString: root)),
                                           name: String(cString: name), titleID: String(cString: id))
        let bytes = Array(folder.path.utf8CString)
        guard bytes.count <= capacity else { return 0 }
        bytes.withUnsafeBufferPointer { out.update(from: $0.baseAddress!, count: bytes.count) }
        return 1
    } catch {
        fputs("launcher: keeping the existing iCloud save layout (\(error.localizedDescription))\n", stderr)
        return 0
    }
}
#endif
