import AppKit
import SwiftUI

/// What the game takes on this Mac (its `RemovalPlan`, measured off the main thread by `model.measure`), the free space where it is, and
/// three separate ways to remove parts of it. Each opens `RemovalPlanSheet`, which lists the exact paths and sizes before anything moves;
/// saves go only when they are ticked in Delete Saved Data….
struct StorageDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(StudioSelection.self) private var selection
    @Environment(\.studioPalette) private var palette
    let game: Game

    @State private var disks: [DiskSpace]?
    @State private var shaderCache: (path: String, size: Int64)?
    @State private var removal: RemovalMode?
    @State private var reloads = 0

    private var plan: RemovalPlan? { model.removalPlans[game.id] }
    private var jobRunning: Bool { model.jobFor(game)?.isRunning == true }

    /// Hides the game from the library while its files stay. Needs a hidden-games set in StudioSelection (`hide(_:)`, see the integration
    /// note); until it exists Remove from Library… offers only moving the game's files to the Trash.
    private var hideFromLibrary: (() -> Void)? { { selection.setHidden(true, game); presentation.close() } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            takes
            space
            removals
        }
        // Measured again whenever the plan is gone: every scan of the library drops the plans
        .task(id: plan == nil) { if plan == nil { model.measure(game) } }
        .task(id: ReloadKey(game: game, reloads: reloads, jobRunning: model.job?.isRunning == true)) {
            let game = game
            let read = await Task.detached(priority: .utility) { () -> ([DiskSpace], (path: String, size: Int64)?) in
                let disks = DiskSpace.read(for: game)
                guard let work = game.workDir else { return (disks, nil) }
                let shaders = (work as NSString).appendingPathComponent("shader")
                guard FileManager.default.fileExists(atPath: shaders) else { return (disks, nil) }
                return (disks, (shaders, Storage.size(of: shaders)))
            }.value
            disks = read.0
            shaderCache = read.1
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reloads += 1 }
        .sheet(item: $removal) { mode in
            RemovalPlanSheet(game: game, mode: mode, hideFromLibrary: hideFromLibrary)
                .environment(model)
                .buttonStyle(StudioControlButtonStyle())
                .studioSheet(palette)
        }
        .detailsAlerts(model)
    }

    private struct ReloadKey: Equatable {
        let game: Game
        let reloads: Int
        let jobRunning: Bool
    }

    // MARK: What it takes

    private var takes: some View {
        DetailsGroup(title: "On this Mac") {
            if let plan {
                if plan.items.isEmpty {
                    Text("Nothing of this game takes space on this Mac.").font(.system(size: 13)).foregroundStyle(.secondary)
                } else {
                    ForEach(plan.items) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: item.kind.systemImage).frame(width: 20).foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(item.kind.title)
                            Spacer()
                            Text(verbatim: item.size.fileSize).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.system(size: 13))
                        .accessibilityElement(children: .combine)
                    }
                    Divider()
                    HStack {
                        Text("Total").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(verbatim: plan.total.fileSize).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Measuring…").font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var space: some View {
        DetailsGroup(title: "Free space") {
            if let disks {
                ForEach(disks) { disk in
                    DetailsItemRow(systemImage: disk.volume.isThisMac ? "internaldrive" : disk.volume.isNetwork ? "network" : "externaldrive",
                                   title: disk.role == .game ? Text("The game's files: \(disk.volume.name)") : Text("The build: \(disk.volume.name)"),
                                   detail: detail(disk)) {}
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func detail(_ disk: DiskSpace) -> Text {
        guard disk.volume.isConnected else { return Text("Not connected.") }
        guard let space = disk.space else { return Text("Its free space could not be read.") }
        if space.purgeable > 0 {
            return Text("\(space.free.fileSize) free, and macOS can free \(space.purgeable.fileSize) more when it is needed.")
        }
        return Text("\(space.free.fileSize) free")
    }

    // MARK: Removing

    private var removals: some View {
        DetailsGroup(title: "Remove") {
            removalRow(systemImage: "hammer", title: "Remove Build…",
                       detail: measured([.buildFolder, .apps]).map { Text("The build folder and the built apps (\($0)). The saves, the log and the game's files stay.") }
                                ?? Text("The build folder and the built apps. The saves, the log and the game's files stay."),
                       available: has([.buildFolder, .apps]), unavailable: "No build of this game on this Mac.", mode: .build)
            Divider()
            removalRow(systemImage: "rectangle.stack.badge.minus", title: "Remove from Library…",
                       detail: hideFromLibrary != nil ? Text("Hides the game and keeps its files, or moves its files to the Trash and forgets it.")
                                : measured([.gameFiles]).map { Text("Moves the game's files (\($0)) to the Trash, and AetherNX forgets the game.") }
                                ?? Text("Moves the game's files to the Trash, and AetherNX forgets the game."),
                       available: true, unavailable: "", mode: .library)
            Divider()
            removalRow(systemImage: "externaldrive.badge.xmark", title: "Delete Saved Data…",
                       detail: measured([.saves, .iCloudSaves, .logsAndSettings]).map { Text("The saves, the iCloud saves, the log and the launcher's settings (\($0)). You choose which; none is checked at first.") }
                                ?? Text("The saves, the iCloud saves, the log and the launcher's settings. You choose which; none is checked at first."),
                       available: has([.saves, .iCloudSaves, .logsAndSettings]), unavailable: "No saved data of this game on this Mac.", mode: .data)
            Divider()
            removalRow(systemImage: "trash", title: "Remove Everything…",
                       detail: measured(RemovalPlan.Kind.allCases.filter(\.inEverything)).map { Text("The game's files, build, apps, saves, log and settings on this Mac (\($0)), in one step, with a copy of the save first. iCloud saves stay.") }
                                ?? Text("The game's files, build, apps, saves, log and settings on this Mac, in one step, with a copy of the save first. iCloud saves stay."),
                       available: true, unavailable: "", mode: .everything)
            if let shaderCache {
                Divider()
                DetailsItemRow(systemImage: "cube.transparent", title: Text("Shader cache"),
                               detail: Text("\(shaderCache.size.fileSize) in the build folder. The next build translates every shader again, which can take a long time.")) {
                    Button("Move Shader Cache to Trash…", role: .destructive) {
                        model.confirmMoveToTrash(shaderCache.path, of: game, title: String(localized: "Move the shader cache to the Trash?"),
                                                 message: String(localized: "The next build translates every shader again, which can take a long time.")) {
                            reloads += 1
                        }
                    }
                    .disabled(jobRunning || Library.isReadOnly)
                }
            }
            if model.playLog.isRunning(game) || jobRunning {
                Label("While the game is open or its build runs, nothing of it can be removed.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.paletteWarning)
            }
        }
    }

    /// One removal: what it takes, or why there is nothing to remove. While the game's files are still being measured (`plan == nil`) a
    /// row whose availability depends on them says so, instead of "No build of this game on this Mac" (G23).
    private func removalRow(systemImage: String, title: LocalizedStringKey, detail: Text, available: Bool, unavailable: LocalizedStringKey, mode: RemovalMode) -> some View {
        let measuring = plan == nil && !available
        return DetailsItemRow(systemImage: systemImage, title: Text(title), detail: measuring ? Text("Measuring…") : available ? detail : Text(unavailable)) {
            if measuring {
                ProgressView().controlSize(.small)
            } else if available {
                Button(title, role: .destructive) { removal = mode }
            }
        }
    }

    private func has(_ kinds: [RemovalPlan.Kind]) -> Bool {
        guard let plan else { return false }
        return kinds.contains { plan.item($0) != nil }
    }

    /// "3.2 GB" for the kinds that are there, or nil while measuring or when there are none. Each sentence that shows it is one text with the
    /// size and one without, so every language places it (and its punctuation) where its grammar wants it.
    private func measured(_ kinds: [RemovalPlan.Kind]) -> String? {
        guard let plan else { return nil }
        let items = kinds.compactMap { plan.item($0) }
        return items.isEmpty ? nil : items.reduce(0) { $0 + $1.size }.fileSize
    }
}

/// The free space where the game's files are, and where its build is when that is another disk. A disk that is not connected says so
/// instead of the space of the folder above it.
private struct DiskSpace: Identifiable {
    enum Role { case game, build }
    let role: Role
    let volume: Storage.Volume
    let space: Storage.Space?
    var id: String { role == .game ? "game" : "build" }

    static func read(for game: Game) -> [DiskSpace] {
        let gameVolume = Storage.volume(of: game.folder)
        var disks = [DiskSpace(role: .game, volume: gameVolume, space: gameVolume.isConnected ? Storage.space(at: game.folder) : nil)]
        if let work = game.workDir {
            let buildVolume = Storage.volume(of: work)
            if buildVolume != gameVolume {
                disks.append(DiskSpace(role: .build, volume: buildVolume, space: buildVolume.isConnected ? Storage.space(at: work) : nil))
            }
        }
        return disks
    }
}

// MARK: - The removal sheet

/// The three ways to remove parts of a game, each with its own kinds of the plan.
enum RemovalMode: String, Identifiable {
    /// The build folder and the built apps. Saves are never part of it.
    case build
    /// Hide the game, or move its files to the Trash and forget it.
    case library
    /// Saves, iCloud saves, log and settings: nothing ticked at first.
    case data
    /// Everything of the game on this Mac (not its iCloud saves, which reach other devices): every part ticked, each can be unticked,
    /// and a copy of the save is made first unless the person says otherwise.
    case everything

    var id: String { rawValue }

    var kinds: [RemovalPlan.Kind] {
        switch self {
        case .build: [.buildFolder, .apps]
        case .library: [.gameFiles]
        case .data: [.saves, .iCloudSaves, .logsAndSettings]
        case .everything: RemovalPlan.Kind.allCases.filter(\.inEverything)
        }
    }
}

/// Lists exactly what goes, path by path with sizes, before anything moves. Move to Trash is the way offered first; Delete Permanently
/// asks again, naming the size. Refused while the game runs, while its job runs, during another removal, and while its build disk is
/// missing. Removal goes through `AppModel.remove`, which checks the same again.
struct RemovalPlanSheet: View {
    @Environment(\.studioPalette) private var palette
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let game: Game
    let mode: RemovalMode
    var hideFromLibrary: (() -> Void)?

    @State private var chosen: Set<RemovalPlan.Kind> = []
    @State private var hides = true
    @State private var exportsFirst = true
    /// Whether the save folder holds a save; nil until it is read: nothing with the saves in it is removed before, or it would go with no copy.
    @State private var hasSave: Bool?
    @State private var confirmsPermanent = false
    @State private var pathSizes: [String: Int64] = [:]
    @State private var working = false
    @State private var problem: String?

    /// The game as the library has it now (a scan may have read it again while the sheet is open).
    private var current: Game { model.games.first { $0.id == game.id } ?? game }
    private var plan: RemovalPlan? { model.removalPlans[game.id] }
    private var items: [RemovalPlan.Item] { mode.kinds.compactMap { plan?.item($0) } }
    private var selected: [RemovalPlan.Item] { items.filter { chosen.contains($0.kind) } }
    private var selectedSize: Int64 { selected.reduce(0) { $0 + $1.size } }
    private var isHiding: Bool { mode == .library && hideFromLibrary != nil && hides }
    private var exports: Bool { (mode == .data || mode == .everything) && chosen.contains(.saves) && hasSave == true && exportsFirst }
    private var waitsForSave: Bool { (mode == .data || mode == .everything) && chosen.contains(.saves) && hasSave == nil }

    /// Why nothing can be removed now, or nil.
    private var blocker: String? {
        if Library.isReadOnly { return String(localized: "This library is open read-only: nothing is removed.") }
        if model.playLog.isRunning(current) { return String(localized: "\(current.name) is open: quit it before removing it.") }
        if model.jobFor(current)?.isRunning == true { return String(localized: "A job for \(current.name) is running: wait for it to end, or stop it in Activity.") }
        if model.removingGameID != nil { return String(localized: "Another removal is under way: wait for it to end.") }
        if RemovalPlan.needsConnectedBuildDisk(current, kinds: Set(selected.map(\.kind))) {
            return String(localized: "Connect the build disk to remove the selected items.")
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if mode == .library, hideFromLibrary != nil {
                Picker(selection: $hides) {
                    Text("Hide from Library: the files, the build and the saves stay").tag(true)
                    Text("Move the Game Files to Trash: AetherNX forgets the game").tag(false)
                } label: {
                    Text("Remove from Library")
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            if isHiding {
                Text("The game leaves the library and its views; nothing on disk changes. Settings › Library shows the hidden games and brings one back.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                list
                notes
            }
            if let blocker, !isHiding {
                Label(blocker, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.paletteWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let problem {
                Label(problem, systemImage: "xmark.octagon").font(.callout).foregroundStyle(.paletteProblem).fixedSize(horizontal: false, vertical: true)
            }
            buttons
        }
        .padding(22)
        .frame(width: 620)
        .interactiveDismissDisabled(working)
        .onAppear {
            chosen = mode == .data ? [] : Set(mode.kinds)
        }
        .task(id: plan == nil) { if plan == nil { model.measure(current) } }
        .task(id: plan) {
            guard let plan else { return }
            let paths = mode.kinds.compactMap { plan.item($0) }.filter { $0.paths.count > 1 }.flatMap(\.paths)
            guard !paths.isEmpty else { return }
            pathSizes = await Task.detached(priority: .utility) {
                Dictionary(paths.map { ($0, Storage.size(of: $0)) }, uniquingKeysWith: { first, _ in first })
            }.value
        }
        .task(id: game.saveDir) {
            guard mode == .data || mode == .everything, let dir = game.saveDir else { hasSave = false; return }
            hasSave = await Task.detached(priority: .utility) { SaveBackups.hasSave(saveDir: dir) }.value
        }
        .alert(String(localized: "Delete \(selectedSize.fileSize) permanently?"), isPresented: $confirmsPermanent) {
            Button("Delete Permanently", role: .destructive) { run(permanently: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(selected.count) items of \(current.name) are deleted now, without going to the Trash. This cannot be undone.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                switch mode {
                case .build: Text("Remove the build of \(current.name)?")
                case .library: Text("Remove \(current.name) from the library?")
                case .data: Text("Delete saved data of \(current.name)?")
                case .everything: Text("Remove everything of \(current.name) from this Mac?")
                }
            }
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            Group {
                switch mode {
                case .build: Text("The build folder and the built apps go. The saves, the log and the game's files stay; the next build starts from scratch.")
                case .library: hideFromLibrary == nil ? Text("The game's files go to the Trash, and AetherNX forgets the game.")
                                                      : Text("Hide the game and keep every file, or move the game's files to the Trash and let AetherNX forget it.")
                case .data: Text("Check what to remove; nothing is checked at first. The game's files and its build stay.")
                case .everything: Text("Everything on this Mac is checked: uncheck what should stay. A copy of the save is made first. The iCloud saves stay, since they reach your other devices.")
                }
            }
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !isHiding {
                Text("Move to Trash lets you put things back, and frees the space when you empty the Trash. Delete Permanently frees it now and cannot be undone.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var list: some View {
        if plan == nil {
            ProgressView("Measuring…").frame(maxWidth: .infinity, minHeight: 100)
        } else if items.isEmpty {
            Text("None of this is on this Mac.").font(.callout).foregroundStyle(.secondary)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        if mode == .library {
                            itemContent(item).padding(.vertical, 8)
                        } else {
                            Toggle(isOn: ticked(item.kind)) { itemContent(item) }
                                .toggleStyle(.checkbox)
                                .padding(.vertical, 8)
                        }
                        if item.id != items.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)
            .background(.paletteSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func itemContent(_ item: RemovalPlan.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: item.kind.systemImage).frame(width: 18).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.kind.title).font(.system(size: 13, weight: .medium))
                Text(item.kind.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(item.paths, id: \.self) { path in
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: Redaction.redact(path)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        Spacer(minLength: 8)
                        Text(verbatim: item.paths.count == 1 ? item.size.fileSize : pathSizes[path]?.fileSize ?? "…").monospacedDigit()
                    }
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .help(Text(verbatim: Redaction.redact(path)))
                }
                if !item.domains.isEmpty {
                    Text("Also forgets the preferences of \(item.domains.formatted(.list(type: .and))).")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(verbatim: item.size.fileSize).font(.system(size: 13)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var notes: some View {
        if mode == .library, let plan {
            let staying = plan.items.filter { $0.kind != .gameFiles && $0.kind != .iCloudSaves }
            if !staying.isEmpty {
                Text("The build, the apps, the saves and the log stay (\(staying.reduce(0) { $0 + $1.size }.fileSize)). To remove them too, use Remove Build… and Delete Saved Data… first.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        if mode == .data || mode == .everything, chosen.contains(.saves) {
            if hasSave == true {
                Toggle(isOn: $exportsFirst) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Export a copy of the save first")
                        Text("AetherNX asks where, copies the save there and checks the copy. If the copy fails, nothing is removed.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox)
            } else if hasSave == false {
                Text("The save folder holds no save to export: only data the game makes again.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("The save folder's backups go with it.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private var buttons: some View {
        HStack {
            if !isHiding {
                Text("\(selectedSize.fileSize) selected").foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            if working { ProgressView().controlSize(.small) }
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .disabled(working)
            if isHiding {
                Button("Hide from Library") {
                    hideFromLibrary?()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            } else {
                Button("Delete Permanently…", role: .destructive) { confirmsPermanent = true }
                    .disabled(selected.isEmpty || blocker != nil || working || waitsForSave)
                Button("Move \(selectedSize.fileSize) to Trash", role: .destructive) { run(permanently: false) }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.problem)
                    .disabled(selected.isEmpty || blocker != nil || working || waitsForSave)
            }
        }
    }

    private func ticked(_ kind: RemovalPlan.Kind) -> Binding<Bool> {
        Binding(get: { chosen.contains(kind) }, set: { on in if on { chosen.insert(kind) } else { chosen.remove(kind) } })
    }

    /// Exports the save first when asked (and stops there if the copy fails), then hands the items to the model.
    private func run(permanently: Bool) {
        guard blocker == nil, !selected.isEmpty, !working, !waitsForSave else { return }
        let items = selected
        let game = current
        let exportsSave = self.exports
        working = true
        problem = nil
        Task {
            defer { working = false }
            if exportsSave, let dir = game.saveDir {
                guard let parent = await DetailsFolderPanel.chooseFolder(
                    message: String(localized: "Choose where the copy of the save goes before it is removed."),
                    detail: String(localized: "AetherNX makes a folder there named after the game and today's date."),
                    prompt: String(localized: "Export Here")) else { return }
                do {
                    let copy = try await model.fileWork { try await SaveExport.run(saveDir: dir, gameName: game.name, into: parent) }
                    model.log(String(localized: "The save of \(game.name) is exported to \(Redaction.redact(copy.folder.path))."), kind: .info)
                } catch {
                    problem = String(localized: "The save was not exported, so nothing was removed: \(error.localizedDescription)")
                    return
                }
                // The person may have started the game or a job while choosing the folder
                if let reason = blocker {
                    problem = reason
                    return
                }
            }
            if model.remove(items, of: game, permanently: permanently, forgetsGame: mode == .library || (mode == .everything && chosen.contains(.gameFiles))) {
                dismiss()
            } else {
                problem = model.errorMessage ?? String(localized: "Nothing was removed: another removal or a job of this game is under way.")
                model.errorMessage = nil
            }
        }
    }
}
