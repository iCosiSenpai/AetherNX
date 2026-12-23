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

    /// The names Google Drive for desktop gives a My Drive folder, by its language (English and the other eleven of Studio's languages). Its
    /// name is the one the person's Google Drive shows, so the folder is found by it, not by a fixed English name.
    static let myDriveNames: Set<String> = ["My Drive", "Il mio Drive", "Mon Drive", "Meine Ablage", "Mijn Drive", "Mi unidad", "Meu Drive",
                                            "O meu Drive", "マイドライブ", "我的云端硬盘", "我的雲端硬碟", "내 드라이브"]
    /// Shared drives and the Computers folder, by the same names: never the place for a game's saves.
    static let otherDriveNames: Set<String> = ["Shared drives", "Drive condivisi", "Drives partagés", "Geteilte Ablagen", "Gedeelde drives",
                                               "Unidades compartidas", "Drives partilhados", "Drives compartilhados", "共有ドライブ", "共享云端硬盘",
                                               "共用雲端硬碟", "공유 드라이브", "Computers", "Computer", "Ordinateurs"]

    /// One Google account's My Drive, as Google Drive for desktop has it: a folder of ~/Library/CloudStorage/GoogleDrive-<account>, or a mirror
    /// under /Volumes. `account` is what the person's Google Drive names it (the account's name, as the Finder shows it).
    struct GoogleAccount: Hashable {
        let account: String
        let myDrive: String
    }

    /// Every My Drive on this Mac that is there now: one per account, and mirrors. A folder of a Google account that is not signed in, or
    /// not running, is not there and is not listed, so nothing is made under it.
    static func googleAccounts(home: String = NSHomeDirectory(), volumes: String = "/Volumes", fileManager fm: FileManager = .default) -> [GoogleAccount] {
        var found: [GoogleAccount] = []
        func myDrive(in folder: URL, account: String) {
            // Google Drive keeps hidden folders of its own beside My Drive (`.shortcut-targets-by-id`, `.Trash`): none of them is a drive
            let children = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [])
                .filter { $0.hasDirectoryPath }
            var named = children.filter { myDriveNames.contains($0.lastPathComponent) }
            if named.isEmpty {
                // A My Drive in a language not listed above: the only folder that is neither a shared drive nor Computers
                let rest = children.filter { !otherDriveNames.contains($0.lastPathComponent) }
                named = rest.count == 1 ? rest : []
            }
            // Under the path given, not the resolved one a listing gives: the folders compared with it (isProviderRoot) are written that way
            for drive in named.map({ folder.appendingPathComponent($0.lastPathComponent, isDirectory: true) }) where CloudFolders.accessible(drive, fileManager: fm) {
                found.append(GoogleAccount(account: account, myDrive: drive.path))
            }
        }
        let storage = URL(fileURLWithPath: home).appendingPathComponent("Library/CloudStorage", isDirectory: true)
        for entry in ((try? fm.contentsOfDirectory(at: storage, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
        where entry.lastPathComponent.hasPrefix("GoogleDrive-") {
            myDrive(in: storage.appendingPathComponent(entry.lastPathComponent, isDirectory: true), account: String(entry.lastPathComponent.dropFirst("GoogleDrive-".count)))
        }
        for mirror in ((try? fm.contentsOfDirectory(atPath: volumes)) ?? []).sorted() where mirror.hasPrefix("GoogleDrive") {
            myDrive(in: URL(fileURLWithPath: volumes).appendingPathComponent(mirror, isDirectory: true), account: mirror)
        }
        return found
    }

    /// The only Google Drive My Drive on this Mac, when there is exactly one (several accounts: the person chooses, Settings › Saves).
    static func googleDrive(home: String = NSHomeDirectory(), volumes: String = "/Volumes", fileManager fm: FileManager = .default) -> String? {
        let all = googleAccounts(home: home, volumes: volumes, fileManager: fm)
        return all.count == 1 ? all.first?.myDrive : nil
    }

    /// The account a Google Drive My Drive belongs to, as its app names the account (the folder's GoogleDrive-<account>), or "" when none.
    static func googleAccountName(_ myDrive: String, home: String = NSHomeDirectory()) -> String {
        let folder = plain(myDrive)
        return googleAccounts(home: home).first { folder == plain($0.myDrive) || folder.hasPrefix(plain($0.myDrive) + "/") }?.account ?? ""
    }

    /// The cloud root above a folder (the iCloud container, iCloud Drive › AetherNX, a My Drive › AetherNX), or the folder itself when none is above it.
    static func providerRoot(of folder: String, home: String = NSHomeDirectory()) -> String {
        var path = plain(folder)
        while path.count > 1 {
            if isProviderRoot(path, home: home) { return path }
            path = (path as NSString).deletingLastPathComponent
        }
        return folder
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

    /// The title-ID folders of an AetherNX folder whose game is not in the library: `<root>/<game>/<ID>`, and the older `<root>/<ID>`.
    /// They are never moved or deleted; the Saves pane only says how many there are.
    static func unlistedTitleFolders(root: String, libraryIDs: Set<String>, fileManager fm: FileManager = .default) -> [String] {
        let known = Set(libraryIDs.map { $0.uppercased() })
        func isDirectory(_ path: String) -> Bool {
            var isFolder: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
        }
        var found: [String] = []
        for name in ((try? fm.contentsOfDirectory(atPath: root)) ?? []).sorted() where !name.hasPrefix(".") {
            let folder = root + "/" + name
            if CloudFolders.isTitleID(name.uppercased()) {
                if !known.contains(name.uppercased()), isDirectory(folder) { found.append(folder) }
                continue
            }
            for child in ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted()
            where CloudFolders.isTitleID(child.uppercased()) && !known.contains(child.uppercased()) && isDirectory(folder + "/" + child) {
                found.append(folder + "/" + child)
            }
        }
        return found
    }

    static func supportsManagedFolders(_ game: Game) -> Bool {
        guard let path = game.macApp, let info = NSDictionary(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")) else { return false }
        return (info["DMManagedCloudFolders"] as? Bool) == true
    }

    /// The root's own folder (iCloud Drive › AetherNX, My Drive › AetherNX), made when only it is missing and its provider is there, and given the
    /// AetherNX icon through NSWorkspace once: a folder that already has an icon of its own (CloudFolders.hasCustomIcon) is left as it is, so
    /// nothing is set at each start. Never the app container's own Documents, whose icon iCloud decides (docs/frontends.md, The cloud saves folder).
    static func prepareRoot(_ root: String) {
        guard !Library.isReadOnly, !root.isEmpty, root != automaticFolder() else { return }
        let fm = FileManager.default
        let url = URL(fileURLWithPath: root, isDirectory: true)
        if !fm.fileExists(atPath: root) {
            // Never create a replacement mount path when its provider is unavailable
            guard CloudFolders.accessible(url.deletingLastPathComponent()),
                  (try? fm.createDirectory(at: url, withIntermediateDirectories: false)) != nil else { return }
        }
        guard CloudFolders.accessible(url), !CloudFolders.hasCustomIcon(url) else { return }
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
        guard isProviderRoot(root, home: home) else { return libraryFolder }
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

    /// A cloud root of the layout: the iCloud container, iCloud Drive › AetherNX, or a Google Drive My Drive › AetherNX (or its mirror). A folder
    /// the person picked by hand is none of them, and keeps its own layout (`libraryTarget`), also when it is called AetherNX or is in a folder of
    /// that name (the engine's own folder is). `googleBase`: the My Drive of Settings › Saves, which can be one Google Drive mirrors anywhere.
    static func isProviderRoot(_ path: String, home: String = NSHomeDirectory(),
                               googleBase: String = UserDefaults.standard.string(forKey: Pref.cloudSavesGoogleDrive) ?? "") -> Bool {
        let folder = plain(path)
        if folder == plain(automaticFolder(home: home)) || folder == plain(aetherFolder(home: home)) { return true }
        guard (folder as NSString).lastPathComponent == CloudFolders.rootName else { return false }
        let parent = (folder as NSString).deletingLastPathComponent
        return (!googleBase.isEmpty && parent == plain(googleBase)) || googleAccounts(home: home).contains { plain($0.myDrive) == parent }
    }

    /// A path without a trailing slash, otherwise as given: the comparisons of folders the app got from the same source.
    static func plain(_ path: String) -> String {
        var result = path
        while result.count > 1, result.hasSuffix("/") { result.removeLast() }
        return result
    }

    /// Whether a folder of an AetherNX folder holds the saves of another title than `titleID`: one picked by hand for several games (a "Saves" folder
    /// made in iCloud Drive › AetherNX, where the panel opens), which is no single game's folder.
    static func holdsOtherTitles(_ folder: String, titleID: String, fileManager fm: FileManager = .default) -> Bool {
        ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).contains { name in
            var isFolder: ObjCBool = false
            return CloudFolders.isTitleID(name.uppercased()) && name.uppercased() != titleID.uppercased()
                && fm.fileExists(atPath: folder + "/" + name, isDirectory: &isFolder) && isFolder.boolValue
        }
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
        // Compared as given (a trailing slash aside): standardizingPath resolves /private only for a folder that exists, so two folders
        // of one tree could be written differently
        let path = plain(folder)
        let base = plain(home)
        let container = automaticFolder(home: base)
        if path == container { return "iCloud Drive › AetherNX" }
        if path.hasPrefix(container + "/") { return "iCloud Drive › AetherNX › " + path.dropFirst(container.count + 1).replacingOccurrences(of: "/", with: " › ") }
        let drive = base + "/Library/Mobile Documents/com~apple~CloudDocs"
        if path == drive { return "iCloud Drive" }
        if path.hasPrefix(drive + "/") { return "iCloud Drive › " + path.dropFirst(drive.count + 1).replacingOccurrences(of: "/", with: " › ") }
        // Google Drive, as its app names the account's My Drive (~/Library/CloudStorage/GoogleDrive-<account>/<My Drive>), or a mirror under /Volumes
        let storage = base + "/Library/CloudStorage/"
        if path.hasPrefix(storage + "GoogleDrive-") {
            return (["Google Drive"] + path.dropFirst(storage.count).split(separator: "/").dropFirst().map(String.init)).joined(separator: " › ")
        }
        if path.hasPrefix("/Volumes/GoogleDrive"), path.split(separator: "/").count >= 3 {
            return (["Google Drive"] + path.split(separator: "/").dropFirst(2).map(String.init)).joined(separator: " › ")
        }
        if path == base { return "~" }
        return path.hasPrefix(base + "/") ? "~/" + path.dropFirst(base.count + 1) : path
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

    /// A game's file in a cloud folder: `<game folder>/<title ID>/save.dmsync`, or `<folder>/save.dmsync` when the folder is the game's own
    /// title-ID folder (the engine's rule, dm/host/save_sync.c cloud_path_user).
    static func cloudFile(folder: String, titleID: String) -> String {
        let url = URL(fileURLWithPath: folder)
        let own = url.lastPathComponent.caseInsensitiveCompare(titleID) == .orderedSame
        return (own ? url : CloudFolders.saveFolder(gameFolder: url, titleID: titleID)).appendingPathComponent("save.dmsync").path
    }

    // MARK: Provider state and the one-line note of a move

    /// Whether the cloud service a folder is in is there: iCloud Drive signed in and on, Google Drive for desktop running with the account.
    enum ProviderStatus: Equatable {
        case ready
        case iCloudOffOrSignedOut
        case googleNotRunning
        /// The provider is there, but the folder is not (a mirror or an account not mounted now).
        case unreachable
    }

    static func providerStatus(root: String, home: String = NSHomeDirectory()) -> ProviderStatus {
        let fm = FileManager.default
        let folder = plain(root)
        if folder == automaticFolder(home: home) || folder == aetherFolder(home: home) || folder.hasPrefix(home + "/Library/Mobile Documents/") {
            guard fm.ubiquityIdentityToken != nil else { return .iCloudOffOrSignedOut }
            return CloudFolders.accessible(URL(fileURLWithPath: folder), fileManager: fm) || CloudFolders.accessible(CloudFolders.drive(home: home), fileManager: fm)
                ? .ready : .unreachable
        }
        if CloudFolders.accessible(URL(fileURLWithPath: folder), fileManager: fm) { return .ready }
        let storage = home + "/Library/CloudStorage"
        return fm.fileExists(atPath: storage) && ((try? fm.contentsOfDirectory(atPath: storage)) ?? []).contains(where: { $0.hasPrefix("GoogleDrive-") })
            ? .unreachable : .googleNotRunning
    }

    /// The last settlement of each game, as one quiet line (`settlementNote`), by title ID. Written by each scan; "" when nothing needs saying.
    static let settlementsKey = "cloudSavesSettlements"

    static func settlementNote(_ settled: CloudFolders.Settlement, folder: String, home: String = NSHomeDirectory()) -> String {
        if !settled.failed.isEmpty { return String(localized: "A save of this game could not be moved to the new layout: it stays where it was.") }
        if !settled.kept.isEmpty { return String(localized: "A save of this game is in both places. Choose which one to keep.") }
        if !settled.refused.isEmpty {
            return String(localized: "A save of this game is not on this Mac yet, and it is not downloading: the cloud service did not take the request. Check that it is signed in and syncing.")
        }
        if !settled.waiting.isEmpty { return String(localized: "A save of this game is still downloading from the cloud: it moves to the new layout once it is here.") }
        if settled.changed { return String(localized: "Moved to the new layout: \(displayName(folder, home: home)).") }
        return ""
    }

    /// Records what a scan settled for one game (`settlementNote`), so the game's Saves section and Settings show it. Nothing is written when unchanged.
    static func noteSettlement(_ settled: CloudFolders.Settlement, titleID: String, folder: String) {
        guard !Library.isReadOnly else { return }
        let defaults = UserDefaults.standard
        var notes = defaults.dictionary(forKey: settlementsKey) as? [String: String] ?? [:]
        let id = titleID.uppercased()
        let text = settlementNote(settled, folder: folder)
        guard (notes[id] ?? "") != text else { return }
        notes[id] = text.isEmpty ? nil : text
        defaults.set(notes, forKey: settlementsKey)
    }

    static func settlementNote(titleID: String) -> String? {
        (UserDefaults.standard.dictionary(forKey: settlementsKey) as? [String: String])?[titleID.uppercased()]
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
        let panel = StudioPanel.open(message: String(localized: "Choose the folder the saves sync through."),
                                     detail: String(localized: "The same one the iPhone or iPad app uses in its Cloud saves."))
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Use Folder")
        let start = current.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? {
            // iCloud Drive › AetherNX, made only when iCloud Drive is there: else the panel opens at the home folder, and no stand-in is made
            let root = CloudSaves.aetherFolder()
            CloudSaves.prepareRoot(root)
            return FileManager.default.fileExists(atPath: root) ? root : NSHomeDirectory()
        }()
        panel.directoryURL = URL(filePath: start)
        StudioPanel.present(panel) { urls in completion(urls.first) }
    }
}
