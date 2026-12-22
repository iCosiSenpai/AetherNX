import AppKit
import SwiftUI
@testable import AetherNXStudio

// Pictures of AetherNX Studio's windows, drawn offscreen from the app's own views with a SYNTHETIC library: a scan read from a file (made by
// `aethernx scan --json` over fictional games, see studio/tools/snapshots.sh), never this Mac's library. No window goes on screen, so it also
// runs at sizes larger than the display (an ultrawide window) and while the screen is locked. studio/tools/snapshots.sh builds and runs it.
//   snapshots <output folder> <scan JSON> [width height]…   (default sizes: 960x640 1280x860 1440x920 1728x1117 3440x1440)
//
// SNAPSHOT_SETUP=1 draws the setup instead: each step at rest, at a first run (its neutral skin until the Theme step) and as a walk again
// in each theme's skin (SNAPSHOT_THEMES), at every size; nothing of the setup is written but this run's own preferences.
//
// Every theme is drawn at every size (SNAPSHOT_THEMES: a comma-separated list of theme IDs; SNAPSHOT_ROUTES: home,library,…,settings), at
// the scale SNAPSHOT_SCALE (default 2): a 1440 × 920 picture is 2880 × 1840 pixels. The settings route is drawn once per pane
// (SNAPSHOT_PANES: general,appearance,…; default all), named <theme>-settings-<pane>-<size>.png. SNAPSHOT_FIXTURE names a JSON file of
// test-only facts the scan has no room for — a frozen clock, play times, favorites, metadata, a controller and the pictures each title
// shows — read from wherever it says: the program links them into its own home folder, never into the app or the repository.
// SNAPSHOT_LIBRARY_FOLDERS (comma-separated paths) names library folders for the pages that speak of them (an empty library with folders
// set, Settings › Library); nothing reads them. The profile's name is the fixture's `person`, else "Player", never this Mac's account.
// The sheets (Details, Prepare, Activity, Search) and the bar's panels (destination, profile) are drawn in each theme's clothes, on the theme's ground (SNAPSHOT_SHEETS=0: none); Details once per
// section of SNAPSHOT_DETAILS (overview,engine by default), named <theme>-details[-<section>]. SNAPSHOT_ENGINES names an `aethernx engines --json`
// file the engines list is read from in place of the command's own answer (a catalog with engines installed, say).
// SNAPSHOT_TRUST names a JSON file with the answers of `aethernx diagnose --json` to show: `job` (the job of SNAPSHOT_JOB then failed), `run` (the
// selected game's last run), `notice` (the notice over the window) and `verdict` (`word`, `note`: the player's own word on it).
// The statistics and captures sheets are drawn too (captures: the synthetic home folder, so none unless a picture is put there). The
// Details sections of SNAPSHOT_DETAILS can name statistics and captures; the played titles of SNAPSHOT_PLAYED get a 28-day log.
//
// Nothing is written but the pictures and this program's own preferences domain (it has no bundle ID): Library.isReadOnly is set before the
// model exists, no tool runs (the scan comes from the file; the requirements' checks and `aethernx doctor` are skipped in snapshot mode),
// the update check and the companion link stay off. The artwork shown is what the cache holds under the home folder the script gives it
// (CFFIXED_USER_HOME), never fetched.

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
if sizes.isEmpty { sizes = [NSSize(width: 960, height: 640), NSSize(width: 1280, height: 860), NSSize(width: 1440, height: 920), NSSize(width: 1728, height: 1117), NSSize(width: 3440, height: 1440)] }
let env = ProcessInfo.processInfo.environment
/// This run's own preferences for what the views keep with @AppStorage (the theme, Preferences' pane) and for the selection: files in the
/// run's home folder, so runs side by side never change each other's theme, and nothing is left behind.
let runDefaults = UserDefaults(suiteName: "\(NSHomeDirectory())/snapshots-run")!
let scale = CGFloat(Double(env["SNAPSHOT_SCALE"] ?? "") ?? 2)

