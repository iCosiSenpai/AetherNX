import SwiftUI

/// What a build will make and how, before it starts: the app or the project, the engine, the options it takes, what goes in, the space it
/// needs. Nothing runs before Prepare; Cancel leaves everything as it was. The choices are kept for the game (BuildOptions).
struct PrepareSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette
    @AppStorage(Pref.asksBeforeBuild) private var asksBeforeBuild = true
    @AppStorage(Pref.keepsAwake) private var keepsAwake = true
    @Bindable var draft: PrepareDraft
    let game: Game
    @State private var space: Storage.Space?
    @State private var times = BuildTimes.all()
    @State private var codeMods = 0

    var body: some View {
        let problem = draft.problem(for: game)
        VStack(spacing: 0) {
            head
            Form {
                whatSection
                if draft.usesBuiltIn(game) || draft.target == .mac { optionsSection }
                spaceSection
            }
            .studioForm(StudioFormLayout(leading: 20, trailing: 20, top: 16, bottom: 20), palette: palette)
            SheetFooter {
                Toggle("Ask every time", isOn: $asksBeforeBuild)
                    .toggleStyle(.checkbox)
                    .help(Text("Off: the button prepares at once, with the choices kept for the game. Settings › Building turns this back on."))
                Spacer()
                Button("Cancel") { presentation.close() }.keyboardShortcut(.cancelAction)
                Button(startTitle) { draft.start() }
                    .buttonStyle(StudioProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || !model.canQueueBuild)
            }
        }
        .frame(width: 600, height: 600)
        .background(palette.window)
        .task(id: draft.target) {
            if draft.target == .device, !model.devices.hasLoaded { model.devices.refresh(engine: model.engine) }
        }
        .task {
            let path = game.workDir ?? (model.buildsFolder.isEmpty ? game.folder : model.buildsFolder)
            space = await Task.detached { Storage.space(at: path) }.value
            codeMods = await Task.detached { GameExtras.codeModsAreInCloud(for: game) ? 0 : GameExtras.codeMods(for: game).folders.count }.value
        }
    }

    private var startTitle: LocalizedStringKey {
        if model.isJobBusy { return "Add to Queue" }
        return draft.target == .device ? "Install" : "Prepare"
    }

    private var head: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ThemeArtwork(game: game)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: min(palette.radius, 12), style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: game.name).font(palette.titleFont).foregroundStyle(palette.ink).lineLimit(2).accessibilityAddTraits(.isHeader)
                    Text(verbatim: contents).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            Rectangle().fill(palette.separator).frame(height: 1).accessibilityHidden(true)
        }
    }

    /// What goes in: the version, the update and the DLC found in the game's folder.
    private var contents: String {
        var parts: [String] = []
        if let version = game.displayVersion { parts.append(String(localized: "Version \(version)")) }
        parts.append(game.latestUpdate == nil ? String(localized: "no update") : String(localized: "with its update"))
        parts.append(game.dlc.isEmpty ? String(localized: "no DLC") : String(localized: "\(game.dlc.count) DLC"))
        return parts.joined(separator: " · ")
    }

    // MARK: What it makes

    private var whatSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Make") {
                    Picker("Make", selection: $draft.target) {
                        ForEach(draft.targets(for: game)) { target in Text(target.title).tag(target) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Text(draft.target.detail).font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .prepareRow(.target, draft)
            engineRow
            if draft.target == .device { deviceRow }
            if let problem = draft.problem(for: game) { PreferenceNote(.problem, verbatim: problem) }
        } header: {
            Text("What it makes")
        }
    }

    private var engineRow: some View {
        let choice = draft.choice(for: game)
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Engine") {
                EngineChoicePicker(game: game, destination: draft.destination, chosen: $draft.engineID) { Text("Engine") }
                    .labelsHidden()
            }
            if let line = engineLine(choice) {
                Text(verbatim: line).font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let card = model.diagnoses.card(for: game) {
                CompatibilityHeadline(platform: card.platform(for: draft.destination), namesEngine: true).foregroundStyle(palette.secondary)
            }
            if let plan = model.engineInstallPlan(for: game, target: draft.target, engine: choice.buildEngine) {
                PreferenceNote(.info, verbatim: EngineWords.installFirst(name: plan.name, download: plan.download))
            }
        }
        .prepareRow(.engine, draft)
    }

    /// What is known of this engine with this version: its record, or that it has none.
    private func engineLine(_ choice: EngineResolver.Choice) -> String? {
        guard let id = choice.engine else { return nil }
        let recommendation = game.capabilities?.recommendation(for: draft.destination)
        if let recommendation, recommendation.engine == id { return RecommendationText.facts(recommendation) ?? choice.reason }
        return recommendation?.candidates.first { $0.engine == id }.flatMap(RecommendationText.facts) ?? choice.reason
    }

    private var deviceRow: some View {
        LabeledContent("Install on") {
            HStack(spacing: 8) {
                if model.devices.isLoading, model.devices.devices.isEmpty { ProgressView().controlSize(.small) }
                Picker("Install on", selection: $draft.device) {
                    if let device = model.devices.selectedDevice {
                        Text("As in Settings (\(device.name))").tag("")
                    } else {
                        Text("Choose a device").tag("")
                    }
                    ForEach(model.devices.devices) { device in Text(verbatim: device.name).tag(device.udid) }
                }
                .labelsHidden()
                .fixedSize()
                Button("Settings…") { presentation.openSettings(.devices) }
            }
        }
        .prepareRow(.device, draft)
    }

    // MARK: Options

    private var optionsSection: some View {
        let rows = draft.rows(for: game)
        return Section {
            if rows.contains(.language) {
                LabeledContent("Language") {
                    Picker("Language", selection: $draft.options.language) {
                        Text("Game default").tag("")
                        Divider()
                        ForEach(GameLanguage.all, id: \.code) { item in Text(verbatim: item.name).tag(item.code) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .prepareRow(.language, draft)
            }
            if rows.contains(.showFPS) {
                Toggle(isOn: $draft.options.showFPS) { Text("Show the frame rate") }.prepareRow(.showFPS, draft)
            }
            if rows.contains(.pipelineArchive) {
                Toggle(isOn: $draft.options.pipelineArchive) {
                    Text("Include pre-built shader pipelines")
                    Text("No stutter the first time a scene appears, for a longer build and a bigger app.")
                }
                .prepareRow(.pipelineArchive, draft)
            }
            if rows.contains(.keepExtracted) {
                Toggle(isOn: $draft.options.keepExtracted) {
                    Text("Keep extracted game files")
                    Text("The next build of the game is much faster. They take about as much space as the game.")
                }
                .prepareRow(.keepExtracted, draft)
            }
            if rows.contains(.playWhenReady) {
                Toggle(isOn: $draft.options.playWhenReady) {
                    Text("Play as soon as it is ready")
                    Text("The game opens by itself when the build ends.")
                }
                .prepareRow(.playWhenReady, draft)
            }
            if codeMods > 0, draft.usesBuiltIn(game) {
                PreferenceNote(.info, "The code patches of your mods that are on go into this app.")
            }
            if draft.options != BuildOptions.settings() {
                HStack {
                    Text("These choices are kept for this game only.").foregroundStyle(palette.secondary)
                    Spacer(minLength: 8)
                    Button("Use the Choices in Settings") { draft.options = BuildOptions.settings() }
                }
                .font(.callout)
            }
        } header: {
            Text("Options")
        } footer: {
            if !draft.usesBuiltIn(game) { Text("This engine has its own build settings: language, shaders and files are its own choice.") }
        }
    }

    // MARK: Space and time

    private var spaceSection: some View {
        let work = game.workDir ?? (model.buildsFolder.isEmpty ? game.folder : model.buildsFolder)
        let need = game.isExtracted ? nil : Optional(game.firstBuildSpace)
        let engine = draft.choice(for: game).engine
        let time = BuildTimes.estimate(game: PlayLog.key(for: game), target: draft.target, engine: engine == EngineRecord.builtIn ? nil : engine,
                                       first: !game.isExtracted, input: game.buildInput, from: times)
        return Section {
            LabeledContent("Build folder") { PreferencePath(work) }
            LabeledContent("Space") {
                HStack(spacing: 4) {
                    if let need { Text("about \(need.fileSize) needed") } else { Text("little: the game's files are unpacked already") }
                    if let space { Text(verbatim: "·"); Text("\(space.free.fileSize) free") }
                }
                .monospacedDigit()
            }
            if let time {
                LabeledContent("Time") { Text(verbatim: BuildTimes.text(time)).monospacedDigit() }
            }
            if let need, let space, space.free < need {
                PreferenceNote(.warning, space.withPurgeable >= need
                               ? "Not enough free space now: Prepare offers to remove local Time Machine snapshots, which hold the rest."
                               : "Not enough free space: free some first, or choose another builds folder in Settings › Library.")
            }
        } header: {
            Text("Space and time")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if model.isJobBusy { Text("Another job is running: this one starts when it ends.") }
                if game.isExtracted { Text("This game was built before: only what changed is made again.") } else { Text("The first build is the longest: it unpacks the game and translates its shaders.") }
                if keepsAwake { Text("You can go on using the Mac: it stays awake until the build ends.") } else { Text("You can go on using the Mac while it builds.") }
            }
        }
    }
}

private extension View {
    /// A row a controller can be on: the theme's focus ring around it.
    func prepareRow(_ row: PrepareDraft.Row, _ draft: PrepareDraft) -> some View { modifier(PrepareRowRing(isOn: draft.row == row)) }
}

private struct PrepareRowRing: ViewModifier {
    let isOn: Bool
    @Environment(\.studioPalette) private var palette

    func body(content: Content) -> some View {
        content.overlay {
            if isOn {
                RoundedRectangle(cornerRadius: min(palette.radius, 10), style: .continuous).strokeBorder(palette.focus, lineWidth: 2)
                    .padding(.horizontal, -8).padding(.vertical, -5).allowsHitTesting(false)
            }
        }
    }
}
