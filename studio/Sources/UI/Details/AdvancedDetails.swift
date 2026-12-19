import AppKit
import SwiftUI

/// The game's files for diagnosis, a bug report, and the developer tools (behind their own switch, kept as before in `showsDeveloperTools`).
/// Each item shows only when what it opens is there, checked off the main thread, again after a job and when AetherNX comes to the front.
struct AdvancedDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @AppStorage("showsDeveloperTools") private var showsDeveloperTools = false
    let game: Game

    @State private var found: FoundPaths?
    @State private var reloads = 0

    private var jobRunning: Bool { model.jobFor(game)?.isRunning == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            files
            bugReport
            developerTools
        }
        .task(id: ReloadKey(game: game, reloads: reloads, jobRunning: model.job?.isRunning == true)) {
            found = await FoundPaths.check(game)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reloads += 1 }
    }

    private struct ReloadKey: Equatable {
        let game: Game
        let reloads: Int
        let jobRunning: Bool
    }

    // MARK: Files

    private var files: some View {
        DetailsGroup(title: "Files") {
            if let found {
                if let work = found.work {
                    DetailsItemRow(systemImage: "hammer", title: Text("Build folder"), detail: Text(verbatim: Redaction.redact(work))) {
                        Button("Show Build Folder") { Finder.reveal(work) }
                    }
                }
                if let saves = found.saves {
                    DetailsItemRow(systemImage: "externaldrive", title: Text("Saves and game data"), detail: Text(verbatim: Redaction.redact(saves))) {
                        Button("Show Saves") { Finder.reveal(saves) }
                    }
                }
                if let log = found.log {
                    DetailsItemRow(systemImage: "doc.text", title: Text("Game log"),
                                   detail: Text("What the game wrote while it last ran; the run before it is kept beside it.")) {
                        Button("Open Game Log") {
                            if FileManager.default.fileExists(atPath: log) { Finder.open(log) } else { Finder.reveal(log) }
                        }
                    }
                }
                if found.work == nil && found.saves == nil && found.log == nil {
                    Text("Nothing on this Mac yet: the build folder, the saves and the log appear once the game is built and played.")
                        .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    // MARK: Bug report

    private var bugReport: some View {
        DetailsGroup(title: "Bug report") {
            if game.isBuildable && game.isExtracted {
                DetailsItemRow(systemImage: "ladybug", title: Text("Make a bug report"),
                               detail: Text("A zip of the game's logs, versions and settings, never any game data. It is saved on the Desktop and shown in the Finder.")) {
                    Button("Make Bug Report…") { startJob { model.makeBugReport(game) } }
                    .disabled(!model.canStartJob)
                }
                if model.engine == nil {
                    HStack {
                        Text("The engine is not set up yet: see Settings › Requirements.").font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Requirements…") { presentation.openSettings(.requirements) }.controlSize(.small)
                    }
                } else if !model.canStartJob {
                    Text("Another job is running: the report can start when it ends.").font(.caption).foregroundStyle(.secondary)
                }
            } else if game.isBuildable {
                Text("A bug report reads what the build extracted: build the game once first.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Unpack the archive and build the game first.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Developer tools

    private var developerTools: some View {
        DetailsGroup(title: "Developer tools") {
            Toggle("Show developer tools", isOn: $showsDeveloperTools)
                .toggleStyle(.switch)
                .font(.system(size: 13))
            if showsDeveloperTools {
                Text("For reverse engineering and decompilation work on your own copy. The results stay in the game's build folder; keep them private.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                toolRow(systemImage: "tablecells", title: Text("Function tables"),
                        status: found?.decomp != nil ? Text("Made") : Text("Not made yet"),
                        detail: Text("Functions and symbols of every module, with a C++ project that has the SDK headers."),
                        folder: found?.decomp) {
                    Button("Make") { startJob { model.generateFunctionTables(game) } }
                        .disabled(!canRunTools)
                }
                Divider()
                toolRow(systemImage: "chevron.left.forwardslash.chevron.right", title: Text("C translation (nxrt)"),
                        status: game.liftedFiles > 0 ? Text("\(game.liftedFiles) C files") : Text("Not made yet"),
                        detail: Text("The main module translated to C by nxrt's static recompiler. Needs the unicorn package."),
                        folder: found?.lifted) {
                    Button("Translate") { startJob { model.lift(game) } }
                        .disabled(!canRunTools)
                }
                if !game.isExtracted {
                    Text("Build the game once first: these tools read its extracted files.").font(.caption).foregroundStyle(.secondary)
                } else if !model.canStartJob {
                    Text("Another job is running: the tools can start when it ends.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var canRunTools: Bool { model.canStartJob && game.isExtracted && !jobRunning }

    private func startJob(_ start: () -> Void) {
        presentation.startJob(for: game, start)
    }

    private func toolRow<Run: View>(systemImage: String, title: Text, status: Text, detail: Text, folder: String?, @ViewBuilder run: @escaping () -> Run) -> some View {
        DetailsItemRow(systemImage: systemImage, title: Text("\(title) · \(status)"), detail: detail) {
            if let folder {
                Button("Show") { Finder.reveal(folder) }
                    .help(Text(verbatim: Redaction.redact(folder)))
            }
            run()
        }
    }
}

/// Which of the game's folders and files are on this Mac, checked off the main thread.
private struct FoundPaths {
    var work: String?
    var saves: String?
    var log: String?
    var decomp: String?
    var lifted: String?

    static func check(_ game: Game) async -> FoundPaths {
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            func existing(_ path: String?) -> String? { path.flatMap { fm.fileExists(atPath: $0) ? $0 : nil } }
            let decomp = existing(game.decompDir)
            return FoundPaths(work: existing(game.workDir), saves: existing(game.saveDir), log: existing(game.logFile), decomp: decomp,
                              lifted: existing(decomp.map { ($0 as NSString).appendingPathComponent("lifted") }))
        }.value
    }
}