/// The test-only facts of SNAPSHOT_FIXTURE.
struct Fixture: Decodable {
    struct Title: Decodable {
        var titleId: String
        var seconds: Double?
        var lastPlayed: String?
        var favorite: Bool?
        var icon: String?
        var banner: String?
        var cutout: String?
        var genre: String?
        var japaneseTitle: String?
        var franchise: String?
        var subtitle: String?
    }
    struct Controller: Decodable {
        var name: String
        var primary: String
        var back: String
        var secondary: String
        var favorite: String
    }
    /// ISO 8601 with the time zone, as every date of the file.
    var now: String?
    var selected: String?
    /// The name on the profile, so a picture never shows this Mac's account.
    var person: String?
    /// false: no job runs (the boards show none); absent or true: the synthetic build job of SNAPSHOT_JOB.
    var job: Bool?
    var titles: [Title]
    var controller: Controller?
}

func date(_ text: String?) -> Date? { text.flatMap { ISO8601DateFormatter().date(from: $0) } }

let fixture: Fixture? = env["SNAPSHOT_FIXTURE"].flatMap { path in
    do { return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(filePath: path))) } catch {
        print("cannot read the fixture \(path): \(error)")
        exit(1)
    }
}

/// The fixture's pictures, linked into the artwork cache of the program's home folder, as a lookup would have stored them.
func linkArtwork(_ fixture: Fixture) {
    let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    let root = caches.appending(path: "io.github.icosisenpai.aethernx").appending(path: "Artwork")
    for title in fixture.titles {
        let folder = root.appending(path: title.titleId)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var art = OnlineArt()
        art.source = "fixture"
        art.format = OnlineArt.currentFormat
        for (kind, path) in [("icon", title.icon), ("banner", title.banner)] {
            guard let path else { continue }
            let name = "\(kind).\(URL(filePath: path).pathExtension)"
            let link = folder.appending(path: name)
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(filePath: path))
            if kind == "icon" { art.hasIcon = true; art.iconFile = name } else { art.hasBanner = true; art.bannerFile = name }
        }
        try? JSONEncoder().encode(art).write(to: folder.appending(path: "art.json"))
    }
}

/// A window that draws as the one in front, with no screen to be in front of.
final class FrontWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }


