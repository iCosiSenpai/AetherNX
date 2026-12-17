import AppKit
import SwiftUI
@testable import AetherNXStudio

// Pictures of AetherNX Studio's windows, drawn offscreen from the app's own views with a SYNTHETIC library: a scan read from a file (made by
// `aethernx scan --json` over fictional games, see studio/tools/snapshots.sh), never this Mac's library. No window goes on screen, so it also
// runs at sizes larger than the display (an ultrawide window) and while the screen is locked. studio/tools/snapshots.sh builds and runs it.
//   snapshots <output folder> <scan JSON> [width height]…   (default sizes: 960x640 1280x860 1440x900 3440x1440)
//
// Nothing is written but the pictures and this program's own preferences domain (it has no bundle ID): Library.isReadOnly is set before the
// model exists, no tool runs (the scan comes from the file), the update check and the companion link stay off. The artwork shown is what the
// cache holds under the home folder the script gives it (CFFIXED_USER_HOME), never fetched.

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: snapshots <output folder> <scan JSON> [width height]…")
    exit(2)
}
let out = URL(filePath: arguments[1])
let scanFile = URL(filePath: arguments[2])
var sizes: [NSSize] = []
var rest = Array(arguments.dropFirst(3))
while rest.count >= 2, let w = Double(rest[0]), let h = Double(rest[1]) {
    sizes.append(NSSize(width: w, height: h))
    rest.removeFirst(2)
}
if sizes.isEmpty { sizes = [NSSize(width: 960, height: 640), NSSize(width: 1280, height: 860), NSSize(width: 1440, height: 900), NSSize(width: 3440, height: 1440)] }

/// A window that draws as the one in front, with no screen to be in front of.
final class FrontWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

@MainActor
func render(_ view: some View, name: String, size: NSSize) {
    let window = FrontWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    host.frame = NSRect(origin: .zero, size: size)
    window.contentView = host
    for _ in 0..<8 { host.layoutSubtreeIfNeeded(); pump(0.3) }   // the pictures decode off the main thread and land
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("no bitmap for \(name)"); return }
    host.cacheDisplay(in: host.bounds, to: rep)
    let file = out.appending(path: "\(name)-\(Int(size.width))x\(Int(size.height)).png")
    do { try rep.representation(using: .png, properties: [:])?.write(to: file); print("wrote \(file.path)") } catch { print("\(name): \(error)") }
}

MainActor.assumeIsolated {
    let defaults = UserDefaults.standard
    defaults.set(true, forKey: Pref.setupCompleted)
    defaults.set(true, forKey: Pref.downloadArtwork)          // shows the stored pictures; Library.isReadOnly stops any lookup
    defaults.set(false, forKey: Pref.checkUpdatesAtLaunch)
    defaults.set(false, forKey: Pref.companionLink)
    defaults.set(false, forKey: Pref.onlinePlay)
    defaults.set([String](), forKey: Pref.libraryFolders)       // the model scans nothing of this Mac
    let env = ProcessInfo.processInfo.environment
    // The engine folder the script runs from, so the engines list and the states are real; synthetic keys, so packages show as buildable
    if let root = env["AETHERNX_ROOT"] { defaults.set(root, forKey: Pref.enginePath) }
    if let keys = env["SNAPSHOT_KEYS"] { defaults.set(keys, forKey: Pref.keysPath) }
    // Play history: SNAPSHOT_PLAYED lists title IDs, the most recent first, one day apart
    let played = (env["SNAPSHOT_PLAYED"] ?? "").split(separator: ",").map(String.init)
    var records: [String: PlayRecord] = [:]
    for (i, id) in played.enumerated() { records[id] = PlayRecord(seconds: Double(3600 * (i + 1)), sessions: i + 1, lastPlayed: Date().addingTimeInterval(-86400 * Double(i + 1))) }
    defaults.set(try? JSONEncoder().encode(records), forKey: "playLog")
    NSApplication.shared.setActivationPolicy(.prohibited)
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    Library.isReadOnly = true
    let scan: ScanResult
    do { scan = try JSONDecoder.snakeCase.decode(ScanResult.self, from: Data(contentsOf: scanFile)) } catch {
        print("cannot read the scan \(scanFile.path): \(error)")
        exit(1)
    }
    let model = AppModel()
    for _ in 0..<40 where !model.hasScanned { pump(0.25) }
    // A job as the build reports it: stage 5 of 9, a counted step with an estimated total, and two stages done
    let jobGame = scan.games.first { $0.titleId == env["SNAPSHOT_JOB"] } ?? scan.games.sorted(by: StudioSelection.titleOrder).last
    let job = Job(title: String(localized: "Building Mac app"), gameID: jobGame?.id, target: .mac)
    for line in [#"{"ev":"stage","t":1,"k":1,"n":9,"name":"extract base","step":""}"#, #"{"ev":"stage_end","t":2,"k":1,"name":"extract base","ok":true,"summary":"","elapsed":61}"#,
                 #"{"ev":"stage","t":3,"k":2,"n":9,"name":"rewrite","step":""}"#, #"{"ev":"stage_end","t":4,"k":2,"name":"rewrite","ok":true,"summary":"","elapsed":95}"#,
                 #"{"ev":"stage","t":5,"k":5,"n":9,"name":"mac shaders","step":"translating"}"#,
                 #"{"ev":"progress","t":6,"k":5,"name":"mac shaders","step":"translating","done":4120,"total":9800,"unit":"files","est":true,"frac":0.42,"eta":380,"elapsed":240}"#] {
        _ = job.handle(line: line, isError: false)
    }
    model.loadSnapshot(scan, job: job)
    let selectionDefaults = UserDefaults(suiteName: "snapshots.selection") ?? defaults
    selectionDefaults.removePersistentDomain(forName: "snapshots.selection")   // every run starts from the same selection: the game played last
    let selection = StudioSelection(defaults: selectionDefaults)
    let presentation = StudioPresentation(model: model, selection: selection)
    selection.settle(in: model.games) { model.playLog.record(for: $0)?.lastPlayed }
    print("games: \(model.games.count), selected: \(selection.selectedID ?? "none")")

    for size in sizes {
        selection.view = .cinema
        render(StudioRootView().environment(model).environment(selection).environment(presentation), name: "cinema", size: size)
        selection.view = .gallery
        render(StudioRootView().environment(model).environment(selection).environment(presentation), name: "gallery", size: size)
    }
    let sheet = NSSize(width: 880, height: 640)
    if let game = model.games.first(where: { $0.id == selection.selectedID }) {
        render(GameDetailsSheet(game: game).environment(model).environment(selection).environment(presentation), name: "details", size: sheet)
    }
    render(ActivitySheet().environment(model).environment(selection).environment(presentation), name: "activity", size: NSSize(width: 640, height: 560))
    render(SearchPalette().environment(model).environment(selection).environment(presentation), name: "search", size: NSSize(width: 520, height: 440))
    for pane in PreferencesPane.allCases {
        PreferencesPane.show(pane)
        render(PreferencesView().environment(model).environment(selection).environment(presentation), name: "preferences-\(pane.rawValue)", size: NSSize(width: 760, height: 620))
    }
}
