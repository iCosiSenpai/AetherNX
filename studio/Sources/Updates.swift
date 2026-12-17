import AppKit
import CryptoKit
import Foundation
import Observation
import Security
import zlib

/// Where AetherNX stands against the newest versions: the Studio app (GitHub releases) and the AetherNX tools checkout, the engine (its Git
/// remote). nxnative's changes reach the engine through AetherNX's syncs (docs/upstream.md), so they come as an engine update: an engine folder
/// cannot take them by itself (the histories are apart and a sync adapts them), and the app does not show what it cannot install.
@MainActor
@Observable
final class UpdateCenter {
    struct AppRelease: Equatable {
        var version: String
        var notes: String
        var page: URL
        var zip: URL?
        /// The size GitHub gives for the archive: a download of another size is not checked further.
        var zipSize: Int?
        var sums: URL?
    }

    struct Tools: Equatable {
        var behind: Int
        var ahead: Int
        var hasLocalChanges: Bool
        var branch: String
        var tracking: String
        var isTracking: Bool
        var newestCommit: String
        var newestVersion: String?
        /// What the changes touch: the engine (games are rebuilt to get it), the shader chain (every game's shaders are translated again at its next
        /// build), the Studio app's own sources (they come with a new release of the app, not with this update).
        var touchesEngine = false
        var touchesShaderChain = false
        var touchesApp = false
        /// A fast-forward pull applies: the folder follows its remote branch and has no changes of its own.
        var canUpdate: Bool { isTracking && ahead == 0 && !hasLocalChanges }
    }

    enum Phase: Equatable { case idle, checking, installing(String) }

    private(set) var phase: Phase = .idle
    private(set) var lastChecked: Date?
    /// A release newer than this app, else nil.
    private(set) var appRelease: AppRelease?
    private(set) var appError: String?
    private(set) var tools: Tools?
    private(set) var toolsError: String?
    /// The app's install can still be stopped: it has not replaced the app yet.
    private(set) var canCancelInstall = false
    @ObservationIgnored private var installTask: Task<Void, Never>?
    /// Whether a job runs now (AppModel sets it). The app's install ends by quitting AetherNX, which would stop the job without asking
    /// (App.swift): a checked update waits for the job to end before it replaces the app.
    @ObservationIgnored var isJobRunning: @MainActor () -> Bool = { false }

    nonisolated static let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    nonisolated static let releasesAPI = URL(string: "https://api.github.com/repos/iCosiSenpai/AetherNX/releases/latest")!
    /// Releases are signed with this Developer ID team; an update must be too.
    nonisolated static let publisherRequirement = #"identifier "io.github.icosisenpai.aethernx" and anchor apple generic and certificate leaf[subject.OU] = "6KV8L8WQ9D""#

    /// The engine's remote has changes this folder has not.
    var toolsUpdateAvailable: Bool { (tools?.behind ?? 0) > 0 }
    /// ... and Update can bring them (a folder with changes of its own is updated with git, by whoever made them).
    var engineUpdateReady: Bool { toolsUpdateAvailable && tools?.canUpdate == true }
    /// Something Update installs now.
    var hasUpdates: Bool { appRelease != nil || engineUpdateReady }
    var isChecking: Bool { phase == .checking }
    var isInstalling: Bool { if case .installing = phase { true } else { false } }

    /// Whether Update Now may run. Not while a job runs: the app's update ends by quitting AetherNX, which would stop the job without asking
    /// (App.swift), and the engine's update is a job of its own.
    nonisolated static func canUpdateNow(isInstalling: Bool, isChecking: Bool, isUpdatingEngine: Bool, isJobBusy: Bool) -> Bool {
        !isInstalling && !isChecking && !isUpdatingEngine && !isJobBusy
    }

    /// What was found, to show the launch notice once per new finding.
    var findings: String {
        [appRelease.map { "app \($0.version)" }, engineUpdateReady ? tools.map { "tools \($0.newestCommit)" } : nil].compactMap { $0 }.joined(separator: ", ")
    }

