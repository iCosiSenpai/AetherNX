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

    /// The folder `DM_SAVE_SYNC=icloud` names (dm/host/save_sync.c has the same rule): iCloud Drive › AetherNX Saves, or the one of the engine's old name when it is there, since
    /// saves are in it. Older builds' Studio kept the saves there too.
    static func legacyDrive(home: String = NSHomeDirectory()) -> URL {
        let old = drive(home: home).appendingPathComponent(oldSaves, isDirectory: true)
        return FileManager.default.fileExists(atPath: old.path) ? old : drive(home: home).appendingPathComponent("AetherNX Saves", isDirectory: true)
    }
    private static let oldSaves = "HorizonNative Saves"

    /// The older places of a title's save that are read and never moved from: its folder in either of those.
    static func legacyFolders(titleID: String, home: String = NSHomeDirectory()) -> [URL] {
        [oldSaves, "AetherNX Saves"].map { drive(home: home).appendingPathComponent($0, isDirectory: true).appendingPathComponent(titleID.uppercased(), isDirectory: true) }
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

    /// The folder has the marker of another game: nothing of this game goes into it.
    static func belongsToAnother(_ folder: URL, titleID: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(marker).path) && !owns(folder, titleID: titleID)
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

    /// Held by a settlement and by a choice: two of them in one process never handle the same save together
    private static let settling = NSLock()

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
        /// Waiting saves the cloud service refused to fetch: they are not downloading, so a note must say so
        var refused: [String] = []
        var failed: [String] = []

        var changed: Bool { !moved.isEmpty }
        var needsAttention: Bool { !kept.isEmpty || !waiting.isEmpty || !refused.isEmpty || !failed.isEmpty }
    }

    /// Asks iCloud Drive or Google Drive for a save that is not on this Mac, and returns at once: a scan or a launch is never held for it.
    /// iCloud's request is the system's (`startDownloadingUbiquitousItem`, on the real name of a placeholder). A dataless Google Drive file is
    /// opened for reading in the background, which the File Provider answers by fetching it; the next scan finds it there or still waiting.
    /// False when neither request can be made: the save is not on this Mac and is not downloading.
    static func requestDownload(_ url: URL, fileManager fm: FileManager = .default) -> Bool {
        var real = url
        if url.pathExtension == "icloud", url.lastPathComponent.hasPrefix(".") {
            real = url.deletingLastPathComponent().appendingPathComponent(realName(url.lastPathComponent))
        }
        if (try? fm.startDownloadingUbiquitousItem(at: real)) != nil { return true }
        guard fm.fileExists(atPath: url.path) else { return false }
        DispatchQueue.global(qos: .utility).async {
            if let handle = try? FileHandle(forReadingFrom: url) {
                _ = try? handle.read(upToCount: 1)
                try? handle.close()
            }
        }
        return true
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

    /// Copies one file or folder to a vacant place, coordinated, and checks the copy against the original. The copy is made under a hidden name
    /// beside its place and takes its name only once it is checked: a copy cut short (a crash, a power cut) is never read as a save, and the
    /// next one starts over. The original is never touched.
    private static func copy(_ from: URL, to: URL, _ fm: FileManager) throws {
        let stage = to.deletingLastPathComponent().appendingPathComponent(".aethernx-copying-" + to.lastPathComponent)
        if fm.fileExists(atPath: stage.path) { try fm.removeItem(at: stage) }   // a copy of an earlier run that was cut short
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?, copyError: Error?
        coordinator.coordinate(readingItemAt: from, options: [], error: &coordinationError) { source in
            do { try fm.copyItem(at: source, to: stage) } catch { copyError = error }
        }
        do {
            if let error = coordinationError ?? copyError { throw error }
            guard identical(from, stage, fm) else { throw CocoaError(.fileWriteUnknown) }
            try move(stage, to: to, fm)
        } catch {
            try? fm.removeItem(at: stage)
            throw error
        }
    }

    // MARK: Saves that are copied and stay

    /// The saves of a copy-only folder (legacyDrive) that this game folder has already dealt with, one line each:
    /// `<file name> <size> <time>`. The original stays where it is, so without this a game that saved since would be told of two saves for ever.
    private static let copiedRecord = ".aethernx-copied"

    private static func stampLine(_ save: URL, _ fm: FileManager) -> String? {
        guard let attributes = try? fm.attributesOfItem(atPath: save.path), let size = attributes[.size] as? NSNumber,
              let time = attributes[.modificationDate] as? Date else { return nil }
        return "\(save.lastPathComponent) \(size.int64Value) \(Int(time.timeIntervalSince1970))"
    }

    private static func isSettledOriginal(_ save: URL, game: URL, _ fm: FileManager) -> Bool {
        guard let line = stampLine(save, fm), let text = try? String(contentsOf: game.appendingPathComponent(copiedRecord), encoding: .utf8) else { return false }
        return text.split(separator: "\n").contains(Substring(line))
    }

    private static func recordOriginal(_ save: URL, game: URL, _ fm: FileManager) {
        guard let line = stampLine(save, fm) else { return }
        let record = game.appendingPathComponent(copiedRecord)
        var lines = ((try? String(contentsOf: record, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        lines.removeAll { $0.hasPrefix(save.lastPathComponent + " ") }
        try? Data((lines + [line]).joined(separator: "\n").appending("\n").utf8).write(to: record, options: .atomic)
    }

    /// The name of a file iCloud Drive has not downloaded (`.save.dmsync.icloud`), as the file itself is named; any other name as it is.
    private static func realName(_ name: String) -> String {
        guard name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > 8 else { return name }
        return String(name.dropFirst().dropLast(7))
    }

    /// Two files with the same bytes, or two folders with the same entries, all the same; a placeholder that is not downloaded is not the same.
    /// Files are compared in pieces of 1 MB, so a large save is not held in memory.
    static func identical(_ a: URL, _ b: URL, _ fm: FileManager = .default) -> Bool {
        var aIsFolder: ObjCBool = false, bIsFolder: ObjCBool = false
        guard fm.fileExists(atPath: a.path, isDirectory: &aIsFolder), fm.fileExists(atPath: b.path, isDirectory: &bIsFolder),
              aIsFolder.boolValue == bIsFolder.boolValue, !isWaiting(a), !isWaiting(b) else { return false }
        if aIsFolder.boolValue {
            guard let names = try? fm.contentsOfDirectory(atPath: a.path), let other = try? fm.contentsOfDirectory(atPath: b.path),
                  names.sorted() == other.sorted() else { return false }
            return names.allSatisfy { identical(a.appendingPathComponent($0), b.appendingPathComponent($0), fm) }
        }
        guard let x = try? FileHandle(forReadingFrom: a), let y = try? FileHandle(forReadingFrom: b) else { return false }
        defer { try? x.close(); try? y.close() }
        // A read that fails is not the end of a file: it is not the same
        do {
            while true {
                let chunkA = try x.read(upToCount: 1 << 20) ?? Data()
                let chunkB = try y.read(upToCount: 1 << 20) ?? Data()
                if chunkA != chunkB { return false }
                if chunkA.isEmpty { return true }
            }
        } catch {
            return false
        }
    }

    /// A name no entry of the folder has yet: `<base>`, then `<stem> 2.<ext>`, `<stem> 3.<ext>`...
    private static func freeName(in folder: URL, _ base: String, _ fm: FileManager) -> URL {
        var candidate = folder.appendingPathComponent(base)
        let ext = (base as NSString).pathExtension
        let stem = ext.isEmpty ? base : String(base.dropLast(ext.count + 1))
        var number = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)")
            number += 1
        }
        return candidate
    }

    /// Brings the saves and the folder contents of a title's other places into its game folder, by the layout above. `sources` are the title's
    /// other folders in the same root (`<root>/<title ID>`, a duplicate `<game name> [<title ID>]`, a managed `<game name>` holding the save
    /// directly). Each old save is copied to `<game>/<ID>/save.dmsync`, the copy is checked byte for byte, and then the old copy is moved into
    /// `<game>/Backups/` as `migrated <time> <ID>.dmsync`, a backup the companion lists; other old entries of an ID folder go to
    /// `<game>/Old copies/<ID>/`. A `copyOnly` folder (legacyDrive) gives its save and keeps its own copy.
    /// Nothing is deleted except a title-ID folder that is empty afterwards. Idempotent: a second run finds nothing to do. Never throws: what
    /// could not be done is in the result, and the save stays where it is.
    @discardableResult
    static func settle(game: URL, titleID: String, sources: [URL] = [], copyOnly: [URL] = [], fileManager fm: FileManager = .default) -> Settlement {
        var result = Settlement()
        let id = titleID.uppercased()
        guard isTitleID(id), accessible(game.deletingLastPathComponent(), fileManager: fm) else { return result }
        let target = game.standardizedFileURL
        guard !belongsToAnother(target, titleID: id) else { return result }
        settling.lock()
        defer { settling.unlock() }
        let titleFolder = target.appendingPathComponent(id, isDirectory: true)
        let backups = target.appendingPathComponent("Backups", isDirectory: true)
        let oldCopies = target.appendingPathComponent("Old copies", isDirectory: true).appendingPathComponent(id, isDirectory: true)
        let stamp = String(Int(Date().timeIntervalSince1970))
        // from, the place in the layout, and where the old copy goes once the new one is checked (nil: the original stays)
        var pending: [(from: URL, to: URL, asideFolder: URL?, asideName: String?)] = []
        var emptied: [URL] = []   // title-ID folders of the layout before: removed once empty
        func collect(_ source: URL, keepsOriginal: Bool) {
            guard let names = try? fm.contentsOfDirectory(atPath: source.path) else { return }
            let titleNamed = source.lastPathComponent == id
            if titleNamed, !keepsOriginal { emptied.append(source) }
            for name in names.sorted() {
                let real = realName(name)
                if isSaveName(real) {
                    pending.append((source.appendingPathComponent(real), titleFolder.appendingPathComponent(real),
                                    keepsOriginal ? nil : backups, keepsOriginal ? nil : "migrated \(stamp) \(id).dmsync"))
                } else if titleNamed, !keepsOriginal, !name.hasPrefix("."), name != "Icon\r" {
                    pending.append((source.appendingPathComponent(name), target.appendingPathComponent(name), oldCopies, name))
                }
            }
        }
        for source in sources.map(\.standardizedFileURL) where source.path != target.path && source.path != titleFolder.path { collect(source, keepsOriginal: false) }
        for source in copyOnly.map(\.standardizedFileURL) where source.path != target.path && source.path != titleFolder.path { collect(source, keepsOriginal: true) }
        // A managed folder kept its save directly in the game folder: that save is an old copy too
        for name in ((try? fm.contentsOfDirectory(atPath: target.path)) ?? []).sorted() where isSaveName(realName(name)) {
            pending.append((target.appendingPathComponent(realName(name)), titleFolder.appendingPathComponent(realName(name)),
                            backups, "migrated \(stamp) \(id).dmsync"))
        }
        for entry in pending {
            if isWaiting(entry.from) {
                result.waiting.append(entry.from.path)
                if !requestDownload(entry.from, fileManager: fm) { result.refused.append(entry.from.path) }
                continue
            }
            guard present(entry.from) else { continue }
            if entry.asideFolder == nil, isSettledOriginal(entry.from, game: target, fm) { continue }   // copied, or chosen against, before
            // The title's own place is not downloaded yet: whether the two are the same save is not known, so nothing is moved or asked now
            if isWaiting(entry.to) {
                result.waiting.append(entry.to.path)
                if !requestDownload(entry.to, fileManager: fm) { result.refused.append(entry.to.path) }
                continue
            }
            do {
                if present(entry.to) {
                    // A copy of an earlier run that stopped before the old copy was moved: the same bytes. Another save there: both stay,
                    // and the title's own place wins (nothing is picked by date).
                    guard identical(entry.from, entry.to, fm) else { result.kept.append(entry.from.path); continue }
                    if entry.asideFolder == nil { recordOriginal(entry.from, game: target, fm); continue }   // copied before, and the original stays as it is
                } else {
                    try makeFolder(entry.to.deletingLastPathComponent(), fm)
                    try copy(entry.from, to: entry.to, fm)     // copied, and checked byte for byte
                    if entry.asideFolder == nil {
                        recordOriginal(entry.from, game: target, fm)
                        result.moved.append(Move(from: entry.from.path, to: entry.to.path))
                        continue
                    }
                }
                try makeFolder(entry.asideFolder!, fm)
                let aside = freeName(in: entry.asideFolder!, entry.asideName!, fm)
                try move(entry.from, to: aside, fm)            // the old copy is moved, never deleted
                guard identical(aside, entry.to, fm) else { result.failed.append(aside.path); continue }
                result.moved.append(Move(from: entry.from.path, to: aside.path))
            } catch {
                result.failed.append(entry.from.path)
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

    private static func makeFolder(_ folder: URL, _ fm: FileManager) throws {
        if !fm.fileExists(atPath: folder.path) { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    /// The same, for the folder a game's cloud folder is (its own folder in a root, or a picked one): the title's other places in its root.
    /// Only the folders of AetherNX's layout are taken: a folder picked by hand is never moved from or into (`isRoot`).
    @discardableResult
    static func settleGameFolder(_ game: URL, titleID: String, extra: [URL] = [], fileManager fm: FileManager = .default) -> Settlement {
        let root = game.deletingLastPathComponent()
        // A title-ID folder is a folder of the layout before, never a game folder: the folder the engine takes as the title's own
        guard isRoot(root), game.lastPathComponent.uppercased() != titleID.uppercased() else { return Settlement() }
        let others = knownGameFolders(in: root, titleID: titleID).filter { $0.standardizedFileURL.path != game.standardizedFileURL.path }
        return settle(game: game, titleID: titleID, sources: others, copyOnly: extra, fileManager: fm)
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
    // MARK: Two saves that differ: the chooser

    /// A save of a game as the chooser shows it: its file, when it was last changed, the device its header names and its size.
    struct SavePlace: Equatable {
        let url: URL
        let modified: Date?
        let device: String?
        let size: Int64
    }

    /// Why a choice was not made. Every case leaves the saves where they were, except `move`, which names the one that stays in place.
    enum SaveChoiceError: Error, Equatable {
        case gone      // the saves no longer differ, or the chosen one is not one of them
        case copy      // the chosen save could not be copied and checked: nothing changed
        case replace   // the swap into the title folder failed: both saves are where they were
        case move      // the choice is made, but an old copy could not be moved out of its place: it stays there
    }

    static func savePlace(_ url: URL, fileManager fm: FileManager = .default) -> SavePlace {
        let attributes = (try? fm.attributesOfItem(atPath: url.path)) ?? [:]
        var device: String?
        // The header names the device in 56 bytes at 80 (SaveHeader in the companion): read the first 144 bytes only
        if let handle = try? FileHandle(forReadingFrom: url) {
            let head = (try? handle.read(upToCount: 144)) ?? Data()
            try? handle.close()
            let bytes = [UInt8](head)
            if bytes.count >= 136, Array(bytes[0..<8]) == Array("DMSYNC1\n".utf8) {
                device = String(decoding: bytes[80..<136].prefix { $0 != 0 }, as: UTF8.self)
            }
        }
        return SavePlace(url: url, modified: attributes[.modificationDate] as? Date, device: device?.isEmpty == false ? device : nil,
                         size: (attributes[.size] as? NSNumber)?.int64Value ?? 0)
    }

    /// The saves of a game that differ: the title folder's (the one the game reads now) first, then each other place's save that is not the
    /// same as it: the title's own place of the root, a duplicate game folder, a managed game folder, and a copy-only folder (`extra`) not dealt
    /// with yet. Empty when the places agree or hold one save. Nothing is picked here: the chooser asks the person.
    static func conflictPlaces(game: URL, titleID: String, extra: [URL] = [], fileManager fm: FileManager = .default) -> [SavePlace] {
        let id = titleID.uppercased()
        guard isTitleID(id) else { return [] }
        let gameFolder = game.standardizedFileURL
        let target = gameFolder.appendingPathComponent(id, isDirectory: true).appendingPathComponent("save.dmsync")
        guard present(target), !isWaiting(target) else { return [] }
        let root = gameFolder.deletingLastPathComponent()
        // Only in a provider's AetherNX folder: a folder the person picked by hand has no other places of its own
        guard isRoot(root) else { return [] }
        var candidates = [root.appendingPathComponent(id, isDirectory: true).appendingPathComponent("save.dmsync")]
        for folder in knownGameFolders(in: root, titleID: id) + [gameFolder] {
            candidates.append(folder.appendingPathComponent(id, isDirectory: true).appendingPathComponent("save.dmsync"))
            candidates.append(folder.appendingPathComponent("save.dmsync"))
        }
        candidates += extra.map { $0.appendingPathComponent("save.dmsync") }.filter { !isSettledOriginal($0, game: gameFolder, fm) }
        var seen: Set<String> = [target.path]
        var places = [savePlace(target, fileManager: fm)]
        for candidate in candidates {
            let path = candidate.standardizedFileURL.path
            guard seen.insert(path).inserted, present(candidate), !isWaiting(candidate), !identical(candidate, target, fm) else { continue }
            places.append(savePlace(candidate, fileManager: fm))
        }
        return places.count > 1 ? places : []
    }

    /// Makes the save of one place the game's save. It ends in `<game>/<ID>/save.dmsync`: the save it replaces goes to `<game>/Backups/`
    /// (`replaced <time> <ID>.dmsync`). Every other place's save that is not the one chosen goes to `Backups` as `other <time> <ID>.dmsync`
    /// (copied and checked first), and the originals leave their places for `<game>/Old copies/<ID>/`; one in a copy-only folder (`extra`)
    /// stays, and is not asked about again. Each step copies and checks, or moves by renaming; nothing is deleted except a copy of this
    /// choice that did not check.
    static func choose(_ chosen: URL, game: URL, titleID: String, extra: [URL] = [], fileManager fm: FileManager = .default) throws {
        settling.lock()
        defer { settling.unlock() }
        let id = titleID.uppercased()
        let places = conflictPlaces(game: game, titleID: id, extra: extra, fileManager: fm)
        let staying = Set(extra.map { $0.appendingPathComponent("save.dmsync").standardizedFileURL.path })
        let chosenPath = chosen.standardizedFileURL.path
        guard let current = places.first, places.contains(where: { $0.url.standardizedFileURL.path == chosenPath }) else { throw SaveChoiceError.gone }
        let gameFolder = game.standardizedFileURL
        let target = current.url
        let titleFolder = target.deletingLastPathComponent()
        let backups = gameFolder.appendingPathComponent("Backups", isDirectory: true)
        let oldCopies = gameFolder.appendingPathComponent("Old copies", isDirectory: true).appendingPathComponent(id, isDirectory: true)
        let stamp = String(Int(Date().timeIntervalSince1970))
        do {
            try makeFolder(backups, fm)
            try makeFolder(oldCopies, fm)
        } catch { throw SaveChoiceError.copy }
        /// Another place's save, out of the way: a checked copy in Backups first (the chosen one has its copy in the title's place), then its original
        func putAway(_ save: URL, backup: Bool, failure: SaveChoiceError) throws {
            if backup {
                do { try copy(save, to: freeName(in: backups, "other \(stamp) \(id).dmsync", fm), fm) } catch { throw failure }
            }
            if staying.contains(save.standardizedFileURL.path) { recordOriginal(save, game: gameFolder, fm); return }
            do { try move(save, to: freeName(in: oldCopies, "save.dmsync", fm), fm) } catch { throw SaveChoiceError.move }
        }
        if target.standardizedFileURL.path == chosenPath {
            // The game keeps its save: each other one is copied to Backups, checked, and its original leaves its place
            for other in places.dropFirst() { try putAway(other.url, backup: true, failure: .copy) }
            return
        }
        // 1. The chosen save is copied beside the title's save, and checked
        let stage = freeName(in: titleFolder, "choosing.save.dmsync", fm)
        do { try copy(chosen, to: stage, fm) } catch { throw SaveChoiceError.copy }
        // 2. The save it replaces moves to Backups, and the checked copy takes the title's place. Two renames, and the first is undone when the
        //    second fails: the title folder never holds a half-made save, and nothing is deleted
        let replaced = freeName(in: backups, "replaced \(stamp) \(id).dmsync", fm)
        do {
            try move(target, to: replaced, fm)
        } catch {
            try? fm.removeItem(at: stage)   // this choice's own copy, not a save the person had
            throw SaveChoiceError.replace
        }
        do {
            try move(stage, to: target, fm)
        } catch {
            try? move(replaced, to: target, fm)   // back where it was
            throw SaveChoiceError.replace
        }
        guard identical(target, chosen, fm) else {
            try? move(replaced, to: target, fm)
            throw SaveChoiceError.replace
        }
        // 3. (the replaced save is already in Backups)
        // 4. The originals leave their places, once the title's copy is checked: the chosen one's, and each other's after its copy in Backups
        for other in places.dropFirst() {
            try putAway(other.url, backup: other.url.standardizedFileURL.path != chosenPath, failure: .move)
        }
    }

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
