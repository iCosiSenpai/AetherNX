import Foundation
import Observation

/// The build being set up in Prepare's sheet: what it makes, with which engine and options. Nothing starts, and nothing is kept, before
/// `start()`. The sheet's controls and a controller (up and down move along the rows, left and right change one, A starts) work on this.
@MainActor
@Observable
final class PrepareDraft {
    /// The rows a build has something to choose in, in the sheet's order.
    enum Row: Hashable {
        case target, engine, device, language, showFPS, pipelineArchive, keepExtracted, playWhenReady
    }

    let gameID: Game.ID
    var target: BuildTarget { didSet { if target != oldValue { targetChanged(from: oldValue) } } }
    /// The engine chosen for the game at this destination (`EngineResolver.automatic`: the recommended one).
    var engineID: String
    /// The device an install goes to: its UDID; empty: the one of Settings › iPhone & iPad.
    var device = ""
    var options: BuildOptions
    /// The row a controller is on; nil until one is used.
    var row: Row?

    @ObservationIgnored private unowned let presentation: StudioPresentation
    private var model: AppModel { presentation.model }
    private var selection: StudioSelection { presentation.selection }

    init(game: Game, target: BuildTarget, presentation: StudioPresentation) {
        gameID = game.id
        self.target = target
        self.presentation = presentation
        options = BuildOptions.of(game)
        engineID = presentation.selection.chosenEngine(for: game, at: Self.destination(target)) ?? EngineResolver.automatic
    }

    var game: Game? { model.games.first { $0.id == gameID } }
    var destination: Destination { Self.destination(target) }
    static func destination(_ target: BuildTarget) -> Destination { target == .mac ? .mac : .iPhone }

    /// A Mac build and an iPhone one can have different engines: the game's own choice for the new destination.
    private func targetChanged(from old: BuildTarget) {
        guard Self.destination(old) != destination, let game else { return }
        engineID = selection.chosenEngine(for: game, at: destination) ?? EngineResolver.automatic
    }

    // MARK: What it would do

    func choice(for game: Game) -> EngineResolver.Choice {
        EngineResolver.resolve(game, at: destination, chosen: engineID == EngineResolver.automatic ? nil : engineID, usable: model.engines.usable)
    }

    /// HorizonNative builds it: the options below are its own, and another engine refuses the ones it does not know.
    func usesBuiltIn(_ game: Game) -> Bool { (choice(for: game).engine ?? EngineRecord.builtIn) == EngineRecord.builtIn }

    /// What the game can be made into: a Switch 2 game is for the Mac only, unless another engine makes its iPhone and iPad app.
    func targets(for game: Game) -> [BuildTarget] {
        BuildTarget.menuOrder.filter { $0 == .mac || !game.isSwitch2 || presentation.engine(for: game, at: .iPhone).buildEngine != nil }
    }

    func engines(for game: Game) -> [EngineOptions.Option] { EngineOptions.options(for: game, at: destination, catalog: model.engines.records) }

    /// Xcode projects, installs and builds with the game files separate are made from the extracted files: those always stay.
    var alwaysKeepsExtracted: Bool { [.device, .xcode, .iosSlim].contains(target) }

    /// The device an install would go to now.
    var installDevice: AppleDevice? {
        device.isEmpty ? model.devices.selectedDevice : model.devices.devices.first { $0.udid == device }
    }

    func rows(for game: Game) -> [Row] {
        var rows: [Row] = [.target, .engine]
        if target == .device { rows.append(.device) }
        if usesBuiltIn(game) {
            rows.append(.language)
            if target != .mac, target != .xcode { rows.append(.showFPS) }
            rows.append(.pipelineArchive)
            if !alwaysKeepsExtracted { rows.append(.keepExtracted) }
        }
        if target == .mac { rows.append(.playWhenReady) }
        return rows
    }

    /// Why it cannot start, in the person's words; nil when it can.
    func problem(for game: Game) -> String? {
        if model.engine == nil { return String(localized: "The engine folder is not set: choose or download it in Settings › Library.") }
        if game.requiresKeys, !model.keys.isUsable { return String(localized: "Needs your prod.keys (Settings › Library).") }
        if !game.workReachable { return String(localized: "The build folder's disk is not connected.") }
        let choice = choice(for: game)
        if choice.engine == nil { return choice.reason }
        if let id = choice.engine, id != EngineRecord.builtIn, let record = model.engines.record(id) {
            if target == .device, !record.installsOnDevices {
                return String(localized: "\(record.name) makes no app that AetherNX can install on an iPhone or iPad: choose Automatic or HorizonNative for this game.")
            }
            if target != .mac, !record.makesIPAs { return String(localized: "\(record.name) makes Mac apps only.") }
        }
        if target == .device, model.devices.hasLoaded {
            guard let device = installDevice else { return String(localized: "Choose the iPhone or iPad to install on, and connect it with a cable.") }
            if !device.isReachable { return String(localized: "\(device.name) is not connected now: connect it with a cable, or unlock it on the same network.") }
            if model.devices.selectedTeam == nil { return String(localized: "Choose the team that signs the app in Settings › iPhone & iPad.") }
        }
        return nil
    }

    // MARK: A controller

    func moveRow(_ step: Int) {
        guard let game else { return }
        let rows = rows(for: game)
        guard let current = row, let index = rows.firstIndex(of: current) else { row = rows.first; return }
        row = rows[min(max(index + step, 0), rows.count - 1)]
    }

    func change(by step: Int) {
        guard let game, let row, rows(for: game).contains(row) else { return }
        func next<T: Equatable>(_ value: T, in all: [T]) -> T {
            guard !all.isEmpty else { return value }
            return all[min(max((all.firstIndex(of: value) ?? 0) + step, 0), all.count - 1)]
        }
        switch row {
        case .target: target = next(target, in: targets(for: game))
        case .engine: engineID = next(engineID, in: [EngineResolver.automatic] + engines(for: game).map(\.id))
        case .device: device = next(device, in: [""] + model.devices.devices.map(\.udid))
        case .language: options.language = next(options.language, in: [""] + GameLanguage.all.map(\.code))
        case .showFPS: options.showFPS = step > 0
        case .pipelineArchive: options.pipelineArchive = step > 0
        case .keepExtracted: options.keepExtracted = step > 0
        case .playWhenReady: options.playWhenReady = step > 0
        }
    }

    // MARK: Start

    /// Closes the sheet and starts the build, or adds it to the queue while a job runs; the engine and the options are kept for the game.
    func start() {
        guard let game, problem(for: game) == nil, model.canQueueBuild else { return }
        let choice = choice(for: game), target = target, options = options
        let device = target == .device && !device.isEmpty ? device : nil
        selection.setEngine(engineID, for: game, at: destination)
        options.keep(for: game)
        presentation.close()
        // The sheet said what is downloaded first and how large it is: it is not asked again
        presentation.startJob(for: game) { model.build(game, target: target, onDevice: device, engine: choice.buildEngine, confirmed: true, options: options) }
    }
}
