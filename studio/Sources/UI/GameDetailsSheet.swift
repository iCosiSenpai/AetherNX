import SwiftUI

/// Details of one game: what it is and what it can do at each destination, its builds, saves, mods and cheats, online play,
/// what it takes on disk and how to remove each part, and the tools for diagnosis. The specialist tools are under Advanced.
struct GameDetailsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette
    let game: Game

    init(game: Game, section: DetailsSection? = nil) {
        self.game = game
        self.initialSection = section
    }

    private let initialSection: DetailsSection?

    var body: some View {
        @Bindable var presentation = presentation
        let section = presentation.detailsSection
        VStack(spacing: 0) {
            SheetHeader(title: Text(verbatim: game.name)) {
                Button("Done") { presentation.close() }.keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top, spacing: 0) {
                DetailsSectionList(selection: $presentation.detailsSection)
                    .frame(width: 210)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                Rectangle().fill(palette.separator).frame(width: 1).accessibilityHidden(true)
                // Each section starts at its top, and comes in with the theme's page move as the one before leaves
                MotionStack(key: section) { section in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            switch section {
                            case .overview: OverviewSection(game: game)
                            case .statistics: PlayStatisticsDetails(game: game)
                            case .captures: CapturesDetails(game: game)
                            case .builds: BuildsSection(game: game)
                            case .engine: EngineDetails(game: game)
                            case .compatibility: CompatibilityDetails(game: game)
                            case .playOptions: PlayOptionsDetails(game: game)
                            case .saves: SavesDetails(game: game)
                            case .extras: ExtrasDetails(game: game)
                            case .online: OnlineDetails(game: game)
                            case .storage: StorageDetails(game: game)
                            case .advanced: AdvancedDetails(game: game)
                            }
                        }
                        .buttonStyle(StudioControlButtonStyle())
                        .padding(24)
                        .frame(maxWidth: 760, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                // Saves and Storage show the model's alerts themselves; the other sections through this
                .modifier(SheetAlerts(model: model, enabled: section != .saves && section != .storage))
            }
        }
        // Sized from the window: never taller than the smallest window (640), wider when there is room
        .frame(minWidth: 720, idealWidth: 880, maxWidth: 1100, minHeight: 460, idealHeight: 600, maxHeight: 900)
        .background(palette.window)
        .foregroundStyle(palette.ink)
        .task(id: game.id) { model.measure(game) }
        .onAppear { if let initialSection { presentation.detailsSection = initialSection } }
    }
}

/// Details' sections as a list of places, as Settings' panes: the theme's selection on the open one; the arrow keys, and a controller's
/// up and down, move along it while it has the focus.
private struct DetailsSectionList: View {
    @Binding var selection: DetailsSection
    @FocusState private var focused: Bool
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(DetailsSection.allCases) { item in
                Button { selection = item } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 14))
                            .frame(width: 22)
                            .foregroundStyle(selection == item ? palette.selectionInk : palette.accent)
                        Text(item.title)
                            .font(.body.weight(selection == item ? .semibold : .regular))
                            .foregroundStyle(selection == item ? palette.selectionInk : palette.ink)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SettingsRowButtonStyle(isCurrent: selection == item, focused: focused && selection == item))
                .accessibilityAddTraits(selection == item ? .isSelected : [])
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            let all = DetailsSection.allCases
            guard let index = all.firstIndex(of: selection) else { return }
            switch direction {
            case .up: if index > 0 { selection = all[index - 1] }
            case .down: if index < all.count - 1 { selection = all[index + 1] }
            default: break
            }
        }
        .onAppear { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Details"))
    }
}

