import AppKit
import Foundation
import SwiftUI

/// Cloud saves of the Mac apps, through the engine's own store (docs/frontends.md, The cloud saves folder): each app reads `cloudSaves.folder` from its
/// preferences at every start and syncs its save through `<folder>/<title ID>/save.dmsync`. Studio writes that key, for one game or as the library's
/// default, and reads what the last session's log says about the sync. The app's own settings window shows and changes the same key.
///
/// The library's default and a game's own choice follow NX2Apple's save setup (LNPANDY/NX2Apple #864): a game without a choice of its own takes the
/// library's folder, marked with `cloudSaves.fromLibrary` so a later change of the default reaches it; a choice made for one game, off included, stays.
enum CloudSaves {
    static let folderKey = "cloudSaves.folder"
    static let inheritedKey = "cloudSaves.fromLibrary"

    /// What a game's Mac app is set to.
    enum Setting: Equatable {
        /// No choice for this game, and the library has no default: off.
        case unset
        /// Turned off for this game.
        case off
        case folder(String, inherited: Bool)

        var folder: String? { if case .folder(let path, _) = self { path } else { nil } }
    }

    /// The folder iPhone and iPad apps signed with the project's iCloud container sync through by themselves; iCloud Drive shows it as AetherNX.
    static func automaticFolder(home: String = NSHomeDirectory()) -> String {
        CloudFolders.native(home: home).path
    }

    /// iCloud Drive › HorizonNative Saves, the folder `DM_SAVE_SYNC=icloud` names: one to choose in the iPhone app's Cloud saves too.
    static func driveFolder(home: String = NSHomeDirectory()) -> String {
        home + "/Library/Mobile Documents/com~apple~CloudDocs/HorizonNative Saves"
    }

    /// iCloud Drive › AetherNX: one folder per game, named after it, holding its save (in a folder named by its title ID, where the engine syncs it),
    /// its Mods and its Cheats. The library's default when chosen: each game then syncs through `AetherNX/<its name>`.
    static func aetherFolder(home: String = NSHomeDirectory()) -> String {
        home + "/Library/Mobile Documents/com~apple~CloudDocs/AetherNX"
    }

    /// A game's folder name in iCloud Drive › AetherNX: its name, without what a file name cannot hold.
    static func folderName(for name: String) -> String {
        CloudFolders.folderName(name)
    }

    static let primaryRootKey = "cloudSaves.primaryRoot"
    static let fallbackRootKey = "cloudSaves.fallbackRoot"

    static func googleDrive(home: String = NSHomeDirectory(), fileManager fm: FileManager = .default) -> String? {
        let storage = URL(fileURLWithPath: home).appendingPathComponent("Library/CloudStorage", isDirectory: true)
        let candidates = (try? fm.contentsOfDirectory(at: storage, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        let available = candidates.filter { $0.lastPathComponent.hasPrefix("GoogleDrive-") }
            .map { $0.appendingPathComponent("My Drive", isDirectory: true) }
            .filter { CloudFolders.accessible($0, fileManager: fm) }
        return available.count == 1 ? available.first?.path : nil
    }

    static func googleFolder(base: String) -> String {
        base.isEmpty ? "" : URL(fileURLWithPath: base).appendingPathComponent("AetherNX", isDirectory: true).path
    }

    static func preferredICloud() -> String {
        let fm = FileManager.default
        if CloudFolders.accessible(CloudFolders.native(), fileManager: fm) { return automaticFolder() }
        if fm.ubiquityIdentityToken != nil, CloudFolders.accessible(CloudFolders.drive(), fileManager: fm) { return aetherFolder() }
        return ""
    }

    static func supportsManagedFolders(_ game: Game) -> Bool {
        guard let path = game.macApp, let info = NSDictionary(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")) else { return false }
        return (info["DMManagedCloudFolders"] as? Bool) == true
    }

    /// Never create a replacement mount path when its provider is unavailable.
    static func prepareRoot(_ root: String) {
        guard !Library.isReadOnly, !root.isEmpty, root != automaticFolder() else { return }
        let url = URL(fileURLWithPath: root, isDirectory: true)
        guard CloudFolders.accessible(url.deletingLastPathComponent()),
              !FileManager.default.fileExists(atPath: root),
              (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)) != nil else { return }
        if let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:)) {
            NSWorkspace.shared.setIcon(icon, forFile: root, options: [])
        }
    }