    /// A build of this app that the publisher signed (a release), not one made on this Mac.
    let isRelease = UpdateCenter.satisfiesPublisher(Bundle.main.bundleURL)

    // MARK: Checking

    func check(engine: URL?, completion: (@MainActor () -> Void)? = nil) {
        guard phase == .idle else { return }
        phase = .checking
        Task {
            async let release = Self.latestRelease()
            async let toolsResult = Self.toolsStatus(engine: engine)
            switch await release {
            case .success(let r): appRelease = r; appError = nil
            case .failure(let e): appError = e.message
            }
            switch await toolsResult {
            case .success(let t): tools = t; toolsError = nil
            case .failure(let e): tools = nil; toolsError = e.message
            }
            lastChecked = .now
            phase = .idle
            completion?()
        }
    }

    struct CheckError: Error { var message: String }

    private nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.httpAdditionalHeaders = [
            "User-Agent": "AetherNXStudio/\(currentVersion) (+https://github.com/iCosiSenpai/AetherNX)",
            "Accept": "application/vnd.github+json",
        ]
        return URLSession(configuration: configuration)
    }()

    private nonisolated static func json(_ url: URL) async -> Result<Any, CheckError> {
        guard let (data, response) = try? await session.data(from: url), let http = response as? HTTPURLResponse else {
            return .failure(CheckError(message: String(localized: "GitHub could not be reached.")))
        }
        if http.statusCode == 403 || http.statusCode == 429 {
            return .failure(CheckError(message: String(localized: "GitHub asks to wait before checking again (too many checks in an hour).")))
        }
        guard http.statusCode == 200, let object = try? JSONSerialization.jsonObject(with: data) else {
            return .failure(CheckError(message: String(localized: "GitHub answered \(http.statusCode).")))
        }
        return .success(object)
    }

    private nonisolated static func latestRelease() async -> Result<AppRelease?, CheckError> {
        switch await json(releasesAPI) {
        case .failure(let e): return .failure(e)
        case .success(let object):
            guard let release = object as? [String: Any], let tag = release["tag_name"] as? String,
                  let page = (release["html_url"] as? String).flatMap(URL.init(string:)) else {
                return .failure(CheckError(message: String(localized: "The release information could not be read.")))
            }
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            guard isVersion(version, newerThan: currentVersion) else { return .success(nil) }
            let assets = release["assets"] as? [[String: Any]] ?? []
            func asset(_ name: String) -> URL? {
                assets.first { $0["name"] as? String == name }.flatMap { ($0["browser_download_url"] as? String).flatMap(URL.init(string:)) }
            }
            let zipName = "AetherNX-\(version).zip"
            return .success(AppRelease(version: version, notes: release["body"] as? String ?? "", page: page, zip: asset(zipName),
                                       zipSize: assets.first { $0["name"] as? String == zipName }?["size"] as? Int, sums: asset("SHA256SUMS")))
        }
    }

    nonisolated static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let y = b.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private nonisolated static func git(_ engine: URL, _ arguments: [String], timeout: TimeInterval? = nil) async -> (ok: Bool, out: String) {
        // No password prompt, and a transfer that stalls (a captive portal, a dead proxy) gives up: the check must come back for the buttons it disables to work again
        let result = await CommandRunner.capture(executable: URL(filePath: "/usr/bin/git"), arguments: ["-C", engine.path] + arguments, directory: engine,
                                                 environment: ["GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": "/usr/bin/false", "GIT_HTTP_LOW_SPEED_LIMIT": "1000", "GIT_HTTP_LOW_SPEED_TIME": "20"],
                                                 timeout: timeout)
        return (result.status == 0, String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private nonisolated static func toolsStatus(engine: URL?) async -> Result<Tools?, CheckError> {
        guard let engine else { return .success(nil) }
        guard await git(engine, ["rev-parse", "--is-inside-work-tree"]).ok else {
            return .failure(CheckError(message: String(localized: "The AetherNX folder is not a Git checkout: download the tools again to get updates.")))
        }
        guard await git(engine, ["fetch", "--quiet", "origin"], timeout: 90).ok else {
            return .failure(CheckError(message: String(localized: "The tools' remote could not be reached.")))
        }
        let branch = await git(engine, ["rev-parse", "--abbrev-ref", "HEAD"]).out
        let upstreamRef = await git(engine, ["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"])
        var tracking = upstreamRef.ok ? upstreamRef.out : ""
        if tracking.isEmpty {
            // A branch of its own: compare with the remote's default branch
            let head = await git(engine, ["symbolic-ref", "--short", "refs/remotes/origin/HEAD"])
            tracking = head.ok && !head.out.isEmpty ? head.out : "origin/main"
        }
        let counts = await git(engine, ["rev-list", "--left-right", "--count", "HEAD...\(tracking)"]).out.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard counts.count == 2 else { return .failure(CheckError(message: String(localized: "The tools' history could not be compared with \(tracking).")) ) }
        let changes = await git(engine, ["status", "--porcelain", "--untracked-files=no"]).out
        let newest = await git(engine, ["rev-parse", "--short", tracking]).out
        let version = await git(engine, ["show", "\(tracking):VERSION"])
        var tools = Tools(behind: counts[1], ahead: counts[0], hasLocalChanges: !changes.isEmpty, branch: branch, tracking: tracking,
                          isTracking: upstreamRef.ok, newestCommit: newest, newestVersion: version.ok ? version.out : nil)
        if counts[1] > 0 {
            let files = await git(engine, ["diff", "--name-only", "HEAD...\(tracking)"]).out.split(separator: "\n").map(String.init)
            (tools.touchesEngine, tools.touchesShaderChain, tools.touchesApp) = Self.impact(of: files)
        }
        return .success(tools)
    }

    /// What a set of changed files means for the player: (engine, shader chain, app).
    nonisolated static func impact(of files: [String]) -> (Bool, Bool, Bool) {
        let engine = files.contains { $0.hasPrefix("dm/") || ($0.hasPrefix("scripts/") && !$0.hasPrefix("scripts/release")) }
        let chain = files.contains { $0 == "dm/gfx/nvn/dmsh_chain.h" || $0.hasPrefix("dm/gfx/tools/dmsh_xlate") || $0 == "dm/gfx/tools/dmsh_chain.lock" }
        let app = files.contains { $0.hasPrefix("studio/") }
        return (engine, chain, app)
    }

    // MARK: Installing the app

    /// Downloads the release, checks its checksum and its signature, puts it in place of this app and opens it. The download goes to a file and
    /// every check runs off the main thread (`download`, `verifyDownload`); until the app is replaced, `cancelInstall` stops it.
    /// A build made on this Mac (not signed by the publisher) opens the release page instead.
    func installApp() {
        guard let release = appRelease, !isInstalling else { return }
        guard isRelease, let zip = release.zip, let sums = release.sums else {
            NSWorkspace.shared.open(release.page)
            return
        }
        let current = Bundle.main.bundleURL
        // Run from the disk image (read-only) or from where macOS keeps a downloaded app apart until it is moved (App Translocation, also read-only): the bundle
        // cannot be replaced there, so the release page opens instead of a download that would end in a file system error
        guard FileManager.default.isWritableFile(atPath: current.deletingLastPathComponent().path), !current.path.contains("/AppTranslocation/") else {
            appError = String(localized: "AetherNX runs from a place it cannot replace itself in (its disk image, or a downloaded copy not yet moved): move it to Applications to update in place.")
            NSWorkspace.shared.open(release.page)
            return
        }
        appError = nil
        canCancelInstall = true
        phase = .installing(String(localized: "Downloading AetherNX \(release.version)…"))
        let version = release.version, size = release.zipSize
        installTask = Task {
            var folder: URL?
            do {
                let made = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
                folder = made
                let app = try await Self.download(zip: zip, sums: sums, version: version, expectedSize: size, into: made) { step in
                    if self.isInstalling { self.phase = .installing(step) }
                }
                try Task.checkCancellation()
                if isJobRunning() {
                    phase = .installing(String(localized: "Ready to install: waiting for the running job to end…"))
                    while isJobRunning() { try await Task.sleep(for: .seconds(2)) }   // a Stop the Update meanwhile ends here
                }
                canCancelInstall = false
                phase = .installing(String(localized: "Installing…"))
                _ = try FileManager.default.replaceItemAt(current, withItemAt: app)
                try? FileManager.default.removeItem(at: made)   // now: relaunch ends this process
                Self.relaunch(current)
            } catch {
                if let folder { try? FileManager.default.removeItem(at: folder) }
                canCancelInstall = false
                phase = .idle
                // Stopped by the person: nothing to say
                if !(Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled) {
                    appError = (error as? CheckError)?.message ?? error.localizedDescription
                }
            }
            installTask = nil
        }
    }

    /// Stops the app's install while it downloads or checks; the app stays as it is.
    func cancelInstall() {
        guard canCancelInstall else { return }
        installTask?.cancel()
    }

    /// The largest archive a release may be: far over AetherNX's, far under what would fill a disk.
    nonisolated static let maxArchiveSize = 2 << 30

    /// The archive downloaded into `folder` as a file, SHA256SUMS beside it, then `verifyDownload`. Off the main thread.
    nonisolated static func download(zip: URL, sums: URL, version: String, expectedSize: Int?, into folder: URL,
                                     progress: @escaping @MainActor @Sendable (String) -> Void) async throws -> URL {
        let (temporary, archiveResponse) = try await session.download(from: zip)
        let archive = folder.appending(path: zip.lastPathComponent)
        try FileManager.default.moveItem(at: temporary, to: archive)   // the download's own file is not removed for us
        let (list, listResponse) = try await session.data(from: sums)
        guard (archiveResponse as? HTTPURLResponse)?.statusCode == 200, (listResponse as? HTTPURLResponse)?.statusCode == 200, list.count < 1 << 16 else {
            throw CheckError(message: String(localized: "The download did not complete."))
        }
        await progress(String(localized: "Checking the download…"))
        return try await verifyDownload(archive, sums: list, version: version, expectedSize: expectedSize, in: folder)
    }

    /// Checks a downloaded release archive and unpacks it in `folder`: its size, its SHA-256 against SHA256SUMS (read in pieces), what it holds
    /// (`isSafeAppArchive`, on the file mapped, not copied), then ditto, the publisher's signature and the version. Returns the app. Off the
    /// main thread, and it stops at the next step once its task is cancelled.
    nonisolated static func verifyDownload(_ archive: URL, sums: Data, version: String, expectedSize: Int?, in folder: URL) async throws -> URL {
        try Task.checkCancellation()
        let size = ((try? FileManager.default.attributesOfItem(atPath: archive.path))?[.size] as? NSNumber)?.intValue ?? -1
        guard size > 0, size <= maxArchiveSize, expectedSize.map({ $0 == size }) ?? true else {
            throw CheckError(message: String(localized: "The download is not the size the release gives: it was not installed."))
        }
        let digest = try sha256(of: archive)
        guard listedDigest(in: sums, for: archive.lastPathComponent) == digest else {
            throw CheckError(message: String(localized: "The download does not match the release's checksum."))
        }
        try Task.checkCancellation()
        // What is unpacked before the signature is checked must stay in this folder: only the app (and ditto's __MACOSX copy of its metadata), no path
        // that leaves the folder and no link a later entry could be written through (the checksum comes from the same release, so it proves nothing about that)
        guard isSafeAppArchive(try Data(contentsOf: archive, options: .alwaysMapped)) else {
            throw CheckError(message: String(localized: "The download holds something other than the app: it was not installed."))
        }
        try Task.checkCancellation()
        let unpacked = folder.appending(path: "unpacked")
        let ditto = await CommandRunner.capture(executable: URL(filePath: "/usr/bin/ditto"), arguments: ["-x", "-k", archive.path, unpacked.path], directory: nil)
        try Task.checkCancellation()
        let app = unpacked.appending(path: "AetherNX.app")
        guard ditto.status == 0, FileManager.default.fileExists(atPath: app.path) else { throw CheckError(message: String(localized: "The download could not be unpacked.")) }
        guard satisfiesPublisher(app), Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version else {
            throw CheckError(message: String(localized: "The downloaded app is not signed by AetherNX's publisher, or is another version: it was not installed."))
        }
        try Task.checkCancellation()
        return app
    }

    /// A file's SHA-256 in lower-case hex, read a megabyte at a time.
    nonisolated static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            if Task.isCancelled { throw CancellationError() }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The digest SHA256SUMS gives for `name` ("<hex>  <name>"), in lower case.
    nonisolated static func listedDigest(in sums: Data, for name: String) -> String? {
        String(decoding: sums, as: UTF8.self).split(whereSeparator: \.isNewline)
            .first { $0.hasSuffix(" " + name) }?.split(separator: " ").first.map { $0.lowercased() }
    }

    /// Whether the code at `url` is signed by the publisher, nested code included (codesign --verify --deep --strict -R).
    nonisolated static func satisfiesPublisher(_ url: URL) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(publisherRequirement as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// Whether every entry of a release archive stays in the folder it is unpacked in: a file or a folder (no link) under
    /// AetherNX.app/ or ditto's __MACOSX/, with no empty, "." or ".." part, no backslash and no leading "/".
    nonisolated static func isSafeAppArchive(_ data: Data) -> Bool {
        guard let entries = zipEntries(data), !entries.isEmpty else { return false }
        return entries.allSatisfy { entry in
            let type = entry.mode & 0o170000
            guard type == 0 || type == 0o100000 || type == 0o040000, !entry.name.contains("\\") else { return false }
            var parts = entry.name.split(separator: "/", omittingEmptySubsequences: false)
            if parts.count > 1, parts.last == "" { parts.removeLast() }   // a folder's name ends in "/"
            guard let first = parts.first, first == "AetherNX.app" || first == "__MACOSX" else { return false }
            return parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
        }
    }

    /// The entries of a ZIP archive as ditto unpacks it, name and Unix mode, or nil when a reader could find anything else.
    /// ditto walks the local headers in file order, names each entry from its local header and takes its mode from the central
    /// directory record of the same rank; it also unpacks a local entry the central directory leaves out. So the local headers
    /// must follow one another from the start of the file to the central directory, each with the name and sizes of its record,
    /// and each compressed stream must end where its record says. Zip64, encryption and methods other than stored and deflate
    /// are refused: a release is a ditto archive far under 4 GB.
    nonisolated static func zipEntries(_ data: Data) -> [(name: String, mode: UInt16)]? {
        data.withUnsafeBytes { zipEntries(bytes: $0) }   // a mapped file is read in place, not copied
    }

    private nonisolated static func zipEntries(bytes: UnsafeRawBufferPointer) -> [(name: String, mode: UInt16)]? {
        func u16(_ at: Int) -> Int? { at >= 0 && at + 2 <= bytes.count ? Int(bytes[at]) | Int(bytes[at + 1]) << 8 : nil }
        func u32(_ at: Int) -> Int? { u16(at).flatMap { low in u16(at + 2).map { low | $0 << 16 } } }
        // The end record: 22 bytes, then a comment that must reach the end of the file exactly
        guard bytes.count >= 22,
              let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 22 - 0xFFFF), by: -1)
                .first(where: { u32($0) == 0x0605_4b50 && u16($0 + 20) == bytes.count - $0 - 22 }),
              u16(end + 4) == 0, u16(end + 6) == 0, let count = u16(end + 10), u16(end + 8) == count, count != 0xFFFF,
              let size = u32(end + 12), let start = u32(end + 16), start + size == end else { return nil }
        var entries: [(name: String, mode: UInt16)] = []
        var record = start, local = 0
        for _ in 0..<count {
            guard u32(record) == 0x0201_4b50, let flags = u16(record + 8), let method = u16(record + 10),
                  let packed = u32(record + 20), let unpacked = u32(record + 24), let nameLength = u16(record + 28),
                  let extraLength = u16(record + 30), let commentLength = u16(record + 32), let attributes = u32(record + 38),
                  let offset = u32(record + 42), record + 46 + nameLength + extraLength + commentLength <= end,
                  flags & 1 == 0, method == 0 || method == 8, packed != 0xFFFF_FFFF, unpacked != 0xFFFF_FFFF else { return nil }
            let name = bytes[(record + 46)..<(record + 46 + nameLength)]
            guard !name.contains(0), let text = String(bytes: name, encoding: .utf8) else { return nil }
            // Its local header comes right after the previous entry, with the same name, flags and method
            guard offset == local, u32(local) == 0x0403_4b50, u16(local + 6) == flags, u16(local + 8) == method,
                  u16(local + 26) == nameLength, let localExtra = u16(local + 28),
                  local + 30 + nameLength + localExtra + packed <= start,
                  bytes[(local + 30)..<(local + 30 + nameLength)].elementsEqual(name) else { return nil }
            let body = local + 30 + nameLength + localExtra
            if flags & 8 == 0 {
                guard u32(local + 18) == packed, u32(local + 22) == unpacked else { return nil }
            }
            if method == 0 {
                guard flags & 8 == 0, packed == unpacked else { return nil }   // a stored entry's end is known only from its sizes
            } else {
                guard inflates(bytes, from: body, count: packed, to: unpacked) else { return nil }
            }
            local = body + packed
            if flags & 8 != 0 {
                // The data descriptor, with or without its signature, repeats the record's sizes
                let sizes = u32(local) == 0x0807_4b50 ? local + 8 : local + 4
                guard u32(sizes) == packed, u32(sizes + 4) == unpacked else { return nil }
                local = sizes + 8
            }
            entries.append((text, UInt16(attributes >> 16)))
            record += 46 + nameLength + extraLength + commentLength
        }
        guard record == end, local == start else { return nil }
        return entries
    }

    /// Whether `count` bytes from `start` are one raw deflate stream that ends on its last byte and inflates to `size` bytes, so
    /// that a reader finding the end by inflating stops where the central directory says. zlib reports what it did not read;
    /// the Compression framework does not.
    nonisolated static func inflates(_ bytes: UnsafeRawBufferPointer, from start: Int, count: Int, to size: Int) -> Bool {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, zlibVersion(), Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return false }
        defer { inflateEnd(&stream) }
        var scratch = [UInt8](repeating: 0, count: 1 << 16)
        guard let base = bytes.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
        return scratch.withUnsafeMutableBufferPointer { output in
            stream.next_in = UnsafeMutablePointer(mutating: base + start)
            stream.avail_in = UInt32(count)
            while true {
                stream.next_out = output.baseAddress
                stream.avail_out = UInt32(output.count)
                let status = inflate(&stream, Z_NO_FLUSH)
                if status == Z_STREAM_END { return stream.avail_in == 0 && stream.total_out == UInt(size) }
                // The input ran out before the end, the stream is damaged, or it inflates past the record's size
                if status != Z_OK || stream.total_out > UInt(size) { return false }
            }
        }
    }

    /// Opens the app again once this process has ended.
    private static func relaunch(_ app: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let waiter = Process()
        waiter.executableURL = URL(filePath: "/bin/sh")
        waiter.arguments = ["-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.3; done; /usr/bin/open \"$0\"", app.path]
        try? waiter.run()
        NSApp.terminate(nil)
    }
}
