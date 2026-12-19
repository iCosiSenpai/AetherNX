import Foundation
import Observation
import SwiftUI

/// The setup's steps, in order. The keys come before the library: the first scan reads with prod.keys the packages that do not name
/// their game by themselves (a base game NSP with no ticket), so a scan made before the keys missed them.
enum SetupStep: Int, CaseIterable, Identifiable, Comparable, Sendable {
    case welcome, network, engine, keys, library, builds, theme, companion, done

    var id: Int { rawValue }

    static func < (lhs: SetupStep, rhs: SetupStep) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The step's name on the rail.
    var title: LocalizedStringKey {
        switch self {
        case .welcome: "Welcome"
        case .network: "Network"
        case .engine: "Engine"
        case .keys: "Keys"
        case .library: "Library"
        case .builds: "Builds"
        case .theme: "Theme"
        case .companion: "Companion"
        case .done: "Done"
        }
    }

    /// The step's name as VoiceOver says it when the walk arrives there (the rail's `title`, as a string).
    var spokenTitle: String {
        switch self {
        case .welcome: String(localized: "Welcome")
        case .network: String(localized: "Network")
        case .engine: String(localized: "Engine")
        case .keys: String(localized: "Keys")
        case .library: String(localized: "Library")
        case .builds: String(localized: "Builds")
        case .theme: String(localized: "Theme")
        case .companion: String(localized: "Companion")
        case .done: String(localized: "Done")
        }
    }

    /// The symbol at the head of the step; one morphs into the next as the steps change.
    var symbol: String {
        switch self {
        case .welcome: "hand.raised.fill"
        case .network: "network"
        case .engine: "cube.fill"
        case .keys: "key.fill"
        case .library: "books.vertical.fill"
        case .builds: "externaldrive.fill"
        case .theme: "paintpalette.fill"
        case .companion: "iphone.gen3.radiowaves.left.and.right"
        case .done: "checkmark.seal.fill"
        }
    }

    var next: SetupStep? { SetupStep(rawValue: rawValue + 1) }
    var previous: SetupStep? { SetupStep(rawValue: rawValue - 1) }
}

/// One walk through the setup: where it is, where it came from, and the one choice it holds until Done (the artwork, at a first run).
/// Every other choice is made through `AppModel` as Settings makes it, at once, so nothing has a second path to the settings.
@MainActor
@Observable
final class SetupFlow {
    enum Mode: Equatable, Sendable {
        /// Before `setupCompleted`: no close button, Done writes the disclosure's choice and opens the window (D-6).
        case firstRun
        /// Help › Setup Assistant… or Settings: every step from the current settings, nothing erased, a close button.
        case again
        /// After an update that brought new steps: as `again`, from the first new step.
        case newSteps
    }

    /// The version of the steps: an install whose `setupVersion` is lower is offered the steps it has not seen (never forced).
    static let version = 2
    /// The first step a person who set up an earlier version has not seen.
    nonisolated static let firstNewStep: SetupStep = .engine

    let mode: Mode
    private(set) var step: SetupStep
    /// +1 forward, −1 back: content enters from the side it travels to.
    private(set) var direction = 1
    private(set) var visited: Set<SetupStep>
    /// The step on screen is seen for the first time in this walk: its one-time flourishes (the brand drawing itself, the lines that
    /// rise, a sheen, checks that draw in) play only then; coming back to it, it is there at rest.
    private(set) var isFirstVisit = true
    /// The person picked a theme in this walk: the stage takes its colours from then on.
    var themeChosen = false
    /// The Network step's artwork choice. At a first run it is written at Done, as the disclosure did (D-6); otherwise the step writes it at once.
    var downloadsArtwork: Bool {
        didSet {
            guard downloadsArtwork != oldValue else { return }
            defaults.set(downloadsArtwork, forKey: mode == .firstRun ? Pref.setupArtwork : Pref.downloadArtwork)
        }
    }
    /// Start was pressed: the brand mark flies into the theme and the stage fades; then the stage goes.
    private(set) var isHandingOff = false
    /// The stage's answer to a controller (the window's own handler hands it over) and to View › Previous Step and Next Step.
    @ObservationIgnored var input: (@MainActor (Gamepad.Event) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    init(mode: Mode, step: SetupStep? = nil, defaults: UserDefaults = .standard) {
        self.mode = mode
        self.defaults = defaults
        let start: SetupStep
        switch mode {
        case .firstRun:
            // A first run that was quit goes on where it was
            start = step ?? SetupStep(rawValue: defaults.integer(forKey: Pref.setupStep)) ?? .welcome
            downloadsArtwork = defaults.bool(forKey: Pref.setupArtwork)
        case .again:
            start = step ?? .welcome
            downloadsArtwork = defaults.bool(forKey: Pref.downloadArtwork)
        case .newSteps:
            start = step ?? Self.firstNewStep
            downloadsArtwork = defaults.bool(forKey: Pref.downloadArtwork)
        }
        self.step = start
        visited = Set(SetupStep.allCases.filter { $0 <= start })
    }

    var isFirst: Bool { step == .welcome }
    var isLast: Bool { step == .done }
    var canClose: Bool { mode != .firstRun }

    /// The window's theme is drawn under the stage: always when the window already had it, and at a first run from the Theme step on.
    var showsTheme: Bool { mode != .firstRun || step >= .theme || isHandingOff }

    /// A step the rail lets the person jump to: any at a walk again, the visited ones at a first run.
    func canJump(to target: SetupStep) -> Bool { mode != .firstRun || visited.contains(target) }

    func go(to target: SetupStep) {
        guard target != step else { return }
        direction = target < step ? -1 : 1
        step = target
        isFirstVisit = visited.insert(target).inserted
        if mode == .firstRun { defaults.set(target.rawValue, forKey: Pref.setupStep) }
    }

    func beginHandoff() { isHandingOff = true }

    /// A walk that closes having shown this version's new steps: the one the update's offer opened, or a walk again that reached them.
    nonisolated static func seesNewSteps(mode: Mode, visited: Set<SetupStep>) -> Bool {
        switch mode {
        case .firstRun: false   // Done writes the version
        case .newSteps: true
        case .again: visited.contains(firstNewStep)
        }
    }

    /// What a walk leaves behind once it ended: the place it was at, and the held artwork choice.
    static func forgetWalk(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: Pref.setupStep)
        defaults.removeObject(forKey: Pref.setupArtwork)
    }
}