    /// Makes a folder in a cloud root (a game's folder in iCloud Drive › AetherNX, say), and the root itself when only that is missing, but
    /// never a folder whose parent is not there: with iCloud Drive off, or a cloud provider signed out, a folder made in its place would be a
    /// local stand-in that never syncs. Returns whether the folder is there. No icon is set, so it may run off the main thread.
    @discardableResult
    static func makeFolder(_ folder: String) -> Bool {
        let fm = FileManager.default
        guard !Library.isReadOnly, !folder.isEmpty else { return false }
        if CloudFolders.accessible(URL(fileURLWithPath: folder)) { return true }
        let parent = (folder as NSString).deletingLastPathComponent
        if !fm.fileExists(atPath: parent) {
            // The root (iCloud Drive › AetherNX, My Drive › AetherNX): made only in a provider's folder that is there, and never the app
            // container's own Documents, which iCloud makes
            guard parent != automaticFolder(), CloudFolders.accessible(URL(fileURLWithPath: (parent as NSString).deletingLastPathComponent)),
                  (try? fm.createDirectory(atPath: parent, withIntermediateDirectories: false)) != nil else { return false }
        }
        guard CloudFolders.accessible(URL(fileURLWithPath: parent)) else { return false }
        return (try? fm.createDirectory(atPath: folder, withIntermediateDirectories: false)) != nil
    }

    static func routes(domain: String, primary: String?, fallback: String?) {
        guard !Library.isReadOnly else { return }
        let key = domain as CFString
        CFPreferencesSetAppValue(primaryRootKey as CFString, primary.map { $0 as CFString }, key)
        CFPreferencesSetAppValue(fallbackRootKey as CFString, fallback.map { $0 as CFString }, key)
        CFPreferencesAppSynchronize(key)
    }

    static func savedRoots(domain: String) -> [String] {
        [primaryRootKey, fallbackRootKey].compactMap { CFPreferencesCopyAppValue($0 as CFString, domain as CFString) as? String }
    }

    /// The folder a game takes from the library's setting: the setting itself, or the game's own folder in it when it is iCloud Drive › AetherNX.
    /// That folder is named after the game; a game whose name another game's folder already has (its `game.json` or its marker names another
    /// title ID, or `claimed` gives it to another game of this scan) takes `<name> [<title ID>]`, as CloudFolders.game names one on the managed
    /// path, so two games of one name never share their game.json, Mods and Cheats.
    static func libraryTarget(_ libraryFolder: String, gameName: String, titleID: String? = nil, claimed: [String: String] = [:],
                              home: String = NSHomeDirectory()) -> String {
        guard !libraryFolder.isEmpty else { return "" }
        let root = (libraryFolder as NSString).standardizingPath
        guard root == aetherFolder(home: home) else { return libraryFolder }
        let named = root + "/" + folderName(for: gameName)
        guard let id = titleID?.uppercased() else { return named }
        func takenByAnother(_ folder: String) -> Bool {
            if let other = claimed[folder], other.uppercased() != id { return true }
            if let owner = owner(of: folder), owner != id { return true }
            return false
        }
        let alternate = root + "/" + folderName(for: gameName) + " [\(id)]"
        if owner(of: alternate) == id { return alternate }
        return takenByAnother(named) ? alternate : named
    }

    /// The title ID a game folder of iCloud Drive › AetherNX is for: its marker's (CloudFolders), else its game.json's. nil when it says none.
    static func owner(of folder: String) -> String? {
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        if let marked = try? String(contentsOf: url.appendingPathComponent(CloudFolders.marker), encoding: .utf8) {
            let id = marked.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if Game.isTitleID(id) { return id }
        }
        guard let data = try? Data(contentsOf: url.appendingPathComponent(GameManifest.fileName)),
              let id = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["titleId"] as? String, Game.isTitleID(id) else { return nil }
        return id.uppercased()
    }

