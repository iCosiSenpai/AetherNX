import SwiftUI

/// Details of one game: what it is and what it can do at each destination, its builds, saves, mods and cheats, online play,
/// what it takes on disk and how to remove each part, and the tools for diagnosis. The specialist tools are under Advanced.
struct GameDetailsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    let game: Game
    @State private var section: DetailsSection

    init(game: Game, section: DetailsSection = .overview) {
        self.game = game
        _section = State(initialValue: section)
    }

    var body: some View {
        NavigationSplitView {
            List(DetailsSection.allCases, selection: $section) { item in
                Label(item.title, systemImage: item.systemImage).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 220)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch section {
                    case .overview: OverviewSection(game: game)
                    case .builds: BuildsSection(game: game)
                    case .playOptions: PlayOptionsDetails(game: game)
                    case .saves: SavesDetails(game: game)
                    case .extras: ExtrasDetails(game: game)
                    case .online: OnlineDetails(game: game)
                    case .storage: StorageDetails(game: game)
                    case .advanced: AdvancedDetails(game: game)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Saves and Storage show the model's alerts themselves; the other sections through this
            .modifier(SheetAlerts(model: model, enabled: section != .saves && section != .storage))
            .navigationTitle(game.name)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { presentation.close() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .frame(minWidth: 760, idealWidth: 880, minHeight: 520, idealHeight: 640)
        .task(id: game.id) { model.measure(game) }
    }
}

enum DetailsSection: String, CaseIterable, Identifiable {
    case overview, builds, playOptions, saves, extras, online, storage, advanced
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Overview"
        case .builds: "Builds"
        case .playOptions: "Play Options"
        case .saves: "Saves"
        case .extras: "Mods and Cheats"
        case .online: "Online"
        case .storage: "Storage and Removal"
        case .advanced: "Advanced"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "info.circle"
        case .builds: "hammer"
        case .playOptions: "slider.horizontal.3"
        case .saves: "externaldrive"
        case .extras: "puzzlepiece.extension"
        case .online: "network"
        case .storage: "internaldrive"
        case .advanced: "wrench.and.screwdriver"
        }
    }
}

/// A titled group of rows, the same in every section.
struct DetailsGroup<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

/// A label and its value on one line; the value can be selected and copied.
struct FactRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).frame(width: 150, alignment: .leading)
            Text(verbatim: value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .accessibilityElement(children: .combine)
    }
}

// MARK: Overview

