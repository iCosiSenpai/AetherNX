import AppKit
import Foundation
import SwiftUI

/// What a game keeps beside its save: its mods and its cheats, in its folder of iCloud Drive › AetherNX (or of the cloud folder it uses), else on this Mac.
///
/// The Mac app reads two keys of its own preferences at every start (dm/mac/launcher.c, mods_and_cheats; docs/frontends.md, Mods and cheats):
/// `mods.folders`, the RomFS folders of the mods that are on, in priority order, which become DM_ROMFS_OVERLAY, and `cheats.folder`, which becomes
/// DM_CHEATS. Studio keeps the order and the mods turned off in `mods.order` and `mods.off`, and writes `mods.folders` from them and the folder's
/// contents whenever either changes. Engine semantics: a mod is a folder with a `romfs` folder in it (Atmosphère's layout, `atmosphere/contents/<title
/// ID>/romfs`, works too); files in it replace the game's own at the same path, the first mod that has a file wins. Code mods (`exefs`) do not run.
enum GameExtras {
    static let ordersKey = "mods.order"
    static let offKey = "mods.off"
    static let foldersKey = "mods.folders"
    static let cheatsKey = "cheats.folder"

    struct Mod: Identifiable, Hashable {
        var id: String { name }
        let name: String
        let path: String
        /// The folder that replaces the game's files; nil when the mod has none (a code-only mod, or a folder that is not a mod).
        let romfs: String?
        let hasCode: Bool
    }

    struct CheatFile: Identifiable, Hashable {
        var id: String { path }
        let name: String
        let path: String
        let cheats: Int
    }

    /// The folder the game's Mods and Cheats are in.
    static func folder(for game: Game, home: String = NSHomeDirectory()) -> String? {
        guard let id = game.titleId else { return nil }
        if let domain = CloudSaves.domain(for: game), let cloud = CloudSaves.setting(domain: domain).folder {
            return isOwnFolder(cloud, titleID: id, home: home) ? cloud : (cloud as NSString).appendingPathComponent(id)
        }
        return home + "/Library/Application Support/HorizonNative/\(id)"
    }

    /// A cloud folder that is the game's alone (iCloud Drive › AetherNX › its name, or a folder named by its title ID), not one every game shares.
    static func isOwnFolder(_ folder: String, titleID: String, home: String = NSHomeDirectory()) -> Bool {
        let path = (folder as NSString).standardizingPath
        if (path as NSString).lastPathComponent.caseInsensitiveCompare(titleID) == .orderedSame { return true }
        return (path as NSString).deletingLastPathComponent == CloudSaves.aetherFolder(home: home)
            || CloudFolders.owns(URL(fileURLWithPath: path), titleID: titleID)
    }

    static func modsFolder(in base: String) -> String { (base as NSString).appendingPathComponent("Mods") }

    // MARK: The order and the mods off, for every device

    static let stateFile = "mods.json"

    /// `Mods/mods.json`: the mods turned off and their order, as the iPhone and iPad companion writes them too (docs/companion.md, Mods/mods.json).
    struct ModState: Codable, Equatable {
        var format = 1
        var order: [String]
        var off: [String]

        init(order: [String], off: [String]) {
            self.order = order
            self.off = off
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            format = try c.decodeIfPresent(Int.self, forKey: .format) ?? 1
            order = try c.decodeIfPresent([String].self, forKey: .order) ?? []
            off = try c.decodeIfPresent([String].self, forKey: .off) ?? []
        }
    }

    /// The folder's mods.json, or nil when it has none (or one of a later format).
    static func readState(modsFolder: String) -> ModState? {
        guard let data = try? Data(contentsOf: URL(filePath: (modsFolder as NSString).appendingPathComponent(stateFile))),
              let state = try? JSONDecoder().decode(ModState.self, from: data), state.format <= 1 else { return nil }
        return state
    }

    /// The order and the mods off: the folder's mods.json when it has one, else the game app's preference keys.
    static func modState(modsFolder: String, domain: String) -> ModState {
        readState(modsFolder: modsFolder) ?? ModState(order: strings(ordersKey, domain: domain), off: strings(offKey, domain: domain))
    }

