import AppKit
import Foundation

/// The AetherNX checkout the app drives: it holds `./aethernx` and the build scripts.
enum Engine {
    static func isEngine(_ url: URL) -> Bool {
        let fm = FileManager.default
        return fm.isExecutableFile(atPath: url.appending(path: "aethernx").path)
            && fm.fileExists(atPath: url.appending(path: "scripts/build_ipa_from_nsp.py").path)
    }

    /// The saved folder, else a checkout the app sits in (build/AetherNX.app), else a few usual places.
    static func locate(saved: String) -> URL? {
        if !saved.isEmpty {
            let url = URL(filePath: (saved as NSString).expandingTildeInPath)
            if isEngine(url) { return url }
        }
        var url = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 0..<3 {
            if isEngine(url) { return url }
            url = url.deletingLastPathComponent()
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        for path in ["AetherNX", "Developer/AetherNX", "dev/AetherNX", "Projects/AetherNX", "GitHub/AetherNX", "Documents/GitHub/AetherNX", "Documents/AetherNX"] {
            let candidate = home.appending(path: path)
            if isEngine(candidate) { return candidate }
        }
        return nil
    }

    static var defaultCloneLocation: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "AetherNX")
    }

    /// The hidden folders beside defaultCloneLocation a download is made in before its check (AppModel.downloadEngine).
    static let downloadPrefix = ".AetherNX-download-"

    /// The check a downloaded AetherNX passes before it becomes the AetherNX folder, as a zsh script run in the download: every object of its history is
    /// there and matches its hash (`git fsck`, a few seconds), the files on disk are the downloaded ones, it has what isEngine looks for and a VERSION,
    /// and nothing took its place in the meantime; then it moves there. Each failure says what it was on stderr, in the app's language, which the
    /// progress card shows.
    static func downloadCheck(_ partial: URL, into destination: URL) -> String {
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let target = quoted(destination.path)
        let damaged = String(localized: "The download is incomplete or damaged: git fsck found objects missing or not matching their hash.")
        let changed = String(localized: "Files of the download differ from what was downloaded.")
        let incomplete = String(localized: "The download is not a complete AetherNX folder.")
        let appeared = String(localized: "\(destination.path) appeared during the download: nothing was moved.")
        let moved = String(localized: "Checked, and moved to \(destination.path)")
        return """
            git fsck --no-progress --no-dangling || { echo \(quoted(damaged)) >&2; exit 1; }
            [ -z "$(git status --porcelain)" ] || { echo \(quoted(changed)) >&2; exit 1; }
            [ -x aethernx ] && [ -f scripts/build_ipa_from_nsp.py ] && [ -s VERSION ] || { echo \(quoted(incomplete)) >&2; exit 1; }
            [ ! -e \(target) ] || { echo \(quoted(appeared)) >&2; exit 1; }
            mv \(quoted(partial.path)) \(target) && echo \(quoted(moved))
            """
    }
}

/// Runs a command and hands its output over line by line.
@MainActor
final class CommandRunner {
    private let process = Process()
    private(set) var isRunning = false

    init(executable: URL, arguments: [String], directory: URL?, environment: [String: String] = [:]) {
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        var env = ProcessInfo.processInfo.environment
        // An app started from Finder has a short PATH: add Homebrew's, where the build's tools live.
        let path = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", path].joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        for (key, value) in environment { env[key] = value }
        process.environment = env
    }