private struct OverviewSection: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    let game: Game

    var body: some View {
        GameArtwork(game: game, kind: .wide)
            .aspectRatio(2.6, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        HStack {
            Text(verbatim: game.name).font(.system(size: 26, weight: .bold)).textSelection(.enabled)
            Spacer()
            Button {
                selection.toggleFavorite(game.id)
            } label: {
                Label(selection.isFavorite(game.id) ? "Favorite" : "Add to Favorites", systemImage: selection.isFavorite(game.id) ? "star.fill" : "star")
            }
        }
        if let failed = model.outcomes[game.id], !failed.succeeded {
            DetailsGroup(title: "Last job") {
                Label { Text(verbatim: Redaction.redact("\(failed.title): \(failed.message)")).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                }
                .font(.system(size: 13))
                HStack {
                    Button("Show Activity") { presentation.open(.activity) }
                    Button("Dismiss") { model.dismissOutcome(game.id) }
                }
            }
        }
        DetailsGroup(title: "At each destination") {
            ForEach([Destination.mac, .iPhone, .iPad]) { destination in
                let action = GameAction.derive(for: game, at: destination, context: presentation.context(for: game, at: destination))
                HStack(alignment: .firstTextBaseline) {
                    Label(destination.title, systemImage: destination.systemImage).frame(width: 110, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: action.status(progress: presentation.progress(for: game)))
                        if case .unavailable(let blocker) = action { Text(verbatim: blocker.explanation).font(.caption).foregroundStyle(.secondary) }
                        if case .resolve(let blocker) = action { Text(verbatim: blocker.explanation).font(.caption).foregroundStyle(.secondary) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if action.isActionable {
                        Button(action.title) {
                            selection.destination = destination
                            presentation.close()
                            presentation.perform(action, for: game)
                        }
                    }
                }
                .font(.system(size: 13))
            }
        }
        DetailsGroup(title: "Game") {
            FactRow(label: "System", value: game.generationName)
            if let id = game.titleId { FactRow(label: "Title ID", value: id) }
            FactRow(label: "Version", value: versionText)
            FactRow(label: "Format", value: formatText)
            FactRow(label: "Profile", value: game.profile ? String(localized: "Known to the engine") : String(localized: "No profile yet: the first build studies the game"))
            FactRow(label: "Size", value: game.totalSize.formatted(.byteCount(style: .file)))
            if let info = model.artwork.info(for: game) {
                if let publisher = info.publisher { FactRow(label: "Publisher", value: publisher) }
                if let date = info.releaseDate { FactRow(label: "Released", value: date) }
            }
            if let record = model.playLog.record(for: game), !record.summary.isEmpty { FactRow(label: "Played", value: record.summary) }
            HStack {
                Text("Folder").foregroundStyle(.secondary).frame(width: 150, alignment: .leading)
                Text(verbatim: Redaction.redact(game.folder)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Button("Show in Finder") { Finder.reveal(game.kind == .archives ? game.id : game.folder) }
            }
            .font(.system(size: 13))
        }
        if !game.updates.isEmpty || !game.dlc.isEmpty || game.requiresKeys {
            DetailsGroup(title: "Updates and DLC") {
                ForEach(game.updates) { update in
                    FactRow(label: "Update", value: "v\(update.version) · \(update.size.formatted(.byteCount(style: .file)))")
                }
                ForEach(game.dlc) { dlc in
                    FactRow(label: "DLC", value: "\(dlc.name) · \(dlc.size.formatted(.byteCount(style: .file)))")
                }
                if game.updates.isEmpty && game.dlc.isEmpty { Text("No update or DLC in the game's folder.").foregroundStyle(.secondary).font(.system(size: 13)) }
                if game.requiresKeys {
                    Button("Add Update or DLC…") {
                        selection.selectedID = game.id
                        model.selectedGameID = game.id
                        presentation.close()
                        model.importPackagesIntoSelectedGame()
                    }
                }
            }
        }
        if !game.notes.isEmpty || !game.compressed.isEmpty {
            DetailsGroup(title: "Notes") {
                ForEach(game.notes, id: \.self) { Text(verbatim: $0).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true) }
                if !game.compressed.isEmpty {
                    Text("\(game.compressed.count) compressed package(s) (.nsz / .xcz): the first build converts them once.").font(.system(size: 13))
                }
            }
        }
    }

    private var versionText: String {
        if let version = game.displayVersion { return version }
        if let update = game.latestUpdate { return "v\(update.version)" }
        return String(localized: "Base game")
    }

    private var formatText: String {
        switch game.kind {
        case .packages: String(localized: "Packages (NSP or XCI): needs your keys")
        case .dump: game.container != nil ? String(localized: "Switch 2 NUP: no keys needed") : String(localized: "Dump folder: no keys needed")
        case .archives: String(localized: "Archive, not unpacked")
        }
    }
}

// MARK: Builds

private struct BuildsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(StudioSelection.self) private var selection
    let game: Game

    var body: some View {
        EngineChoiceGroup(game: game)
        if game.kind == .archives {
            DetailsGroup(title: "Archive") {
                Text("Unpack the archive into a game folder before building.").font(.system(size: 13))
                Button("Unpack") { presentation.startJob(for: game) { model.unpack(game) } }.disabled(!model.canStartJob)
            }
        }
        DetailsGroup(title: "Build") {
            ForEach(BuildTarget.menuOrder) { target in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: target.systemImage).frame(width: 20).foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(target.title).font(.system(size: 13, weight: .medium))
                        Text(target.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if let reason = unavailableReason(target) { Text(verbatim: reason).font(.caption).foregroundStyle(.orange) }
                    }
                    Spacer()
                    Button(target.commandTitle) {
                        let engine = target == .mac ? presentation.engine(for: game, at: .mac).engine : nil
                        presentation.startJob(for: game) { model.build(game, target: target, engine: engine == EngineRecord.builtIn ? nil : engine) }
                    }
                    .disabled(unavailableReason(target) != nil || !model.canQueueBuild || !game.isBuildable)
                }
            }
            if let last = model.lastSuccess[game.id] {
                Text("Last finished: \(last.title), \(last.date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
            }
        }
        DetailsGroup(title: "What the builds made") {
            if game.macApps.isEmpty && game.ipas.isEmpty {
                Text("Nothing built yet.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            ForEach(game.macApps, id: \.self) { app in
                ArtifactRow(icon: "macbook", title: URL(filePath: app).lastPathComponent, path: app) {
                    Button("Play") { model.play(game, app: app) }
                }
            }
            ForEach(game.ipas, id: \.self) { ipa in
                ArtifactRow(icon: "iphone", title: URL(filePath: ipa).lastPathComponent, path: ipa) {
                    Button("Export…") { presentation.exportIPA(at: ipa, of: game) }
                }
            }
            if let install = game.deviceInstall, let name = install.deviceName {
                FactRow(label: "Last install", value: install.date.map { "\(name), \($0.formatted(date: .abbreviated, time: .shortened))" } ?? name)
            }
        }
        if let work = game.workDir {
            DetailsGroup(title: "Build folder") {
                HStack {
                    Text(verbatim: Redaction.redact(work)).lineLimit(1).truncationMode(.middle).font(.system(size: 13)).textSelection(.enabled)
                    Spacer()
                    Button("Show in Finder") { Finder.reveal(work) }.disabled(!game.workReachable)
                }
                if !game.workReachable {
                    Text("Its disk, \(Storage.volume(of: work).name), is not connected.").font(.caption).foregroundStyle(.orange)
                }
                if let destination = game.workMovesTo {
                    HStack {
                        Text("Move it to \(Redaction.redact(destination)), as the builds folder setting says.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Move Build") { presentation.startJob(for: game) { model.moveBuild(game) } }
                            .disabled(!model.canStartJob || model.playLog.isRunning(game))
                    }
                }
            }
        }
    }

    /// Why a target cannot be built for this game, or nil.
    private func unavailableReason(_ target: BuildTarget) -> String? {
        if target != .mac, game.isSwitch2 { return String(localized: "Switch 2 games build for the Mac only.") }
        if game.requiresKeys, !model.keys.isUsable { return String(localized: "Needs your prod.keys (Preferences → Library).") }
        if !game.workReachable { return String(localized: "The build folder's disk is not connected.") }
        return nil
    }
}

