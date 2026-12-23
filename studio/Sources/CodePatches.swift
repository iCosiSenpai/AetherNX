import Foundation

/// The code patches of one mod: Atmosphère's `.ips` files (named by the build ID of the module they patch) and IPSwitch's `.pchtxt`. The engine
/// bakes them into the game's code when it builds the app (`--exefs-patches`, dm/tools/exefs_patch.py), on the Mac and for iPhone and iPad
/// alike; a patch made for another version of the game matches no module and changes nothing.
struct CodePatches: Hashable, Sendable {
    /// The folders a build gets, each a tree of patch files.
    var folders: [String] = []
    /// The patch files' FNV-1a 64 hashes, as the build writes them in the app (`<module>.exefs.tsv`).
    var hashes: Set<String> = []
    /// Why a build cannot take them: it would stop, so they are left out of it.
    var problem: Problem?

    enum Problem: Hashable, Sendable {
        /// A whole module (`main`, `subsdk0`…) instead of a patch of one.
        case replacesModules
        /// An `.ips` file not named by a build ID: which module it is for cannot be known.
        case unnamedPatch(String)
        /// A colon in the path, which separates folders for the build.
        case colon
        /// A folder that says code and holds none of the above.
        case noPatches
    }

    var isUsable: Bool { problem == nil && !folders.isEmpty }

    static func isPatchFile(_ name: String) -> Bool { !name.hasPrefix(".") && (name.lowercased().hasSuffix(".ips") || name.lowercased().hasSuffix(".pchtxt")) }

    /// Patch files directly in `folder`.
    static func holdsPatches(_ folder: String) -> Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).contains(where: isPatchFile)
    }

    /// The code patches of the mod in `mod`: its `exefs` folder, Atmosphère's layouts, or patch files at its top. nil: the mod has no code.
    static func of(mod: String, titleID: String) -> CodePatches? {
        let fm = FileManager.default
        let code = ["exefs", "atmosphere/contents/\(titleID)/exefs", "atmosphere/contents/\(titleID.lowercased())/exefs", "contents/\(titleID)/exefs", "\(titleID)/exefs", "atmosphere/exefs_patches", "exefs_patches"]
        var folders: [String] = [], seen: Set<String> = []
        for name in code {
            let path = (mod as NSString).appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            // The lower-case spelling is the same folder on most Macs: it goes in once
            guard fm.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue, seen.insert(path.lowercased()).inserted else { continue }
            folders.append(path)
        }
        if folders.isEmpty, holdsPatches(mod) { folders = [mod] }
        guard !folders.isEmpty else { return nil }
        var patches = CodePatches(folders: folders)
        for folder in folders { patches.read(folder) }
        if patches.problem == nil, patches.hashes.isEmpty { patches.problem = .noPatches }
        if patches.problem == nil, folders.contains(where: { $0.contains(":") }) { patches.problem = .colon }
        return patches
    }

    /// Reads a tree as the build does: hidden entries are skipped, a module or a nameless `.ips` anywhere in it is refused.
    private mutating func read(_ folder: String) {
        let fm = FileManager.default
        for name in ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted() where !name.hasPrefix(".") {
            let path = (folder as NSString).appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                // os.walk, which the build reads with, does not follow a link to a folder
                if (try? fm.destinationOfSymbolicLink(atPath: path)) == nil { read(path) }
                continue
            }
            if Self.isModule(name) { problem = .replacesModules; continue }
            guard Self.isPatchFile(name) else { continue }
            if name.lowercased().hasSuffix(".ips"), !Self.isBuildID(String(name.dropLast(4))) {
                if problem == nil { problem = .unnamedPatch(name) }
                continue
            }
            if let data = fm.contents(atPath: path) { hashes.insert(Self.fnv64(data)) }
        }
    }

    /// The names the build refuses beside patches (exefs_patch.is_module_file).
    static func isModule(_ name: String) -> Bool {
        let name = name.lowercased()
        if ["main", "main.npdm", "sdk", "rtld"].contains(name) { return true }
        return name.hasPrefix("subsdk") && name.count > 6 && name.dropFirst(6).allSatisfy(\.isWholeNumber)
    }

    static func isBuildID(_ text: String) -> Bool { text.count >= 16 && text.allSatisfy { $0.isASCII && $0.isHexDigit } }

    static func fnv64(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(format: "%016llx", hash)
    }

    // MARK: What an app has

    /// The hashes of the patches baked into a Mac app, from the tables the build put beside its modules; empty: none.
    static func baked(inApp app: String) -> Set<String> {
        guard let tree = FileManager.default.enumerator(at: URL(filePath: app).appending(path: "Contents/Resources"), includingPropertiesForKeys: nil) else { return [] }
        var hashes: Set<String> = []
        for case let url as URL in tree {
            if tree.level > 3 { tree.skipDescendants() }
            guard url.lastPathComponent.hasSuffix(".exefs.tsv"), let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                if let hash = line.split(separator: "\t").first { hashes.insert(hash.lowercased()) }
            }
        }
        return hashes
    }

    /// Where a mod's patches stand for a Mac app.
    enum Standing: Equatable {
        /// In the app, and on.
        case applied
        /// On, and the app was made without them (or there is no app yet): the next build takes them.
        case nextBuild
        /// On, and the last build found no module of this version for any of them.
        case otherVersion
        /// Off, and still in the app: the next build leaves them out.
        case leavesAtNextBuild
        /// Off and not in the app.
        case off
    }

    /// `baked`: what the app has; `offered`: what its build was given (`GameExtras.offeredKey`).
    func standing(isOn: Bool, baked: Set<String>, offered: Set<String>) -> Standing {
        let applied = !hashes.isDisjoint(with: baked)
        guard isOn else { return applied ? .leavesAtNextBuild : .off }
        if applied { return hashes.isSubset(of: offered.union(baked)) ? .applied : .nextBuild }
        return hashes.isSubset(of: offered) ? .otherVersion : .nextBuild
    }
}