enum DetailsSection: String, CaseIterable, Identifiable {
    case overview, compatibility, statistics, builds, engine, playOptions, saves, captures, extras, online, storage, advanced
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Overview"
        case .compatibility: "Compatibility"
        case .statistics: "Play Statistics"
        case .captures: "Captures"
        case .builds: "Builds"
        case .engine: "Engine"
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
        case .compatibility: "checkmark.seal"
        case .statistics: "chart.bar"
        case .captures: "photo.on.rectangle"
        case .builds: "hammer"
        case .engine: "cube"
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

    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(palette.headingFont)
                .textCase(palette.headingCase)
                .tracking(palette.headingTracking)
                .foregroundStyle(palette.headingInk)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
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
                // The themes' heart and words (G19): one name for the same thing everywhere
                Label(selection.isFavorite(game.id) ? "Remove from Favorites" : "Add to Favorites", systemImage: selection.isFavorite(game.id) ? "heart.fill" : "heart")
            }
            .accessibilityAddTraits(selection.isFavorite(game.id) ? .isSelected : [])
        }
        if let failed = model.outcomes[game.id], !failed.succeeded {
            DetailsGroup(title: "Last job") {
                if let diagnosis = model.diagnoses.gameJobs[game.id] {
                    DiagnosisCard(diagnosis: diagnosis, game: game, retry: model.jobFor(game)?.retry)
                } else {
                    Label { Text(verbatim: Redaction.redact("\(failed.title): \(failed.message)")).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.paletteWarning)
                    }
                    .font(.system(size: 13))
                }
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
                        if let line = engineLine(destination) { Text(verbatim: line).font(.caption).foregroundStyle(.secondary) }
                        // What is known of this version there, in one line; Details › Compatibility has the records
                        if let card = model.diagnoses.card(for: game), !game.isSwitch2 || destination == .mac {
                            CompatibilityHeadline(platform: card.platform(for: destination), size: 11, namesEngine: true).foregroundStyle(.secondary)
                        }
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
            HStack {
                Spacer()
                Button("Compatibility…") { presentation.detailsSection = .compatibility }.controlSize(.small)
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
                    Text("\(game.compressed.count) compressed packages (.nsz / .xcz): the first build converts them once.").font(.system(size: 13))
                }
            }
        }
    }

    /// The engine that builds or plays the game there: "Engine: nxnative, downloaded first".
    private func engineLine(_ destination: Destination) -> String? {
        let choice = presentation.engine(for: game, at: destination)
        guard let id = choice.engine else { return nil }
        let name = model.engines.shortName(id, fallback: game.capabilities?.recommendation(for: destination)?.name)
        if choice.needsInstall { return String(localized: "Engine: \(name), downloaded first") }
        if choice.basis == .recommended { return String(localized: "Engine: \(name), recommended for this version") }
        return String(localized: "Engine: \(name)")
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
    /// The game about to be taken out of a paired device's Companion.
    @State private var removing: CompanionGameRemoval?

    var body: some View {
        EngineSummaryGroup(game: game)
            .companionGameRemoval($removing, host: model.companion)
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
                        if let reason = unavailableReason(target) { Text(verbatim: reason).font(.caption).foregroundStyle(.paletteWarning) }
                    }
                    Spacer()
                    Button(target.commandTitle) {
                        presentation.prepare(game, target: target)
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
                if install.inCompanion == true { Text("Inside AetherNX Companion").font(.caption).foregroundStyle(.secondary) }
            }
            ForEach(model.companion.phones.filter { $0.games?.contains { $0.titleId == game.titleId?.uppercased() } == true }) { phone in
                if let held = phone.games?.first(where: { $0.titleId == game.titleId?.uppercased() }) {
                    HStack {
                        Label { Text("In the Companion on \(phone.name)") } icon: { Image(systemName: "iphone") }
                        Spacer()
                        if phone.isRemoving(held.titleId) {
                            Text("Goes when the Companion opens").foregroundStyle(.secondary)
                            Button("Keep It") { model.companion.keepGame(held.titleId, on: phone) }
                        } else if held.fixed != true {
                            Button("Remove…", role: .destructive) { removing = CompanionGameRemoval(game: held, phone: phone) }
                        }
                    }
                    .font(.system(size: 13))
                }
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
                    Text("Its disk, \(Storage.volume(of: work).name), is not connected.").font(.caption).foregroundStyle(.paletteWarning)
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
        // The build buttons said nothing while disabled for want of an engine (G24)
        if model.engine == nil { return String(localized: "The engine folder is not set: choose or download it in Settings › Library.") }
        if target != .mac, game.isSwitch2, presentation.engine(for: game, at: .iPhone).buildEngine == nil {
            return String(localized: "Switch 2 games build for the Mac only.")
        }
        if game.requiresKeys, !model.keys.isUsable { return String(localized: "Needs your prod.keys (Settings › Library).") }
        if !game.workReachable { return String(localized: "The build folder's disk is not connected.") }
        return nil
    }
}

/// The engines that make the builds below, in a line each, and the way to Details › Engine, where they are chosen and explained.
private struct EngineSummaryGroup: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    let game: Game

    var body: some View {
        DetailsGroup(title: "Engine") {
            ForEach(showsMobile ? [Destination.mac, .iPhone] : [Destination.mac]) { destination in
                HStack(alignment: .firstTextBaseline) {
                    if destination == .mac { Text("Mac app").frame(width: 150, alignment: .leading) } else { Text("iPhone and iPad").frame(width: 150, alignment: .leading) }
                    Text(verbatim: line(destination)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 13))
                .accessibilityElement(children: .combine)
            }
            HStack {
                Spacer()
                Button("Choose Engine…") { presentation.detailsSection = .engine }
            }
        }
    }

    /// A Switch 2 game has an iPhone and iPad line only when another engine makes it there.
    private var showsMobile: Bool { !game.isSwitch2 || presentation.engine(for: game, at: .iPhone).engine != nil }

    private func line(_ destination: Destination) -> String {
        let choice = presentation.engine(for: game, at: destination)
        guard let id = choice.engine else { return choice.reason }
        let name = model.engines.shortName(id, fallback: game.capabilities?.recommendation(for: destination)?.name)
        return choice.needsInstall ? String(localized: "\(name), downloaded first") : name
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
