import AppKit
import SwiftUI

/// Everything one game puts on the Mac, grouped by what removing it costs. Built off the main thread: folder sizes walk the trees.
struct RemovalPlan: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case gameFiles, buildFolder, apps, saves, iCloudSaves, logsAndSettings
        var id: String { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .gameFiles: "Game files"
            case .buildFolder: "Build folder"
            case .apps: "Built apps"
            case .saves: "Saves and pipeline cache"
            case .iCloudSaves: "iCloud saves"
            case .logsAndSettings: "Log, caches and launcher settings"
            }
        }

        var detail: LocalizedStringKey {
            switch self {
            case .gameFiles: "The base game, updates and DLC, or the archive or dump they came in."
            case .buildFolder: "Extracted game files and the shader cache. The next build starts from scratch."
            case .apps: "The Mac app and the IPAs built from the game."
            case .saves: "Everything AetherNX keeps for the game on this Mac: your progress, the shader pipelines it made while you played, its env.txt and DLC added after the build."
            case .iCloudSaves: "The game's folder in iCloud Drive: its saves, and the mods and cheats kept there. Removed from every device."
            case .logsAndSettings: "The game's log, its caches and the choices made in its launcher."
            }
        }

        var systemImage: String {
            switch self {
            case .gameFiles: "shippingbox"
            case .buildFolder: "hammer"
            case .apps: "app.badge"
            case .saves: "externaldrive"
            case .iCloudSaves: "icloud"
            case .logsAndSettings: "doc.text"
            }
        }

        /// Ticked when the whole game goes; iCloud saves reach other devices, so they are left unless chosen.
        var inEverything: Bool { self != .iCloudSaves }

        var removalTitle: LocalizedStringKey {
            switch self {
            case .gameFiles: "Remove Game Files…"
            case .buildFolder: "Remove Build…"
            case .apps: "Remove Built Apps…"
            case .saves: "Remove Local Saves…"
            case .iCloudSaves: "Remove iCloud Saves…"
            case .logsAndSettings: "Remove Logs and Settings…"
            }
        }
    }

    struct Item: Identifiable, Equatable {
        var kind: Kind
        var paths: [String]
        var size: Int64
        /// Preference domains (the game app's bundle IDs) to forget with the logs and settings.
        var domains: [String] = []
        var id: Kind { kind }
    }

    var items: [Item]
    var gameFolder: String

    func item(_ kind: Kind) -> Item? { items.first { $0.kind == kind } }
    var total: Int64 { items.reduce(0) { $0 + $1.size } }

    nonisolated static func needsConnectedBuildDisk(_ game: Game, kinds: Set<Kind>) -> Bool {
        guard !game.workReachable, let work = game.workDir, !kinds.isDisjoint(with: [.gameFiles, .buildFolder, .apps]) else { return false }
        let pointer = URL(filePath: game.folder).appending(path: ".aethernx-build")
        return (try? String(contentsOf: pointer, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == work
    }

    /// What removing the game takes. `libraryFolders`: a game whose folder is a library folder itself (its packages at the top of it) shares that folder with
    /// other things, so only what is the game's own goes: its packages, and the apps that name its title ID; no archive or IPA merely lying there.
    nonisolated static func make(for game: Game, libraryFolders: [String]) -> RemovalPlan {
        let fm = FileManager.default
        let folder = URL(filePath: game.folder)
        let isLibraryFolder = libraryFolders.contains { canonical($0) == canonical(game.folder) }
        func existing(_ paths: [String]) -> [String] {
            var seen = Set<String>()
            return paths.filter { path in
                (fm.fileExists(atPath: path) || (try? fm.destinationOfSymbolicLink(atPath: path)) != nil)
                    && seen.insert(URL(filePath: path).standardizedFileURL.path).inserted
            }
        }
        func item(_ kind: Kind, _ paths: [String], domains: [String] = []) -> Item? {
            let found = existing(paths)
            guard !found.isEmpty || !domains.isEmpty else { return nil }
            return Item(kind: kind, paths: found, size: found.reduce(0) { $0 + Storage.size(of: $1) }, domains: domains)
        }

        // Game files: the packages, or a dump's version folders, or the archive with all its parts. Archives in a game's own folder are the ones
        // it came in; at the top of a library folder they may be anything
        var files: [String] = game.kind == .archives || !isLibraryFolder ? game.archives.flatMap { archiveParts($0.path) } : []
        switch game.kind {
        case .packages:
            let packages = [game.base?.path].compactMap { $0 } + game.updates.map(\.path) + game.dlc.map(\.path) + game.compressed
            files += packages.flatMap { path in
                let url = URL(filePath: path)
                guard ["xci", "xcz"].contains(url.pathExtension.lowercased()) else { return [path] }
                return [path, url.deletingPathExtension().path + " (Initial Area).bin"]
            }
        case .dump:
            if let container = game.container {
                files.append(container.path)
            } else {
                files += ["base", "updates", "dlc", "exefs", "romfs"].map { folder.appending(path: $0).path }
            }
        case .archives:
            if game.archives.isEmpty, game.id != game.folder { files += archiveParts(game.id) }
        }

        // The build folder, and the survey a build without a profile writes beside it
        var builds: [String] = [game.workDir].compactMap { $0 }
        if let id = game.titleId {
            builds += [folder.appending(path: "\(id)_survey").path, folder.appending(path: "\(id)-work").path]
        }
        if game.workReachable { builds.append(folder.appending(path: ".aethernx-build").path) }

        // Built apps: only bundles whose Info.plist names this game's title ID (DMTitleID, written by dm/mac/pack_app.py). Another app in the folder
        // is not removed, and neither are its settings
        let appFolders = Set([folder.path, game.workDir.map { URL(filePath: $0).deletingLastPathComponent().path }].compactMap { $0 })
        let stagedApps = appFolders.flatMap { path in
            ((try? fm.contentsOfDirectory(at: URL(filePath: path), includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasSuffix(".app.partial") || $0.lastPathComponent.hasSuffix(".app.old") }.map(\.path)
        }
        let builtApps = (game.macApps + stagedApps).compactMap { app -> (path: String, bundleID: String?)? in
            guard let info = NSDictionary(contentsOf: URL(filePath: app).appending(path: "Contents/Info.plist")),
                  let id = game.titleId, (info["DMTitleID"] as? String)?.uppercased() == id.uppercased() else { return nil }
            return (app, info["CFBundleIdentifier"] as? String)
        }
        var apps: [String] = []
        for app in builtApps {
            let output = app.path.hasSuffix(".app") ? app.path : URL(filePath: app.path).deletingPathExtension().path
            apps += [app.path, output + ".key", output + ".key.partial"]
        }
        if !isLibraryFolder { for ipa in game.ipas { apps += [ipa, ipa + ".idx"] } }

        var domains: [String] = builtApps.compactMap(\.bundleID)
        if let id = game.titleId { domains.append("io.github.icosisenpai.horizonnative.\(id.lowercased())") }
        domains = Array(NSOrderedSet(array: domains)) as? [String] ?? domains
        let home = fm.homeDirectoryForCurrentUser
        var logs: [String] = [game.logFile].compactMap { $0 }
        if let log = game.logFile, log.hasSuffix(".log") { logs.append(String(log.dropLast(4)) + ".prev.log") }   // the run before the last (dm/mac/launcher.c)
        for domain in domains {
            logs.append(home.appending(path: "Library/Preferences/\(domain).plist").path)
            logs.append(home.appending(path: "Library/Saved Application State/\(domain).savedState").path)
            logs.append(home.appending(path: "Library/Caches/\(domain)").path)
            if let cache = Storage.userCacheDirectory { logs.append(cache.appending(path: domain).path) }
        }
        let knownDomains = domains.filter { fm.fileExists(atPath: home.appending(path: "Library/Preferences/\($0).plist").path) }

        var cloud: [String] = []
        if let id = game.titleId {
            let roots = Set(domains.flatMap(CloudSaves.savedRoots(domain:))
                + [CloudSaves.automaticFolder(home: home.path), CloudSaves.aetherFolder(home: home.path)])
            cloud = roots.flatMap {
                CloudFolders.knownGameFolders(in: URL(fileURLWithPath: $0), titleID: id).map(\.path)
            }.sorted()
        }

        let items = [
            item(.gameFiles, files),
            game.kind == .archives ? nil : item(.buildFolder, builds),
            item(.apps, apps),
            item(.saves, [game.saveDir].compactMap { $0 }),
            item(.iCloudSaves, cloud),
            item(.logsAndSettings, logs, domains: knownDomains),
        ].compactMap { $0 }
        return RemovalPlan(items: items, gameFolder: game.folder)
    }

    /// A path with its links resolved, to compare folders named in different ways (`/tmp` and `/private/tmp`).
    nonisolated static func canonical(_ path: String) -> String { URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL.path }

    /// An archive and the rest of its volumes: Game.part1.rar → Game.part2.rar…, Game.rar → Game.r00…, Game.7z.001 → Game.7z.002…
    nonisolated static func archiveParts(_ path: String) -> [String] {
        let url = URL(filePath: path)
        let name = url.lastPathComponent
        let folder = url.deletingLastPathComponent()
        let patterns: [String]
        if let range = name.range(of: #"\.part\d+\.rar$"#, options: [.regularExpression, .caseInsensitive]) {
            patterns = ["^" + NSRegularExpression.escapedPattern(for: String(name[..<range.lowerBound])) + #"\.part\d+\.rar$"#]
        } else if let range = name.range(of: #"\.\d{3}$"#, options: .regularExpression) {
            patterns = ["^" + NSRegularExpression.escapedPattern(for: String(name[..<range.lowerBound])) + #"\.\d{3}$"#]
        } else if let range = name.range(of: #"\.rar$"#, options: [.regularExpression, .caseInsensitive]) {
            patterns = ["^" + NSRegularExpression.escapedPattern(for: String(name[..<range.lowerBound])) + #"\.r(ar|\d{2})$"#]
        } else {
            return [path]
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let parts = names.filter { n in patterns.contains { n.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil } }
        return ([name] + parts.filter { $0 != name }).map { folder.appending(path: $0).path }
    }
}

// MARK: - The game page's section

struct DangerZoneSection: View {
    let game: Game
    @Environment(AppModel.self) private var model

    var body: some View {
        let plan = model.removalPlans[game.id]
        let busy = model.jobFor(game)?.isRunning == true || model.removingGameID == game.id
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Label("Danger Zone", systemImage: "exclamationmark.octagon.fill")
                    .font(.headline)
                    .foregroundStyle(.red)
                Spacer()
                if let plan {
                    Text("\(plan.total.fileSize) on this Mac")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.bottom, 10)
            ForEach([RemovalPlan.Kind.buildFolder, .apps, .saves, .logsAndSettings], id: \.self) { kind in
                if let item = plan?.item(kind), item.size > 0 || !item.paths.isEmpty {
                    row(title: kind.title, detail: kind.detail, size: item.size) {
                        Button(kind.removalTitle) { model.removalRequest = RemovalRequest(game: game, kinds: [kind]) }
                            .disabled(busy)
                    }
                    Divider()
                }
            }
            row(title: "Remove everything", detail: "The game's files, build folder, apps, saves, log and settings: AetherNX forgets the game.", size: plan?.items.filter(\.kind.inEverything).reduce(0) { $0 + $1.size }) {
                Button("Remove Everything…", role: .destructive) {
                    model.removalRequest = RemovalRequest(game: game, kinds: Set(RemovalPlan.Kind.allCases.filter(\.inEverything)))
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(busy || plan == nil)
            }
        }
        .padding(16)
        .background(Color.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.red.opacity(0.55), lineWidth: 1))
        // Measured again whenever the plan is gone: every scan of the library drops the plans, and a game that comes back from it unchanged (after a
        // stopped build) kept Remove Everything waiting for good
        .task(id: MeasureKey(game: game, missing: plan == nil)) { model.measure(game) }
    }

    private struct MeasureKey: Equatable {
        let game: Game
        let missing: Bool
    }

    private func row<Action: View>(title: LocalizedStringKey, detail: LocalizedStringKey, size: Int64?, @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                    if let size, size > 0 {
                        Text(size.fileSize).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            action()
        }
        .padding(.vertical, 8)
    }
}

/// What the confirmation sheet removes: one game, the kinds ticked first. `choosing` (Remove…) lists every part of the game, none ticked, under an
/// "everything on this Mac" checkbox: the person ticks all or only some.
struct RemovalRequest: Identifiable {
    let id = UUID()
    let game: Game
    let kinds: Set<RemovalPlan.Kind>
    var choosing = false

    static func choose(_ game: Game) -> RemovalRequest { RemovalRequest(game: game, kinds: [], choosing: true) }
}

// MARK: - Confirmation

struct RemovalSheet: View {
    let request: RemovalRequest
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<RemovalPlan.Kind> = []
    @State private var confirmsPermanent = false

    private var plan: RemovalPlan? { model.removalPlans[request.game.id] }
    private var isEverything: Bool { request.kinds.count > 1 && !request.choosing }
    private var listsEverything: Bool { request.kinds.count > 1 || request.choosing }
    private var shown: [RemovalPlan.Item] {
        guard let plan else { return [] }
        return listsEverything ? plan.items : plan.items.filter { request.kinds.contains($0.kind) }
    }
    private var selectedItems: [RemovalPlan.Item] { shown.filter { chosen.contains($0.kind) } }
    private var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    private var isRunning: Bool { model.playLog.isRunning(request.game) }
    private var isMissingDisk: Bool { RemovalPlan.needsConnectedBuildDisk(request.game, kinds: chosen) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                GameIcon(game: request.game, size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(isEverything ? "Remove everything of \(request.game.name)?" : "Remove from \(request.game.name)?")
                        .font(.title3.weight(.semibold))
                    Text("Move to Trash lets you put things back, and frees the space when you empty the Trash. Delete Permanently frees it now and cannot be undone.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if plan == nil {
                ProgressView("Measuring…").frame(maxWidth: .infinity, minHeight: 120)
            } else {
                // Scrolls past 300 points: with every part, iCloud saves and a warning the sheet was taller than the smallest window (520 points)
                ScrollView {
                VStack(spacing: 0) {
                    if listsEverything {
                        // All of what is on this Mac in one tick, or some of it below; a mix shows as a dash. iCloud saves reach every device: their own tick only
                        let local = shown.filter(\.kind.inEverything)
                        Toggle(sources: local.map { ticked($0.kind) }, isOn: \.self) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Everything on this Mac").fontWeight(.semibold)
                                Text("The game's files, build folder, apps, saves, log and settings: AetherNX forgets the game.")
                                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .padding(.vertical, 9)
                        Divider()
                    }
                    ForEach(shown) { item in
                        Toggle(isOn: ticked(item.kind)) {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: item.kind.systemImage).frame(width: 18).foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.kind.title)
                                    Text(item.kind.detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                    RemovedPaths(paths: item.paths)
                                }
                                Spacer(minLength: 8)
                                Text(item.size.fileSize).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .padding(.vertical, 7)
                        .padding(.leading, listsEverything ? 20 : 0)
                        .help(item.paths.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n"))
                        if item.id != shown.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 12)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 300)
                .fixedSize(horizontal: false, vertical: true)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if isRunning {
                // Its app reads the extracted files and writes the saves while it runs
                Label("\(request.game.name) is open: quit it before removing it.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            if isMissingDisk {
                Label("Connect the build disk to remove the selected items.", systemImage: "externaldrive.badge.exclamationmark")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            HStack {
                Text("\(selectedSize.fileSize) selected")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Move to Trash") { run(permanently: false) }
                    .disabled(selectedItems.isEmpty || isRunning || isMissingDisk)
                Button("Delete Permanently", role: .destructive) { confirmsPermanent = true }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(selectedItems.isEmpty || isRunning || isMissingDisk)
            }
        }
        .padding(22)
        .frame(width: 560)
        .onAppear { chosen = request.kinds }
        .task(id: plan == nil) {   // and again when a scan of the library drops it while the sheet is open
            if plan == nil { model.measure(model.games.first { $0.id == request.game.id } ?? request.game) }
        }
        .confirmationDialog("Delete \(selectedSize.fileSize) permanently?", isPresented: $confirmsPermanent) {
            Button("Delete Permanently", role: .destructive) { run(permanently: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone.")
        }
    }

    private func ticked(_ kind: RemovalPlan.Kind) -> Binding<Bool> {
        Binding(get: { chosen.contains(kind) }, set: { on in if on { chosen.insert(kind) } else { chosen.remove(kind) } })
    }

    private func run(permanently: Bool) {
        let items = selectedItems
        guard !items.isEmpty else { return }
        let removesGame = items.contains { $0.kind == .gameFiles }
        if model.remove(items, of: request.game, permanently: permanently, forgetsGame: removesGame) { dismiss() }
    }
}

/// The files and folders an item of the sheet removes: the first two, then how many more (the help tag lists them all), so what goes is seen before it goes.
private struct RemovedPaths: View {
    let paths: [String]
    private static let shown = 2

    var body: some View {
        if !paths.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(paths.prefix(Self.shown), id: \.self) { path in
                    Text(verbatim: (path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if paths.count > Self.shown {
                    Text("and \(paths.count - Self.shown) more")
                }
            }
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .padding(.top, 2)
        }
    }
}
