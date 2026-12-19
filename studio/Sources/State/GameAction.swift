import Foundation
import SwiftUI

/// Facts about the rest of the app that decide what a game's button does, gathered once per draw so the decision itself is a
/// pure function (`GameAction.derive`) that tests can drive.
struct ActionContext: Equatable, Sendable {
    /// An engine folder with `./aethernx` is set.
    var engineReady = true
    /// A usable prod.keys is set (packages need it; dumps and NUPs do not).
    var keysUsable = true
    /// The target of this game's running build, if one runs.
    var runningTarget: BuildTarget?
    /// The targets of this game's builds waiting in the queue.
    var queuedTargets: [BuildTarget] = []
    /// This game's Mac app is running now.
    var isPlaying = false
    /// The engine resolved for this destination (EngineResolver): its Mac app, when `usesEngineApp`; why none can make it, when `noEngine`.
    var usesEngineApp = false
    var engineApp: String?
    var noEngine: String?
    /// Another engine than the built-in one makes an iPhone and iPad app of this game here (a Switch 2 game the recommendation or the
    /// game's choice gives one to): the built-in engine makes Switch 2 games for the Mac only.
    var mobileEngine = false
}

/// Why a game cannot go ahead at this destination yet, and what fixes it.
enum ActionBlocker: Equatable, Sendable {
    case engineMissing
    case keysMissing
    /// A RAR or split archive: it must be unpacked into a game folder first.
    case archive
    /// The disk that holds the game's build folder is not connected (an external drive, a share).
    case diskOffline(name: String)
    /// Switch 2 games run on the Mac only with the built-in engine (docs/foundation.md).
    case switch2MobileUnsupported
    /// No engine on this Mac makes the game for this destination, with the reason the engines give.
    case noEngine(String)
}

/// What a game's primary button does now, for the chosen destination: derived from real state, never from a label.
enum GameAction: Equatable, Sendable {
    /// Start the Mac app that is there.
    case play
    /// The game's Mac app is running.
    case playing
    /// Build what this destination needs (the Mac app, or the IPA).
    case prepare(BuildTarget)
    /// An IPA is there: save a copy of it, or install it from Details.
    case exportIPA(path: String)
    /// A build of this game runs, or waits in the queue, for this destination.
    case showProgress(queued: Bool)
    /// Something stands in the way and the person can fix it.
    case resolve(ActionBlocker)
    /// This destination cannot run the game; the reason says which can.
    case unavailable(ActionBlocker)

    static func derive(for game: Game, at destination: Destination, context: ActionContext) -> GameAction {
        if destination.isMobile, game.isSwitch2, !context.mobileEngine { return .unavailable(.switch2MobileUnsupported) }
        if destination.owns(context.runningTarget) { return .showProgress(queued: false) }
        if context.queuedTargets.contains(where: destination.owns) { return .showProgress(queued: true) }
        if destination == .mac {
            if context.isPlaying { return .playing }
            if (context.usesEngineApp ? context.engineApp : game.macApp) != nil { return .play }
        } else if let ipa = game.ipa {
            return .exportIPA(path: ipa)
        }
        if let reason = context.noEngine, game.kind != .archives { return .unavailable(.noEngine(reason)) }
        if !context.engineReady { return .resolve(.engineMissing) }
        if game.kind == .archives { return .resolve(.archive) }
        if game.requiresKeys, !context.keysUsable { return .resolve(.keysMissing) }
        if !game.workReachable { return .resolve(.diskOffline(name: Storage.volumeName(of: game.workDir ?? game.folder))) }
        return .prepare(destination.buildTarget)
    }

    /// The button's words.
    var title: LocalizedStringKey {
        switch self {
        case .play: "Play"
        case .playing: "Playing"
        case .prepare: "Prepare"
        case .exportIPA: "Export IPA"
        case .showProgress: "Show Progress"
        case .resolve: "Resolve"
        case .unavailable: "Not Available"
        }
    }

    var systemImage: String? {
        switch self {
        case .play: "play.fill"
        case .playing: "gamecontroller.fill"
        case .prepare: "hammer.fill"
        case .exportIPA: "square.and.arrow.up"
        case .showProgress: "clock"
        case .resolve: "wrench.and.screwdriver"
        case .unavailable: nil
        }
    }

    /// A button that does nothing is not drawn as one: an unavailable game explains itself instead.
    var isActionable: Bool {
        if case .unavailable = self { return false }
        return true
    }

    /// The state in words, as the Gallery writes it under a game and VoiceOver reads it.
    func status(progress: Double?) -> String {
        switch self {
        case .play: return String(localized: "Ready to play")
        case .playing: return String(localized: "Playing now")
        case .prepare(let target): return target == .mac ? String(localized: "Not prepared for Mac") : String(localized: "Not prepared for iPhone and iPad")
        case .exportIPA: return String(localized: "IPA ready")
        case .showProgress(let queued):
            if queued { return String(localized: "Waiting in the queue") }
            if let progress { return String(localized: "Preparing · \(progress.formatted(.percent.precision(.fractionLength(0))))") }
            return String(localized: "Preparing")
        case .resolve(let blocker), .unavailable(let blocker): return blocker.status
        }
    }
}

extension ActionBlocker {
    /// A few words for a tile.
    var status: String {
        switch self {
        case .engineMissing: String(localized: "Engine not set up")
        case .keysMissing: String(localized: "Needs your keys")
        case .archive: String(localized: "Archive to unpack")
        case .diskOffline(let name): String(localized: "\(name) not connected")
        case .switch2MobileUnsupported: String(localized: "Mac only")
        case .noEngine: String(localized: "No engine for this destination")
        }
    }

    /// A sentence for Details and the Resolve sheet: what is wrong and what to do.
    var explanation: String {
        switch self {
        case .engineMissing:
            String(localized: "AetherNX needs its engine folder to prepare games. Choose it or download it in Settings › Library.")
        case .keysMissing:
            String(localized: "This game is a package (NSP or XCI), which needs the keys from your own console to unpack. Choose your prod.keys file in Settings › Library.")
        case .archive:
            String(localized: "This game is still in an archive. Unpack it into a game folder, then prepare it.")
        case .diskOffline(let name):
            String(localized: "The game's build folder is on \(name), which is not connected. Connect it, or move the build back to this Mac with Move Build, in Details › Builds.")
        case .switch2MobileUnsupported:
            String(localized: "Switch 2 games run on the Mac only. Choose Mac as the destination to prepare and play it.")
        case .noEngine(let reason):
            reason
        }
    }
}

extension Game {
    /// "Switch 2" or "Switch 1", from the title ID (Switch 2 IDs start with 04).
    var generationName: String { isSwitch2 ? "Switch 2" : "Switch 1" }
}