    /// A folder as the Finder names it: iCloud Drive's by their names there, others from the home folder.
    static func displayName(_ folder: String, home: String = NSHomeDirectory()) -> String {
        let path = (folder as NSString).standardizingPath
        let container = automaticFolder(home: home)
        if path == container { return "iCloud Drive › AetherNX" }
        if path.hasPrefix(container + "/") { return "iCloud Drive › AetherNX › " + path.dropFirst(container.count + 1).replacingOccurrences(of: "/", with: " › ") }
        let drive = home + "/Library/Mobile Documents/com~apple~CloudDocs"
        if path == drive { return "iCloud Drive" }
        if path.hasPrefix(drive + "/") { return "iCloud Drive › " + path.dropFirst(drive.count + 1).replacingOccurrences(of: "/", with: " › ") }
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~/" + path.dropFirst(home.count + 1) : path
    }

    /// What every bundle ID of a game app AetherNX builds starts with (dm/mac/pack_app.py, and a second team's variant of it).
    static let gameAppPrefix = "io.github.icosisenpai.horizonnative."

    /// A bundle ID an app in a game's folder gives, as a preferences domain Studio may write and remove: only one of a game app AetherNX
    /// builds. Any app can name any bundle ID in its Info.plist, so an app put in the folder must not lead Studio into another app's settings
    /// (this one's cloud saves, mods and cheats keys; the Danger Zone's removal of its preferences). nil for anything else.
    static func gameAppDomain(_ bundleID: String?) -> String? {
        guard let bundleID, bundleID.hasPrefix(gameAppPrefix), bundleID.utf8.count > gameAppPrefix.utf8.count, bundleID.utf8.count <= 155,
              bundleID.utf8.allSatisfy({ $0 == 0x2E || $0 == 0x2D || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }),
              !bundleID.contains("..") else { return nil }
        return bundleID
    }

    /// The preferences domain of a game's Mac app: the bundle ID of the app built from it (`gameAppDomain`), else the one a build gives it.
    static func domain(for game: Game) -> String? {
        guard let id = game.titleId else { return nil }
        for app in game.macApps {
            if let info = NSDictionary(contentsOf: URL(filePath: app).appending(path: "Contents/Info.plist")),
               (info["DMTitleID"] as? String)?.uppercased() == id.uppercased(), let bundle = gameAppDomain(info["CFBundleIdentifier"] as? String) {
                return bundle
            }
        }
        return gameAppPrefix + id.lowercased()
    }

    static func setting(domain: String) -> Setting {
        let domain = domain as CFString
        CFPreferencesAppSynchronize(domain)
        guard let value = CFPreferencesCopyAppValue(folderKey as CFString, domain) as? String else { return .unset }
        if value.isEmpty { return .off }
        return .folder(value, inherited: (CFPreferencesCopyAppValue(inheritedKey as CFString, domain) as? Bool) == true)
    }

    /// A choice for this game alone: a folder, or nil for off. It no longer follows the library's default.
    static func choose(_ folder: String?, domain: String) {
        routes(domain: domain, primary: nil, fallback: nil)
        write(folder ?? "", inherited: false, domain: domain)
    }

    /// Back to the library's default: its folder, marked as taken from it, or no key at all when the library has none.
    static func followLibrary(_ libraryFolder: String, domain: String) {
        if libraryFolder.isEmpty { write(nil, inherited: false, domain: domain) } else { write(libraryFolder, inherited: true, domain: domain) }
    }

    /// The library's default reaches every game that has no choice of its own. Returns how many games changed.
    @discardableResult
    static func applyLibraryFolder(_ libraryFolder: String, domains: [String]) -> Int {
        applyLibraryFolders(Dictionary(domains.map { ($0, libraryFolder) }, uniquingKeysWith: { first, _ in first }))
    }

    /// The same, with the folder each game takes from the library (`libraryTarget`), by preferences domain.
    @discardableResult
    static func applyLibraryFolders(_ targets: [String: String]) -> Int {
        var changed = 0
        for (domain, target) in targets {
            switch setting(domain: domain) {
            case .unset:
                if !target.isEmpty { followLibrary(target, domain: domain); changed += 1 }
            case .folder(let path, inherited: true):
                if path != target { followLibrary(target, domain: domain); changed += 1 }
            case .off, .folder(_, inherited: false):
                break
            }
        }
        return changed
    }

