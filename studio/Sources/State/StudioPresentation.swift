import AppKit
import Foundation
import Observation

/// Which sheet or panel is open over the library. One at a time, so focus has one place to return to.
enum StudioSheet: Identifiable, Equatable {
    case details(Game.ID)
    case activity
    case search
    case resolve(Game.ID, ActionBlocker)
    case unavailable(Game.ID, ActionBlocker)

    var id: String {
        switch self {
        case .details(let id): "details:\(id)"
        case .activity: "activity"
        case .search: "search"
        case .resolve(let id, _): "resolve:\(id)"
        case .unavailable(let id, _): "unavailable:\(id)"
        }
    }
}

/// The window's presentation state and the primary actions, apart from the views that draw them: the views ask this what a
/// game's button does and call `perform`, which hands the work to `AppModel` (the processes, the files, the library).
@MainActor
@Observable
final class StudioPresentation {
    var sheet: StudioSheet?
    /// Bumped when a sheet closes, so the view that opened it takes keyboard focus back.
    private(set) var focusReturn = 0

    @ObservationIgnored let model: AppModel
    @ObservationIgnored let selection: StudioSelection

    init(model: AppModel, selection: StudioSelection) {
        self.model = model
        self.selection = selection
    }

    func open(_ sheet: StudioSheet) { self.sheet = sheet }

    func close() {
        sheet = nil
        focusReturn &+= 1
    }

    // MARK: What a game's button does

    /// The engine for this game at this destination, and why (EngineResolver over the engines this Mac can use).
    func engine(for game: Game, at destination: Destination? = nil) -> EngineResolver.Choice {
        EngineResolver.resolve(game, at: destination ?? selection.destination, chosen: selection.chosenEngine(for: game), usable: model.engines.usable)
    }

    func context(for game: Game, at destination: Destination? = nil) -> ActionContext {
        let job = model.jobFor(game)
        let engine = engine(for: game, at: destination)
        return ActionContext(engineReady: model.engine != nil,
                             keysUsable: model.keys.isUsable,
                             runningTarget: job?.isRunning == true ? job?.target : nil,
                             queuedTargets: model.buildQueue.filter { $0.gameID == game.id }.map(\.target),
                             isPlaying: model.playLog.isRunning(game),
                             usesEngineApp: !model.engines.records.isEmpty,
                             engineApp: engine.app,
                             noEngine: model.engines.records.isEmpty || engine.engine != nil ? nil : engine.reason)
    }

    func action(for game: Game) -> GameAction {
        GameAction.derive(for: game, at: selection.destination, context: context(for: game))
    }

    /// The progress of this game's running build, when the build counts it (nil: unknown, drawn as indeterminate).
    func progress(for game: Game) -> Double? {
        guard let job = model.jobFor(game), job.isRunning else { return nil }
        return job.fraction
    }

    func status(for game: Game) -> String {
        action(for: game).status(progress: progress(for: game))
    }

    func perform(_ action: GameAction, for game: Game) {
        switch action {
        case .play, .playing:
            model.play(game, app: engine(for: game).app)
        case .prepare(let target):
            let engine = engine(for: game).engine
            startJob(for: game) { model.build(game, target: target, engine: engine == EngineRecord.builtIn ? nil : engine) }
        case .exportIPA(let path):
            exportIPA(at: path, of: game)
        case .showProgress:
            open(.activity)
        case .resolve(let blocker):
            open(.resolve(game.id, blocker))
        case .unavailable(let blocker):
            open(.unavailable(game.id, blocker))
        }
    }

    /// Runs `start` (a build, an unpack, a move) and opens Activity only when a job of this game really started or joined the queue: a
    /// refusal leaves its message (or its question) on the window, not hidden behind Activity.
    func startJob(for game: Game, _ start: () -> Void) {
        let queuedBefore = model.buildQueue.count
        start()
        let started = model.jobFor(game)?.isRunning == true || model.buildQueue.count > queuedBefore
        if started, model.errorMessage == nil, model.confirmation == nil { open(.activity) }
    }

    /// Saves a copy of the IPA where the person chooses; the build's own stays in place for the next export or install.
    func exportIPA(at path: String, of game: Game) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = URL(filePath: path).lastPathComponent
        panel.allowedContentTypes = [.init(filenameExtension: "ipa") ?? .data]
        panel.message = String(localized: "Save a copy of the IPA of \(game.name), to install with a sideloading tool.")
        panel.prompt = String(localized: "Export")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let source = URL(filePath: path)
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let partial = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).partial")
            do {
                try? fm.removeItem(at: partial)
                try fm.copyItem(at: source, to: partial)
                if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: partial) } else { try fm.moveItem(at: partial, to: url) }
                await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } catch {
                try? fm.removeItem(at: partial)
                let message = error.localizedDescription
                await MainActor.run { self.model.errorMessage = String(localized: "The IPA could not be exported: \(message)") }
            }
        }
    }
}