    /// Starts the process; `onLine` gets each line (stdout or stderr), `onExit` the exit status.
    func start(onLine: @escaping @MainActor (String, Bool) -> Void, onExit: @escaping @MainActor (Int32) -> Void) throws {
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        // The exit is reported once both readers have read to the end: both are counted in before the process can end. A grandchild that
        // keeps a pipe open (a daemon xcodebuild or devicectl started) would hold that end for good: after the process itself has ended, the
        // readers get `readerGrace` seconds, then the exit is reported anyway and later lines are dropped.
        let group = DispatchGroup()
        group.enter(); group.enter()
        let ended = ExitLatch()
        process.terminationHandler = { process in
            let status = process.terminationStatus
            DispatchQueue.global(qos: .utility).async {
                _ = group.wait(timeout: .now() + Self.readerGrace)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard ended.close() else { return }
                        self.isRunning = false
                        onExit(status)
                    }
                }
            }
        }
        do {
            try process.run()
        } catch {
            // Nothing started: no reader is left waiting on pipes this process holds open (each failed start used to leave two threads and four descriptors)
            group.leave(); group.leave()
            for pipe in [out, err] { try? pipe.fileHandleForReading.close(); try? pipe.fileHandleForWriting.close() }
            throw error
        }
        isRunning = true
        for (pipe, isError) in [(out, false), (err, true)] {
            Thread.detachNewThread {
                let handle = pipe.fileHandleForReading
                var buffer = Data()
                // The lines of one read go to the main thread together, and the reader waits for them to be handled before it reads on:
                // a tool that writes thousands of lines a second slows down at its pipe instead of flooding the main thread.
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    var lines: [String] = []
                    while let newline = buffer.firstIndex(of: 0x0A) {
                        lines.append(String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self))
                        buffer.removeSubrange(buffer.startIndex...newline)
                    }
                    if !lines.isEmpty {
                        DispatchQueue.main.sync { MainActor.assumeIsolated { if !ended.isClosed { for line in lines { onLine(line, isError) } } } }
                    }
                }
                if !buffer.isEmpty {
                    let line = String(decoding: buffer, as: UTF8.self)
                    DispatchQueue.main.sync { MainActor.assumeIsolated { if !ended.isClosed { onLine(line, isError) } } }
                }
                group.leave()
            }
        }
    }

    /// A front end's cancel (docs/frontends.md): SIGTERM, which every tool handles by stopping its own children and closing the
    /// stage; SIGKILL only if the process is still there 20 seconds later (a tool that hangs in its cleanup).
    func interrupt() {
        guard process.isRunning else { return }
        process.terminate()
        let process = self.process
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.killDelay) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    nonisolated static let killDelay: TimeInterval = 20
    /// How long the readers may still read after the process ended (output a grandchild still holds open).
    nonisolated static let readerGrace: TimeInterval = 5

    /// Closes once: the exit is reported a single time, and lines that come after it are dropped.
    final class ExitLatch: @unchecked Sendable {
        private let lock = NSLock()
        private var closed = false
        var isClosed: Bool { lock.withLock { closed } }
        /// True for the first caller only.
        func close() -> Bool { lock.withLock { defer { closed = true }; return !closed } }
    }

    /// Bytes read by a pipe's reader thread, handed over under a lock whenever the caller asks (also before the reader ended).
    final class ByteBox: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes = Data()
        func append(_ chunk: Data) { lock.withLock { bytes.append(chunk) } }
        var data: Data { lock.withLock { bytes } }
    }

    /// Runs to the end and returns stdout and stderr; for short commands such as scan and doctor. With a timeout, a command still running then is
    /// ended (SIGTERM, then SIGKILL 5 seconds later) and its status is what that makes of it: a network command that stalls must not hold its caller
    /// for good. Output that a grandchild keeps open after the command ended is not waited for longer than a few seconds either.
    nonisolated static func capture(executable: URL, arguments: [String], directory: URL?, environment: [String: String] = [:],
                                    timeout: TimeInterval? = nil) async -> (status: Int32, stdout: Data, stderr: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                process.currentDirectoryURL = directory
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = ["/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin"].joined(separator: ":")
                for (key, value) in environment { env[key] = value }
                process.environment = env
                let out = Pipe()
                let err = Pipe()
                process.standardOutput = out
                process.standardError = err
                process.standardInput = FileHandle.nullDevice
                let exited = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in exited.signal() }
                do {
                    try process.run()
                } catch {
                    for pipe in [out, err] { try? pipe.fileHandleForReading.close(); try? pipe.fileHandleForWriting.close() }
                    continuation.resume(returning: (-1, Data(), error.localizedDescription))
                    return
                }
                // Each pipe on a thread of its own, so that neither fills while the other is read; their bytes are kept as they come
                let outBox = ByteBox(), errBox = ByteBox()
                let readers = DispatchGroup()
                for (pipe, box) in [(out, outBox), (err, errBox)] {
                    readers.enter()
                    Thread.detachNewThread {
                        let handle = pipe.fileHandleForReading
                        while true {
                            let chunk = handle.availableData
                            if chunk.isEmpty { break }
                            box.append(chunk)
                        }
                        readers.leave()
                    }
                }
                if let timeout, exited.wait(timeout: .now() + timeout) == .timedOut {
                    process.terminate()
                    if exited.wait(timeout: .now() + 5) == .timedOut {
                        kill(process.processIdentifier, SIGKILL)
                        exited.wait()
                    }
                } else if timeout == nil {
                    exited.wait()
                }
                _ = readers.wait(timeout: .now() + readerGrace)
                continuation.resume(returning: (process.terminationStatus, outBox.data, String(decoding: errBox.data, as: UTF8.self)))
            }
        }
    }
}

enum Finder {
    static func reveal(_ path: String) {
        let fm = FileManager.default
        if fm.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
        } else {
            let parent = (path as NSString).deletingLastPathComponent
            if fm.fileExists(atPath: parent) { NSWorkspace.shared.open(URL(filePath: parent)) }
        }
    }

    static func open(_ path: String) {
        NSWorkspace.shared.open(URL(filePath: path))
    }
}

extension Int64 {
    var fileSize: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