    /// Saves a change in both: the file, which the other devices read, and the preference keys.
    static func saveState(_ state: ModState, modsFolder: String, domain: String) {
        let state = ModState(order: state.order, off: Array(Set(state.off)).sorted())
        set(state.order.isEmpty ? nil : state.order, for: ordersKey, domain: domain)
        set(state.off.isEmpty ? nil : state.off, for: offKey, domain: domain)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state), (try? FileManager.default.createDirectory(atPath: modsFolder, withIntermediateDirectories: true)) != nil else { return }
        try? (data + Data("\n".utf8)).write(to: URL(filePath: (modsFolder as NSString).appendingPathComponent(stateFile)), options: .atomic)
    }

    /// The engine's own default on this Mac is `<DM_ROOT>/cheats`: a game's local folder keeps that name, so the cheats its Mac menu lists stay.
    static func cheatsFolder(in base: String, home: String = NSHomeDirectory()) -> String {
        (base as NSString).appendingPathComponent(base.hasPrefix(home + "/Library/Application Support/HorizonNative/") ? "cheats" : "Cheats")
    }

    /// The note's file name in every language Studio has (the string tables of `strings`) and in the one it runs in. A note written while Studio ran
    /// in another language is the note too: looked for under one name only, each language added its own note to every game's folder.
    static func noteNames(in strings: Bundle = .main) -> Set<String> {
        let key = "Read me.txt"
        var names: Set<String> = [key, String(localized: "Read me.txt")]
        for language in strings.localizations {
            guard let path = strings.path(forResource: language, ofType: "lproj"), let table = Bundle(path: path) else { continue }
            names.insert(table.localizedString(forKey: key, value: key, table: nil))
        }
        return names
    }

    /// Makes the Mods and Cheats folders of a game's folder, with a note on what goes where (once, in the language Studio runs in then).
    static func prepare(folder: String, game: Game, strings: Bundle = .main) {
        guard !Library.isReadOnly, let id = game.titleId else { return }
        let base = isOwnFolder(folder, titleID: id) ? folder : (folder as NSString).appendingPathComponent(id)
        let fm = FileManager.default
        try? fm.createDirectory(atPath: modsFolder(in: base), withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: cheatsFolder(in: base), withIntermediateDirectories: true)
        guard !noteNames(in: strings).contains(where: { fm.fileExists(atPath: (base as NSString).appendingPathComponent($0)) }) else { return }
        let note = (base as NSString).appendingPathComponent(String(localized: "Read me.txt"))
        let text = String(localized: """
        \(game.name) (\(id)), kept by AetherNX.

        • The save syncs through the folder \(id) here (on the iPhone or iPad, choose this folder in the game's Cloud saves).
        • Mods: one folder per mod in Mods, with a romfs folder inside (the files the mod replaces). Turn them on and off, and choose their order, on the game's page in AetherNX.
        • Cheats: Atmosphère cheat files (<build ID>.txt) in Cheats. Turn single cheats on and off while you play, from the game's Cheats menu.
        """)
        try? text.write(toFile: note, atomically: true, encoding: .utf8)
    }

    /// The mods in a Mods folder, in the order chosen (new ones last, by name).
    static func mods(in modsFolder: String, order: [String], titleID: String) -> [Mod] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: modsFolder) else { return [] }
        var found: [Mod] = []
        for name in names where !name.hasPrefix(".") {
            let path = (modsFolder as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            let candidates = ["romfs", "atmosphere/contents/\(titleID)/romfs", "atmosphere/contents/\(titleID.lowercased())/romfs", "contents/\(titleID)/romfs", "\(titleID)/romfs"]
            let romfs = candidates.map { (path as NSString).appendingPathComponent($0) }.first { fm.fileExists(atPath: $0) }
            let code = ["exefs", "atmosphere/contents/\(titleID)/exefs", "atmosphere/exefs_patches"].contains { fm.fileExists(atPath: (path as NSString).appendingPathComponent($0)) }
            found.append(Mod(name: name, path: path, romfs: romfs, hasCode: code))
        }
        return found.sorted { a, b in
            let ia = order.firstIndex(of: a.name) ?? Int.max, ib = order.firstIndex(of: b.name) ?? Int.max
            return ia != ib ? ia < ib : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// The cheat files of a Cheats folder: `<build ID>.txt` at its top, or Atmosphère's tree under it.
    static func cheatFiles(in folder: String, titleID: String) -> [CheatFile] {
        let fm = FileManager.default
        var paths: [String] = []
        for dir in [folder, "\(folder)/atmosphere/contents/\(titleID)/cheats", "\(folder)/atmosphere/contents/\(titleID.lowercased())/cheats"] {
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.lowercased().hasSuffix(".txt") && !name.hasPrefix(".") {
                paths.append((dir as NSString).appendingPathComponent(name))
            }
        }
        return paths.map { path in
            let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            let count = text.split(whereSeparator: \.isNewline).filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return (t.hasPrefix("[") && t.hasSuffix("]")) || (t.hasPrefix("{") && t.hasSuffix("}"))
            }.count
            return CheatFile(name: (path as NSString).lastPathComponent, path: path, cheats: count)
        }
        .sorted { $0.name < $1.name }
    }

    // MARK: The game app's preferences

    static func strings(_ key: String, domain: String) -> [String] {
        CFPreferencesAppSynchronize(domain as CFString)
        return CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? [String] ?? []
    }

    static func set(_ value: Any?, for key: String, domain: String) {
        guard !Library.isReadOnly else { return }
        CFPreferencesSetAppValue(key as CFString, value as CFPropertyList?, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
    }

    /// The RomFS folders the Mac app overlays, from the mods on, in order.
    static func overlay(_ mods: [Mod], off: Set<String>) -> [String] {
        mods.filter { !off.contains($0.name) }.compactMap(\.romfs).filter { !$0.contains(":") }
    }
}

extension GameExtras {
    /// Writes what the game's Mac app reads at its next start: its mods on, in order, and its cheats folder. It reads the game's folders, which
    /// can be in iCloud Drive: a file that is not on this Mac is downloaded when it is read, for as long as that takes.
    nonisolated static func refresh(_ game: Game) {
        guard !Library.isReadOnly, let id = game.titleId, let domain = CloudSaves.domain(for: game), let base = folder(for: game) else { return }
        let folder = modsFolder(in: base)
        let state = modState(modsFolder: folder, domain: domain)
        let overlay = overlay(mods(in: folder, order: state.order, titleID: id), off: Set(state.off))
        set(overlay.isEmpty ? nil : overlay, for: foldersKey, domain: domain)
        let cheats = cheatsFolder(in: base)
        set(FileManager.default.fileExists(atPath: cheats) ? cheats : nil, for: cheatsKey, domain: domain)
    }

    /// Runs `work` off the main thread and returns once it ended, or once `limit` passed: it then goes on by itself.
    nonisolated static func run(within limit: Duration, _ work: @escaping @Sendable () -> Void) async {
        let once = CommandRunner.ExitLatch()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            Task.detached(priority: .userInitiated) { work(); if once.close() { continuation.resume() } }
            Task.detached { try? await Task.sleep(for: limit); if once.close() { continuation.resume() } }
        }
    }
}

