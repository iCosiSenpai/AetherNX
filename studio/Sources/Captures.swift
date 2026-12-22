import AppKit
import Foundation

/// The screenshots the games save on this Mac: each game's album folder, ~/Pictures/HorizonNative/<title ID> (the launcher's DM_ALBUM_DIR,
/// dm/mac/launcher.c), where the engine writes PNG files (Window → Take Screenshot, or the controller's Capture button, in the game's own
/// window). Listed and read here, never written: a capture is only ever moved to the Trash, by the person.
enum Captures {
    struct Capture: Identifiable, Hashable, Sendable {
        let url: URL
        /// The title ID of the game whose album holds it (upper case, as the folder is named).
        let titleID: String
        let date: Date
        let size: Int64
        var id: String { url.path }
        var name: String { url.lastPathComponent }
    }

    /// The most captures a listing reads from one folder: a folder with more shows the newest.
    nonisolated static let listLimit = 5_000

    /// The album folder of a title ID.
    static func folder(for titleID: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appending(path: "Pictures/HorizonNative/\(titleID.uppercased())", directoryHint: .isDirectory)
    }

    /// Whether a file name is a capture: a visible PNG file (the engine's names are `<stamp>.png` or `<stamp>_<id>.png`).
    nonisolated static func isCapture(named name: String) -> Bool {
        !name.hasPrefix(".") && name.lowercased().hasSuffix(".png")
    }

    /// The captures of a title ID's album, the newest first. A folder that is not there, or cannot be read, has none. Walks one folder:
    /// call it off the main thread.
    nonisolated static func list(titleID: String, folder: URL) -> [Capture] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        var captures: [Capture] = []
        for url in entries where isCapture(named: url.lastPathComponent) {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let size = Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
            captures.append(Capture(url: url, titleID: titleID.uppercased(), date: values.contentModificationDate ?? .distantPast, size: size))
        }
        captures.sort { $0.date != $1.date ? $0.date > $1.date : $0.name > $1.name }
        return Array(captures.prefix(listLimit))
    }

    /// The captures of several games, newest first, read in one pass off the main thread.
    nonisolated static func list(titleIDs: [String], home: URL) -> [Capture] {
        var seen = Set<String>()
        return titleIDs.reduce(into: [Capture]()) { all, id in
            let upper = id.uppercased()
            guard Game.isTitleID(upper), seen.insert(upper).inserted else { return }
            all += list(titleID: upper, folder: folder(for: upper, home: home))
        }
        .sorted { $0.date != $1.date ? $0.date > $1.date : $0.name > $1.name }
    }

    /// Whether a capture is one the album of its title ID holds: a capture's name, directly in that album's folder (no path that leaves it).
    nonisolated static func owns(_ capture: Capture, home: URL) -> Bool {
        isCapture(named: capture.url.lastPathComponent)
            && capture.url.deletingLastPathComponent().standardizedFileURL == folder(for: capture.titleID, home: home).standardizedFileURL
    }

    /// Moves a capture to the Trash (the person can put it back until the Trash is emptied). Refuses anything `owns` does not accept.
    @MainActor
    static func trash(_ capture: Capture, completion: @escaping @MainActor (Error?) -> Void) {
        guard owns(capture, home: FileManager.default.homeDirectoryForCurrentUser) else {
            completion(CocoaError(.fileWriteNoPermission))
            return
        }
        NSWorkspace.shared.recycle([capture.url]) { _, error in
            MainActor.assumeIsolated { completion(error) }
        }
    }
}
