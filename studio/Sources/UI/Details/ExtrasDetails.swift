import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The game's mods and cheats, kept beside its save (its folder in the cloud folder it syncs through, else on this Mac; GameExtras). The
/// Mac app reads the file changes that are on at its next start, with no rebuild: after each change `refreshExtras` writes them into the app's
/// preferences. Code patches are part of the app: each mod says whether its patches are in it, and Prepare Again puts it right.
/// The folders are read off the main thread, again after each change and when AetherNX comes to the front.
struct ExtrasDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    let game: Game

    @State private var snapshot: ExtrasSnapshot?
    @State private var reloads = 0
    @State private var working = false
    @State private var problems: [String] = []
    @State private var trashing: GameExtras.Mod?
    @State private var cheatConflicts: CheatConflicts?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            mods
            cheats
        }
        .task(id: ReloadKey(game: game, reloads: reloads, extras: model.extrasRevision)) {
            snapshot = await ExtrasSnapshot.read(game: game, app: presentation.engine(for: game, at: .mac).app)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reloads += 1 }
        .alert(trashing.map { String(localized: "Move the mod “\($0.name)” to the Trash?") } ?? "", isPresented: Binding(get: { trashing != nil }, set: { if !$0 { trashing = nil } }),
               presenting: trashing) { mod in
            Button("Move to Trash", role: .destructive) { trash(mod) }
            Button("Cancel", role: .cancel) {}
        } message: { mod in
            Text("The folder \(Redaction.redact(mod.path)) goes to the Trash. The game no longer uses it from its next start; it stays in the Trash until you empty it.")
        }
        .alert(String(localized: "Replace \(cheatConflicts?.urls.count ?? 0) cheat files?"), isPresented: Binding(get: { cheatConflicts != nil }, set: { if !$0 { cheatConflicts = nil } }),
               presenting: cheatConflicts) { conflicts in
            Button("Replace", role: .destructive) { copyCheats(conflicts.urls, into: conflicts.folder, replacing: true) }
            Button("Keep the Existing Files", role: .cancel) {}
        } message: { conflicts in
            Text("The Cheats folder already has \(conflicts.urls.map(\.lastPathComponent).formatted(.list(type: .and))). Replacing them loses the cheats in the files there now.")
        }
    }

    private struct ReloadKey: Equatable {
        let game: Game
        let reloads: Int
        let extras: Int
    }

    private struct CheatConflicts: Identifiable {
        let id = UUID()
        let urls: [URL]
        let folder: String
    }

    // MARK: Mods

    private var mods: some View {
        DetailsGroup(title: "Mods") {
            if game.titleId == nil {
                Text("Mods need the game's title ID: build the game once.").font(.system(size: 13)).foregroundStyle(.secondary)
            } else if let snapshot, let folder = snapshot.modsFolder {
                let off = Set(snapshot.state.off)
                DetailsItemRow(systemImage: "puzzlepiece.extension",
                               title: snapshot.mods.isEmpty ? Text("No mods yet")
                                                            : Text("\(snapshot.mods.filter { !off.contains($0.name) && $0.isUsable }.count) of \(snapshot.mods.count) on"),
                               detail: Text(verbatim: CloudSaves.displayName(folder))) {
                    if working { ProgressView().controlSize(.small) }
                    Button("Add…") { addMods(into: folder) }
                        .disabled(working || Library.isReadOnly)
                        .help("Copies mods into the game's Mods folder: folders with romfs or exefs inside, .zip files of them, or code patches (.ips, .pchtxt).")
                    Button("Show in Finder") { reveal(folder) }
                }
                ForEach(Array(snapshot.mods.enumerated()), id: \.element.id) { index, mod in
                    Divider()
                    modRow(mod, isOn: !off.contains(mod.name), index: index, snapshot: snapshot)
                }
                if !snapshot.mods.isEmpty {
                    Text("Mods higher in the list win when two change the same file. File changes apply at the game's next start; code patches when you prepare the game again, for iPhone and iPad too.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if snapshot.needsBuild { rebuildRow }
                if model.nextendo.isOn {
                    Text("Mods and cheats stay off while a game plays online: Nextendo bans altered play. They come back at the next start offline.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(problems, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.paletteWarning).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Link("Find Mods on GameBanana", destination: GameExtras.gameBanana(game.name))
                    Spacer()
                }
                .font(.system(size: 13))
                .help("Opens GameBanana's search for this game in your browser. File mods (romfs) and code patches (.ips, .pchtxt) work; mods that need a loader do not.")
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func modRow(_ mod: GameExtras.Mod, isOn: Bool, index: Int, snapshot: ExtrasSnapshot) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Toggle(isOn: Binding(get: { isOn && mod.isUsable }, set: { setOn(mod, $0, snapshot: snapshot) })) {
                Text(verbatim: mod.name)
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(!mod.isUsable || working || Library.isReadOnly)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: mod.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if mod.romfs == nil, mod.patches == nil {
                    caption("No romfs or exefs folder inside: not a mod the engine can use.", warns: true)
                } else if mod.romfs?.contains(":") == true || mod.patches?.problem == .colon {
                    caption("Its folder's path has a colon (:), which the game app cannot take: rename the folder.", warns: true)
                } else if let patches = mod.patches {
                    codeCaption(patches, isOn: isOn, snapshot: snapshot)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button { move(mod, by: -1, snapshot: snapshot) } label: { Image(systemName: "chevron.up") }
                .disabled(index == 0 || working || Library.isReadOnly)
                .accessibilityLabel(Text("Move Up"))
                .help("Higher: wins over the mods below")
            Button { move(mod, by: 1, snapshot: snapshot) } label: { Image(systemName: "chevron.down") }
                .disabled(index == snapshot.mods.count - 1 || working || Library.isReadOnly)
                .accessibilityLabel(Text("Move Down"))
                .help("Lower")
            Button { Finder.reveal(mod.path) } label: { Image(systemName: "folder") }
                .accessibilityLabel(Text("Show in Finder"))
                .help("Show in Finder")
            Button(role: .destructive) { trashing = mod } label: { Image(systemName: "trash").foregroundStyle(.paletteProblem) }
                .disabled(working || Library.isReadOnly)
                .accessibilityLabel(Text("Move to Trash…"))
                .help("Move to Trash…")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13))
    }

    private func caption(_ key: LocalizedStringKey, warns: Bool = false) -> some View {
        Text(key).font(.caption).foregroundStyle(warns ? AnyShapeStyle(.paletteWarning) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
    }

    /// Where a mod's code patches stand: in the app, waiting for a build, or of no use to this version.
    @ViewBuilder private func codeCaption(_ patches: CodePatches, isOn: Bool, snapshot: ExtrasSnapshot) -> some View {
        switch patches.problem {
        case .replacesModules: caption("It replaces whole modules of the game's code: only code patches (.ips, .pchtxt) can be used.", warns: true)
        case .unnamedPatch(let name): caption("\(name) is not named by a build ID, so nothing says which code it patches: its code patches are left out.", warns: true)
        case .noPatches: caption("Its exefs folder has no code patches (.ips, .pchtxt).", warns: true)
        case .colon: EmptyView()   // said above
        case nil:
            switch patches.standing(isOn: isOn, baked: snapshot.baked, offered: snapshot.offered) {
            case .applied: caption("Its code patches are in the game's app.")
            case .nextBuild: caption("Its code patches go in when you prepare the game.")
            case .otherVersion: caption("Its code patches are for another version of the game: they change nothing.", warns: true)
            case .leavesAtNextBuild: caption("Its code patches stay in the game's app until you prepare it again.")
            case .off: EmptyView()
            }
        }
    }

    /// The Mac app and the mods that are on disagree: the button makes them agree.
    private var rebuildRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Label("The game's app does not match the code patches that are on.", systemImage: "arrow.triangle.2.circlepath")
                .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Prepare Again…") { presentation.prepare(game, target: .mac) }
                .disabled(!model.canQueueBuild || !game.isBuildable)
        }
    }

    private func setOn(_ mod: GameExtras.Mod, _ on: Bool, snapshot: ExtrasSnapshot) {
        var off = Set(snapshot.state.off)
        if on { off.remove(mod.name) } else { off.insert(mod.name) }
        save(GameExtras.ModState(order: snapshot.state.order, off: Array(off)), snapshot: snapshot)
    }

    private func move(_ mod: GameExtras.Mod, by delta: Int, snapshot: ExtrasSnapshot) {
        var names = snapshot.mods.map(\.name)
        guard let index = names.firstIndex(of: mod.name), names.indices.contains(index + delta) else { return }
        names.swapAt(index, index + delta)
        save(GameExtras.ModState(order: names, off: snapshot.state.off), snapshot: snapshot)
    }

    /// The order and the mods off, into mods.json (which the other devices read) and the app's keys, off the main thread.
    private func save(_ state: GameExtras.ModState, snapshot: ExtrasSnapshot) {
        guard !Library.isReadOnly, let folder = snapshot.modsFolder, let domain = snapshot.domain else { return }
        working = true
        Task {
            await Task.detached(priority: .userInitiated) { GameExtras.saveState(state, modsFolder: folder, domain: domain) }.value
            model.refreshExtras(game)
            working = false
            reloads += 1
        }
    }

    private func trash(_ mod: GameExtras.Mod) {
        guard !Library.isReadOnly else { return }
        working = true
        NSWorkspace.shared.recycle([URL(filePath: mod.path)]) { _, error in
            Task { @MainActor in
                problems = error.map { [String(localized: "The mod “\(mod.name)” was not moved to the Trash: \($0.localizedDescription)")] } ?? []
                model.refreshExtras(game)
                working = false
                reloads += 1
            }
        }
    }

    private func addMods(into folder: String) {
        guard prepareFolder(folder) else { return }
        let panel = StudioPanel.open(message: String(localized: "Choose mods: folders, .zip files of them, or code patches (.ips, .pchtxt)."),
                                     detail: String(localized: "A mod folder has a romfs or exefs folder inside. They are copied into the game's Mods folder."))
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.folder, .zip] + ["ips", "pchtxt"].compactMap { UTType(filenameExtension: $0) }
        panel.prompt = String(localized: "Add")
        Task {
            let urls = await DetailsFolderPanel.run(panel)
            guard !urls.isEmpty else { return }
            working = true
            problems = []
            // Quitting and the app's update wait for the copy (AppModel.fileWork)
            let failures = await model.fileWork { await Task.detached(priority: .userInitiated) { ModInstaller.install(urls, into: folder) }.value }
            for failure in failures { model.log(failure, kind: .error) }
            if failures.isEmpty { model.log(String(localized: "\(urls.count) mods added to \(game.name): on at its next start."), kind: .info) }
            problems = failures
            model.refreshExtras(game)
            working = false
            reloads += 1
        }
    }

    // MARK: Cheats

    private var cheats: some View {
        DetailsGroup(title: "Cheats") {
            if game.titleId == nil {
                Text("Cheats need the game's title ID: build the game once.").font(.system(size: 13)).foregroundStyle(.secondary)
            } else if let snapshot, let folder = snapshot.cheatsFolder {
                DetailsItemRow(systemImage: "wand.and.stars",
                               title: snapshot.cheats.isEmpty ? Text("No cheat files yet")
                                                              : Text("\(snapshot.cheats.reduce(0) { $0 + $1.cheats }) cheats in \(snapshot.cheats.count) files"),
                               detail: Text(verbatim: CloudSaves.displayName(folder))) {
                    Button("Add…") { addCheats(into: folder) }
                        .disabled(working || Library.isReadOnly)
                        .help("Copies Atmosphère cheat files (.txt, named by the game's build ID) into the game's Cheats folder.")
                    Button("Show in Finder") { reveal(folder) }
                }
                ForEach(snapshot.cheats) { file in
                    Divider()
                    HStack {
                        Text(verbatim: file.name).font(.system(size: 13).monospaced()).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text("\(file.cheats) cheats").font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("Atmosphère cheat files, named by the game's build ID. Cheats change values while you play and fit one version of the game only. Turn single cheats on and off from the game's Cheats menu (⌘⇧C).")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func addCheats(into folder: String) {
        guard prepareFolder(folder) else { return }
        let panel = StudioPanel.open(message: String(localized: "Choose Atmosphère cheat files (.txt)."),
                                     detail: String(localized: "Each one is named by the game's build ID. They are copied into the game's Cheats folder."))
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.plainText]
        panel.prompt = String(localized: "Add")
        Task {
            let urls = await DetailsFolderPanel.run(panel)
            guard !urls.isEmpty else { return }
            let existing = urls.filter { FileManager.default.fileExists(atPath: (folder as NSString).appendingPathComponent($0.lastPathComponent)) }
            copyCheats(urls.filter { !existing.contains($0) }, into: folder, replacing: false)
            if !existing.isEmpty { cheatConflicts = CheatConflicts(urls: existing, folder: folder) }
        }
    }

    /// Copies cheat files into the folder off the main thread. A file of the same name is replaced only when the person said so.
    private func copyCheats(_ urls: [URL], into folder: String, replacing: Bool) {
        guard !urls.isEmpty, !Library.isReadOnly else { return }
        working = true
        Task {
            let failures = await model.fileWork { await Task.detached(priority: .userInitiated) { () -> [String] in
                let fm = FileManager.default
                var failures: [String] = []
                for url in urls {
                    let destination = URL(filePath: folder).appending(path: url.lastPathComponent)
                    do {
                        if fm.fileExists(atPath: destination.path) {
                            guard replacing else { continue }
                            let staged = URL(filePath: folder).appending(path: ".\(url.lastPathComponent).incoming")
                            try? fm.removeItem(at: staged)
                            try fm.copyItem(at: url, to: staged)
                            _ = try fm.replaceItemAt(destination, withItemAt: staged)
                        } else {
                            try fm.copyItem(at: url, to: destination)
                        }
                    } catch {
                        failures.append(String(localized: "\(url.lastPathComponent) was not added: \(error.localizedDescription)"))
                    }
                }
                return failures
            }.value }
            for failure in failures { model.log(failure, kind: .error) }
            problems = failures
            model.refreshExtras(game)
            working = false
            reloads += 1
        }
    }

    // MARK: Folders

    /// Shows a Mods or Cheats folder, made first when it is missing and its game folder is there.
    private func reveal(_ folder: String) {
        if !FileManager.default.fileExists(atPath: folder) { _ = prepareFolder(folder) }
        Finder.reveal(folder)
    }

    /// Makes a missing Mods or Cheats folder, only inside a game folder that is there or whose parent is: with the cloud service off, a
    /// folder made under it would be a local stand-in that never syncs. Says why when it cannot.
    private func prepareFolder(_ folder: String) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: folder) { return true }
        guard !Library.isReadOnly else { return false }
        let base = (folder as NSString).deletingLastPathComponent
        let parent = (base as NSString).deletingLastPathComponent
        guard fm.fileExists(atPath: base) || CloudFolders.accessible(URL(fileURLWithPath: parent)),
              (try? fm.createDirectory(atPath: folder, withIntermediateDirectories: true)) != nil else {
            problems = [String(localized: "\(CloudSaves.displayName(base)) is not available on this Mac: check that its cloud service is signed in and syncing, then try again.")]
            return false
        }
        return true
    }
}

/// The Mods and Cheats folders and what is in them, read in one pass off the main thread.
private struct ExtrasSnapshot {
    var domain: String?
    var modsFolder: String?
    var cheatsFolder: String?
    var state = GameExtras.ModState(order: [], off: [])
    var mods: [GameExtras.Mod] = []
    var cheats: [GameExtras.CheatFile] = []
    /// The code patches the game's Mac app has, and the ones its last build was given.
    var baked: Set<String> = []
    var offered: Set<String> = []
    var hasApp = false

    /// A mod that is on waits for a build, or one that is off is still in the app.
    var needsBuild: Bool {
        guard hasApp else { return false }
        return mods.contains { mod in
            guard let patches = mod.patches, patches.isUsable else { return false }
            return [.nextBuild, .leavesAtNextBuild].contains(patches.standing(isOn: !state.off.contains(mod.name), baked: baked, offered: offered))
        }
    }

    static func read(game: Game, app: String?) async -> ExtrasSnapshot {
        await Task.detached(priority: .utility) {
            var snapshot = ExtrasSnapshot()
            guard let id = game.titleId, let domain = CloudSaves.domain(for: game), let base = GameExtras.folder(for: game) else { return snapshot }
            let folder = GameExtras.modsFolder(in: base)
            snapshot.domain = domain
            snapshot.modsFolder = folder
            snapshot.state = GameExtras.modState(modsFolder: folder, domain: domain)
            snapshot.mods = GameExtras.mods(in: folder, order: snapshot.state.order, titleID: id)
            if let app {
                snapshot.hasApp = true
                snapshot.baked = CodePatches.baked(inApp: app)
                snapshot.offered = Set(GameExtras.strings(GameExtras.offeredKey, domain: domain))
            }
            let cheats = GameExtras.cheatsFolder(in: base)
            snapshot.cheatsFolder = cheats
            snapshot.cheats = GameExtras.cheatFiles(in: cheats, titleID: id)
            return snapshot
        }.value
    }
}

extension GameExtras {
    /// GameBanana's search for a game, where most file mods are shared.
    static func gameBanana(_ name: String) -> URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "gamebanana.com"
        parts.path = "/search"
        parts.queryItems = [URLQueryItem(name: "_sSearchString", value: name)]
        return parts.url ?? URL(string: "https://gamebanana.com")!
    }
}