extension AppModel {
    /// After a change on the game's page, whose folders were just read: what its Mac app reads at its next start.
    func refreshExtras(_ game: Game) {
        GameExtras.refresh(game)
        extrasRevision += 1
    }

    /// The same for the library after a scan, and for a game about to start, off the main thread: with a mods.json that iCloud Drive has not
    /// downloaded yet, every scan and every Play held the whole window until it came. After `limit` a start goes on with what was last written.
    func refreshExtras(of games: [Game], within limit: Duration) async {
        await GameExtras.run(within: limit) { for game in games { GameExtras.refresh(game) } }
        extrasRevision += 1
    }
}


/// Copies mods into a game's Mods folder, off the main thread.
enum ModInstaller {
    /// Files and folders only, each name relative and staying inside the folder it is unpacked in (no "..", no leading "/", no backslash).
    nonisolated static func isSafeModArchive(_ data: Data) -> Bool {
        guard let entries = UpdateCenter.zipEntries(data), !entries.isEmpty else { return false }
        return entries.allSatisfy { entry in
            let type = entry.mode & 0o170000
            guard type == 0 || type == 0o100000 || type == 0o040000, !entry.name.contains("\\"), !entry.name.hasPrefix("/") else { return false }
            return !entry.name.split(separator: "/", omittingEmptySubsequences: true).contains("..")
        }
    }