/// Which engine makes and plays the Mac app: Automatic (with the reason the resolver gives) or one of the engines this Mac can use.
/// A choice is kept for this game only; a build already there keeps its engine under Automatic.
private struct EngineChoiceGroup: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(StudioSelection.self) private var selection
    let game: Game

    var body: some View {
        let choice = presentation.engine(for: game, at: .mac)
        let usable = model.engines.usable
        DetailsGroup(title: "Engine") {
            Picker(selection: Binding(get: { selection.chosenEngine(for: game) ?? EngineResolver.automatic },
                                      set: { selection.setEngine($0, for: game) })) {
                Text("Automatic").tag(EngineResolver.automatic)
                ForEach(usable) { engine in Text(verbatim: engine.name).tag(engine.id) }
            } label: {
                Text("Mac app made by")
            }
            .fixedSize()
            .disabled(usable.count < 2 && selection.chosenEngine(for: game) == nil)
            Text(verbatim: [choice.engine.flatMap { model.engines.record($0)?.name }, choice.reason].compactMap { $0 }.joined(separator: ": "))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let id = choice.engine, let record = model.engines.record(id), !record.isBuiltIn {
                Text("\(record.name) has not been tried with this game on this Mac: its claims are checked as far as \(record.evidence?.level ?? "declared").")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if usable.count < 2 {
                Text("Other engines appear here once installed in Preferences → Engines.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ArtifactRow<Actions: View>: View {
    let icon: String
    let title: String
    let path: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 20).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).lineLimit(1).truncationMode(.middle)
                Text(verbatim: Redaction.redact(URL(filePath: path).deletingLastPathComponent().path(percentEncoded: false)))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            actions()
            Button("Show in Finder") { Finder.reveal(path) }
        }
        .font(.system(size: 13))
    }
}