// The guide's status for one step, as `./aethernx companion status --json` gives it for a Mac with the steps before it done (fictional values).
// Each item carries its code and arguments, so the picture shows the words of the person's language.
func companionFixture(_ step: CompanionStep) -> CompanionStatusReport {
    struct Item { let key, ok, missing, args: String, fix: String? }
    let device = #"{"device": "iPhone 17 Pro"}"#
    let items: [Item] = [
        Item(key: "xcode", ok: "companion.xcode_ok", missing: "companion.xcode_missing", args: #"{"version": "Xcode 27.3"}"#, fix: "companion.fix_xcode"),
        Item(key: "xcode_selected", ok: "companion.xcode_selected", missing: "companion.xcode_not_selected", args: #"{"path": "/Applications/Xcode.app/Contents/Developer"}"#, fix: "companion.fix_xcode_selected"),
        Item(key: "xcode_license", ok: "companion.license_ok", missing: "companion.license_missing", args: "{}", fix: "companion.fix_license"),
        Item(key: "ios_platform", ok: "companion.platform_ok", missing: "companion.platform_missing", args: "{}", fix: "companion.fix_platform"),
        Item(key: "xcodegen", ok: "companion.xcodegen_ok", missing: "companion.xcodegen_missing", args: "{}", fix: "companion.fix_xcodegen"),
        Item(key: "account", ok: "companion.account_ok", missing: "companion.account_missing", args: #"{"name": "Fictional Person"}"#, fix: "companion.fix_account"),
        Item(key: "device", ok: "companion.device_ok", missing: "companion.device_none", args: device, fix: "companion.fix_device"),
        Item(key: "developer_mode", ok: "companion.developer_mode_on", missing: "companion.developer_mode_off", args: device, fix: "companion.fix_developer_mode"),
        Item(key: "companion", ok: "companion.installed", missing: "companion.not_installed", args: #"{"device": "iPhone 17 Pro", "version": "0.2.0"}"#, fix: "companion.fix_install"),
    ]
    // the steps, in order, with the keys each one checks: a step before the one shown is done, the one shown and the later ones are not
    let order: [(CompanionStep, [String])] = [(.xcode, ["xcode", "xcode_selected", "xcode_license", "ios_platform", "xcodegen"]), (.account, ["account"]),
        (.connect, ["device"]), (.developerMode, ["developer_mode"]), (.install, ["companion"])]
    let reached = order.firstIndex { $0.0.rawValue >= step.rawValue } ?? order.count
    var parts: [String] = []
    for item in items {
        let stepIndex = order.firstIndex { $0.1.contains(item.key) } ?? 0
        let missing = stepIndex >= reached || (order[stepIndex].0 == step)
        let ok = !missing && (stepIndex < reached || step == .done)
        if ok || (step == .done) {
            parts.append(#"{"key": "\#(item.key)", "state": "ok", "ok": true, "code": "\#(item.ok)", "reason": "", "reason_i18n": {"code": "\#(item.ok)", "args": \#(item.args)}}"#)
        } else {
            let fix = item.fix.map { code in #", "fix": "", "fix_i18n": {"code": "\#(code)", "args": {}}"# } ?? ""
            parts.append(#"{"key": "\#(item.key)", "state": "missing", "ok": false, "code": "\#(item.missing)", "reason": "", "reason_i18n": {"code": "\#(item.missing)", "args": \#(item.args)}\#(fix)}"#)
        }
    }
    let expires = step == .done ? #""companion": {"version": "0.2.0", "expires": "2027-01-08T00:00:00Z", "days_left": 6.5, "team_kind": "free", "device_name": "iPhone 17 Pro", "warn": false}"# : #""companion": null"#
    let json = #"{"version": 1, "ok": \#(step == .done ? "true" : "false"), "items": [\#(parts.joined(separator: ", "))], "device": {"udid": "00000000-0000000000000000", "name": "iPhone 17 Pro", "os": "27.2"}, \#(expires)}"#
    return try! JSONDecoder.snakeCase.decode(CompanionStatusReport.self, from: Data(json.utf8))
}

@MainActor
func render(_ view: some View, name: String, size: NSSize, dark: Bool = true, file explicit: String? = nil) {
    let window = FrontWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let host = NSHostingView(rootView: view.environment(\.displayScale, scale).defaultAppStorage(runDefaults).frame(width: size.width, height: size.height))
    host.frame = NSRect(origin: .zero, size: size)
    window.contentView = host
    for _ in 0..<10 { host.layoutSubtreeIfNeeded(); pump(0.3) }   // the pictures decode off the main thread and land
    // Exactly size × scale pixels (2880 × 1840 for the boards' 1440 × 920), whatever screen this Mac has
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
        print("no bitmap for \(name)"); return
    }
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    let tagged = rep.retagging(with: .sRGB) ?? rep
    let file = out.appending(path: explicit ?? "\(name)-\(Int(size.width))x\(Int(size.height)).png")
    do { try tagged.representation(using: .png, properties: [:])?.write(to: file); print("wrote \(file.path)") } catch { print("\(name): \(error)") }
}

MainActor.assumeIsolated {
    let defaults = UserDefaults.standard
    defaults.set(true, forKey: Pref.setupCompleted)
    defaults.set(true, forKey: Pref.downloadArtwork)          // shows the stored pictures; Library.isReadOnly stops any lookup
    defaults.set(false, forKey: Pref.checkUpdatesAtLaunch)
    defaults.set(false, forKey: Pref.companionLink)
    defaults.set(false, forKey: Pref.onlinePlay)
    defaults.set([String](), forKey: Pref.libraryFolders)       // the model scans nothing of this Mac
    // The views' @AppStorage reads this run's store: the same settings there
    for key in [Pref.setupCompleted, Pref.downloadArtwork, Pref.checkUpdatesAtLaunch, Pref.companionLink, Pref.onlinePlay] {
        runDefaults.set(defaults.bool(forKey: key), forKey: key)
    }
    // The engine folder the script runs from, so the engines list and the states are real; synthetic keys, so packages show as buildable
    if let root = env["AETHERNX_ROOT"] { defaults.set(root, forKey: Pref.enginePath) }
    if let keys = env["SNAPSHOT_KEYS"] { defaults.set(keys, forKey: Pref.keysPath) }
    // Play history: SNAPSHOT_PLAYED lists title IDs, the most recent first, one day apart
    let played = (env["SNAPSHOT_PLAYED"] ?? "").split(separator: ",").map(String.init)
    var records: [String: PlayRecord] = [:]
    for (i, id) in played.enumerated() {
        // A day log for the statistics pictures: sessions on most of the last 28 days, a longer streak for the first game
        var days: [String: Double] = [:]
        for back in 0..<28 where (back + i) % 5 != 3 || back < 6 {
            let day = Calendar.current.date(byAdding: .day, value: -back, to: .now) ?? .now
            days[PlayDays.key(day, calendar: .current)] = Double(1200 + 900 * ((back * 7 + i) % 6))
        }
        records[id] = PlayRecord(seconds: Double(3600 * (i + 1)), sessions: i + 1, lastPlayed: Date().addingTimeInterval(-86400 * Double(i + 1)), days: days)
    }
    for title in fixture?.titles ?? [] where title.seconds != nil || title.lastPlayed != nil {
        let old = records[title.titleId]   // keeps the day log of a played title; its total is never below the days' sum
        records[title.titleId] = PlayRecord(seconds: max(title.seconds ?? 0, old?.seconds ?? 0), sessions: old?.sessions ?? 1,
                                            lastPlayed: date(title.lastPlayed) ?? old?.lastPlayed, days: old?.days ?? [:])
    }
    if let fixture { linkArtwork(fixture) }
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
    if let path = env["SNAPSHOT_ENGINES"] {
        for _ in 0..<120 where !model.engines.hasLoaded { pump(0.25) }   // the command's own answer first, so it cannot land over the file's
        guard let data = try? Data(contentsOf: URL(filePath: path)) else { print("cannot read the engines \(path)"); exit(1) }
        model.engines.loadSnapshot(data)
    }
    // A job as the build reports it: stage 5 of 9, a counted step with an estimated total, and two stages done
    let jobGame = scan.games.first { $0.titleId == env["SNAPSHOT_JOB"] } ?? scan.games.sorted(by: StudioSelection.titleOrder).last
    let job = Job(title: String(localized: "Building Mac app"), gameID: jobGame?.id, target: .mac)
    for line in [#"{"ev":"stage","t":1,"k":1,"n":9,"name":"extract base","step":""}"#, #"{"ev":"stage_end","t":2,"k":1,"name":"extract base","ok":true,"summary":"","elapsed":61}"#,
                 #"{"ev":"stage","t":3,"k":2,"n":9,"name":"rewrite","step":""}"#, #"{"ev":"stage_end","t":4,"k":2,"name":"rewrite","ok":true,"summary":"","elapsed":95}"#,
                 #"{"ev":"stage","t":5,"k":5,"n":9,"name":"mac shaders","step":"translating"}"#,
                 #"{"ev":"progress","t":6,"k":5,"name":"mac shaders","step":"translating","done":4120,"total":9800,"unit":"files","est":true,"frac":0.42,"eta":380,"elapsed":240}"#] {
        _ = job.handle(line: line, isError: false)
    }
    model.loadSnapshot(scan, job: fixture?.job == false && env["SNAPSHOT_SWITCH_CHECK"] != "1" ? nil : job)
    if let path = env["SNAPSHOT_TRUST"] {
        struct Trust: Decodable {
            struct Verdict: Decodable { var word: String; var note: String? }
            var job: Diagnosis?
            var run: Diagnosis?
            var notice: Bool?
            var verdict: Verdict?
        }
        guard let data = try? Data(contentsOf: URL(filePath: path)), let trust = try? JSONDecoder.snakeCase.decode(Trust.self, from: data) else { print("cannot read \(path)"); exit(1) }
        let game = model.games.first { $0.titleId == fixture?.selected } ?? model.games.first
        if trust.job != nil, let current = model.job { current.finish(status: 1) }
        if let game {
            model.diagnoses.loadSnapshot(job: model.job, game: game, jobAnswer: trust.job, runAnswer: trust.run, notice: trust.notice ?? false)
            if let said = trust.verdict, let word = PlayerVerdict.Word(rawValue: said.word) {
                model.verdicts.set(.about(game, card: game.compatibility, app: game.macApp, word: word, note: said.note ?? "", now: date(fixture?.now) ?? .now), for: game)
            }
        }
    }
    if let folders = env["SNAPSHOT_LIBRARY_FOLDERS"] { model.libraryFolders = folders.split(separator: ",").map(String.init) }
    let selectionDefaults = UserDefaults(suiteName: "\(NSHomeDirectory())/snapshots-selection") ?? defaults   // every run starts from the same selection
    let selection = StudioSelection(defaults: selectionDefaults)
    let presentation = StudioPresentation(model: model, selection: selection)
    presentation.profileName = fixture?.person ?? "Player"   // never this Mac's account name
    let motion = MotionGate(playLog: model.playLog, defaults: runDefaults)
    if let fixture {
        let byTitle = Dictionary(fixture.titles.map { ($0.titleId, $0) }, uniquingKeysWith: { a, _ in a })
        for game in model.games where byTitle[game.titleId ?? ""]?.favorite == true { selection.toggleFavorite(game.id) }
        if let id = fixture.selected, let game = model.games.first(where: { $0.titleId == id }) { selection.selectedID = game.id }
        presentation.metadata = { game in
            guard let title = byTitle[game.titleId ?? ""] else { return .none }
            return GameMetadata(genre: title.genre, japaneseTitle: title.japaneseTitle, cutout: title.cutout, franchise: title.franchise, subtitle: title.subtitle)
        }
        if let now = date(fixture.now) { presentation.now = { now } }
        if let pad = fixture.controller {
            model.gamepad.name = pad.name
            model.gamepad.glyphs = Gamepad.Glyphs(primary: pad.primary, back: pad.back, secondary: pad.secondary, favorite: pad.favorite)
        }
    }
    selection.settle(in: model.games) { model.playLog.record(for: $0)?.lastPlayed }
    print("games: \(model.games.count), selected: \(selection.selectedID ?? "none")")

    // SNAPSHOT_SWITCH_CHECK=1: the twelve ordered changes between the four themes, with the real views mounted in one window, over a state
    // a person could have — a route, a search, a filter, a destination, an engine chosen for a game, favorites, a running job, an open
    // sheet. After each change everything must be as it was, and no job may start or stop.
    if env["SNAPSHOT_SWITCH_CHECK"] == "1" {
        guard let first = model.games.first, let id = selection.selectedID else { print("switch check: no games"); exit(1) }
        selection.route = .library
        selection.query = "Mario"
        selection.gallery.status = .ready
        selection.gallery.sort = .recentlyPlayed
        selection.destination = .iPad
        selection.setEngine("nxkit", for: first)
        presentation.open(.details(id))
        struct State: Equatable {
            var selected: String?, route: StudioRoute, query: String, gallery: GalleryOptions, destination: Destination, favorites: Set<String>
            var engine: String?, sheet: StudioSheet?, job: ObjectIdentifier?, jobRunning: Bool, fraction: Double?, queue: Int, hidden: Set<String>
        }
        @MainActor func state() -> State {
            State(selected: selection.selectedID, route: selection.route, query: selection.query, gallery: selection.gallery, destination: selection.destination,
                  favorites: selection.favorites, engine: selection.chosenEngine(for: first), sheet: presentation.sheet, job: model.job.map(ObjectIdentifier.init),
                  jobRunning: model.job?.isRunning == true, fraction: model.job?.fraction, queue: model.buildQueue.count, hidden: selection.hiddenGames)
        }
        let window = FrontWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 920), styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: StudioRootView().environment(model).environment(selection).environment(presentation).environment(motion).defaultAppStorage(runDefaults)
            .frame(width: 1440, height: 920))
        host.frame = window.contentRect(forFrameRect: window.frame)
        window.contentView = host
        StudioTheme.choose(.applePremium, in: runDefaults)
        for _ in 0..<4 { host.layoutSubtreeIfNeeded(); pump(0.25) }
        let before = state()
        var failed = 0, changes = 0
        for from in StudioTheme.allCases {
            for to in StudioTheme.allCases where to != from {
                StudioTheme.choose(from, in: runDefaults)
                for _ in 0..<3 { host.layoutSubtreeIfNeeded(); pump(0.15) }
                StudioTheme.choose(to, in: runDefaults)
                for _ in 0..<3 { host.layoutSubtreeIfNeeded(); pump(0.15) }
                changes += 1
                let after = state()
                if after != before { failed += 1; print("FAIL  \(from.displayName) → \(to.displayName): \(after) != \(before)") }
                else { print("ok    \(from.displayName) → \(to.displayName): selection, route, search, filters, destination, engine, favorites, sheet, job and queue kept") }
            }
        }
        // And the navigation each theme installs: the arrows reach the theme on screen, only it
        presentation.close()
        for theme in StudioTheme.allCases {
            StudioTheme.choose(theme, in: runDefaults)
            selection.route = .home
            for _ in 0..<3 { host.layoutSubtreeIfNeeded(); pump(0.15) }
            let start = selection.selectedID
            _ = presentation.navigate(.move(.right))
            let moved = selection.selectedID != start
            print(moved ? "ok    \(theme.displayName): the arrows move its selection" : "note  \(theme.displayName): a right arrow left the selection (the theme may move a focus zone instead)")
            selection.selectedID = start
        }
        print("switch check: \(changes) changes, \(failed) failed")
        exit(failed == 0 && changes == 12 ? 0 : 1)
    }

    let themes = (env["SNAPSHOT_THEMES"]?.split(separator: ",").compactMap { StudioTheme(rawValue: String($0)) }).flatMap { $0.isEmpty ? nil : $0 } ?? StudioTheme.allCases

    // SNAPSHOT_SETUP=1: the setup's steps at rest, at a first run and in each theme's skin
    if env["SNAPSHOT_SETUP"] == "1" {
        let root = { StudioRootView().environment(model).environment(selection).environment(presentation).environment(motion) }
        StudioTheme.choose(.applePremium, in: runDefaults)
        for step in SetupStep.allCases where step <= .theme {
            model.setup = SetupFlow(mode: .firstRun, step: step, defaults: runDefaults)
            for size in sizes { render(root(), name: "setup-first-\(step.rawValue + 1)-\(step)", size: size) }
        }
        for theme in themes {
            StudioTheme.choose(theme, in: runDefaults)
            for step in [SetupStep.welcome, .theme, .companion, .done] {
                model.setup = SetupFlow(mode: .again, step: step, defaults: runDefaults)
                for size in sizes { render(root(), name: "setup-\(theme.rawValue)-\(step.rawValue + 1)-\(step)", size: size, dark: theme.colorScheme == .dark) }
            }
        }
        model.setup = nil
        exit(0)
    }
    let routes = (env["SNAPSHOT_ROUTES"]?.split(separator: ",").compactMap { StudioRoute(rawValue: String($0)) }).flatMap { $0.isEmpty ? nil : $0 } ?? [.home, .library]
    let panes = (env["SNAPSHOT_PANES"]?.split(separator: ",").compactMap { PreferencesPane(rawValue: String($0)) }).flatMap { $0.isEmpty ? nil : $0 } ?? PreferencesPane.allCases
    let selected = selection.selectedID
    for theme in themes {
        StudioTheme.choose(theme, in: runDefaults)
        for route in routes {
            for size in sizes {
                for pane in route == .settings ? panes.map(Optional.some) : [PreferencesPane?.none] {
                    selection.route = route
                    selection.selectedID = selected
                    if let pane { selection.settingsPane = pane }
                    let name = pane.map { "\(theme.rawValue)-settings-\($0.rawValue)" } ?? "\(theme.rawValue)-\(route.rawValue)"
                    render(StudioRootView().environment(model).environment(selection).environment(presentation).environment(motion), name: name, size: size,
                           dark: theme.colorScheme == .dark)
                }
                // The board's own name, for compare.swift: 1.png … 4.png
                let board = route == .home && size == NSSize(width: 1440, height: 920) && scale == 2
                if board, let n = StudioTheme.allCases.firstIndex(of: theme) {
                    selection.route = route
                    render(StudioRootView().environment(model).environment(selection).environment(presentation).environment(motion), name: "", size: size,
                           dark: theme.colorScheme == .dark, file: "\(n + 1).png")
                }
            }
        }
    }
    selection.route = .home
    if env["SNAPSHOT_SHEETS"] == "0" { exit(0) }
    // The sheets in each theme's clothes, on its ground, as the window shows them (a sheet's own frame and the theme's palette)
    for theme in themes {
        let palette = StudioPalette.of(theme)
        @MainActor func sheet(_ view: some View, _ name: String, _ size: NSSize) {
            render(view.environment(model).environment(selection).environment(presentation).environment(motion).studioSheet(palette).background(palette.window),
                   name: "\(theme.rawValue)-\(name)", size: size, dark: theme.colorScheme == .dark)
        }
        if let game = model.games.first(where: { $0.id == selection.selectedID }) {
            let sections = (env["SNAPSHOT_DETAILS"]?.split(separator: ",").compactMap { DetailsSection(rawValue: String($0)) }).flatMap { $0.isEmpty ? nil : $0 }
                ?? [.overview, .engine]
            for section in sections {
                presentation.detailsSection = section
                sheet(GameDetailsSheet(game: game), section == .overview ? "details" : "details-\(section.rawValue)", NSSize(width: 880, height: 600))
            }
            presentation.detailsSection = .overview
            // The whole Compatibility section, taller than its sheet
            if env["SNAPSHOT_TRUST"] != nil {
                sheet(VStack(alignment: .leading, spacing: 18) { CompatibilityDetails(game: game) }.buttonStyle(StudioControlButtonStyle()).padding(24)
                    .frame(maxHeight: .infinity, alignment: .top), "compatibility", NSSize(width: 650, height: 1500))
            }
        }
        // Prepare for the Mac and for an iPhone, and the panels of the bar
        if let game = model.games.first(where: { $0.id == selection.selectedID }) {
            for target in [BuildTarget.mac, .device] {
                sheet(PrepareSheet(draft: PrepareDraft(game: game, target: target, presentation: presentation), game: game), "prepare-\(target.rawValue)", NSSize(width: 600, height: 600))
            }
        }
        sheet(DestinationPanel(), "destination", NSSize(width: 390, height: 330))
        sheet(ProfilePanel(), "profile", NSSize(width: 380, height: 760))
        // An engine's games: a gated variant with 12 games, and the generalist nxnative with its 685 (the search field, the lazy rows)
        for id in ["nx18", "nxnative"] {
            if let record = model.engines.record(id) { sheet(EngineGamesList(record: record), "engine-games-\(id)", NSSize(width: 440, height: 560)) }
        }
        sheet(ActivitySheet(), "activity", NSSize(width: 640, height: 560))
        sheet(SearchPalette(), "search", NSSize(width: 540, height: 460))
        sheet(StatisticsSheet(), "statistics", NSSize(width: 640, height: 600))
        sheet(CapturesSheet(), "captures", NSSize(width: 760, height: 560))
        // The guided install of AetherNX Companion, one picture per step: a status that is in place up to the step, and the step's own missing piece
        for step in CompanionStep.allCases where step != .done {
            sheet(CompanionInstallSheet(preview: companionFixture(step), previewStep: step), "companion-\(step.id)", NSSize(width: 640, height: 620))
        }
        sheet(CompanionInstallSheet(preview: companionFixture(.install), previewStep: .install, previewFailure: .appIds), "companion-failure", NSSize(width: 640, height: 620))
        sheet(CompanionInstallSheet(preview: companionFixture(.done), previewStep: .done), "companion-done", NSSize(width: 640, height: 620))
        // What's New as an update shows it: the 2.2.0 page, and the 2.1.0 one (SNAPSHOT_WHATSNEW=2.1.0 picks the older)
        sheet(WhatsNewSheet(releases: WhatsNewCatalog.releases(for: [ReleaseVersion(env["SNAPSHOT_WHATSNEW"] ?? "2.2.0") ?? ReleaseVersion("2.2.0")!])),
              "whatsnew", NSSize(width: 680, height: 960))   // tall: all the highlights
        for (name, page) in [("ambient", WhatsNewSheet.Page.setting(.ambientLight)), ("engines", .setting(.engineAutoUpdate)), ("notes", .notes)] {
            sheet(WhatsNewSheet(releases: WhatsNewCatalog.releases(for: [ReleaseVersion("2.2.0")!]), page: page), "whatsnew-\(name)", NSSize(width: 680, height: 660))
        }
        // The chooser of two saves that differ, on a synthetic AetherNX folder in the temporary folder (two fictional saves, one in each place)
        if let game = model.games.first(where: { $0.id == selection.selectedID }) ?? model.games.first {
            let titleID = "0100000000990000"
            let choiceRoot = FileManager.default.temporaryDirectory.appendingPathComponent("aethernx-choice-\(ProcessInfo.processInfo.processIdentifier)/AetherNX", isDirectory: true)
            let gameFolder = choiceRoot.appendingPathComponent("Starfall Tactics", isDirectory: true)
            try? FileManager.default.removeItem(at: choiceRoot.deletingLastPathComponent())
            for (folder, text) in [(gameFolder.appendingPathComponent(titleID), "fictional save A"), (choiceRoot.appendingPathComponent(titleID), "fictional save B")] {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? Data(text.utf8).write(to: folder.appendingPathComponent("save.dmsync"))
            }
            sheet(SaveChoiceSheet(game: game, titleID: titleID, gameFolder: gameFolder), "save-choice", NSSize(width: 640, height: 420))
            try? FileManager.default.removeItem(at: choiceRoot.deletingLastPathComponent())
        }
    }
}
