import Foundation

/// A game's save backups on this Mac, in the folder the engine keeps beside the save (docs/settings.md, Cloud saves): `<save dir>/save-backups`.
///
/// The engine's cloud sync puts a save there before replacing it, as `<date> local` (this Mac's) or `<date> cloud` (iCloud Drive's), and keeps the newest
/// 10 of each; it leaves any other folder alone (dm/host/save_sync.c, is_backup). Studio adds `<date> manual` (Back Up Now) and `<date> before restore`
/// (this Mac's save, set aside by a restore), which stay until the player deletes them. Each backup holds the game's save as the engine keeps it
/// (`parts`): `save` and `save_device` with their size notes, and the other local users' saves (`save_user2` … `save_user8`) with the users'
/// registry (`save.users`, docs/frontends.md, Local users). The engine's own backups hold the first user's save only.
enum SaveBackups {
    /// The first user's save and the device save (a backup holds one of them at least), and their size notes.
    static let folders = ["save", "save_device"]
    static let primaryParts: Set<String> = ["save", "save_device", "save.size", "save_device.size"]

    /// What makes up the save in a save folder: the first user's save and the device save with their size notes, the other local users'
    /// saves, and the users' registry. Not the sync state, the backups, or a transaction's `.work` / `.new` folders.
    static func parts(saveDir: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: saveDir)) ?? []
        return names.filter { isPrimaryPart($0) || isUserPart($0) }.sorted()
    }

    static func isPrimaryPart(_ name: String) -> Bool { primaryParts.contains(name) }

    /// Another local user's save (`save_user2` … `save_user8`, its size note) or the users' registry (`save.users`). Exactly these: the cloud sync
    /// keeps each user's state, journal and backups beside the save (`save_user2.sync`, `save_user2.pull`, `save_user2-backups`), and they are not
    /// the save. An old state put back with an old save says that nothing changed on this Mac, and the next start brought the cloud's save over it.
    static func isUserPart(_ name: String) -> Bool {
        name == "save.users" || userSaves.contains(name.hasSuffix(".size") ? String(name.dropLast(5)) : name)
    }

    /// The other local users' save folders.
    static let userSaves: Set<String> = Set((2...8).map { "save_user\($0)" })

    /// How a restore moves a file or folder: FileManager's, or a test's that fails on purpose.
    nonisolated(unsafe) static var move: (_ from: String, _ to: String) throws -> Void = { try FileManager.default.moveItem(atPath: $0, toPath: $1) }

    struct Backup: Identifiable, Hashable {
        enum Kind: String { case local, cloud, manual, beforeRestore = "before restore", other }
        var id: String { path }
        let path: String
        let name: String
        let date: Date?
        let kind: Kind
    }

    enum Failure: LocalizedError {
        case noSave, interruptedSync, nothingInBackup
        var errorDescription: String? {
            switch self {
            case .noSave: String(localized: "There is no save to back up yet.")
            case .interruptedSync: String(localized: "A cloud sync of this save was cut off: start the game once, so it puts the save back, then try again.")
            case .nothingInBackup: String(localized: "That backup holds no save.")
            }
        }
    }

    static func folder(saveDir: String) -> String { (saveDir as NSString).appendingPathComponent("save-backups") }

    /// A cloud sync of a user's save was cut off (its note, `save.pull` or `save_user2.pull`, waits for the game's next start, which puts the save
    /// back): the save folder is not copied, exported or replaced until then.
    static func syncInterrupted(saveDir: String) -> Bool {
        (["save"] + userSaves).contains { FileManager.default.fileExists(atPath: (saveDir as NSString).appendingPathComponent($0 + ".pull")) }
    }

    /// "2026-11-13 21.40.05": the engine's stamp (backup_dir), local time.
    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()

    /// The backups, newest first.
    static func list(saveDir: String) -> [Backup] {
        let dir = folder(saveDir: saveDir)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        return names.compactMap { name -> Backup? in
            var isDir: ObjCBool = false
            let path = (dir as NSString).appendingPathComponent(name)
            guard !name.hasPrefix("."), FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue,
                  folders.contains(where: { FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent($0)) }) else { return nil }
            let date = name.count >= 19 ? stamp.date(from: String(name.prefix(19))) : nil
            let rest = date == nil ? "" : String(name.dropFirst(19)).trimmingCharacters(in: .whitespaces)
            let kind = [Backup.Kind.local, .cloud, .manual, .beforeRestore].first { rest == $0.rawValue || rest.hasPrefix($0.rawValue + " ") } ?? .other
            return Backup(path: path, name: name, date: date, kind: kind)
        }
        .sorted { ($0.date ?? .distantPast, $0.name) > ($1.date ?? .distantPast, $1.name) }
    }

    /// Whether the game has a save on this Mac: something in a save folder, any user's, but Finder's .DS_Store (the engine's has_save).
    static func hasSave(saveDir: String) -> Bool {
        (folders + parts(saveDir: saveDir).filter { $0.hasPrefix("save_user") }).contains { name in
            let path = (saveDir as NSString).appendingPathComponent(name)
            return ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).contains { $0 != ".DS_Store" }
        }
    }

    /// A new backup's name `<now> <kind>`, numbered when one of that second exists (the engine's backup_dir does the same); the backups folder is made.
    private static func newName(saveDir: String, kind: Backup.Kind, now: Date) throws -> String {
        let dir = folder(saveDir: saveDir)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let base = (dir as NSString).appendingPathComponent("\(stamp.string(from: now)) \(kind.rawValue)")
        var path = base, k = 2
        while FileManager.default.fileExists(atPath: path) { path = "\(base) \(k)"; k += 1 }
        return path
    }

    /// Where Back Up Now copies: a hidden folder of the backups folder, which no list shows.
    static let unfinishedPrefix = ".aethernx-copying-"

    /// Back Up Now: copies of every part of the save (every local user's, and the users' registry) into `<now> manual`. The save itself is not touched.
    /// The copy takes its name once it is whole: one that a quit or a power cut ended half way is never listed as a backup, and the next one removes it.
    @discardableResult
    static func backUp(saveDir: String, now: Date = .now) throws -> String {
        guard hasSave(saveDir: saveDir) else { throw Failure.noSave }
        guard !syncInterrupted(saveDir: saveDir) else { throw Failure.interruptedSync }   // the folder holds the engine's way back: copy nothing of a half-synced save
        let fm = FileManager.default
        let path = try newName(saveDir: saveDir, kind: .manual, now: now)
        let dir = folder(saveDir: saveDir)
        for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasPrefix(unfinishedPrefix) {
            try? fm.removeItem(atPath: (dir as NSString).appendingPathComponent(name))
        }
        let copying = (dir as NSString).appendingPathComponent(unfinishedPrefix + UUID().uuidString)
        do {
            try fm.createDirectory(atPath: copying, withIntermediateDirectories: false)
            for name in parts(saveDir: saveDir) {
                try fm.copyItem(atPath: (saveDir as NSString).appendingPathComponent(name), toPath: (copying as NSString).appendingPathComponent(name))
            }
            try fm.moveItem(atPath: copying, toPath: path)
        } catch {
            try? fm.removeItem(atPath: copying)
            throw error
        }
        return path
    }

    /// Puts a backup back as the game's save. This Mac's save goes first to `<now> before restore` (moved, not copied), then copies of the backup's
    /// parts take its place, dated now: the cloud sync sends them at the next start, since only this Mac's save changed (or, if iCloud Drive's
    /// changed too, the newer one wins, and this is the newer). Refused while a cut-off sync's note (`syncInterrupted`) waits for the next start.
    ///
    /// What is replaced is what the backup speaks for: the first user's save and the device save always; the other users' saves and the
    /// registry when the backup holds any of them (a manual backup does; the engine's hold the first user's save only, and leave the others as
    /// they are). So the save is never a mix of two times. If a step fails, every part moved so far goes back, and the save is as it was.
    /// Returns the folder that holds the save it replaced, if there was one.
    @discardableResult
    static func restore(_ backup: Backup, saveDir: String, now: Date = .now) throws -> String? {
        let fm = FileManager.default
        guard !syncInterrupted(saveDir: saveDir) else { throw Failure.interruptedSync }
        let incoming = parts(saveDir: backup.path)
        guard incoming.contains(where: { folders.contains($0) }) else { throw Failure.nothingInBackup }
        let withUsers = incoming.contains(where: isUserPart)
        let replaced = parts(saveDir: saveDir).filter { isPrimaryPart($0) || (withUsers && isUserPart($0)) }
        // Copy the backup next to the save first: if a copy fails, nothing of the save has moved
        let staging = (saveDir as NSString).appendingPathComponent(".restore-\(UUID().uuidString)")
        try fm.createDirectory(atPath: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: staging) }
        for name in incoming { try fm.copyItem(atPath: (backup.path as NSString).appendingPathComponent(name), toPath: (staging as NSString).appendingPathComponent(name)) }
        touch(staging, now: now)
        let kept: String? = replaced.isEmpty ? nil : try newName(saveDir: saveDir, kind: .beforeRestore, now: now)
        if let kept { try fm.createDirectory(atPath: kept, withIntermediateDirectories: false) }
        var setAside: [String] = [], placed: [String] = []
        do {
            for name in replaced {
                let here = (saveDir as NSString).appendingPathComponent(name)
                try move(here, ((kept ?? staging) as NSString).appendingPathComponent(name))
                setAside.append(name)
            }
            for name in incoming {
                try move((staging as NSString).appendingPathComponent(name), (saveDir as NSString).appendingPathComponent(name))
                placed.append(name)
            }
        } catch {
            // Back as it was: what came in goes out, what was set aside comes back, and the empty "before restore" folder goes
            for name in placed.reversed() { try? move((saveDir as NSString).appendingPathComponent(name), (staging as NSString).appendingPathComponent(name)) }
            for name in setAside.reversed() { try? move(((kept ?? staging) as NSString).appendingPathComponent(name), (saveDir as NSString).appendingPathComponent(name)) }
            if let kept, ((try? fm.contentsOfDirectory(atPath: kept)) ?? []).isEmpty { try? fm.removeItem(atPath: kept) }
            throw error
        }
        return kept
    }

    /// Every file and folder under path dated now, so the restored save is the newer one if iCloud Drive's changed too.
    private static func touch(_ path: String, now: Date) {
        let fm = FileManager.default
        guard let walker = fm.enumerator(atPath: path) else { return }
        for case let rel as String in walker {
            try? fm.setAttributes([.modificationDate: now], ofItemAtPath: (path as NSString).appendingPathComponent(rel))
        }
    }
}
