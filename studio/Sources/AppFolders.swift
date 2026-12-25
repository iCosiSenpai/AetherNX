import Foundation

/// The Mac's folders of the games AetherNX makes: `~/Library/Application Support/AetherNX` (saves, env.txt), `~/Library/Logs/AetherNX` and
/// `~/Pictures/AetherNX` (screenshots). They were named HorizonNative until AetherNX 2.5: each takes its name, and a link stays under the old one for the
/// game apps built before, which know only that. The game apps' launcher (dm/mac/launcher.c) and the aethernx tool (scripts/app_folders.py) have the same
/// rule: whichever starts first does it.
enum AppFolders {
    static let name = "AetherNX", oldName = "HorizonNative"
    static let places = ["Library/Application Support", "Library/Logs", "Pictures"]

    /// Never over a file, never a deletion of one: where both folders hold the same game's, both stay as they are.
    static func adopt(home: String = NSHomeDirectory()) {
        let fm = FileManager.default
        for place in places {
            let base = URL(filePath: home, directoryHint: .isDirectory).appending(path: place)
            let old = base.appending(path: oldName).path, new = base.appending(path: name).path
            guard (try? fm.attributesOfItem(atPath: old))?[.type] as? FileAttributeType == .typeDirectory else { continue }   // none, or the link already
            if (try? fm.attributesOfItem(atPath: new)) == nil {
                guard (try? fm.moveItem(atPath: old, toPath: new)) != nil else { continue }
            } else {
                for entry in (try? fm.contentsOfDirectory(atPath: old)) ?? [] where entry != ".DS_Store" {
                    try? fm.moveItem(atPath: old + "/" + entry, toPath: new + "/" + entry)   // refuses when the new folder has one
                }
                unlink(old + "/.DS_Store")
                guard rmdir(old) == 0 else {   // said, never decided here: which of two saves to keep is the player's choice
                    let stay = ((try? fm.contentsOfDirectory(atPath: old)) ?? []).sorted().joined(separator: ", ")
                    NSLog("%@", "[RED] \(old) and \(new) both hold \(stay): AetherNX uses the second; the first stays as it is")
                    continue
                }
            }
            try? fm.createSymbolicLink(atPath: old, withDestinationPath: name)
        }
    }
}
