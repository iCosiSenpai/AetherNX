import AppKit
import SwiftUI
@testable import AetherNXStudio

// Pictures of AetherNX Studio's pages for the README and the website, drawn offscreen from the app's own views with the library and settings of this
// Mac (no window on screen, so it also runs while the screen is locked). studio/tools/snapshots.sh builds and runs it.
//   snapshots <output folder> [light|dark] [width] [height]
//
// It reads the library and writes none of it (Library.isReadOnly): no game folder, note, game.json or picture in the cloud folders, no setting of a
// game's app, no artwork fetched, so it draws the artwork Studio has already stored on this Mac. What it does write: the pictures, its own
// preferences domain (named after the program, since it has no bundle ID), a scratch link folder it removes, and what the Updates page's check
// writes, a `git fetch` in the checkout it is run from.

let arguments = CommandLine.arguments
let out = URL(filePath: arguments.count > 1 ? arguments[1] : ".")
let dark = arguments.count > 2 ? arguments[2] != "light" : true
let width = arguments.count > 3 ? Double(arguments[3]) ?? 1440 : 1440
let height = arguments.count > 4 ? Double(arguments[4]) ?? 900 : 900

/// A window that draws as the one in front (selected sidebar rows in the accent colour), with no screen to be in front of.
final class FrontWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

@MainActor
func render(_ view: some View, name: String, size: NSSize) {
    let window = FrontWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    // the accent colour as the app has it in front (offscreen it resolves to grey)
    let host = NSHostingView(rootView: view.studioLook().frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor))
        .tint(Color(red: 0.04, green: 0.52, blue: 1.0)))
    host.frame = NSRect(origin: .zero, size: size)
    window.contentView = host
    for _ in 0..<6 { host.layoutSubtreeIfNeeded(); pump(0.4) }   // async artwork and task(id:) loads land
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("no bitmap for \(name)"); return }
    host.cacheDisplay(in: host.bounds, to: rep)
    let file = out.appending(path: "\(name)-\(dark ? "dark" : "light").png")
    do { try rep.representation(using: .png, properties: [:])?.write(to: file); print("wrote \(file.path)") } catch { print("\(name): \(error)") }
}