    private static func write(_ folder: String?, inherited: Bool, domain: String) {
        guard !Library.isReadOnly else { return }
        let domain = domain as CFString
        CFPreferencesSetAppValue(folderKey as CFString, folder.map { $0 as CFString }, domain)
        CFPreferencesSetAppValue(inheritedKey as CFString, inherited ? kCFBooleanTrue : nil, domain)
        CFPreferencesAppSynchronize(domain)
    }

    /// `DM_SAVE_SYNC` in the game's own env.txt, which wins over the saved folder (docs/frontends.md): shown, since Studio's choice then has no effect.
    static func envOverride(titleID: String, home: String = NSHomeDirectory()) -> String? {
        guard let text = try? String(contentsOfFile: "\(home)/Library/Application Support/HorizonNative/\(titleID)/env.txt", encoding: .utf8) else { return nil }
        return envValue("DM_SAVE_SYNC", in: text)
    }

    /// The last value an env file gives a variable: `KEY=VALUE` lines, `#` comments, an optional `export`.
    static func envValue(_ name: String, in text: String) -> String? {
        var found: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
            guard line.hasPrefix(name + "=") else { continue }
            var value = String(line.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" { value = String(value.dropFirst().dropLast()) }
            found = value
        }
        return found
    }

    /// A game's file in a cloud folder: `<folder>/<title ID>/save.dmsync`, or `<folder>/save.dmsync` when the folder is already the game's own.
    static func cloudFile(folder: String, titleID: String) -> String {
        let url = URL(fileURLWithPath: folder)
        let legacy = url.appendingPathComponent(titleID.uppercased(), isDirectory: true)
        let own = url.lastPathComponent.caseInsensitiveCompare(titleID) == .orderedSame
            || (CloudFolders.owns(url, titleID: titleID) && !FileManager.default.fileExists(atPath: legacy.path))
        return (own ? url : legacy).appendingPathComponent("save.dmsync").path
    }

    struct LogNote: Hashable {
        var text: String
        var isError: Bool
    }

    /// What the last session said about the sync: the last `save sync:` line of the game's log, without its prefix.
    static func lastNote(inLog text: String) -> LogNote? {
        for line in text.split(whereSeparator: \.isNewline).reversed() {
            guard let range = line.range(of: "save sync: ") else { continue }
            let note = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if note.isEmpty { continue }
            return LogNote(text: note, isError: line.contains("[RED]"))
        }
        return nil
    }

    /// A log line for a narrow row: the cloud folder by its name in the Finder, the home folder as ~.
    static func shortened(_ note: String, folder: String, home: String = NSHomeDirectory()) -> String {
        note.replacingOccurrences(of: folder, with: displayName(folder, home: home)).replacingOccurrences(of: home, with: "~")
    }

    /// The end of a log file, enough for its sync lines (the host writes them at the start and the end of a session).
    static func tail(ofFile path: String, bytes: Int = 400_000) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}


enum CloudSavesPanel {
    /// A folder for cloud saves, as a sheet of the window (the app keeps drawing while it opens), opened in the folder in use, else in
    /// iCloud Drive › AetherNX. It does not open at the top of iCloud Drive: listing all of it, with what is not downloaded yet, is what made
    /// the panel take seconds to appear.
    @MainActor
    static func pick(startingAt current: String?, completion: @escaping @MainActor (URL?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = String(localized: "Choose the iCloud Drive folder the saves sync through: the same one the iPhone or iPad app uses in its Cloud saves.")
        panel.prompt = String(localized: "Use Folder")
        let start = current.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? {
            // iCloud Drive › AetherNX, made only when iCloud Drive is there: else the panel opens at the home folder, and no stand-in is made
            let root = CloudSaves.aetherFolder()
            CloudSaves.prepareRoot(root)
            return FileManager.default.fileExists(atPath: root) ? root : NSHomeDirectory()
        }()
        panel.directoryURL = URL(filePath: start)
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { response in completion(response == .OK ? panel.url : nil) }
        } else {
            completion(panel.runModal() == .OK ? panel.url : nil)
        }
    }
}