    /// Copies each mod under a hidden name beside its final one (`.<name>.partial`), then renames it into place: a copy that fails, a disk that
    /// fills or an archive that does not unpack leaves no half mod that would be listed and overlaid at the next start. What such a copy left
    /// from an earlier run is removed first.
    static func install(_ urls: [URL], into folder: String) -> [String] {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        var failures: [String] = []
        for url in urls {
            var name = url.deletingPathExtension().lastPathComponent
            if url.lastPathComponent.lowercased() == "romfs" { name = url.deletingLastPathComponent().lastPathComponent }
            let dest = URL(filePath: folder).appending(path: name)
            if fm.fileExists(atPath: dest.path) {
                failures.append(String(localized: "A mod named \(name) is already there: remove it first, or rename the new one."))
                continue
            }
            let partial = partialFolder(for: dest)
            try? fm.removeItem(at: partial)
            do {
                if url.pathExtension.lowercased() == "zip" {
                    // A mod is a download from anywhere: its entries are read first (as the app updater reads its own archive), and a zip
                    // with a link, an absolute name or a ".." that would write outside the mod's folder is refused before ditto runs
                    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), isSafeModArchive(data) else {
                        failures.append(String(localized: "\(url.lastPathComponent) was not added: the archive holds links or names that point outside its folder."))
                        continue
                    }
                    let p = Process()
                    p.executableURL = URL(filePath: "/usr/bin/ditto")
                    p.arguments = ["-x", "-k", url.path, partial.path]
                    try p.run(); p.waitUntilExit()
                    if p.terminationStatus != 0 { throw CocoaError(.fileReadCorruptFile) }
                    // A zip of one folder: its content is the mod
                    let inside = (try? fm.contentsOfDirectory(atPath: partial.path).filter { !$0.hasPrefix(".") && $0 != "__MACOSX" }) ?? []
                    if inside.count == 1, inside[0].lowercased() != "romfs", let sub = Optional(partial.appending(path: inside[0])),
                       fm.fileExists(atPath: sub.appending(path: "romfs").path) {
                        let tmp = partial.deletingLastPathComponent().appending(path: ".\(name).tmp")
                        try? fm.removeItem(at: tmp)
                        try fm.moveItem(at: sub, to: tmp)
                        try fm.removeItem(at: partial)
                        try fm.moveItem(at: tmp, to: partial)
                    }
                } else if url.lastPathComponent.lowercased() == "romfs" {
                    try fm.createDirectory(at: partial, withIntermediateDirectories: true)
                    try fm.copyItem(at: url, to: partial.appending(path: "romfs"))
                } else {
                    try fm.copyItem(at: url, to: partial)
                }
                try fm.moveItem(at: partial, to: dest)
            } catch {
                try? fm.removeItem(at: partial)
                try? fm.removeItem(at: partial.deletingLastPathComponent().appending(path: ".\(name).tmp"))
                failures.append(String(localized: "\(url.lastPathComponent) was not added: \(error.localizedDescription)"))
            }
        }
        return failures
    }

    /// Where a mod is copied before it takes its name: hidden (the mods list skips names that start with a dot), in the same folder, so the
    /// last step is a rename.
    static func partialFolder(for dest: URL) -> URL {
        dest.deletingLastPathComponent().appending(path: ".\(dest.lastPathComponent).partial")
    }
}
