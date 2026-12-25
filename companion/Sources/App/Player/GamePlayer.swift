import SwiftUI
import UIKit

/// The games the Companion holds, and the one it runs. A game is a library of its own with the engine in it (dm/ios/Sources/GameModule.h): Play loads it, and
/// once it plays the app is the game's, until it closes. From the game's settings the player can come back to the library. The engine cannot start twice in one process, so
/// another game needs the app opened again.
@MainActor @Observable
final class GamePlayer {
    /// The app delegate asks for the orientations before any view does.
    static let shared = GamePlayer()

    private(set) var held: [HeldGame] = []
    /// The game on screen; nil while the Companion is a library.
    private(set) var running: HeldGame?
    /// The look on screen, which the game's own screens (its settings, the menu over it) take when it starts: dm/ios/Sources/GameLook.swift
    @ObservationIgnored var look = Appearance.proposed
    @ObservationIgnored private var window: UIWindow?
    /// The library's windows, hidden while the game has the screen
    @ObservationIgnored private var covered: [UIWindow] = []
    /// The game this process has loaded: the only one it can start
    @ObservationIgnored private var loaded: String?
    @ObservationIgnored private var allowed: (@convention(c) () -> UInt)?

    init() { scan() }

    /// Reads the held games again. Never while one runs: its folder is in use, and the library is not on screen.
    func scan() {
        guard running == nil else { return }
        let found = HeldGames.scan(documents: .documentsDirectory, frameworks: Bundle.main.privateFrameworksURL)
        if found != held { held = found }
        for var url in found.map(\.framework) where url.path.hasPrefix(URL.documentsDirectory.path) {   // the Mac copies it again: no place in a device backup
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
    }

    func game(_ titleId: String?) -> HeldGame? {
        guard let titleId = titleId?.uppercased() else { return nil }
        return held.first { $0.titleId == titleId }
    }

    /// The orientations of the game on screen, nil while there is none.
    var orientations: UIInterfaceOrientationMask? { allowed.map { UIInterfaceOrientationMask(rawValue: $0()) } }

    /// The version of the module's functions this app calls (GameModule.h, DM_MODULE_VERSION).
    private static let moduleVersion: Int32 = 1

    /// Loads the game and gives it the screen. `settings`: its own settings screen first. `cloud`: the game's folder in the library, which its cloud saves use
    /// unless the player chose another in the game. Returns why it could not start.
    func start(_ game: HeldGame, settings: Bool, cloud: URL?) -> String? {
        guard running == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.session.role == .windowApplication }) else {
            return String(localized: "The game could not start. Close AetherNX and open it again.")
        }
        guard loaded == nil || loaded == game.titleId else {
            return String(localized: "AetherNX already has another game open. Close AetherNX and open it again to start this one.")
        }
        setenv("DM_LOOK", look.rawValue, 1)
        guard let library = dlopen(game.library.path, RTLD_NOW | RTLD_LOCAL) else {
            let reason = String(cString: dlerror())
            NSLog("[RED] player: %@", reason)
            return reason.contains("code signature") || reason.contains("different Team IDs")
                ? String(localized: "iOS did not accept this game: it is not signed by the account that signed AetherNX Companion. Install the game again from the Mac.")
                : String(localized: "The game could not be loaded. Install it again from the Mac.")
        }
        guard let version = dlsym(library, "dm_module_version")?.assumingMemoryBound(to: Int32.self).pointee, version == Self.moduleVersion,
              let start = dlsym(library, "dm_module_start"), let root = dlsym(library, "dm_module_root"), let allowed = dlsym(library, "dm_module_orientations") else {
            return String(localized: "This game was made for another version of AetherNX Companion. Install it again from the Mac.")
        }
        keepCloudFolder(cloud, for: game)
        // A game made before the way back existed has no such function, and shows no button for it
        if let onLeave = dlsym(library, "dm_module_on_leave") {
            unsafeBitCast(onLeave, to: (@convention(c) (@convention(c) () -> Void) -> Void).self)({ MainActor.assumeIsolated { GamePlayer.shared.cameBack() } })
        }
        running = game
        loaded = game.titleId
        self.allowed = unsafeBitCast(allowed, to: (@convention(c) () -> UInt).self)
        // 0: the game cannot start (its files are missing, say): its own screen says why
        _ = unsafeBitCast(start, to: (@convention(c) (UnsafePointer<CChar>, Int32) -> Int32).self)(game.home.path, settings ? 0 : 1)
        let made = unsafeBitCast(root, to: (@convention(c) () -> UnsafeMutableRawPointer).self)()
        let window = UIWindow(windowScene: scene)
        window.backgroundColor = .black
        window.windowLevel = .normal + 1   // SwiftUI shows its own window again when the scene comes back to the front
        window.rootViewController = Unmanaged<UIViewController>.fromOpaque(made).takeRetainedValue()
        window.makeKeyAndVisible()
        covered = scene.windows.filter { $0 !== window && !$0.isHidden }
        for other in covered { other.isHidden = true }   // the library asks for nothing any more: no orientation, no status bar, no drawing
        self.window = window
        window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations ?? .landscape)) { NSLog("player: orientation: %@", $0.localizedDescription) }
        return nil
    }

    /// The player came back from the game's settings: the library has the screen again
    private func cameBack() {
        guard let window else { return }
        allowed = nil
        window.rootViewController?.dismiss(animated: false)
        for other in covered { other.isHidden = false }
        window.isHidden = true
        window.rootViewController = nil
        window.windowScene = nil   // the scene keeps no black window of a game that has gone
        self.window = nil
        running = nil
        let library = covered.first { $0.rootViewController != nil }
        covered = []
        library?.makeKeyAndVisible()
        library?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scan()
    }

    /// The game's folder in iCloud Drive as its cloud saves folder, once: as if the player had picked it on the game's settings screen (CloudSaves.m reads the
    /// same key from the game's defaults), where they can choose another or none.
    private func keepCloudFolder(_ folder: URL?, for game: HeldGame) {
        guard let folder, let suite = Bundle(url: game.framework)?.bundleIdentifier, let defaults = UserDefaults(suiteName: suite) else { return }
        let offered = "companionOfferedCloudFolder", key = "cloudSavesBookmark"
        guard !defaults.bool(forKey: offered), defaults.data(forKey: key) == nil, let bookmark = try? folder.bookmarkData() else { return }
        defaults.set(bookmark, forKey: key)
        defaults.set(true, forKey: offered)
    }
}

/// Answers for the game on screen what its own app's delegate would.
final class CompanionDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        GamePlayer.shared.orientations ?? (UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown)
    }
}
