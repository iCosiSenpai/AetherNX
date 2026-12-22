import AppKit
import Observation
import SwiftUI

/// One switch for every animation that runs on its own (a backdrop, a breathing glow, a signal that waits for a phone): SwiftUI does
/// not pause them for a window that is hidden, miniaturized or covered, so each one runs only while `ambientRuns` says so. Measured on
/// an M5 (plan-context research, animated setup §1.4): an ungated TimelineView kept 4–6 % CPU behind another window; gated, 0.0 %.
///
/// `level` is the least of the person's Motion setting, Reduce Motion, Low Power Mode and a hot Mac. Finite motion (a step change, a
/// press) follows `level`: full, a short cross-fade when reduced, nothing when off. The main window's probe (`WindowProbe`) reports
/// whether the window is on screen; the play log whether a game runs.
@MainActor
@Observable
final class MotionGate {
    enum Level: Int, Comparable, Sendable {
        case off, reduced, full

        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }

        /// The stored value of the Motion setting: "full", "reduced" or "off"; anything else is full.
        init(stored: String?) {
            switch stored {
            case "reduced": self = .reduced
            case "off": self = .off
            default: self = .full
            }
        }

        var stored: String {
            switch self {
            case .full: "full"
            case .reduced: "reduced"
            case .off: "off"
            }
        }
    }

    /// The defaults key of the Motion setting. No dot in it: `@AppStorage` observes a key by key-value observing, which reads a dot as a key path.
    static let preferenceKey = "studioMotion"
    /// How long themes keep their ambient motion after the last key, click, pointer move or controller press. It was a minute: a person who
    /// looks at the Home without touching anything saw the light stop. The window server plays it, so a longer stay costs the app nothing.
    nonisolated static let settleAfter: Duration = .seconds(600)

    // What the gate reads. Set only when a value changes, so a view that reads the gate is not invalidated by a notification that changed nothing.
    private(set) var preference: Level
    private(set) var reduceMotion: Bool
    private(set) var lowPower: Bool
    private(set) var thermal: ProcessInfo.ThermalState
    private(set) var windowVisible = false
    private(set) var miniaturized = false
    private(set) var appActive: Bool
    /// Input seen in the last `settleAfter` (themes' ambient motion only).
    private(set) var inputRecent = true
    /// The setup's opaque stage covers the theme (StudioRootView): the theme's ambient motion holds where it is, unseen.
    private(set) var themeCovered = false

    @ObservationIgnored private let playLog: PlayLog?
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var windowObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var lastInput = ContinuousClock.now
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    /// Keys, clicks, scrolls and pointer moves in AetherNX's windows: each one wakes the themes' ambient motion (`noteInput`).
    @ObservationIgnored private var inputMonitor: Any?

    /// `playLog`: a running game stops ambient motion (AetherNX is behind it, and the game wants the GPU). Nil in a tool with no library.
    init(playLog: PlayLog?, defaults: UserDefaults = .standard) {
        self.playLog = playLog
        preference = Level(stored: defaults.string(forKey: Self.preferenceKey))
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        thermal = ProcessInfo.processInfo.thermalState
        appActive = NSApp?.isActive ?? true
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { gate in
            gate.set(\.reduceMotion, NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        observe(.default, .NSProcessInfoPowerStateDidChange) { gate in gate.set(\.lowPower, ProcessInfo.processInfo.isLowPowerModeEnabled) }
        observe(.default, ProcessInfo.thermalStateDidChangeNotification) { gate in gate.set(\.thermal, ProcessInfo.processInfo.thermalState) }
        observe(.default, NSApplication.didBecomeActiveNotification) { gate in gate.set(\.appActive, true) }
        observe(.default, NSApplication.didResignActiveNotification) { gate in gate.set(\.appActive, false) }
        // Any defaults change: one string is read and compared, and only a new value invalidates a view
        observe(.default, UserDefaults.didChangeNotification) { [defaults] gate in
            gate.set(\.preference, Level(stored: defaults.string(forKey: Self.preferenceKey)))
        }
    }

    // MARK: What the views read

    /// The motion the person and this Mac allow now.
    var level: Level { Self.level(preference: preference, reduceMotion: reduceMotion, lowPower: lowPower, thermal: thermal) }
    /// The main window is on screen: not covered, ordered out, closed or in the Dock. Clocks a person reads (a code's time left) stop when it is not.
    var windowShows: Bool { windowVisible && !miniaturized }
    /// Continuous motion may run: full motion, the window on screen, AetherNX in front and no game running.
    var ambientRuns: Bool {
        Self.ambientRuns(level: level, windowVisible: windowVisible, miniaturized: miniaturized, appActive: appActive, gameRunning: playLog?.isPlaying ?? false)
    }
    /// A theme's ambient motion: as `ambientRuns`, and settled to a still frame after ten minutes without input.
    var themeAmbientRuns: Bool { Self.themeAmbientRuns(ambientRuns: ambientRuns, inputRecent: inputRecent, covered: themeCovered) }
    /// Finite motion (transitions, presses, hovers) is drawn; off, every change is immediate.
    var interactionMotion: Bool { level != .off }

    /// The animation for a finite change: `full` at full motion, a short cross-fade when reduced, none when off.
    func animation(_ full: Animation, reduced: Animation = .easeInOut(duration: 0.2)) -> Animation? {
        switch level {
        case .full: full
        case .reduced: reduced
        case .off: nil
        }
    }

    /// A key, a click or a controller press: themes' ambient motion wakes, and settles again ten minutes later.
    func noteInput() {
        lastInput = .now
        if !inputRecent { inputRecent = true }
        guard settleTask == nil else { return }
        settleTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let due = self.lastInput.advanced(by: Self.settleAfter)
                if Self.settled(since: self.lastInput, now: .now) {
                    self.inputRecent = false
                    self.settleTask = nil
                    return
                }
                try? await Task.sleep(until: due, clock: .continuous)
            }
        }
    }

    // MARK: The decisions, pure so the checks drive them

    nonisolated static func level(preference: Level, reduceMotion: Bool, lowPower: Bool, thermal: ProcessInfo.ThermalState) -> Level {
        var level = preference
        if reduceMotion || lowPower || thermal == .serious || thermal == .critical { level = min(level, .reduced) }
        return level
    }

    nonisolated static func ambientRuns(level: Level, windowVisible: Bool, miniaturized: Bool, appActive: Bool, gameRunning: Bool) -> Bool {
        level == .full && windowVisible && !miniaturized && appActive && !gameRunning
    }

    nonisolated static func themeAmbientRuns(ambientRuns: Bool, inputRecent: Bool, covered: Bool = false) -> Bool { ambientRuns && inputRecent && !covered }

    /// The window's coordinator says whether the setup's stage covers the theme now.
    func setThemeCovered(_ covered: Bool) { set(\.themeCovered, covered) }

    /// The input was long enough ago that a theme's ambient motion settles to a still frame.
    nonisolated static func settled(since lastInput: ContinuousClock.Instant, now: ContinuousClock.Instant) -> Bool {
        now >= lastInput.advanced(by: settleAfter)
    }

    // MARK: The window

    /// Follows the window the probe sits in: its occlusion (covered, ordered out, on another Space), the Dock, and its closing.
    fileprivate func attach(_ window: NSWindow?) {
        // The same window again (closed and reopened, SwiftUI kept it): its observers are in place, but what it shows now is read at once,
        // not at its next occlusion change (the close had set it not visible)
        guard window !== self.window else {
            readWindow()
            return
        }
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        self.window = window
        guard let window else {
            set(\.windowVisible, false)
            return
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            windowObservers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.readWindow() }
            })
        }
        windowObservers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.set(\.windowVisible, false) }
        })
        readWindow()
        // The input that keeps a theme's ambient motion awake: one monitor for the app, which only notes the time (a controller's
        // presses come through `noteInput` from the window's handler)
        if inputMonitor == nil {
            inputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved]) { [weak self] event in
                MainActor.assumeIsolated { self?.noteInput() }
                return event
            }
        }
        noteInput()   // the ten minutes start now
    }

    private func readWindow() {
        guard let window else { return }
        set(\.windowVisible, window.occlusionState.contains(.visible))
        set(\.miniaturized, window.isMiniaturized)
    }

    private func set<Value: Equatable>(_ key: ReferenceWritableKeyPath<MotionGate, Value>, _ value: Value) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ handle: @escaping @MainActor (MotionGate) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { handle(self) } }
        }
        observers.append((center, token))
    }

    /// Put behind the main window's content: tells the gate which window to follow.
    struct WindowProbe: NSViewRepresentable {
        let gate: MotionGate

        func makeNSView(context: Context) -> ProbeView { ProbeView(gate: gate) }
        func updateNSView(_ view: ProbeView, context: Context) {}

        final class ProbeView: NSView {
            private let gate: MotionGate

            init(gate: MotionGate) {
                self.gate = gate
                super.init(frame: .zero)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

            override func hitTest(_ point: NSPoint) -> NSView? { nil }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                gate.attach(window)
            }
        }
    }
}