MainActor.assumeIsolated {
    // The app's own settings, read into this program's domain (it has no bundle ID of its own); the artwork cache is found by the app's ID
    let domain = "io.github.icosisenpai.aethernx"
    for (key, value) in UserDefaults.standard.persistentDomain(forName: domain) ?? [:] where key != "AppleLanguages" { UserDefaults.standard.set(value, forKey: key) }
    UserDefaults.standard.set(true, forKey: Pref.setupCompleted)
    if let root = ProcessInfo.processInfo.environment["AETHERNX_ROOT"] { UserDefaults.standard.set(root, forKey: Pref.enginePath) }   // the app finds it beside itself
    UserDefaults.standard.set(false, forKey: Pref.checkUpdatesAtLaunch)
    // The look a new copy of the app has, standing still: offscreen there is no window server to play the moving backdrop
    UserDefaults.standard.set(Theme.aether.rawValue, forKey: Pref.theme)
    UserDefaults.standard.set(Appearance.system.rawValue, forKey: Pref.appearance)
    UserDefaults.standard.set(true, forKey: Pref.themeEffects)
    UserDefaults.standard.set(false, forKey: Pref.animations)
    // Never the app's own live link: it would read the app's link key and phones and show this Mac on the network. The card below has its own.
    UserDefaults.standard.set(false, forKey: Pref.companionLink)
    NSApplication.shared.setActivationPolicy(.prohibited)
    // The app's icon, which the Updates page shows (this program has none of its own)
    if let root = ProcessInfo.processInfo.environment["AETHERNX_ROOT"], let icon = NSImage(contentsOfFile: root + "/assets/AppIcon.icns") {
        NSApplication.shared.applicationIconImage = icon
    }
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    // Before the model: its first scan is what would write (a start of Studio prepares every game's cloud folder and its app's settings)
    Library.isReadOnly = true
    let model = AppModel()
    model.snapshotMode = true
    model.showsSetupAssistant = false
    for _ in 0..<120 where !(model.hasScanned && !model.isScanning) { pump(0.5) }
    model.checkForUpdates(userInitiated: false)
    model.devices.refresh(engine: model.engine)
    for _ in 0..<40 where model.updates.isChecking || model.devices.isLoading { pump(0.5) }
    UserDefaults.standard.set(true, forKey: Pref.checkUpdatesAtLaunch)   // as the app is set up, for the Updates page's toggle
    print("engine: \(model.engine?.path ?? "none"), folders: \(model.libraryFolders.count), games: \(model.games.map(\.name))")
    let size = NSSize(width: width, height: height)
    @MainActor func page(_ name: String, _ select: () -> Void) {
        select()
        render(ContentView().environment(model), name: name, size: size)
    }
    page("home") { model.sidebarSelection = .home }
    if let game = model.games.first(where: { $0.isBuildable }) {
        page("game") { model.selectedGameID = game.id }
        render(ScrollView { GameDetailView(game: game) }.environment(model), name: "game-narrow", size: NSSize(width: 760, height: 1100))
    }
    page("updates") { model.sidebarSelection = .page(.updates) }
    page("settings") { model.showSettings(.cloud) }

    // The progress card of a build under way, from the events a build writes
    let job = Job(title: "Installing on iPhone", gameID: model.games.first?.id, target: .device)
    for line in [#"{"ev":"stage","k":1,"n":9,"name":"extract update","step":""}"#, #"{"ev":"stage_end","k":1,"name":"extract update","ok":true,"elapsed":42.1}"#,
                 #"{"ev":"stage","k":2,"n":9,"name":"rewrite","step":""}"#, #"{"ev":"stage_end","k":2,"name":"rewrite","ok":true,"elapsed":8.4}"#,
                 #"{"ev":"stage","k":3,"n":9,"name":"shader split","step":""}"#, #"{"ev":"stage_end","k":3,"name":"shader split","ok":true,"elapsed":131,"summary":"16,888 shaders"}"#,
                 #"{"ev":"stage","k":4,"n":9,"name":"iOS shaders","step":""}"#, #"{"ev":"stage_end","k":4,"name":"iOS shaders","ok":true,"elapsed":962}"#,
                 #"{"ev":"stage","k":5,"n":9,"name":"Pipeline archive","step":"applegpu_g18p: batch 7/24"}"#,
                 #"{"ev":"progress","k":5,"name":"Pipeline archive","step":"applegpu_g18p: batch 7 of 24","frac":0.29,"eta":150}"#] {
        _ = job.handle(line: line, isError: false)
    }
    render(VStack { JobCard(job: job, showsGameName: model.games.first?.name) }.padding(24).frame(width: 760).environment(model),
           name: "progress", size: NSSize(width: 808, height: 360))

    // The AetherNX Companion card of the Devices page and its pairing sheet, from a link of this program's own (CompanionHost.Stand): a scratch
    // identity file with two phones, the loopback interface only, no Bonjour. The sheet shows a real code of that link.
    let link = FileManager.default.temporaryDirectory.appending(path: "aethernx-snapshots-link-\(UUID().uuidString)")
    var identity = LinkIdentity.new()
    identity.phones = [PairedPhone(id: "SNAPSHOT-1", name: "iPhone", token: LinkKeys.newToken(), paired: Date(timeIntervalSinceNow: -3 * 86400), installsWithoutAsking: false),
                       PairedPhone(id: "SNAPSHOT-2", name: "iPad", token: LinkKeys.newToken(), paired: Date(timeIntervalSinceNow: -20 * 86400), installsWithoutAsking: true)]
    let stand = CompanionHost.Stand(identityFile: link.appending(path: "companion-link.json"), name: "Mac")
    if identity.save(stand.identityFile) {
        model.companion.stand = stand
        UserDefaults.standard.set(true, forKey: Pref.companionLink)   // the card's switch reads it; setOn below starts the link
        model.companion.setOn(true)
        for _ in 0..<20 where model.companion.state != .listening { pump(0.25) }
        render(VStack { CompanionCard() }.padding(24).frame(width: 760).environment(model), name: "companion", size: NSSize(width: 808, height: 300))
        render(PairingSheet().environment(model), name: "companion-pairing", size: NSSize(width: 440, height: 290))
        model.companion.setOn(false)
        model.companion.stand = nil
        UserDefaults.standard.set(false, forKey: Pref.companionLink)
    } else {
        print("companion: the scratch identity file could not be written")
    }
    try? FileManager.default.removeItem(at: link)
}
