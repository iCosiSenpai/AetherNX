import AppKit
import Foundation
import ImageIO
import Security
@testable import AetherNXStudio

// Checks of AetherNX Studio's own logic, against its sources compiled as a library. test_studio.py makes the folders and archives and
// passes their folder; there is no window, network or game file here.

var failures = 0
func expect(_ ok: Bool, _ what: String) {
    print(ok ? "ok    \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}

let root = CommandLine.arguments[1]
let title = "0100000000990000"

// MARK: The Danger Zone's removal plan

// A game whose packages lie at the top of a library folder, beside the app of another game, an archive and an IPA
func names(_ plan: RemovalPlan, _ kind: RemovalPlan.Kind) -> [String] {
    (plan.item(kind)?.paths ?? []).map { URL(filePath: $0).lastPathComponent }.sorted()
}
let lib = "\(root)/dz/lib"
let gameJSON = """
{"id": "\(lib)", "kind": "packages", "title_id": "\(title)", "name": "Stray", "folder": "\(lib)",
 "base": {"name": "Stray [\(title)].nsp", "path": "\(lib)/Stray [\(title)].nsp", "size": 4},
 "archives": [{"name": "random.zip", "path": "\(lib)/random.zip", "size": 2}], "work_dir": "\(lib)/\(title)_build",
 "mac_apps": ["\(lib)/Game.app", "\(lib)/Other.app"], "ipas": ["\(lib)/some.ipa"],
 "save_dir": "\(root)/dz/save/\(title)", "log_file": "\(root)/dz/logs/\(title).log"}
"""
let game = try JSONDecoder.snakeCase.decode(Game.self, from: Data(gameJSON.utf8))

let nupJSON = """
{"id": "\(lib)", "kind": "dump", "title_id": "0400000012345001", "name": "Enhanced Game", "folder": "\(lib)",
 "container": {"name": "Game.nup", "path": "\(lib)/Game.nup", "size": 4}, "build_input_size": 100,
 "updates": [{"name": "Update 1", "path": "\(lib)/Game.nup", "version": 65536, "size": 100},
             {"name": "Update 2", "path": "\(lib)/Game.nup", "version": 131072, "size": 120}]}
"""
let nup = try JSONDecoder.snakeCase.decode(Game.self, from: Data(nupJSON.utf8))
expect(nup.isBuildable && !nup.requiresKeys && nup.isSwitch2, "a NUP can be built with no keys")
expect(nup.totalSize == 4 && nup.firstBuildSpace == 100 + 6 * 1_073_741_824, "a NUP counts its container once and checks space for its unpacked image")
expect(Set(nup.updates.map(\.id)).count == 2, "updates in the same container have distinct row identities")
expect(names(RemovalPlan.make(for: nup, libraryFolders: [lib]), .gameFiles) == ["Game.nup"], "the removal plan names the container once")

let shared = RemovalPlan.make(for: game, libraryFolders: [lib])
expect(names(shared, .gameFiles) == ["Stray [\(title)].nsp"], "a library folder as the game's folder: the game files are its packages, no archive \(names(shared, .gameFiles))")
expect(names(shared, .apps) == ["Game.app", "Game.app.key", "Game.app.key.partial", "Game.app.old"], "the app naming its title ID and its sidecars \(names(shared, .apps))")
expect(names(shared, .buildFolder) == [".aethernx-build", "\(title)-work"], "build folders and the external build record \(names(shared, .buildFolder))")
expect(names(shared, .saves) == [title], "the save folder \(names(shared, .saves))")
expect(names(shared, .logsAndSettings) == ["\(title).log", "\(title).prev.log"], "the log and the previous run's log \(names(shared, .logsAndSettings))")
expect(!shared.items.flatMap(\.paths).contains { $0.contains("Other.app") }, "another game's app is never in the plan")

let own = RemovalPlan.make(for: game, libraryFolders: [URL(filePath: lib).deletingLastPathComponent().path])
expect(names(own, .gameFiles) == ["Stray [\(title)].nsp", "random.zip"], "the game's own folder: the archive it came in goes too \(names(own, .gameFiles))")
expect(names(own, .apps) == ["Game.app", "Game.app.key", "Game.app.key.partial", "Game.app.old", "some.ipa"], "the game's own folder: its app and its IPA, still not the other app \(names(own, .apps))")

let viaLink = RemovalPlan.make(for: game, libraryFolders: ["\(root)/dz/link-to-lib"])
expect(names(viaLink, .gameFiles) == ["Stray [\(title)].nsp"], "a library folder named through a link is the same folder \(names(viaLink, .gameFiles))")

var cartridge = game
cartridge.base = try JSONDecoder.snakeCase.decode(PackageFile.self, from: Data("""
{"name":"Cart.XCI","path":"\(lib)/Cart.XCI","size":4}
""".utf8))
expect(names(RemovalPlan.make(for: cartridge, libraryFolders: [lib]), .gameFiles) == ["Cart (Initial Area).bin", "Cart.XCI"],
       "removing a cartridge takes its exact companion file")
cartridge.workDir = "/Volumes/Test/Builds/\(title)_build"
cartridge.workReachable = false
expect(RemovalPlan.needsConnectedBuildDisk(cartridge, kinds: [.gameFiles, .buildFolder]), "full removal waits for the recorded build disk")
expect(!RemovalPlan.needsConnectedBuildDisk(cartridge, kinds: [.saves]), "local save removal works with the build disk offline")

let parts = "\(root)/parts"
func volumes(_ name: String) -> [String] { RemovalPlan.archiveParts("\(parts)/\(name)").map { URL(filePath: $0).lastPathComponent } }
expect(volumes("Big.part1.rar").sorted() == ["Big.part1.rar", "Big.part10.rar", "Big.part2.rar"], "the volumes of a .partN.rar set, not another set's \(volumes("Big.part1.rar"))")
expect(volumes("Old.rar").sorted() == ["Old.r00", "Old.r01", "Old.rar"], "the volumes of an old-style .rar set \(volumes("Old.rar"))")
expect(volumes("Set.7z.001").sorted() == ["Set.7z.001", "Set.7z.002"], "the volumes of a split .7z \(volumes("Set.7z.001"))")
expect(volumes("Single.zip") == ["Single.zip"], "an archive of one volume \(volumes("Single.zip"))")

// MARK: Folders never removed whole

let home = FileManager.default.homeDirectoryForCurrentUser.path
for (path, safe) in [(home, false), ("\(home)/Downloads", false), ("\(home)/Documents", false), ("\(home)/Desktop", false), ("\(home)/Library", false),
                     ("/Users", false), ("/Volumes/Drive", false), ("/Applications", false), ("\(home)/Games/Zelda", true), (lib, true)] {
    expect(AppModel.isSafeToRemove(path) == safe, "isSafeToRemove(\(path)) is \(safe)")
}

// MARK: The build command

let split: [(String, [String]?)] = [
    ("", []), ("  --a   b ", ["--a", "b"]), ("--name 'two words'", ["--name", "two words"]),
    (#"--x "a \"q\" b""#, ["--x", #"a "q" b"#]), (#"a\ b"#, ["a b"]), ("'it''s'", ["its"]), (#"'a\b'"#, [#"a\b"#]),
    (#""a\nb""#, [#"a\nb"#]), ("''", [""]), (#"a\"#, [#"a\"#]), ("'open", nil), (#""open"#, nil),
]
for (text, words) in split {
    expect(AppModel.splitArguments(text) == words, "splitArguments(\(text)) is \(words.map { "\($0)" } ?? "nil")")
}

func build(_ target: BuildTarget, keys: String? = nil, keepExtracted: Bool = false, language: String? = nil, pipelineArchive: Bool = true,
           showFPS: Bool = false, identity: String? = nil, extra: String = "") -> [String]? {
    AppModel.buildArguments(folder: "/g", target: target, keys: keys, keepExtracted: keepExtracted, language: language, pipelineArchive: pipelineArchive,
                            showFPS: showFPS, macSigningIdentity: identity, extra: extra)
}
let base = ["build", "/g", "--target"]
expect(build(.iosSlim) == base + ["ios-slim", "--progress", "json", "--keep-extracted", "--no-show-fps"],
       "game files separate: the build keeps the extracted files it copies to the phone \(build(.iosSlim) ?? [])")
expect(build(.xcode)?.contains("--keep-extracted") == true, "an Xcode project keeps the extracted files it builds from")
expect(build(.ios, showFPS: true) == base + ["ios", "--progress", "json", "--no-keep-extracted", "--show-fps"], "iPhone: the frame rate overlay \(build(.ios, showFPS: true) ?? [])")
let mac = build(.mac, keys: "/k/prod.keys", language: "it", pipelineArchive: false, identity: "Developer ID Application: A B (X)", extra: "--foo 'a b' --bar")
expect(mac == base + ["mac", "--progress", "json", "-k", "/k/prod.keys", "--no-keep-extracted", "--language", "it", "--gpu", "none",
                      "--mac-sign", "Developer ID Application: A B (X)", "--foo", "a b", "--bar"], "Mac: every setting, and the extra options split as a shell would \(mac ?? [])")
expect(build(.mac, extra: "--foo 'open") == nil, "an extra option with a quote not closed gives no command")

// MARK: Install on a device

let onDevice = InstallOptions(device: "00008150-0000000000000001", team: "A1B2C3D4E5", place: "app")
func install(_ options: InstallOptions?, keys: String? = nil, keepExtracted: Bool = false, showFPS: Bool = false, extra: String = "") -> [String]? {
    AppModel.buildArguments(folder: "/g", target: .device, keys: keys, keepExtracted: keepExtracted, language: "it", pipelineArchive: true, showFPS: showFPS,
                            macSigningIdentity: "Developer ID Application: A B (X)", extra: extra, install: options)
}
let installBase = ["install", "/g", "--progress", "json", "--device", "00008150-0000000000000001", "--team", "A1B2C3D4E5", "--files"]
expect(install(onDevice, keys: "/k/prod.keys", extra: "--allow-damaged") == installBase + ["auto", "-k", "/k/prod.keys", "--language", "it", "--no-show-fps", "--allow-damaged"],
       "an install: the device, the team, the files where the device allows; no keep-extracted of its own and no Mac signing identity \(install(onDevice, keys: "/k/prod.keys", extra: "--allow-damaged") ?? [])")
var inApp = onDevice
inApp.files = "bundle"
expect(install(inApp)?.contains("bundle") == true, "the files in the app, when chosen")
var slim = onDevice
slim.files = "separate"; slim.launch = true; slim.iCloudContainer = "iCloud.com.example.saves"
expect(install(slim, showFPS: true) == installBase + ["separate", "--launch", "--icloud-container", "iCloud.com.example.saves", "--language", "it", "--show-fps"],
       "an install with the game files separate, opened afterwards, with an iCloud container \(install(slim, showFPS: true) ?? [])")
expect(install(nil) == nil, "an install without a device and a team gives no command")
expect(!(install(onDevice, keepExtracted: false) ?? []).contains("--no-keep-extracted"), "an install never drops the extracted files its Xcode project builds from")
expect(AppModel.signingEnvironment(keyPath: "", keyID: "K", issuer: "I").isEmpty, "no API key file: nothing about a key in the environment")
expect(AppModel.signingEnvironment(keyPath: "/k/AuthKey_K.p8", keyID: "", issuer: "I") == ["AETHERNX_ASC_KEY": "/k/AuthKey_K.p8", "AETHERNX_ASC_ISSUER": "I"],
       "an API key goes to the install in its environment, the key ID left to the file's name")

let listJSON = """
{"version": 1, "devices": [
 {"udid": "U1", "identifier": "I1", "name": "Phone", "model": "iPhone 17 Pro", "kind": "iPhone", "os": "27.2", "connection": "network", "paired": true, "developer_mode": true},
 {"udid": "U2", "identifier": "I2", "name": "Tablet", "model": "iPad Pro", "kind": "iPad", "os": "26.6", "connection": "none", "paired": true, "developer_mode": null}],
 "teams": [{"id": "A1B2C3D4E5", "name": "Jane Doe", "identity": "Apple Development: Jane Doe (Z9Y8X7W6V5)"}]}
"""
let list = try JSONDecoder.snakeCase.decode(DeviceList.self, from: Data(listJSON.utf8))
expect(list.devices.map(\.udid) == ["U1", "U2"] && list.devices[0].isReachable && !list.devices[1].isReachable && list.devices[1].developerMode == nil,
       "the device list of ./aethernx devices --json is read")
expect(list.devices[1].systemImage == "ipad" && list.devices[0].summary.contains("iPhone 17 Pro"), "a device's picture and summary \(list.devices[0].summary)")
expect(DeviceCenter.device(chosen: "", among: list.devices)?.udid == "U1", "no device chosen: the only one reachable")
expect(DeviceCenter.device(chosen: "U2", among: list.devices)?.udid == "U2", "the chosen device, reachable or not (the install then says it is not connected)")
expect(DeviceCenter.device(chosen: "GONE", among: list.devices) == nil, "a chosen device this Mac no longer lists is not replaced by another")
var two = list.devices
two[1].connection = "cable"
expect(DeviceCenter.device(chosen: "", among: two) == nil, "two reachable devices and none chosen: none")
expect(DeviceCenter.team(chosen: "", among: list.teams) == "A1B2C3D4E5", "no team chosen: the only one with a certificate")
expect(DeviceCenter.team(chosen: " z9y8x7w6v5 ", among: list.teams) == "Z9Y8X7W6V5", "a team ID typed in is taken as it is")
expect(DeviceCenter.team(chosen: "", among: list.teams + list.teams) == nil && DeviceCenter.team(chosen: "nonsense", among: []) == nil, "several teams or none, and no valid choice: none")

// An install AetherNX Companion asks for (CompanionLink.swift): the device the asking phone means, among those this Mac installs on
expect(CompanionHost.device(named: "phone", kind: "iPad", chosen: nil, among: two)?.udid == "U1", "a companion's request: the reachable device with the phone's name, whatever its case")
expect(CompanionHost.device(named: "iPhone", kind: "iPad", chosen: list.devices[0], among: two)?.udid == "U2",
       "the name iOS gives every app decides nothing: the only reachable device of the phone's kind")
var third = two[0]
third.udid = "U3"
third.name = "Other Phone"
expect(CompanionHost.device(named: "iPhone", kind: "iPhone", chosen: third, among: two + [third])?.udid == "U3", "two reachable devices of its kind: the one chosen in Settings")
expect(CompanionHost.device(named: "iPhone", kind: "iPhone", chosen: two[1], among: two + [third]) == nil,
       "two reachable devices of its kind and an iPad chosen in Settings: none, the iPad is not the device that asked")
expect(CompanionHost.device(named: nil, kind: nil, chosen: nil, among: two) == nil && CompanionHost.device(named: "Tablet", kind: "iPad", chosen: nil, among: list.devices) == nil,
       "nothing to go by, or a device that is not reachable, and none chosen: none")

let installedJSON = """
{"id": "/g", "kind": "packages", "title_id": "\(title)", "name": "Stray", "folder": "/g",
 "device_install": {"team": "A1B2C3D4E5", "bundle_id": "io.example.game", "device": "U1", "device_name": "Phone", "installed": "2026-11-12T10:30:00Z"}}
"""
let installed = try JSONDecoder.snakeCase.decode(Game.self, from: Data(installedJSON.utf8))
expect(installed.deviceInstall?.deviceName == "Phone" && installed.deviceInstall?.date != nil, "a scan's record of the last install on a device")
expect(game.deviceInstall == nil, "a game never installed has none")
expect(BuildTarget.menuOrder.contains(.device) && BuildTarget(rawValue: "device") == .device, "the install is one of the Build button's targets")

// MARK: Cloud saves

let cloudTesting = FileManager.default.temporaryDirectory.appendingPathComponent("aethernx-cloud-\(UUID().uuidString)")
do {
    let primary = cloudTesting.appendingPathComponent("iCloud"), standby = cloudTesting.appendingPathComponent("Google Drive")
    let legacy = primary.appendingPathComponent(title)
    try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: standby, withIntermediateDirectories: true)
    let packedSave = Data("synthetic save".utf8)
    try packedSave.write(to: legacy.appendingPathComponent("save.dmsync"))
    let paths = CloudFolders.destinations(primary: primary.path, fallback: standby.path, name: "Starfall: Tactics", titleID: title)
    guard let first = paths.primary, let second = paths.fallback else { throw CocoaError(.fileWriteUnknown) }
    expect(first.lastPathComponent == "Starfall- Tactics" && first.lastPathComponent == second.lastPathComponent,
           "both providers use the same readable name")
    expect(CloudFolders.owns(first, titleID: title) && CloudSaves.cloudFile(folder: first.path, titleID: title) == first.appendingPathComponent(title + "/save.dmsync").path,
           "the title marker lets the game sync into its title's folder inside its named folder")
    expect((try? Data(contentsOf: first.appendingPathComponent(title + "/save.dmsync"))) == packedSave && !FileManager.default.fileExists(atPath: legacy.path)
           && backupCopy(first, title, text: "synthetic save")
           && !FileManager.default.fileExists(atPath: first.appendingPathComponent("save.dmsync").path),
           "copying an ID folder keeps the packed save, checked, in the layout's title folder; the old copy goes to Backups, not deleted")
    let pathsWhenOffline = CloudFolders.destinations(primary: cloudTesting.appendingPathComponent("unavailable").path,
                                                      fallback: standby.path, name: "Renamed Title", titleID: title)
    expect(pathsWhenOffline.primary == nil && pathsWhenOffline.fallback?.path == second.path,
           "a missing provider is not created and a changed display name still finds the title")
    let conflictID = "0100000000000099"
    let conflict = try CloudFolders.game(in: standby, name: "Starfall: Tactics", titleID: conflictID)
    expect(conflict != second && CloudFolders.owns(conflict, titleID: conflictID), "distinct titles with the same name use distinct folders")
    try FileManager.default.removeItem(at: cloudTesting)
} catch {
    expect(false, "managed cloud folder checks: \(error)")
}

// MARK: The layout and the saves of the layouts before (CloudFolders.settle)

// <root>/AetherNX/<game name>/<title ID>/save.dmsync, and the places the layouts before kept a save: <root>/<title ID>/, a managed <game name>/
// holding save.dmsync directly, and a folder of Studio's that another device's older app still writes. Synthetic saves only.
func layoutFolder(_ name: String) -> URL {
    let url = URL(fileURLWithPath: "\(root)/cloud-layout/\(name)/AetherNX", isDirectory: true)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
func putFile(_ path: URL, _ text: String) throws {
    try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: path)
}
/// Whether a game folder's Backups holds an old save the migration moved there (`migrated <time> <ID>.dmsync`), with this text.
func backupCopy(_ game: URL, _ titleID: String, text: String) -> Bool {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: game.appendingPathComponent("Backups").path)) ?? []
    return names.contains { $0.hasPrefix("migrated ") && $0.hasSuffix(".dmsync") && $0.contains(titleID)
        && fileText(game.appendingPathComponent("Backups/" + $0)) == text }
}

func fileText(_ path: URL) -> String? { try? String(contentsOf: path, encoding: .utf8) }
func exists(_ path: URL) -> Bool { FileManager.default.fileExists(atPath: path.path) }
let layoutID = "0100000000AB0000"
do {
    // 1. A save in <root>/<ID>/ alone: moved into the game folder's title folder, and the old folder removed
    let root1 = layoutFolder("id-only")
    try putFile(root1.appendingPathComponent(layoutID + "/save.dmsync"), "A")
    let g1 = try CloudFolders.game(in: root1, name: "Quest", titleID: layoutID)
    expect(g1.lastPathComponent == "Quest" && fileText(g1.appendingPathComponent(layoutID + "/save.dmsync")) == "A"
           && !exists(root1.appendingPathComponent(layoutID)) && backupCopy(g1, layoutID, text: "A")
           && CloudFolders.owns(g1, titleID: layoutID),
           "an ID folder's save is copied to <game>/<ID>/save.dmsync, the old copy goes to Backups, the ID folder goes, and the game folder is marked")

    // 2. A managed folder's save held directly in the game folder, with its Mods: the save moves, the Mods stay
    let root2 = layoutFolder("managed")
    try putFile(root2.appendingPathComponent("Quest/.aethernx-title"), layoutID + "\n")
    try putFile(root2.appendingPathComponent("Quest/save.dmsync"), "B")
    try putFile(root2.appendingPathComponent("Quest/Mods/one/romfs/file"), "mod")
    let g2 = try CloudFolders.game(in: root2, name: "Quest", titleID: layoutID)
    expect(fileText(g2.appendingPathComponent(layoutID + "/save.dmsync")) == "B" && !exists(g2.appendingPathComponent("save.dmsync"))
           && fileText(g2.appendingPathComponent("Mods/one/romfs/file")) == "mod", "a managed folder's save moves into its title folder, its Mods stay")

    // 3. Both places hold a save: both stay, and the game uses its own folder
    let root3 = layoutFolder("both")
    try putFile(root3.appendingPathComponent(layoutID + "/save.dmsync"), "C")
    try putFile(root3.appendingPathComponent("Quest/" + layoutID + "/save.dmsync"), "D")
    try putFile(root3.appendingPathComponent("Quest/game.json"), "{\"titleId\": \"\(layoutID)\"}")
    let g3 = try CloudFolders.game(in: root3, name: "Quest", titleID: layoutID)
    let kept3 = CloudFolders.settleGameFolder(g3, titleID: layoutID)
    expect(fileText(root3.appendingPathComponent(layoutID + "/save.dmsync")) == "C" && fileText(g3.appendingPathComponent(layoutID + "/save.dmsync")) == "D"
           && kept3.kept.count == 1 && !kept3.changed, "two saves: neither is replaced or moved, both are kept, and the report names it")

    // 4. The save beside the ID folder, the game folder with its game.json and Mods: the save joins the title folder
    let root4 = layoutFolder("split")
    try putFile(root4.appendingPathComponent(layoutID + "/save.dmsync"), "E")
    try putFile(root4.appendingPathComponent("Quest/game.json"), "{\"titleId\": \"\(layoutID)\", \"name\": \"Quest\"}")
    try putFile(root4.appendingPathComponent("Quest/Mods/mods.json"), "{}")
    let g4 = try CloudFolders.game(in: root4, name: "Quest", titleID: layoutID)
    expect(fileText(g4.appendingPathComponent(layoutID + "/save.dmsync")) == "E" && !exists(root4.appendingPathComponent(layoutID)) && backupCopy(g4, layoutID, text: "E")
           && exists(g4.appendingPathComponent("Mods/mods.json")), "a save and a game folder of one game: the save is copied, the game folder keeps its Mods")

    // 5. An ID folder with a save and Mods, no game folder yet: the game folder is made and takes the Mods
    let root5 = layoutFolder("id-with-mods")
    try putFile(root5.appendingPathComponent(layoutID + "/save.dmsync"), "F")
    try putFile(root5.appendingPathComponent(layoutID + "/Mods/a/romfs/x"), "m")
    let g5 = try CloudFolders.game(in: root5, name: "Quest", titleID: layoutID)
    expect(fileText(g5.appendingPathComponent(layoutID + "/save.dmsync")) == "F" && fileText(g5.appendingPathComponent("Mods/a/romfs/x")) == "m"
           && !exists(root5.appendingPathComponent(layoutID)) && exists(g5.appendingPathComponent("Old copies/\(layoutID)/Mods/a/romfs/x")),
           "an ID folder's Mods are copied to the game folder with its save, the old ones go to Old copies")

    // 6. Interrupted after the title folder was made, and run again: the same result, and nothing moves the second time
    let root6 = layoutFolder("interrupted")
    try putFile(root6.appendingPathComponent(layoutID + "/save.dmsync"), "G")
    try putFile(root6.appendingPathComponent("Quest/.aethernx-title"), layoutID + "\n")
    try FileManager.default.createDirectory(at: root6.appendingPathComponent("Quest/" + layoutID), withIntermediateDirectories: true)
    _ = try CloudFolders.game(in: root6, name: "Quest", titleID: layoutID)
    let again6 = CloudFolders.settleGameFolder(root6.appendingPathComponent("Quest"), titleID: layoutID)
    expect(fileText(root6.appendingPathComponent("Quest/" + layoutID + "/save.dmsync")) == "G" && !exists(root6.appendingPathComponent(layoutID))
           && !again6.changed && !again6.needsAttention, "an interrupted copy finishes on the next run, and a run again moves nothing")

    // 7. The old app writes its managed save again after the move: it is kept where it is, and the newer copy is not picked by date
    let root7 = layoutFolder("late-write")
    let g7 = try CloudFolders.game(in: root7, name: "Quest", titleID: layoutID)
    try putFile(g7.appendingPathComponent(layoutID + "/save.dmsync"), "current")
    try putFile(g7.appendingPathComponent("save.dmsync"), "late")
    let late7 = CloudFolders.settleGameFolder(g7, titleID: layoutID)
    expect(fileText(g7.appendingPathComponent("save.dmsync")) == "late" && fileText(g7.appendingPathComponent(layoutID + "/save.dmsync")) == "current"
           && late7.kept.count == 1 && !late7.changed,
           "a save an older app writes to the old place later is found and kept, not moved over the new one")

    // 8. Not downloaded yet: an iCloud placeholder for the save is waiting, not absent. Nothing is moved, and nothing is made in its place
    let root8 = layoutFolder("placeholder")
    try putFile(root8.appendingPathComponent(layoutID + "/.save.dmsync.icloud"), "")
    let g8 = try CloudFolders.game(in: root8, name: "Quest", titleID: layoutID)
    let waiting8 = CloudFolders.settleGameFolder(g8, titleID: layoutID)
    expect(CloudFolders.isWaiting(root8.appendingPathComponent(layoutID + "/save.dmsync")) && !exists(g8.appendingPathComponent(layoutID + "/save.dmsync"))
           && waiting8.waiting.count == 1 && exists(root8.appendingPathComponent(layoutID + "/.save.dmsync.icloud")),
           "a save iCloud has not downloaded is waiting: the game folder is not given an empty save in its place")
    let root8b = layoutFolder("placeholder-target")
    try putFile(root8b.appendingPathComponent(layoutID + "/save.dmsync"), "real")
    try putFile(root8b.appendingPathComponent("Quest/" + layoutID + "/.save.dmsync.icloud"), "")
    let g8b = try CloudFolders.game(in: root8b, name: "Quest", titleID: layoutID)
    let kept8b = CloudFolders.settleGameFolder(g8b, titleID: layoutID)
    expect(fileText(root8b.appendingPathComponent(layoutID + "/save.dmsync")) == "real" && kept8b.kept.isEmpty && kept8b.waiting.count == 1 && !kept8b.changed,
           "a save in the old place stays when the new place's save is only a placeholder: it is waited for, and nothing is asked before it can be compared")

    // 9. Two games of one name: the second takes "<name> [<title ID>]", and the first's folder is not touched
    let root9 = layoutFolder("same-name")
    let other9 = "0100000000CD0000"
    try putFile(root9.appendingPathComponent("Quest/.aethernx-title"), other9 + "\n")
    try putFile(root9.appendingPathComponent("Quest/" + other9 + "/save.dmsync"), "other")
    try putFile(root9.appendingPathComponent(layoutID + "/save.dmsync"), "mine")
    let mine9 = try CloudFolders.game(in: root9, name: "Quest", titleID: layoutID)
    expect(mine9.lastPathComponent == "Quest [\(layoutID)]" && fileText(mine9.appendingPathComponent(layoutID + "/save.dmsync")) == "mine"
           && fileText(root9.appendingPathComponent("Quest/" + other9 + "/save.dmsync")) == "other", "a second game of one name gets its own folder, and the first keeps its save")

    // 10. Provider off: the root is not there, so nothing is made
    let root10 = layoutFolder("off")
    let missing10 = root10.deletingLastPathComponent().appendingPathComponent("not-mounted/AetherNX", isDirectory: true)
    expect((try? CloudFolders.game(in: missing10, name: "Quest", titleID: layoutID)) == nil && !exists(missing10),
           "a provider that is off is not replaced by a folder made in its place")

    // 11. A folder picked by hand, not named AetherNX: its layout is its own, never moved from or into
    let picked = layoutFolder("picked").deletingLastPathComponent().appendingPathComponent("Picked", isDirectory: true)
    try putFile(picked.appendingPathComponent(layoutID + "/save.dmsync"), "hand")
    let handGame = picked.appendingPathComponent("Quest", isDirectory: true)
    try FileManager.default.createDirectory(at: handGame, withIntermediateDirectories: true)
    let hand11 = CloudFolders.settleGameFolder(handGame, titleID: layoutID)
    expect(!hand11.changed && fileText(picked.appendingPathComponent(layoutID + "/save.dmsync")) == "hand", "a folder picked by hand keeps its save where it is")

    // 12. A title-ID folder is never taken for a game folder
    let root12 = layoutFolder("id-as-game")
    try putFile(root12.appendingPathComponent(layoutID + "/save.dmsync"), "own")
    let own12 = CloudFolders.settleGameFolder(root12.appendingPathComponent(layoutID), titleID: layoutID)
    expect(!own12.changed && fileText(root12.appendingPathComponent(layoutID + "/save.dmsync")) == "own", "a title's own folder is taken as it is")

    // 13. HorizonNative Saves, the folder before the layout: its save joins the game's title folder, given as an extra source
    let root13 = layoutFolder("horizon")
    let horizon13 = root13.deletingLastPathComponent().appendingPathComponent("HorizonNative Saves", isDirectory: true)
    try putFile(horizon13.appendingPathComponent(layoutID + "/save.dmsync"), "H")
    let g13 = try CloudFolders.game(in: root13, name: "Quest", titleID: layoutID)
    let h13 = CloudFolders.settleGameFolder(g13, titleID: layoutID, extra: [horizon13.appendingPathComponent(layoutID, isDirectory: true)])
    expect(fileText(g13.appendingPathComponent(layoutID + "/save.dmsync")) == "H" && fileText(horizon13.appendingPathComponent(layoutID + "/save.dmsync")) == "H"
           && h13.changed, "the save of iCloud Drive › HorizonNative Saves is copied into the game's layout; the AetherNX copy stays where it is")
    let extra13 = [horizon13.appendingPathComponent(layoutID, isDirectory: true)]
    try putFile(g13.appendingPathComponent(layoutID + "/save.dmsync"), "H, played on")   // the game saves in its own place from now on
    let later13 = CloudFolders.settleGameFolder(g13, titleID: layoutID, extra: extra13)
    expect(later13.kept.isEmpty && !later13.changed && CloudFolders.conflictPlaces(game: g13, titleID: layoutID, extra: extra13).isEmpty,
           "an AetherNX save copied once is not a conflict when the game has saved since")
    try putFile(horizon13.appendingPathComponent(layoutID + "/save.dmsync"), "H, from an old device")
    let changed13 = CloudFolders.settleGameFolder(g13, titleID: layoutID, extra: extra13)
    let places13 = CloudFolders.conflictPlaces(game: g13, titleID: layoutID, extra: extra13)
    expect(changed13.kept.count == 1 && places13.count == 2, "one that changed since is a choice, and the chooser has both saves")
    do { try CloudFolders.choose(g13.appendingPathComponent(layoutID + "/save.dmsync"), game: g13, titleID: layoutID, extra: extra13) } catch { expect(false, "choosing beside an AetherNX save failed: \(error)") }
    expect(fileText(horizon13.appendingPathComponent(layoutID + "/save.dmsync")) == "H, from an old device" && fileText(g13.appendingPathComponent(layoutID + "/save.dmsync")) == "H, played on"
           && CloudFolders.settleGameFolder(g13, titleID: layoutID, extra: extra13).kept.isEmpty
           && CloudFolders.conflictPlaces(game: g13, titleID: layoutID, extra: extra13).isEmpty,
           "the choice is remembered, and the AetherNX save stays where it is")

    // 13b. A copy an earlier run left half made is not a save, and the next run starts it over; another game's folder is left alone
    let root13b = layoutFolder("half")
    try putFile(root13b.appendingPathComponent(layoutID + "/save.dmsync"), "whole save")
    try putFile(root13b.appendingPathComponent("Quest/.aethernx-title"), layoutID + "\n")
    try putFile(root13b.appendingPathComponent("Quest/" + layoutID + "/.aethernx-copying-save.dmsync"), "whole")
    let half = CloudFolders.settleGameFolder(root13b.appendingPathComponent("Quest", isDirectory: true), titleID: layoutID)
    let left13b = (try? FileManager.default.contentsOfDirectory(atPath: root13b.appendingPathComponent("Quest/" + layoutID).path)) ?? []
    expect(half.changed && fileText(root13b.appendingPathComponent("Quest/" + layoutID + "/save.dmsync")) == "whole save" && left13b == ["save.dmsync"],
           "a copy cut short is made again, and nothing of it is left (\(left13b))")
    let root13c = layoutFolder("another")
    try putFile(root13c.appendingPathComponent("Quest/.aethernx-title"), "0100000000990099\n")
    try putFile(root13c.appendingPathComponent(layoutID + "/save.dmsync"), "mine")
    let another = CloudFolders.settleGameFolder(root13c.appendingPathComponent("Quest", isDirectory: true), titleID: layoutID)
    expect(!another.changed && fileText(root13c.appendingPathComponent("Quest/.aethernx-title")) == "0100000000990099\n"
           && fileText(root13c.appendingPathComponent(layoutID + "/save.dmsync")) == "mine", "a folder marked for another game gets neither this game's marker nor its save")

    // 14. The icon: set once, and detected from the Finder's flag (none is set here, so a test folder has none)
    let icon14 = layoutFolder("icon")
    expect(!CloudFolders.hasCustomIcon(icon14), "a folder with no icon of its own is given one")
    var flags14: [UInt8] = [UInt8](repeating: 0, count: 32); flags14[8] = 0x04
    expect(setxattr(icon14.path, "com.apple.FinderInfo", flags14, 32, 0, XATTR_NOFOLLOW) == 0 && CloudFolders.hasCustomIcon(icon14),
           "a folder whose Finder info has the custom-icon flag keeps its icon: not set again at each start")
    expect(removexattr(icon14.path, "com.apple.FinderInfo", XATTR_NOFOLLOW) == 0 && !CloudFolders.hasCustomIcon(icon14), "without the flag the icon is set once more")

    // 15. Google Drive: every account's My Drive, in its own language, and a mirror; a shared-drive folder alone is not a My Drive
    let gh = layoutFolder("google").deletingLastPathComponent().appendingPathComponent("home", isDirectory: true)
    let storage = gh.appendingPathComponent("Library/CloudStorage", isDirectory: true)
    try FileManager.default.createDirectory(at: storage.appendingPathComponent("GoogleDrive-one@example.com/Il mio Drive"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: storage.appendingPathComponent("GoogleDrive-one@example.com/Drive condivisi"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: storage.appendingPathComponent("GoogleDrive-two@example.com/My Drive"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: storage.appendingPathComponent("GoogleDrive-three@example.com/Shared drives"), withIntermediateDirectories: true)
    let volumes15 = gh.appendingPathComponent("Volumes", isDirectory: true)
    try FileManager.default.createDirectory(at: volumes15.appendingPathComponent("GoogleDrive/Mon Drive"), withIntermediateDirectories: true)
    let accounts = CloudSaves.googleAccounts(home: gh.path, volumes: volumes15.path)
    expect(accounts.count == 3 && accounts.contains { $0.account == "one@example.com" && $0.myDrive.hasSuffix("/Il mio Drive") }
           && accounts.contains { $0.account == "two@example.com" && $0.myDrive.hasSuffix("/My Drive") } && accounts.contains { $0.account == "GoogleDrive" && $0.myDrive.hasSuffix("/Mon Drive") },
           "each Google account's My Drive, localized, and a mirror, found; a shared-drive folder alone is not one")
    expect(CloudSaves.googleDrive(home: gh.path, volumes: volumes15.path) == nil, "several accounts: none is chosen for the person")
    // The home as the account folders spell it: a temporary folder is /var in one place and /private/var in the file system's listing
    let myDrive = accounts.first { $0.account == "one@example.com" }!.myDrive
    let accountHome = String(myDrive[..<myDrive.range(of: "/Library/CloudStorage/")!.lowerBound])
    let shownGoogle = CloudSaves.displayName(myDrive + "/AetherNX/Quest", home: accountHome)
    expect(shownGoogle == "Google Drive › Il mio Drive › AetherNX › Quest", "a Google folder as its app names it, with the localized My Drive (\(shownGoogle))")

    // 16. The container's game folder, and the cloud file of a game folder (its title folder, or its own)
    let home16 = "/Users/jane"
    let container16 = CloudSaves.automaticFolder(home: home16)
    expect(CloudSaves.libraryTarget(container16, gameName: "Quest", titleID: layoutID, home: home16) == container16 + "/Quest",
           "the iCloud container is a root too: a game takes its own folder in it")
    expect(CloudSaves.libraryTarget("/c/Saves", gameName: "Quest", titleID: layoutID, home: home16) == "/c/Saves", "a folder picked by hand takes the game's files as they are")
    expect(CloudSaves.cloudFile(folder: "/c/AetherNX/Quest", titleID: layoutID) == "/c/AetherNX/Quest/\(layoutID)/save.dmsync", "a game folder's save is in its title folder")
    expect(CloudSaves.cloudFile(folder: "/c/AetherNX/Quest/\(layoutID)", titleID: layoutID) == "/c/AetherNX/Quest/\(layoutID)/save.dmsync", "the title folder itself is taken as it is")
    expect(CloudFolders.isWaiting(URL(fileURLWithPath: "/nonexistent/save.dmsync")) == false, "a missing file is not waiting")
} catch {
    expect(false, "the cloud layout checks: \(error)")
}

let cloudHome = "/Users/jane"
let drive = "\(cloudHome)/Library/Mobile Documents/com~apple~CloudDocs"
expect(CloudSaves.displayName(CloudSaves.automaticFolder(home: cloudHome), home: cloudHome) == "iCloud Drive › AetherNX", "the iCloud container's folder by its name in iCloud Drive")
expect(CloudSaves.displayName("\(drive)/Games/My Saves", home: cloudHome) == "iCloud Drive › Games › My Saves", "an iCloud Drive folder as the Finder shows it")
do {   // the games' folders take AetherNX's name, and the one with the old saves in iCloud Drive stays the one `icloud` names
    let home = FileManager.default.temporaryDirectory.appending(path: "folders-\(UUID().uuidString)")
    let support = home.appending(path: "Library/Application Support"), fm = FileManager.default
    try! fm.createDirectory(at: support.appending(path: "HorizonNative/0100"), withIntermediateDirectories: true)
    try! Data("save".utf8).write(to: support.appending(path: "HorizonNative/0100/save"))
    AppFolders.adopt(home: home.path); AppFolders.adopt(home: home.path)
    expect((try? fm.destinationOfSymbolicLink(atPath: support.appending(path: "HorizonNative").path)) == "AetherNX"
           && fm.contents(atPath: support.appending(path: "AetherNX/0100/save").path) == Data("save".utf8)
           && fm.contents(atPath: support.appending(path: "HorizonNative/0100/save").path) == Data("save".utf8), "a folder of the old name takes the new one, and its old path still works")
    let old = CloudFolders.drive(home: home.path).appending(path: "HorizonNative Saves")
    let before = CloudSaves.driveFolder(home: home.path)
    try! fm.createDirectory(at: old, withIntermediateDirectories: true)
    expect(before.hasSuffix("/AetherNX Saves") && CloudSaves.driveFolder(home: home.path) == old.path, "DM_SAVE_SYNC=icloud keeps the old folder where there is one")
    try? fm.removeItem(at: home)
}
expect(CloudSaves.displayName(CloudSaves.driveFolder(home: cloudHome), home: cloudHome) == "iCloud Drive › AetherNX Saves", "the folder DM_SAVE_SYNC=icloud names")
expect(CloudSaves.displayName("\(cloudHome)/Saves", home: cloudHome) == "~/Saves" && CloudSaves.displayName("/Volumes/Drive/Saves", home: cloudHome) == "/Volumes/Drive/Saves",
       "another folder from the home folder, or whole")
expect(CloudSaves.cloudFile(folder: "/c/Saves", titleID: title) == "/c/Saves/\(title)/save.dmsync", "a game's file in a folder for every game")
expect(CloudSaves.cloudFile(folder: "/c/Saves/\(title.lowercased())", titleID: title) == "/c/Saves/\(title.lowercased())/save.dmsync", "a folder that is already the game's own")
let envText = "# comment\nDM_FPS_TARGET=30\nDM_SAVE_SYNC=/a\n  export DM_SAVE_SYNC = \"/b c\" \n#DM_SAVE_SYNC=/no\nDM_SAVE_SYNC_CHOICE=ask\n"
expect(CloudSaves.envValue("DM_SAVE_SYNC", in: envText) == "/a", "an env file's value: the name whole, a spaced or commented line is not one \(CloudSaves.envValue("DM_SAVE_SYNC", in: envText) ?? "nil")")
expect(CloudSaves.envValue("DM_SAVE_SYNC", in: "DM_SAVE_SYNC=/a\nexport DM_SAVE_SYNC='/b c'\n") == "/b c", "the last line wins, quotes and export taken off")
expect(CloudSaves.envValue("DM_SAVE_SYNC", in: "DM_FPS_TARGET=30\n") == nil, "a file without the variable")
let logText = "[dm] boot: cloud saves through /c (the picked folder)\n[dm] save sync: the cloud's save is newer: brought in\n[dm] frame 60\n[dm] save sync: sent (3 files, 1.2 MB)\n[dm] quit\n"
expect(CloudSaves.lastNote(inLog: logText) == CloudSaves.LogNote(text: "sent (3 files, 1.2 MB)", isError: false), "the last thing a session said about the sync")
expect(CloudSaves.lastNote(inLog: logText + "[dm] [RED] save sync: writing /c to the cloud failed: offline\n")?.isError == true, "a red line is an error")
expect(CloudSaves.lastNote(inLog: "[dm] frame 60\n") == nil, "a log that says nothing about it")
let sentTo = "sent: 8 files, to \(CloudSaves.automaticFolder(home: cloudHome))/\(title)/save.dmsync"
expect(CloudSaves.shortened(sentTo, folder: CloudSaves.automaticFolder(home: cloudHome), home: cloudHome) == "sent: 8 files, to iCloud Drive › AetherNX/\(title)/save.dmsync",
       "a log line names the cloud folder as the Finder does")
expect(CloudSaves.shortened("kept in \(cloudHome)/Library/x", folder: "/c", home: cloudHome) == "kept in ~/Library/x", "and the home folder as ~")

// The store: throwaway preferences domains named by a path in the fixtures folder, so their files go with it. A domain named like an app's
// leaves a file in ~/Library/Preferences even when emptied: cfprefsd keeps one, and writes it again if it is removed while the check runs.
let checkPreferences = "\(root)/preferences"
try? FileManager.default.createDirectory(atPath: checkPreferences, withIntermediateDirectories: true)
let cloudDomain = "\(checkPreferences)/studio-check.cloud"
let otherDomain = cloudDomain + ".other"
func forget(_ domain: String) {
    for key in [CloudSaves.folderKey, CloudSaves.inheritedKey] { CFPreferencesSetAppValue(key as CFString, nil, domain as CFString) }
    CFPreferencesAppSynchronize(domain as CFString)
}
expect(CloudSaves.setting(domain: cloudDomain) == .unset, "a game with no choice")
expect(CloudSaves.applyLibraryFolder("/c/Library", domains: [cloudDomain, otherDomain, cloudDomain]) == 2, "the library's folder reaches the games with no choice, each once")
expect(CloudSaves.setting(domain: cloudDomain) == .folder("/c/Library", inherited: true), "it is marked as the library's")
CloudSaves.choose("/c/Own", domain: otherDomain)
expect(CloudSaves.setting(domain: otherDomain) == .folder("/c/Own", inherited: false), "a game's own folder")
expect(CloudSaves.applyLibraryFolder("/c/Moved", domains: [cloudDomain, otherDomain]) == 1, "a new library folder moves only the games that follow it")
expect(CloudSaves.setting(domain: cloudDomain).folder == "/c/Moved" && CloudSaves.setting(domain: otherDomain).folder == "/c/Own", "the game's own choice stays")
CloudSaves.choose(nil, domain: otherDomain)
expect(CloudSaves.setting(domain: otherDomain) == .off, "off for one game")
expect(CloudSaves.applyLibraryFolder("/c/Moved", domains: [otherDomain]) == 0 && CloudSaves.setting(domain: otherDomain) == .off, "a game turned off stays off under a library folder")
expect(CloudSaves.applyLibraryFolder("", domains: [cloudDomain, otherDomain]) == 1 && CloudSaves.setting(domain: cloudDomain) == .unset, "the library turned off: the games that followed it have no folder")
CloudSaves.followLibrary("/c/Library", domain: otherDomain)
expect(CloudSaves.setting(domain: otherDomain) == .folder("/c/Library", inherited: true), "a game goes back to the library's setting")
forget(cloudDomain); forget(otherDomain)
expect(CloudSaves.setting(domain: otherDomain) == .unset, "the throwaway domains are gone")
expect(CloudSaves.domain(for: game) == "io.github.icosisenpai.horizonnative.\(title)", "a game's domain is its built app's bundle ID \(CloudSaves.domain(for: game) ?? "nil")")

// MARK: Commands the app waits for

let started = Date()
let slow = await CommandRunner.capture(executable: URL(filePath: "/bin/sleep"), arguments: ["30"], directory: nil, timeout: 0.5)
let waited = Date().timeIntervalSince(started)
expect(waited < 10 && slow.status != 0, "a command still running at its timeout is ended (\(Int(waited * 1000)) ms, status \(slow.status))")
let both = await CommandRunner.capture(executable: URL(filePath: "/bin/sh"), arguments: ["-c", "head -c 300000 /dev/zero | tr '\\0' e >&2; echo out; exit 3"], directory: nil)
expect(both.status == 3 && String(decoding: both.stdout, as: UTF8.self) == "out\n" && both.stderr.count == 300_000,
       "a full stderr does not block stdout, and both come back with the status (\(both.status), \(both.stderr.count) bytes of stderr)")
let missing = await CommandRunner.capture(executable: URL(filePath: "\(root)/no-such-command"), arguments: [], directory: nil)
expect(missing.status == -1 && !missing.stderr.isEmpty, "a command that cannot start says why (\(missing.stderr))")

// MARK: Updates

for (a, b, newer) in [("0.3.0", "0.2.9", true), ("0.2.10", "0.2.9", true), ("1.0", "1.0.0", false), ("0.2.0", "0.10.0", false), ("1.0.1", "1.0", true)] {
    expect(UpdateCenter.isVersion(a, newerThan: b) == newer, "\(a) is \(newer ? "" : "not ")newer than \(b)")
}

// Release archives: good-*.zip are unpacked, bad-*.zip refused before ditto sees them
let archives = "\(root)/archives"
for name in try FileManager.default.contentsOfDirectory(atPath: archives).sorted() where name.hasSuffix(".zip") {
    let data = try Data(contentsOf: URL(filePath: "\(archives)/\(name)"))
    let accepted = UpdateCenter.isSafeAppArchive(data)
    expect(accepted == name.hasPrefix("good-"), "\(name) is \(accepted ? "accepted" : "refused")")
}
let release = UpdateCenter.zipEntries(try Data(contentsOf: URL(filePath: "\(archives)/good-ditto.zip"))) ?? []
let modes = Dictionary(release.map { ($0.name, $0.mode) }, uniquingKeysWith: { first, _ in first })
expect(modes["AetherNX.app/"].map { $0 & 0o170000 == 0o040000 } == true, "ditto's archive: the app is a folder")
expect(modes["AetherNX.app/Contents/MacOS/AetherNX"] == 0o100755, "ditto's archive: the executable keeps its mode")
expect(release.contains { $0.name.hasPrefix("__MACOSX/") }, "ditto's archive: the metadata copy is listed (\(release.count) entries)")

// MARK: iCloud Drive › AetherNX, mods and cheats

let aether = CloudSaves.aetherFolder(home: cloudHome)
expect(CloudSaves.libraryTarget(aether, gameName: "Fire Emblem: Fortune's Weave", home: cloudHome) == aether + "/Fire Emblem- Fortune's Weave",
       "with AetherNX as the library's folder each game takes a folder named after it, without what a file name cannot hold")
expect(CloudSaves.libraryTarget("/c/Saves", gameName: "X", home: cloudHome) == "/c/Saves" && CloudSaves.libraryTarget("", gameName: "X", home: cloudHome) == "",
       "another library folder is every game's, and none is none")
expect(CloudSaves.folderName(for: " ../ ") == "-" || !CloudSaves.folderName(for: " ../ ").contains("/"), "a name never makes a path")
expect(GameExtras.isOwnFolder(aether + "/Game", titleID: title, home: cloudHome) && GameExtras.isOwnFolder("/c/\(title)", titleID: title, home: cloudHome)
       && !GameExtras.isOwnFolder("/c/Saves", titleID: title, home: cloudHome), "a game's own folder: AetherNX › its name, or one named by its title ID")
expect(CloudSaves.displayName(CloudSaves.automaticFolder(home: cloudHome) + "/\(title)/Mods", home: cloudHome) == "iCloud Drive › AetherNX › \(title) › Mods",
       "a folder inside the iCloud container, by its names in iCloud Drive")
let modsRoot = "\(root)/mods-check/Mods"
let fm = FileManager.default
for (name, sub) in [("B Music", "romfs/sound"), ("A Skin", "atmosphere/contents/\(title)/romfs/model"), ("C Code", "exefs"), ("D Both", "romfs/x")] {
    try? fm.createDirectory(atPath: "\(modsRoot)/\(name)/\(sub)", withIntermediateDirectories: true)
}
try? fm.createDirectory(atPath: "\(modsRoot)/D Both/exefs", withIntermediateDirectories: true)
let mods = GameExtras.mods(in: modsRoot, order: ["B Music"], titleID: title)
expect(mods.map(\.name) == ["B Music", "A Skin", "C Code", "D Both"], "the chosen order first, the new mods after it by name \(mods.map(\.name))")
expect(mods.first { $0.name == "A Skin" }?.romfs?.hasSuffix("atmosphere/contents/\(title)/romfs") == true, "Atmosphère's layout is a mod too")
expect(mods.first { $0.name == "C Code" }.map { $0.romfs == nil && $0.hasCode } == true && mods.first { $0.name == "D Both" }?.hasCode == true, "code mods are told apart")
let overlay = GameExtras.overlay(mods, off: ["A Skin"])
expect(overlay == ["\(modsRoot)/B Music/romfs", "\(modsRoot)/D Both/romfs"], "the overlay: the mods on that have a romfs, in order \(overlay)")

// MARK: Code mods

let buildID = "0123456789ABCDEF0123456789ABCDEF"
let codeRoot = "\(root)/code-check/Mods"
func patch(_ path: String, _ text: String = "PATCHEOF") {
    let file = "\(codeRoot)/\(path)"
    try? fm.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try? text.write(toFile: file, atomically: true, encoding: .utf8)
}
patch("1 Speed/exefs/\(buildID).ips")
patch("2 Tree/atmosphere/exefs_patches/Sixty/\(buildID).ips", "PATCH2EOF")
patch("3 Top/60fps.pchtxt", "@nsobid-\(buildID)\n")
patch("4 Module/exefs/main", "NSO0")
patch("5 Nameless/exefs/speed.ips")
patch("6 Empty/exefs/readme.txt")
patch("7 Both/romfs/x.bin")
patch("7 Both/exefs/subsdk3", "NSO0")
patch("8 Hidden/exefs/._\(buildID).ips")
patch("8 Hidden/exefs/\(buildID).ips", "PATCH8EOF")
let codes = Dictionary(uniqueKeysWithValues: GameExtras.mods(in: codeRoot, order: [], titleID: title).map { ($0.name, $0) })
expect(["1 Speed", "2 Tree", "3 Top", "8 Hidden"].allSatisfy { codes[$0]?.isUsable == true && codes[$0]?.romfs == nil }, "patches in exefs, in Atmosphère's tree and at the top are used")
expect(codes["8 Hidden"]?.patches?.hashes == [CodePatches.fnv64(Data("PATCH8EOF".utf8))], "a hidden copy is no patch")
expect(codes["4 Module"]?.patches?.problem == .replacesModules && codes["7 Both"]?.patches?.problem == .replacesModules, "a whole module is refused, as the build refuses it")
expect(codes["7 Both"]?.isUsable == true, "and the mod's file changes are still used")
expect(codes["5 Nameless"]?.patches?.problem == .unnamedPatch("speed.ips") && codes["6 Empty"]?.patches?.problem == .noPatches, "a patch with no build ID, a folder with none")
expect(CodePatches.fnv64(Data()) == "cbf29ce484222325" && CodePatches.fnv64(Data("a".utf8)) == "af63dc4c8601ec8c", "FNV-1a 64, as exefs_patch.py writes it")
let codeTaken = GameExtras.codeMods(GameExtras.mods(in: codeRoot, order: ["3 Top", "1 Speed"], titleID: title), off: ["2 Tree", "8 Hidden"])
expect(codeTaken.folders == ["\(codeRoot)/3 Top", "\(codeRoot)/1 Speed/exefs"], "a build takes the patches of the mods that are on, in their order \(codeTaken.folders)")
expect(AppModel.buildArguments(folder: "/g", target: .mac, keys: nil, keepExtracted: true, language: nil, pipelineArchive: true, showFPS: false, macSigningIdentity: nil, extra: "--x",
                               codePatches: ["/m/a", "/m/b c"])?.suffix(5) == ["--exefs-patches", "/m/a", "--exefs-patches", "/m/b c", "--x"], "each folder is an option of the build")
expect(AppModel.buildArguments(folder: "/g", target: .mac, keys: nil, keepExtracted: true, language: nil, pipelineArchive: true, showFPS: false, macSigningIdentity: nil, extra: "",
                               engine: "nxkit", codePatches: ["/m/a"])?.contains("--exefs-patches") == false, "another engine does not get an option it does not know")
let speed = codes["1 Speed"]!.patches!, speedHash = speed.hashes
expect(speed.standing(isOn: true, baked: [], offered: []) == .nextBuild && speed.standing(isOn: true, baked: speedHash, offered: speedHash) == .applied
       && speed.standing(isOn: true, baked: [], offered: speedHash) == .otherVersion && speed.standing(isOn: false, baked: speedHash, offered: speedHash) == .leavesAtNextBuild
       && speed.standing(isOn: false, baked: [], offered: speedHash) == .off, "where a mod's patches stand for the app")
let patchedApp = "\(root)/code-check/Game.app/Contents/Resources/patched"
try? fm.createDirectory(atPath: patchedApp, withIntermediateDirectories: true)
expect(CodePatches.baked(inApp: "\(root)/code-check/Game.app").isEmpty, "an app without patches")
try? "# main \(buildID): ExeFS code patches\n\(speedHash.first!)\tspeed.ips\t/x/speed.ips\n".write(toFile: patchedApp + "/main.exefs.tsv", atomically: true, encoding: .utf8)
expect(CodePatches.baked(inApp: "\(root)/code-check/Game.app") == speedHash, "what an app has, from the build's own table")

let modSources = URL(filePath: "\(root)/mod-sources"), modTarget = "\(root)/mod-target"
for name in ["Mod v1.1", "Mod v1.2"] { try? fm.createDirectory(at: modSources.appending(path: "\(name)/romfs"), withIntermediateDirectories: true) }
let looseIPS = modSources.appending(path: "\(buildID).ips")
try? Data("PATCHEOF".utf8).write(to: looseIPS)
try? Data("not a zip".utf8).write(to: modSources.appending(path: "Broken.zip"))
let notAdded = ModInstaller.install([modSources.appending(path: "Mod v1.1"), modSources.appending(path: "Mod v1.2"), looseIPS, modSources.appending(path: "Broken.zip")], into: modTarget)
expect(((try? fm.contentsOfDirectory(atPath: modTarget)) ?? []).sorted() == [buildID, "Mod v1.1", "Mod v1.2"], "a folder keeps its whole name, and a patch file becomes a mod \(notAdded)")
expect(GameExtras.mods(in: modTarget, order: [], titleID: title).first { $0.name == buildID }?.patches?.isUsable == true, "whose patch a build takes")
expect(notAdded.count == 1 && notAdded[0].contains("could not be read"), "a zip that cannot be read says so \(notAdded)")
let verdictStore = UserDefaults(suiteName: "aethernx.verdicts.check")!
verdictStore.set(Data(#"{"A":{"word":"works","note":"","date":1},"B":{"word":"a later word","note":"","date":1}}"#.utf8), forKey: PlayerVerdicts.key)
expect(await MainActor.run { PlayerVerdicts(defaults: verdictStore).all.keys.sorted() } == ["A"], "a verdict of a later version leaves out itself only")
verdictStore.removePersistentDomain(forName: "aethernx.verdicts.check")

// MARK: Build times

func took(_ game: String, _ seconds: Double, first: Bool = true, input: Int64 = 1_000, engine: String? = nil) -> BuildTime {
    BuildTime(game: game, target: "mac", engine: engine, first: first, input: input, seconds: seconds, date: .now)
}
func estimate(_ game: String, first: Bool = true, input: Int64 = 1_000, engine: String? = nil, _ times: [BuildTime]) -> BuildTimes.Estimate? {
    BuildTimes.estimate(game: game, target: .mac, engine: engine, first: first, input: input, from: times)
}
expect(estimate("A", []) == nil && estimate("A", [took("B", 60)]) == nil, "one other game says nothing")
expect(estimate("A", [took("A", 60), took("A", 90)]) == .lastTime(90), "the same build, the last time")
expect(estimate("A", first: false, [took("A", 600), took("B", 60, first: false), took("C", 60, first: false)]) == nil, "a first build does not stand for the next ones, nor other games' rebuilds")
expect(estimate("A", input: 2_000, [took("B", 60), took("C", 120), took("D", 600)]) == .fromOthers(240, count: 3), "the middle rate of the others, by size")
expect(estimate("A", engine: "nxkit", [took("B", 60), took("C", 120)]) == nil, "another engine's builds do not count")

// MARK: A compatibility report

let said = PlayerVerdict(word: .problems, note: "60 fps + a glitch & \(NSHomeDirectory())/x", date: .now, version: "1.2.1", engine: "horizonnative", commit: "0696af07aa", made: nil)
let form = PlayerVerdictText.report(said, game: game, mac: nil, engineName: "AetherNX", appVersion: "2.3.0")
let answers = Dictionary(uniqueKeysWithValues: (URLComponents(url: form, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
expect(form.host() == "github.com" && form.path() == "/iCosiSenpai/AetherNX/issues/new" && answers["template"] == "compatibility_report.yml", "the report opens the form \(form)")
expect(answers["result"] == "Works with problems" && answers["engine"] == "AetherNX (0696af07), AetherNX 2.3.0" && answers["device"] == nil, "with the answers in it \(answers)")
expect(answers["notes"]?.hasPrefix("60 fps + a glitch & ") == true && !form.absoluteString.contains("+") && !(answers["notes"] ?? NSHomeDirectory()).contains(NSHomeDirectory()),
       "the player's words as written, without the home folder")

try? fm.createDirectory(atPath: "\(root)/mods-check/Cheats", withIntermediateDirectories: true)
try? "[Infinite HP]\n04000000 00000000 00000063\n{Master}\n[Max Gold]\n".write(toFile: "\(root)/mods-check/Cheats/0123456789ABCDEF.txt", atomically: true, encoding: .utf8)
expect(GameExtras.cheatFiles(in: "\(root)/mods-check/Cheats", titleID: title).map(\.cheats) == [3], "a cheat file and how many cheats it has")

// The note of a game's folder, once in whatever language: its names come from Studio's own string tables, which test_studio.py copies beside the fixtures
func entries(_ folder: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted() }
if let tables = Bundle(path: "\(root)/strings") {
    let english = "Read me.txt"
    let noteNames = GameExtras.noteNames(in: tables)
    expect(noteNames.contains(english) && noteNames.count > 1, "the note's name in English and in Studio's other languages \(noteNames.sorted())")
    let fresh = "\(root)/note/\(title)"
    GameExtras.prepare(folder: fresh, game: game, strings: tables)
    expect(entries(fresh) == ["Cheats", "Mods", english], "a game's folder gets Mods, Cheats and the note \(entries(fresh))")
    GameExtras.prepare(folder: fresh, game: game, strings: tables)
    expect(entries(fresh) == ["Cheats", "Mods", english], "and nothing more the next time")
    for name in noteNames.subtracting([english]).sorted() {
        let other = "\(root)/note in another language/\(title)"
        try? fm.removeItem(atPath: other)
        try? fm.createDirectory(atPath: other, withIntermediateDirectories: true)
        try? "written in another language\n".write(toFile: "\(other)/\(name)", atomically: true, encoding: .utf8)
        GameExtras.prepare(folder: other, game: game, strings: tables)
        expect(entries(other) == ["Cheats", "Mods", name].sorted(), "a folder with the note Studio wrote in another language (\(name)) gets no second one \(entries(other))")
    }
} else {
    expect(false, "Studio's string tables beside the fixtures")
}

// A read-only run (studio/tools/snapshots.swift sets Library.isReadOnly before it makes the model): what a start and a scan write is left as it is
let quiet = "\(root)/read-only"
try? fm.createDirectory(atPath: quiet, withIntermediateDirectories: true)
let quietDomain = "\(checkPreferences)/studio-check.read-only"
let quietManifest = GameManifest.Item(folder: "\(quiet)/AetherNX/Stray", contents: .init(format: GameManifest.format, name: "Stray", titleId: title),
                                      iconSource: nil)
Library.isReadOnly = true
GameExtras.prepare(folder: "\(quiet)/\(title)", game: game)
CloudSaves.prepareRoot("\(quiet)/AetherNX")
let wroteWhileReadOnly = GameManifest.write(quietManifest)
expect(entries(quiet).isEmpty && !wroteWhileReadOnly, "a read-only run makes no folder, note or game.json \(entries(quiet))")
CloudSaves.routes(domain: quietDomain, primary: "/c/primary", fallback: "/c/fallback")
CloudSaves.choose("/c/Saves", domain: quietDomain)
CloudSaves.followLibrary("/c/Saves", domain: quietDomain)
GameExtras.set(["/c/mod/romfs"], for: GameExtras.foldersKey, domain: quietDomain)
expect(CloudSaves.setting(domain: quietDomain) == .unset && CloudSaves.savedRoots(domain: quietDomain).isEmpty
       && GameExtras.strings(GameExtras.foldersKey, domain: quietDomain).isEmpty, "and changes no setting of a game's app")
// Online play (NextendoAccount.swift): never on in a read-only run, even with the setting on. Its settings go into a throwaway domain of the
// scratch folder: a registered default would reach every UserDefaults of the process.
let onlineDefaults = UserDefaults(suiteName: "\(checkPreferences)/studio-check.online")!
onlineDefaults.set(true, forKey: Pref.onlinePlay)
onlineDefaults.set("nxc_check", forKey: Pref.nextendoClientID)
MainActor.assumeIsolated {
    let quietAccount = NextendoAccount(defaults: onlineDefaults)
    quietAccount.setOn(true)
    expect(!quietAccount.isOn && quietAccount.session == nil && quietAccount.availability(of: game) == nil && quietAccount.clientID == "nxc_check",
           "a read-only run never turns online play on, nor reads the Keychain")
}
Library.isReadOnly = false
GameExtras.prepare(folder: "\(quiet)/\(title)", game: game)
CloudSaves.prepareRoot("\(quiet)/AetherNX")
expect(GameManifest.write(quietManifest) && Set(entries(quiet)) == [title, "AetherNX"] && entries("\(quiet)/AetherNX/Stray") == [GameManifest.fileName],
       "the same calls write when it is off \(entries(quiet))")
let offDefaults = UserDefaults(suiteName: "\(checkPreferences)/studio-check.online-off")!
offDefaults.set(false, forKey: Pref.onlinePlay)
offDefaults.set("not a client ID", forKey: Pref.nextendoClientID)
MainActor.assumeIsolated {
    let offAccount = NextendoAccount(defaults: offDefaults)
    expect(!offAccount.isOn && offAccount.session == nil && offAccount.clientID == nil && offAccount.availability(of: game) == nil,
           "online play is off until it is turned on, and a malformed client ID is no client ID")
}

// Mods/mods.json: the order and the mods off for every device, written by Studio and the companion (docs/companion.md)
let modDomain = "\(checkPreferences)/studio-check.mods"
GameExtras.set(["A Skin"], for: GameExtras.ordersKey, domain: modDomain)
expect(GameExtras.modState(modsFolder: modsRoot, domain: modDomain) == .init(order: ["A Skin"], off: []), "without mods.json, the preference keys")
GameExtras.saveState(.init(order: ["D Both", "B Music"], off: ["B Music", "B Music"]), modsFolder: modsRoot, domain: modDomain)
expect(GameExtras.readState(modsFolder: modsRoot) == .init(order: ["D Both", "B Music"], off: ["B Music"]), "a change goes into mods.json")
expect(GameExtras.strings(GameExtras.offKey, domain: modDomain) == ["B Music"] && GameExtras.strings(GameExtras.ordersKey, domain: modDomain) == ["D Both", "B Music"],
       "and into the preference keys")
try? #"{"format": 1, "order": ["C Code"], "off": ["A Skin"], "from": "the companion"}"#.write(toFile: "\(modsRoot)/mods.json", atomically: true, encoding: .utf8)
expect(GameExtras.modState(modsFolder: modsRoot, domain: modDomain) == .init(order: ["C Code"], off: ["A Skin"]), "a mods.json the companion wrote wins over the keys")
expect(GameExtras.mods(in: modsRoot, order: ["C Code"], titleID: title).map(\.name) == ["C Code", "A Skin", "B Music", "D Both"], "mods.json is no mod")
try? #"{"format": 2, "order": []}"#.write(toFile: "\(modsRoot)/mods.json", atomically: true, encoding: .utf8)
expect(GameExtras.readState(modsFolder: modsRoot) == nil, "a later format is not read")
CFPreferencesSetAppValue(GameExtras.ordersKey as CFString, nil, modDomain as CFString)
CFPreferencesSetAppValue(GameExtras.offKey as CFString, nil, modDomain as CFString)
CFPreferencesAppSynchronize(modDomain as CFString)

// game.json: what the companion lists a game by (docs/companion.md)
let fireFolder = aether + "/Fire Emblem- Fortune's Weave"
expect(GameManifest.folder(macSetting: nil, libraryFolder: aether, gameName: "Fire Emblem: Fortune's Weave", home: cloudHome) == fireFolder,
       "a game with no Mac app takes the library's game folder")
expect(GameManifest.folder(macSetting: .folder(fireFolder, inherited: false), libraryFolder: "", gameName: "X", home: cloudHome) == fireFolder,
       "a Mac app's own game folder of AetherNX")
expect(GameManifest.folder(macSetting: .folder("\(drive)/AetherNX Saves", inherited: true), libraryFolder: aether, gameName: "X", home: cloudHome) == nil
       && GameManifest.folder(macSetting: .off, libraryFolder: aether, gameName: "X", home: cloudHome) == nil
       && GameManifest.folder(macSetting: nil, libraryFolder: "\(drive)/AetherNX Saves", gameName: "X", home: cloudHome) == nil
       && GameManifest.folder(macSetting: .folder(aether, inherited: false), libraryFolder: "", gameName: "X", home: cloudHome) == nil,
       "no game.json outside a game folder of iCloud Drive › AetherNX, nor in the AetherNX folder itself")
let manifestFolder = "\(root)/manifest-check/AetherNX/Starfall Tactics"
let iconSource = "\(root)/manifest-check/icon-source.png"
try? fm.createDirectory(atPath: "\(root)/manifest-check", withIntermediateDirectories: true)
try? Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]).write(to: URL(filePath: iconSource))
let manifestItem = GameManifest.Item(folder: manifestFolder, contents: .init(format: 1, name: "Starfall Tactics", titleId: title, version: "1.2.0", icon: nil,
                                                                            bundleId: "io.github.icosisenpai.horizonnative.\(title.lowercased())"), iconSource: iconSource)
expect(GameManifest.write(manifestItem), "the first write makes the folder, game.json and the icon")
let written = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(filePath: "\(manifestFolder)/game.json")))) as? [String: Any]
expect(written?["name"] as? String == "Starfall Tactics" && written?["titleId"] as? String == title && written?["version"] as? String == "1.2.0"
       && written?["icon"] as? String == "icon.png" && written?["format"] as? Int == 1 && fm.fileExists(atPath: "\(manifestFolder)/icon.png"),
       "game.json names the game, its title ID, version and the icon beside it")
expect(!GameManifest.write(manifestItem), "the same game writes nothing again")
var noIcon = manifestItem
noIcon.iconSource = nil
expect(GameManifest.write(noIcon) && ((try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(filePath: "\(manifestFolder)/game.json")))) as? [String: Any])?["icon"] == nil,
       "without a picture, no icon key")
expect(String(decoding: GameManifest.encode(manifestItem.contents), as: UTF8.self).contains("\"bundleId\" : \"io.github.icosisenpai.horizonnative."),
       "sorted keys, slashes as they are")

// MARK: What a build stage does, and what an engine update means

expect(StageGuide.entry(for: "extract base") != nil && StageGuide.entry(for: "iOS shaders") != nil && StageGuide.entry(for: "Pipeline archive") != nil
       && StageGuide.entry(for: "sign for the device") != nil && StageGuide.entry(for: "copy the game files") != nil, "the build's and the install's stages are explained")
expect(StageGuide.entry(for: "something new") == nil && StageGuide.title(for: "something new") == "something new", "a stage it does not know shows by its own name")
expect(UpdateCenter.impact(of: ["studio/Sources/App.swift"]) == (false, false, true), "a change of the app's sources only")
expect(UpdateCenter.impact(of: ["dm/host/hle_fs.c", "dm/gfx/nvn/dmsh_chain.h"]) == (true, true, false), "an engine change and a new shader chain")
expect(UpdateCenter.impact(of: ["docs/playing.md"]) == (false, false, false), "documentation only")

// MARK: Builds and Mac apps on another disk (Settings → Library, aethernx move-build)

expect(Storage.volume(of: "\(root)/x").isThisMac && Storage.volume(of: "/Users/someone/Games/x_build").isConnected, "a folder of this Mac's own disk")
let gone = Storage.volume(of: "/Volumes/AetherNX check drive that is not there/Builds/x_build")
expect(!gone.isThisMac && !gone.isConnected && gone.name == "AetherNX check drive that is not there", "a drive that is not connected, by its name")
expect(StageGuide.entry(for: "copy the build to /Volumes/NAS/AetherNX/Game") != nil && StageGuide.entry(for: "check the copy") != nil
       && StageGuide.entry(for: "remove the original") != nil, "move-build's stages are explained")
let elsewhereJSON = """
{"id": "\(lib)", "kind": "packages", "title_id": "\(title)", "name": "Stray", "folder": "\(lib)", "work_dir": "/Volumes/NAS/AetherNX/Stray/\(title)_build",
 "work_reachable": false, "work_moves_to": null}
"""
let elsewhere = try JSONDecoder.snakeCase.decode(Game.self, from: Data(elsewhereJSON.utf8))
expect(!elsewhere.workReachable && elsewhere.workMovesTo == nil, "a build on a disk that is not connected, as the scan tells it")
expect(game.workReachable && game.workMovesTo == nil, "an older scan without the fields: the build is reachable and stays where it is")

// MARK: Save backups (Back Up Now, Restore)

let saves = "\(root)/sb/\(title)"
func put(_ path: String, _ text: String) { try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true); try? text.write(toFile: path, atomically: true, encoding: .utf8) }
func read(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }
try? fm.createDirectory(atPath: "\(saves)/save", withIntermediateDirectories: true)
expect(!SaveBackups.hasSave(saveDir: saves) && (try? SaveBackups.backUp(saveDir: saves)) == nil, "an empty save folder is no save: nothing to back up")
put("\(saves)/save/slot.bin", "v2"); put("\(saves)/save_device/device.bin", "d2")
let made = try SaveBackups.backUp(saveDir: saves, now: Date(timeIntervalSince1970: 1_900_000_000))
expect(read("\(made)/save/slot.bin") == "v2" && read("\(made)/save_device/device.bin") == "d2" && read("\(saves)/save/slot.bin") == "v2", "Back Up Now copies both save folders and leaves the save")
put("\(saves)/save-backups/2026-01-01 10.00.00 local/save/slot.bin", "v0")   // one of the engine's, from a sync
put("\(saves)/save-backups/notes/readme.txt", "mine")   // a folder of the player's: not a backup
let listed = SaveBackups.list(saveDir: saves)
expect(listed.map(\.kind) == [.manual, .local], "the backups newest first, by kind, and nothing else \(listed.map(\.name))")
try? fm.createDirectory(atPath: "\(saves)/save.pull", withIntermediateDirectories: true)
expect((try? SaveBackups.restore(listed[1], saveDir: saves)) == nil && read("\(saves)/save/slot.bin") == "v2", "no restore while a cut-off sync waits for the next start")
try? fm.removeItem(atPath: "\(saves)/save.pull")
let now = Date()
let kept = try SaveBackups.restore(listed[1], saveDir: saves, now: now)
expect(read("\(saves)/save/slot.bin") == "v0" && !fm.fileExists(atPath: "\(saves)/save_device"), "the backup is the save now, both folders as the backup had them")
expect(kept.map { read("\($0)/save/slot.bin") == "v2" && read("\($0)/save_device/device.bin") == "d2" } == true, "the save it replaced is in the backups")
let date = (try? fm.attributesOfItem(atPath: "\(saves)/save/slot.bin"))?[.modificationDate] as? Date
expect(date.map { abs($0.timeIntervalSince(now)) < 2 } == true, "the restored save is dated now, so the cloud sync takes it for the newer")
expect(SaveBackups.list(saveDir: saves).map(\.kind).contains(.beforeRestore), "the set-aside save is listed")

// MARK: The second check of a downloaded AetherNX (Engine.downloadCheck)

// A small repository stands for AetherNX's: each case clones it as Download does, into a hidden folder, changes what the case is about and runs the
// check. Only a whole, unchanged download with what the AetherNX folder needs is moved into place; the others stay where they are, for the app to remove
@discardableResult
func run(_ directory: String, _ arguments: [String]) -> Int32 {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = arguments
    process.currentDirectoryURL = URL(filePath: directory)
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return -1 }
    process.waitUntilExit()
    return process.terminationStatus
}
let downloads = "\(root)/download"
func repository(_ name: String, files: [String: String]) -> String {
    let folder = "\(downloads)/\(name)"
    for (path, text) in files { put("\(folder)/\(path)", text) }
    if files["aethernx"] != nil { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: "\(folder)/aethernx") }
    run(folder, ["git", "init", "-q"])
    run(folder, ["git", "add", "-A"])
    run(folder, ["git", "-c", "user.name=check", "-c", "user.email=check@example.invalid", "commit", "-q", "-m", "files"])
    return folder
}
let whole = repository("source", files: ["aethernx": "#!/bin/sh\n", "scripts/build_ipa_from_nsp.py": "\n", "VERSION": "1.2.0\n", "README.md": "AetherNX\n"])
let incomplete = repository("incomplete", files: ["VERSION": "1.2.0\n", "README.md": "not AetherNX\n"])
func download(_ name: String, from source: String = whole, change: (String, String) -> Void = { _, _ in }) -> (passed: Bool, moved: Bool, partial: String, destination: String) {
    let partial = "\(downloads)/\(Engine.downloadPrefix)\(name)", destination = "\(downloads)/AetherNX-\(name)"
    run(downloads, ["git", "clone", "-q", "--depth", "1", "file://\(source)", partial])
    change(partial, destination)
    let status = run(partial, ["/bin/zsh", "-c", Engine.downloadCheck(URL(filePath: partial), into: URL(filePath: destination))])
    return (status == 0, Engine.isEngine(URL(filePath: destination)), partial, destination)
}
func pack(_ partial: String) -> String? {
    ((try? fm.contentsOfDirectory(atPath: "\(partial)/.git/objects/pack")) ?? []).first { $0.hasSuffix(".pack") }.map { "\(partial)/.git/objects/pack/\($0)" }
}
let good = download("good")
expect(good.passed && good.moved && !fm.fileExists(atPath: good.partial), "a whole download passes its check and is moved into place")
let damaged = download("damaged") { partial, _ in
    guard let file = pack(partial), var bytes = fm.contents(atPath: file) else { return }
    bytes[bytes.count / 2] ^= 0xFF
    try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
    fm.createFile(atPath: file, contents: bytes)
}
expect(!damaged.passed && !damaged.moved && fm.fileExists(atPath: damaged.partial), "a damaged pack fails git fsck and is not moved")
let objectsGone = download("missing") { partial, _ in
    for name in (try? fm.contentsOfDirectory(atPath: "\(partial)/.git/objects/pack")) ?? [] { try? fm.removeItem(atPath: "\(partial)/.git/objects/pack/\(name)") }
}
expect(!objectsGone.passed && !objectsGone.moved, "a download with objects missing is not moved")
let changed = download("changed") { partial, _ in put("\(partial)/README.md", "changed\n") }
expect(!changed.passed && !changed.moved, "a download whose files differ from what was downloaded is not moved")
let notAetherNX = download("incomplete", from: incomplete)
expect(!notAetherNX.passed && !fm.fileExists(atPath: notAetherNX.destination), "a download without the aethernx command is not moved")
let taken = download("taken") { _, destination in put("\(destination)/mine.txt", "mine\n") }
expect(!taken.passed && read("\(taken.destination)/mine.txt") == "mine\n" && fm.fileExists(atPath: taken.partial),
       "a folder that appeared in its place during the download is left as it is, and nothing is moved")

// MARK: The new GUI's state (Cinema and Gallery)

func scanGame(_ json: String) -> Game { try! JSONDecoder.snakeCase.decode(Game.self, from: Data(json.utf8)) }
let s1 = scanGame(#"{"id": "/l/a", "kind": "packages", "title_id": "0100000000010000", "name": "Alpha", "folder": "/l/a", "mac_apps": ["/l/a/Alpha.app"], "ipas": ["/l/a/alpha.ipa"]}"#)
let s1bare = scanGame(#"{"id": "/l/b", "kind": "dump", "title_id": "0100000000020000", "name": "beta", "folder": "/l/b"}"#)
let s2 = scanGame(#"{"id": "/l/c", "kind": "dump", "title_id": "0400000000030000", "name": "Gamma", "folder": "/l/c", "mac_apps": ["/l/c/Gamma.app"]}"#)
let archive = scanGame(#"{"id": "/l/d.zip", "kind": "archives", "name": "Delta", "folder": "/l"}"#)
let ready = ActionContext()
expect(GameAction.derive(for: s1, at: .mac, context: ready) == .play, "a game with its Mac app plays on the Mac")
expect(GameAction.derive(for: s1, at: .iPhone, context: ready) == .exportIPA(path: "/l/a/alpha.ipa"), "a game with its IPA exports it for iPhone")
expect(GameAction.derive(for: s1bare, at: .mac, context: ready) == .prepare(.mac), "a game without a Mac app is prepared for the Mac")
expect(GameAction.derive(for: s1bare, at: .iPad, context: ready) == .prepare(.ios), "a game without an IPA is prepared for iPad as an IPA")
expect(GameAction.derive(for: s2, at: .iPhone, context: ready) == .unavailable(.switch2MobileUnsupported), "a Switch 2 game is not offered on iPhone, with its reason")
expect(GameAction.derive(for: s2, at: .mac, context: ready) == .play, "a Switch 2 game plays on the Mac")
expect(GameAction.derive(for: archive, at: .mac, context: ready) == .resolve(.archive), "an archive is unpacked first")
expect(GameAction.derive(for: s1bare, at: .mac, context: ActionContext(engineReady: false)) == .resolve(.engineMissing), "no engine: resolve, not prepare")
expect(GameAction.derive(for: s1bare, at: .mac, context: ActionContext(runningTarget: .mac)) == .showProgress(queued: false), "a running Mac build shows its progress on the Mac")
expect(GameAction.derive(for: s1bare, at: .iPhone, context: ActionContext(runningTarget: .mac)) == .prepare(.ios), "a Mac build is not the iPhone's progress")
expect(GameAction.derive(for: s1bare, at: .iPhone, context: ActionContext(queuedTargets: [.device])) == .showProgress(queued: true), "a queued install is the iPhone's progress")
expect(GameAction.derive(for: s1, at: .mac, context: ActionContext(isPlaying: true)) == .playing, "a running game says so")
var keyed = s1bare; keyed.kind = .packages
expect(GameAction.derive(for: keyed, at: .mac, context: ActionContext(keysUsable: false)) == .resolve(.keysMissing), "packages without keys: resolve the keys")
var offline = s1bare; offline.workReachable = false; offline.workDir = "/Volumes/NoSuchDisk/b/0100000000020000_build"
expect(GameAction.derive(for: offline, at: .mac, context: ready) == .resolve(.diskOffline(name: "NoSuchDisk")), "a build on a missing disk names the disk")
expect(!GameAction.unavailable(.switch2MobileUnsupported).isActionable && GameAction.play.isActionable, "only an unavailable action is not a button")

let library = [s1, s1bare, s2, archive]
let played: [String: Date] = ["/l/c": Date(timeIntervalSince1970: 200), "/l/b": Date(timeIntervalSince1970: 100)]
expect(StudioSelection.resolve(selected: "/l/a", in: library) { played[$0.id] } == "/l/a", "a saved selection that is still there is kept")
expect(StudioSelection.resolve(selected: "/gone", in: library) { played[$0.id] } == "/l/c", "a selection that went away falls back to the game played last")
expect(StudioSelection.resolve(selected: nil, in: library) { _ in nil } == "/l/a", "without play history, the first title (Alpha, beta, Delta, Gamma)")
expect(StudioSelection.resolve(selected: nil, in: []) { _ in nil } == nil, "an empty library selects nothing")
let twins = [scanGame(#"{"id": "/z/2", "kind": "dump", "name": "Same", "folder": "/z/2"}"#), scanGame(#"{"id": "/z/1", "kind": "dump", "name": "Same", "folder": "/z/1"}"#)]
expect(twins.sorted(by: StudioSelection.titleOrder).map(\.id) == ["/z/1", "/z/2"], "two games with one name are ordered by their ID, always the same way")
expect(LibraryQuery.recent(library, limit: 3) { played[$0.id] }.map(\.id) == ["/l/c", "/l/b", "/l/a"], "the recent row: played games newest first, then by title, up to the limit")
let all = LibraryQuery.gallery(library, options: GalleryOptions(), query: "", favorites: [], destination: .mac, action: { GameAction.derive(for: $0, at: .mac, context: ready) }) { played[$0.id] }
expect(all.map(\.name) == ["Alpha", "beta", "Delta", "Gamma"], "the gallery by title, case ignored \(all.map(\.name))")
var onlyS2 = GalleryOptions(); onlyS2.generation = .switch2
expect(LibraryQuery.gallery(library, options: onlyS2, query: "", favorites: [], destination: .mac, action: { GameAction.derive(for: $0, at: .mac, context: ready) }) { _ in nil }.map(\.name) == ["Gamma"], "the Switch 2 filter")
var runs = GalleryOptions(); runs.compatibleOnly = true
expect(!LibraryQuery.gallery(library, options: runs, query: "", favorites: [], destination: .iPhone, action: { GameAction.derive(for: $0, at: .iPhone, context: ready) }) { _ in nil }.contains { $0.isSwitch2 },
       "\"runs on iPhone\" leaves the Switch 2 games out")
var attention = GalleryOptions(); attention.status = .attention
expect(LibraryQuery.gallery(library, options: attention, query: "", favorites: [], destination: .mac, action: { GameAction.derive(for: $0, at: .mac, context: ready) }) { _ in nil }.map(\.name) == ["Delta"], "the needs-attention filter")
expect(LibraryQuery.gallery(library, options: GalleryOptions(), query: "0400", favorites: [], destination: .mac, action: { _ in .play }) { _ in nil }.map(\.name) == ["Gamma"], "search by title ID")
var favs = GalleryOptions(); favs.favoritesOnly = true
expect(LibraryQuery.gallery(library, options: favs, query: "", favorites: ["/l/b"], destination: .mac, action: { _ in .play }) { _ in nil }.map(\.name) == ["beta"], "the favorites filter")
expect(LibraryQuery.move(from: 0, count: 7, columns: 3, direction: .left) == 0 && LibraryQuery.move(from: 6, count: 7, columns: 3, direction: .right) == 6, "arrows stop at the ends")
expect(LibraryQuery.move(from: 4, count: 7, columns: 3, direction: .down) == 6, "down from the middle row lands on the short last row")
expect(LibraryQuery.move(from: 6, count: 7, columns: 3, direction: .up) == 3 && LibraryQuery.move(from: 1, count: 7, columns: 3, direction: .up) == 1, "up by a row, and not past the top")
expect(LibraryQuery.move(from: 5, count: 7, columns: 3, direction: .down) == 6, "down from a row's end to a shorter row lands on its last game")

let someHome = "/Users/someone"
expect(Redaction.redact("/Users/someone/Games/x.nsp", home: someHome) == "~/Games/x.nsp", "the home folder is shown as ~")
expect(!Redaction.redact("header_key = 0123456789abcdef0123456789abcdef", home: someHome).contains("0123456789abcdef"), "a key line is never shown")
expect(ArtworkPlaceholder.initials("The Legend of Zelda: Echoes") == "TL" && ArtworkPlaceholder.initials("") == "?", "a game without a picture shows its initials")
expect(ArtworkPlaceholder.hue(for: "0100000000010000") == ArtworkPlaceholder.hue(for: "0100000000010000"), "its colour is the same at every launch")

// MARK: Which engine builds and plays a game

func engineRecord(_ id: String, _ status: String) -> EngineRecord {
    try! JSONDecoder.snakeCase.decode(EngineRecord.self, from: Data(#"{"id": "\#(id)", "name": "\#(id)", "role": "r", "verdict": "a", "status": "\#(status)", "build": ["build"]}"#.utf8))
}
let builtIn = engineRecord("horizonnative", "built-in"), nxkit = engineRecord("nxkit", "installed")
let capable = scanGame(#"""
{"id": "/e/a", "kind": "packages", "title_id": "0100000000E10000", "name": "Echo", "folder": "/e/a", "mac_apps": ["/e/a/Echo.app", "/e/a/Echo (nxkit).app"],
 "capabilities": {"generation": 1, "engines": {"horizonnative": {"mac": true, "ios": true}, "nxkit": {"mac": true, "ios": false, "apps": ["/e/a/Echo (nxkit).app"]}}}}
"""#)
expect(EngineResolver.resolve(capable, at: .mac, chosen: nil, usable: [builtIn, nxkit]) == .init(engine: "horizonnative", reason: EngineResolver.resolve(capable, at: .mac, chosen: nil, usable: [builtIn, nxkit]).reason, app: "/e/a/Echo.app"),
       "automatic: the built-in engine and its own app, not the other engine's")
expect(EngineResolver.resolve(capable, at: .mac, chosen: "nxkit", usable: [builtIn, nxkit]).app == "/e/a/Echo (nxkit).app", "a chosen engine plays its own app")
expect(EngineResolver.resolve(capable, at: .iPhone, chosen: "nxkit", usable: [builtIn, nxkit]).engine == nil, "an engine without iPhone apps is not used for iPhone, and says why")
let onlyOther = scanGame(#"""
{"id": "/e/b", "kind": "dump", "title_id": "0100000000E20000", "name": "Fable", "folder": "/e/b", "mac_apps": ["/e/b/Fable (nxkit).app"],
 "capabilities": {"generation": 1, "engines": {"horizonnative": {"mac": true, "ios": true}, "nxkit": {"mac": true, "ios": false, "apps": ["/e/b/Fable (nxkit).app"]}}}}
"""#)
expect(EngineResolver.resolve(onlyOther, at: .mac, chosen: nil, usable: [builtIn, nxkit]).engine == "nxkit", "automatic keeps the engine whose build is there: no silent switch")
let notBuiltIn = scanGame(#"""
{"id": "/e/c", "kind": "dump", "title_id": "0400000000E30000", "name": "Grove", "folder": "/e/c",
 "capabilities": {"generation": 2, "engines": {"horizonnative": {"mac": false, "ios": false, "reason": "not this build"}, "nxkit": {"mac": true, "ios": false}}}}
"""#)
expect(EngineResolver.resolve(notBuiltIn, at: .mac, chosen: nil, usable: [builtIn, nxkit]).engine == "nxkit", "a game the built-in engine cannot make goes to an engine that can")
expect(EngineResolver.resolve(notBuiltIn, at: .mac, chosen: nil, usable: [builtIn]).engine == nil, "and with no such engine on this Mac, none, with the reason")
expect(notBuiltIn.isSwitch2 && !capable.isSwitch2, "the generation comes from the scan's capabilities")
expect(AppModel.buildArguments(folder: "/g", target: .mac, keys: "/k", keepExtracted: true, language: "it", pipelineArchive: false, showFPS: false,
                               macSigningIdentity: "Dev", extra: "--x", engine: "nxkit") == ["build", "/g", "--engine", "nxkit", "--progress", "json", "-k", "/k", "--x"],
       "another engine's build: its own arguments, none of the built-in engine's options")
expect(AppModel.buildArguments(folder: "/g", target: .mac, keys: nil, keepExtracted: true, language: nil, pipelineArchive: true, showFPS: false,
                               macSigningIdentity: nil, extra: "", engine: "horizonnative") == ["build", "/g", "--target", "mac", "--progress", "json", "--keep-extracted"],
       "the built-in engine named explicitly is the usual build")

// MARK: The recommended engine (scan `capabilities.recommended`, docs/engines.md, Recommending an engine)

let recommendedJSON = #"""
{"id": "/r/a", "kind": "packages", "title_id": "0100000000E40000", "name": "Harbor", "folder": "/r/a",
 "capabilities": {"generation": 1, "generation_source": "profile", "engines": {"horizonnative": {"mac": true, "ios": true, "reason": null}},
  "recommended": {
   "mac": {"engine": "nxnative", "name": "nxnative (seedds, command line)", "installed": false, "why": "nxnative has the best verification", "level": "gameplay",
           "date": "2026-12-05", "source": "https://github.com/seedds/nxnative/blob/x/README.md", "install": ["engines", "install", "nxnative"], "inherited_from": null,
           "version": "1.6.9", "fps": 59.5, "by": "source project", "match": "version", "future_field": {"a": 1},
           "candidates": [{"engine": "nxnative", "name": "nxnative (seedds, command line)", "offered": true, "reason": null, "installed": false, "match": "version",
                           "version": "1.6.9", "level": "gameplay", "fps": "59.5", "date": "2026-12-05", "by": "source project", "inherited_from": null},
                          {"engine": "nxkit", "name": "nxkit", "offered": false, "reason": "nxkit is not installed", "installed": false, "match": "title",
                           "version": null, "level": "compiled", "fps": null, "date": "2026-11-30", "by": "source project", "inherited_from": null},
                          {"engine": 42, "name": "a candidate this version cannot read"}]},
   "ios": {"engine": "horizonnative", "name": "AetherNX", "installed": true, "why": "verified by nxnative with the profile", "level": "gameplay",
           "date": "2026-11-24", "source": null, "install": null, "inherited_from": "nxnative", "version": "1.6.9", "fps": null, "by": "source project",
           "match": "main build", "candidates": []}}}}
"""#
let harbor = scanGame(recommendedJSON)
let macPick = harbor.capabilities?.recommendation(for: .mac), iosPick = harbor.capabilities?.recommendation(for: .iPad)
expect(macPick?.engine == "nxnative" && macPick?.installed == false && macPick?.install == ["engines", "install", "nxnative"] && macPick?.match == "version",
       "the scan's recommendation is read, unknown fields ignored")
expect(macPick?.fps == "59.5" && macPick?.version == "1.6.9" && macPick?.by == "source project", "a frame rate written as a number reads as the record wrote it")
expect(macPick?.candidates.map(\.engine) == ["nxnative", "nxkit"] && macPick?.others.map(\.engine) == ["nxkit"],
       "a candidate this version cannot read is left out alone; the others leave the recommended engine out")
expect(macPick?.candidates.last?.offered == false && macPick?.candidates.last?.reason == "nxkit is not installed", "a candidate not offered keeps its reason")
expect(iosPick?.engine == "horizonnative" && iosPick?.isInherited == true && iosPick?.candidates.isEmpty == true, "iPhone and iPad share the ios recommendation")
let brokenRecommendation = scanGame(#"""
{"id": "/r/b", "kind": "dump", "title_id": "0100000000E50000", "name": "Isle", "folder": "/r/b",
 "capabilities": {"generation": 1, "engines": {"horizonnative": {"mac": true, "ios": true}}, "recommended": {"mac": {"name": "no engine named"}, "ios": "nonsense"}}}
"""#)
expect(brokenRecommendation.capabilities?.engines["horizonnative"]?.mac == true && brokenRecommendation.capabilities?.recommended?.mac == nil,
       "a recommendation this version cannot read is left out, never the engines' support with it")
expect(scanGame(#"{"id": "/r/c", "kind": "dump", "title_id": "0100000000E60000", "name": "Jetty", "folder": "/r/c", "capabilities": {"generation": 1, "engines": {}}}"#)
    .capabilities?.recommended == nil, "a scan older than the recommendation has none")

// What the record says, in the player's words: never AetherNX's own verification unless this repository recorded it
expect(RecommendationText.facts(macPick!)?.hasPrefix("Gameplay at \(59.5.formatted(.number.precision(.fractionLength(0...2)))) fps · version 1.6.9 · ") == true
       && RecommendationText.facts(macPick!)?.hasSuffix("its project's own claim, not reproduced here") == true, "the facts: evidence, rate, version, date and author")
expect(RecommendationText.facts(iosPick!)?.contains("this exact build") == true && RecommendationText.facts(iosPick!)?.hasSuffix("verified by nxnative") == true,
       "a record AetherNX inherits reads verified by nxnative")
expect(RecommendationText.author(by: "this repository", inheritedFrom: nil) == "recorded by AetherNX", "only this repository's records are AetherNX's")
expect(RecommendationText.rate("50-52") == "50-52" && RecommendationText.rate("60") == 60.0.formatted(.number.precision(.fractionLength(0...2))),
       "a measured rate in the reader's numbers, a range as written")
expect(RecommendationText.date("2026-12-05") != "2026-12-05" && RecommendationText.date("soon") == "soon", "a record's day is written for the reader; anything else as it is")
var untested = macPick!
untested.level = nil
expect(RecommendationText.facts(level: nil, fps: nil, match: nil, version: nil, date: nil, by: nil, inheritedFrom: nil) == nil
       && RecommendationText.headline(untested, name: "AetherNX").hasPrefix("No engine has a record of this version"), "no record: built from the profile, untested")

// Which engine Automatic uses: the recommendation, installed first; a working build still plays
let catalogJSON = #"""
{"schema": 1, "engines": [
  {"id": "horizonnative", "name": "AetherNX", "role": "built-in", "verdict": "built-in", "status": "built-in", "build": ["build", "--engine", "horizonnative"],
   "outputs": {"1": ["mac-app", "ipa"], "2": ["mac-app"]}, "platforms": ["macos", "ios"], "license": "MIT"},
  {"id": "nxnative", "name": "nxnative (seedds, command line)", "role": "generalist engine", "verdict": "a-pinned", "status": "not installed", "adapter": "nxnative",
   "build": ["build", "--engine", "nxnative"], "outputs": {"1": ["mac-app", "ipa"]}, "platforms": ["macos", "ios"],
   "download": {"repo": "seedds/nxnative", "kind": "git", "verify": "git", "version": "173427ead3b09caa643dca88b713a108c2ac99ea", "size": 162184067,
                "telemetry": {"env": {"DM_PREWARM_UPLOAD_URL": ""}, "files": [], "note": "off"}},
   "installed": {"active": null, "previous": null, "versions": [], "folder": "/e/nxnative"}},
  {"id": "nxkit", "name": "nxkit", "role": "generalist engine", "verdict": "a", "status": "installed", "adapter": "nxkit", "build": ["build", "--engine", "nxkit"],
   "outputs": {"1": ["mac-app"]}, "platforms": ["macos"], "download": {"repo": "v0lumehi/nxkit", "version": "0.18.4", "size": 13146602},
   "installed": {"active": "0.18.3", "versions": ["0.18.3"], "folder": "/e/nxkit"}},
  {"id": "kartnative", "name": "kartnative", "role": "variant", "verdict": "c", "status": "excluded", "build": null, "reason": "diverged"},
  {"id": 7}],
 "blocklist": [{"repo": "a/b", "reason": "lure"}, {"repo": "c/d", "reason": "game code"}]}
"""#
let catalog = EngineCatalog.decode(Data(catalogJSON.utf8))
let catalogByID = Dictionary(uniqueKeysWithValues: (catalog?.records ?? []).map { ($0.id, $0) })
expect(catalog?.records.count == 4 && catalog?.blocklisted == 2, "the catalog: a record this version cannot read is skipped, the blocklist only counted")
expect(catalogByID["nxnative"]?.download?.size == 162184067 && catalogByID["nxnative"]?.isDownloadable == true && catalogByID["nxnative"]?.isInstalled == false
       && catalogByID["nxnative"]?.installsOnDevices == true && catalogByID["nxnative"]?.makesIPAs == true, "a downloadable engine: its size, state and outputs")
expect(catalogByID["nxkit"]?.hasUpdate == true && catalogByID["nxkit"]?.installedVersion == "0.18.3" && catalogByID["nxkit"]?.makesIPAs == false,
       "an installed engine behind the catalogued version offers its update")
expect(EngineRecord.shortVersion("173427ead3b09caa643dca88b713a108c2ac99ea") == "173427ea" && EngineRecord.shortVersion("0.18.4") == "0.18.4", "a commit is shown short")
let usableNow = (catalog?.records ?? []).filter(\.isUsable)
let auto = EngineResolver.resolve(harbor, at: .mac, chosen: nil, usable: usableNow)
expect(auto.engine == "nxnative" && auto.needsInstall && auto.basis == .recommended && auto.buildEngine == "auto",
       "automatic: the recommended engine, installed first by the build (--engine auto)")
expect(EngineResolver.resolve(harbor, at: .iPhone, chosen: nil, usable: usableNow).buildEngine == nil, "the built-in engine recommended: the usual build")
var harborBuilt = harbor
harborBuilt.macApps = ["/r/a/Harbor.app"]
let keeps = EngineResolver.resolve(harborBuilt, at: .mac, chosen: nil, usable: usableNow)
expect(keeps.engine == "horizonnative" && keeps.app == "/r/a/Harbor.app" && keeps.basis == .build && !keeps.needsInstall,
       "a working build still plays: never a silent switch to the recommended engine")
let chosenOffered = EngineResolver.resolve(harbor, at: .mac, chosen: "nxnative", usable: usableNow)
expect(chosenOffered.engine == "nxnative" && chosenOffered.needsInstall && chosenOffered.buildEngine == "nxnative", "a chosen engine the version is offered to, installed first")
expect(EngineResolver.resolve(harbor, at: .mac, chosen: "nxkit", usable: usableNow).engine == nil, "a chosen engine that cannot make it here says why")
let kestrel = scanGame(#"""
{"id": "/r/d", "kind": "dump", "title_id": "0400000000E70000", "name": "Kestrel", "folder": "/r/d",
 "capabilities": {"generation": 2, "engines": {"horizonnative": {"mac": true, "ios": false, "reason": "AetherNX builds a Switch 2 game as a Mac app only"}},
  "recommended": {"mac": null, "ios": {"engine": "nx18", "name": "NX 18 (kencalx/NX18)", "installed": false, "level": "gameplay", "candidates": []}}}}
"""#)
let kestrelPhone = EngineResolver.resolve(kestrel, at: .iPhone, chosen: nil, usable: usableNow)
var phoneEngine = ready
phoneEngine.mobileEngine = true
expect(kestrelPhone.engine == "nx18" && kestrelPhone.buildEngine == "auto" && GameAction.derive(for: kestrel, at: .iPhone, context: phoneEngine) == .prepare(.ios),
       "a Switch 2 game another engine has a record of on iPhone and iPad is prepared there with it")
expect(GameAction.derive(for: kestrel, at: .iPhone, context: ready) == .unavailable(.switch2MobileUnsupported)
       && EngineResolver.resolve(kestrel, at: .mac, chosen: nil, usable: usableNow).engine == "horizonnative",
       "without one, a Switch 2 game stays on the Mac, with the built-in engine there")
expect(EngineWords.shortName("NX 18 (kencalx/NX18)") == "NX 18" && EngineWords.shortName("AetherNX") == "AetherNX", "a name inside a sentence leaves its parenthesis out")
let options = EngineOptions.options(for: harbor, at: .mac, catalog: catalog?.records ?? [])
expect(options.map(\.id) == ["horizonnative", "nxnative"] && options.last?.installed == false, "the choices: built in, then the offered candidates; never one not offered")

// The build: --engine auto for the recommended engine, only its own options; an install keeps the device's
expect(AppModel.buildArguments(folder: "/g", target: .ios, keys: "/k", keepExtracted: true, language: "it", pipelineArchive: false, showFPS: true,
                               macSigningIdentity: nil, extra: "", engine: "auto") == ["build", "/g", "--target", "ios", "--engine", "auto", "--progress", "json", "-k", "/k"],
       "an IPA with the recommended engine: its target, --engine auto, none of the built-in engine's options")
expect(AppModel.buildArguments(folder: "/g", target: .device, keys: nil, keepExtracted: true, language: "it", pipelineArchive: true, showFPS: true, macSigningIdentity: nil, extra: "",
                               install: InstallOptions(device: "D", team: "T", files: "auto", place: "app", launch: true, iCloudContainer: ""), engine: "auto")
       == ["install", "/g", "--engine", "auto", "--progress", "json", "--device", "D", "--team", "T", "--files", "auto", "--launch"],
       "an install with the recommended engine")

var inCompanion = onDevice
inCompanion.place = "auto"
expect(install(inCompanion) == installBase + ["auto", "--place", "auto", "--language", "it", "--no-show-fps"], "a game goes inside the Companion when the setting says so \(install(inCompanion) ?? [])")
expect(AppModel.buildArguments(folder: "/g", target: .device, keys: nil, keepExtracted: true, language: "it", pipelineArchive: true, showFPS: true, macSigningIdentity: nil, extra: "",
                               install: inCompanion, engine: "auto")?.suffix(2) == ["--place", "auto"], "the recommended engine may be the built-in one, whose games go inside the Companion")

// A game's start and the move of its save's folder take turns
let turns = SaveTurns()
expect(turns.beginSettling("a"), "a folder is moved while its game is closed")
turns.endSettling()
let startsNow = Task { await turns.beginStart("a") }
_ = await startsNow.value
expect(!turns.beginSettling("a") && turns.beginSettling("b"), "not while its app is being started; another game's is")
turns.endSettling(); turns.endStart("a")
expect(turns.beginSettling("a"), "and again once it is up")
let startAsked = ContinuousClock.now
await turns.beginStart("a", limit: .milliseconds(300))
expect(ContinuousClock.now - startAsked >= .milliseconds(250), "a start waits for the move under way, and not for ever")
turns.endSettling(); turns.endStart("a")

// A build that installs its engine first: the install's stages, then the build's, whose counter starts again
let twoRuns = Job(title: "Building Mac app", gameID: "/r/a", target: .mac)
twoRuns.phaseCount = 2
var fractions: [Double] = []
for line in [#"{"ev":"say","t":1,"msg":"engine: nxnative (best)"}"#,
             #"{"ev":"stage","t":1,"k":1,"n":3,"name":"download nxnative 173427ead3b09caa643dca88b713a108c2ac99ea","step":""}"#,
             #"{"ev":"progress","t":2,"k":1,"name":"download nxnative","step":"objects","done":50,"total":100,"unit":"B","est":false,"frac":0.5}"#,
             #"{"ev":"stage_end","t":3,"k":1,"name":"download nxnative 173427ea","ok":true,"summary":"","elapsed":4}"#,
             #"{"ev":"stage","t":3,"k":2,"n":3,"name":"verify nxnative 173427ea","step":"revision"}"#, #"{"ev":"stage_end","t":4,"k":2,"name":"verify nxnative 173427ea","ok":true,"elapsed":1}"#,
             #"{"ev":"stage","t":4,"k":3,"n":3,"name":"install nxnative 173427ea","step":""}"#, #"{"ev":"stage_end","t":5,"k":3,"name":"install nxnative 173427ea","ok":true,"elapsed":1}"#,
             #"{"ev":"stage","t":6,"k":1,"n":9,"name":"extract base","step":""}"#, #"{"ev":"stage_end","t":7,"k":1,"name":"extract base","ok":true,"elapsed":30}"#,
             #"{"ev":"stage","t":8,"k":2,"n":9,"name":"rewrite","step":""}"#] {
    _ = twoRuns.handle(line: line, isError: false)
    if let fraction = twoRuns.fraction { fractions.append(fraction) }
}
expect(twoRuns.phase == 1 && twoRuns.finishedStages.map(\.index) == [1, 2, 3, 4], "the build's stages after the install's: a second run, each finished stage its own")
expect(zip(fractions, fractions.dropFirst()).allSatisfy { $0 <= $1 } && (fractions.last ?? 1) < 1 && (fractions.last ?? 0) > 0.5,
       "the progress spans both runs and never goes back \(fractions)")
expect(StageGuide.title(for: "download nxnative 173427ea") == "Downloading nxnative" && StageGuide.title(for: "verify the nxkit release") == "Checking the nxkit release"
       && StageGuide.title(for: "install nxkit 0.18.4") == "Installing nxkit" && StageGuide.title(for: "install on the device") == "Installing on the device",
       "an engine's stages in words, the device's install still its own")
let verifyJob = Job(title: "Checking", gameID: nil, target: nil)
verifyJob.keepsOutput = true
for line in ["{", #" "schema": 1, "engine": "nxkit", "ok": false, "version": "0.18.4","#, #" "checks": [{"key": "signature", "ok": true, "detail": "ok"}, {"key": "hash", "ok": false, "detail": "nxb differs"}]"#, "}"] {
    expect(verifyJob.handle(line: line, isError: false) == nil, "a check's JSON is kept for the caller, not logged")
}
let verified = try? JSONDecoder.snakeCase.decode(EngineVerification.self, from: Data(verifyJob.output.joined(separator: "\n").utf8))
expect(verified?.ok == false && verified?.failed?.key == "hash" && verified?.failed?.detail == "nxb differs", "the check's result: the first check that failed")
expect(EngineWords.installFirst(name: "nxnative", download: catalogByID["nxnative"]?.download).contains("github.com/seedds/nxnative")
       && EngineWords.largeDownload > catalogByID["nxnative"]?.download?.size ?? 0, "the one line before a download says where from and how large; this one asks nothing")

let twinsInLibrary = [twins[0], twins[1], s1]
expect(LibraryQuery.homonyms(twinsInLibrary) == ["/z/1": "1", "/z/2": "2"], "two games with one name are labelled by their folders, a unique name is not")

expect(LibraryQuery.visible(twinsInLibrary, hidden: ["/z/1"]).map(\.id) == ["/z/2", "/l/a"], "hiding one copy of a game keeps the other copy")
expect(Redaction.redact("$ aethernx install /g --device 00008120-001A2B3C4D5E6F70 --team ABCDE12345 --files auto", home: someHome) == "$ aethernx install /g --device … --team … --files auto",
       "the log copy hides the device and the signing team")
expect(Storage.volumeName(of: "/Volumes/Share Drive/Games/x") == "Share Drive" && Storage.volumeName(of: "/Users/x/Games") == Storage.volumeName(of: "/tmp"),
       "a disk's name comes from the path alone")

// MARK: Reading a scan that has entries this version cannot read

let mixedScan = #"{"version": 1, "games": [{"id": "/l/a", "kind": "packages", "name": "Alpha", "folder": "/l/a"}, {"id": "/l/x", "kind": "hologram", "name": "Future", "folder": "/l/x"}], "errors": []}"#
let mixed = try JSONDecoder.snakeCase.decode(ScanResult.self, from: Data(mixedScan.utf8))
expect(mixed.games.map(\.name) == ["Alpha"] && mixed.errors.map(\.folder) == ["/l/x"], "an entry of an unknown kind is an error of its folder, and the rest of the library shows")

// MARK: Progress events read as the contract says

let job = Job(title: "t", gameID: nil, target: .mac)
_ = job.handle(line: #"{"ev": "stage", "t": 1, "k": 2, "n": 4, "name": "mac shaders", "step": ""}"#, isError: false)
_ = job.handle(line: #"{"ev": "progress", "t": 2, "k": 2, "name": "mac shaders", "step": "", "done": 300, "total": 1200, "unit": "files", "est": true, "frac": null, "eta": null, "elapsed": 3}"#, isError: false)
expect(job.stageFraction == nil && job.count?.done == 300 && job.count?.estimated == true, "a count with no fraction stays indeterminate, and its total is an estimate")
_ = job.handle(line: #"{"ev": "stage_end", "t": 3, "k": 2, "name": "pipeline archive", "ok": true, "summary": "no archive", "elapsed": 4, "warn": true}"#, isError: false)
expect(job.finishedStages.last?.warn == true && job.warnings.count == 1, "a stage that ended without its result is a warning, not a clean success")
_ = job.handle(line: #"{"ev": "say", "t": 4, "msg": "nxb: error: missing key", "severity": "error", "code": "NXB1006"}"#, isError: false)
expect(job.failureMessage == "nxb: error: missing key", "an error marked by severity (nxkit) is the failure message")
job.finish(status: 143)
expect(job.state == .failed, "a SIGTERM exit the person did not ask for is a failure")
let stopped = Job(title: "t", gameID: nil, target: .mac)
stopped.cancel()   // asked for: whatever the tool's exit code (143 for a build, 130 for gather and install), it is a stop
stopped.finish(status: 143)
expect(stopped.state == .cancelled, "a stop the person asked for is a stop, also with 143")

// MARK: The tools' messages by code (docs/frontends.md, Messages in the player's language): kept beside the English, shown by StageGuide and ToolText

let i18nJob = Job(title: "t", gameID: nil, target: .mac)
_ = i18nJob.handle(line: #"{"ev": "stage", "t": 1, "k": 1, "n": 3, "name": "something renamed", "name_i18n": {"code": "stage.extract", "args": {"name": "v0"}}, "step": "reading", "step_i18n": {"code": "step.reading", "args": {}}}"#, isError: false)
expect(i18nJob.stage.message?.code == "stage.extract" && StageGuide.entry(for: i18nJob.stage) != nil && i18nJob.stageName == "something renamed",
       "a stage is told by its code, whatever its English name says")
_ = i18nJob.handle(line: #"{"ev": "say", "t": 2, "msg": "[12:00:00] [RED] no base game NSP found in /x (title ID 01)", "msg_i18n": {"code": "build.no_base", "args": {"folder": "/x", "title_id": "01"}}}"#, isError: false)
expect(i18nJob.failure?.message?.code == "build.no_base" && i18nJob.failure?.english == "no base game NSP found in /x (title ID 01)",
       "a failure keeps its code, for the app's language and the phone's")
let i18nRefused = Job(title: "t", gameID: nil, target: nil)
_ = i18nRefused.handle(line: "aethernx: no such folder: /x", isError: true)
_ = i18nRefused.handle(line: #"{"ev": "error", "msg": "no such folder: /x", "msg_i18n": {"code": "cli.no_such_folder", "args": {"folder": "/x"}}}"#, isError: true)
i18nRefused.finish(status: 1)
expect(i18nRefused.failure?.message?.code == "cli.no_such_folder" && i18nRefused.failureMessage == "no such folder: /x",
       "a command's JSON error line is its failure (here with no tables: in English)")
let i18nDoctorJSON = #"{"version": "1", "ok": false, "checks": [{"group": "Keys", "group_i18n": {"code": "doctor.group_keys", "args": {}}, "name": "prod.keys", "ok": false, "required": false, "detail": "not in ~/.switch/prod.keys", "detail_i18n": {"code": "doctor.detail_no_keys", "args": {}}, "fix": "put your prod.keys in ~/.switch/prod.keys", "fix_i18n": {"code": "doctor.fix_keys", "args": {}}, "key": "keys", "why": "", "install": ""}]}"#
let i18nDoctor = try? JSONDecoder.snakeCase.decode(SetupReport.self, from: Data(i18nDoctorJSON.utf8))
expect(i18nDoctor?.checks.first?.group == "Keys" && i18nDoctor?.checks.first?.groupText == "Keys" && i18nDoctor?.checks.first?.fix == "put your prod.keys in ~/.switch/prod.keys",
       "the setup check's texts decode with their codes; the group stays the doctor's English to sort by")

// MARK: Play time across a restart of AetherNX

let launch = Date(timeIntervalSince1970: 1000), quit = Date(timeIntervalSince1970: 5000), later = Date(timeIntervalSince1970: 6000)
expect(PlayLog.start(launch: launch, lastCounted: quit, now: later) == (quit, false), "a game counted until AetherNX quit goes on from there, in the same session")
expect(PlayLog.start(launch: later, lastCounted: quit, now: later) == (later, true), "a game started after the last count is a new session")
expect(PlayLog.start(launch: nil, lastCounted: nil, now: later) == (later, true), "a game with no history starts now")

// MARK: Mod archives from the internet

for name in ((try? fm.contentsOfDirectory(atPath: "\(root)/archives")) ?? []).filter({ $0.hasPrefix("mod-") }).sorted() {
    let data = try Data(contentsOf: URL(filePath: "\(root)/archives/\(name)"))
    expect(ModInstaller.isSafeModArchive(data) == name.hasPrefix("mod-good"), "mod archive \(name) is \(name.hasPrefix("mod-good") ? "accepted" : "refused")")
}

// MARK: Output a grandchild keeps open

let held = Date()
let daemon = await CommandRunner.capture(executable: URL(filePath: "/bin/sh"), arguments: ["-c", "sleep 30 & echo done"], directory: nil)
let heldFor = Date().timeIntervalSince(held)
expect(heldFor < 10 && String(decoding: daemon.stdout, as: UTF8.self) == "done\n", "a command whose child keeps its output open returns with what it printed (\(Int(heldFor * 1000)) ms)")

// MARK: Networked parts: the audit of 2026-12-17 (plan-context/research/redesign-2026-12-17/audit-net.md)

// D-C2: with iCloud Drive off there is no CloudDocs folder, and game.json makes no local stand-in for it
let noDrive = "\(root)/no-icloud/Library/Mobile Documents/com~apple~CloudDocs/AetherNX/Stray"
expect(!GameManifest.write(.init(folder: noDrive, contents: .init(format: GameManifest.format, name: "Stray", titleId: title), iconSource: nil))
       && !fm.fileExists(atPath: "\(root)/no-icloud"), "with iCloud Drive off, game.json makes no folder under Mobile Documents")

// D-G6: a picture that could not be written is not named in game.json, and the picture already there stays
let iconFolder = "\(root)/manifest-check/AetherNX/Icon Game"
try? fm.createDirectory(atPath: "\(iconFolder)/icon.jpg", withIntermediateDirectories: true)   // a folder named icon.jpg: writing the picture fails
try? Data("old png".utf8).write(to: URL(filePath: "\(iconFolder)/icon.png"))
let jpgSource = "\(root)/manifest-check/icon-source.jpg"
try? Data([0xFF, 0xD8, 0xFF, 1, 2, 3]).write(to: URL(filePath: jpgSource))
_ = GameManifest.write(.init(folder: iconFolder, contents: .init(format: GameManifest.format, name: "Icon Game", titleId: title), iconSource: jpgSource))
let iconJSON = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(filePath: "\(iconFolder)/game.json")))) as? [String: Any]
expect(iconJSON?["icon"] as? String != "icon.jpg" && (try? String(contentsOfFile: "\(iconFolder)/icon.png", encoding: .utf8)) == "old png",
       "a picture that could not be written is not named, and the one before it is not removed (\(iconJSON?["icon"] as? String ?? "none"))")

// D-C6: a backup and a restore take every local user's save and the user list, never a mix of two times
let usersSave = "\(root)/sb-users/\(title)"
put("\(usersSave)/save/slot.bin", "p1-a"); put("\(usersSave)/save_user2/slot.bin", "p2-a"); put("\(usersSave)/save.users", "nxnative-users-1 3\n")
let withUsers = try SaveBackups.backUp(saveDir: usersSave, now: Date(timeIntervalSince1970: 1_900_000_100))
expect(read("\(withUsers)/save_user2/slot.bin") == "p2-a" && read("\(withUsers)/save.users") == "nxnative-users-1 3\n",
       "Back Up Now keeps the other local users' saves and the user list")
put("\(usersSave)/save/slot.bin", "p1-b"); put("\(usersSave)/save_user2/slot.bin", "p2-b"); put("\(usersSave)/save_user3/slot.bin", "p3-b")
put("\(usersSave)/save.users", "nxnative-users-1 7\n")
if let usersBackup = SaveBackups.list(saveDir: usersSave).first(where: { $0.path == withUsers }) {
    let keptUsers = try? SaveBackups.restore(usersBackup, saveDir: usersSave)
    expect(read("\(usersSave)/save/slot.bin") == "p1-a" && read("\(usersSave)/save_user2/slot.bin") == "p2-a" && !fm.fileExists(atPath: "\(usersSave)/save_user3")
           && read("\(usersSave)/save.users") == "nxnative-users-1 3\n", "a restore puts back every user's save and the list as the backup had them")
    expect(keptUsers.map { read("\($0)/save_user2/slot.bin") == "p2-b" && read("\($0)/save_user3/slot.bin") == "p3-b" && read("\($0)/save.users") == "nxnative-users-1 7\n" } == true,
           "and keeps every user's save it replaced")
} else {
    expect(false, "the backup with the users is listed")
}
put("\(usersSave)/save-backups/2026-01-02 10.00.00 local/save/slot.bin", "p1-engine")   // the engine's own: the first user's save only
if let engineBackup = SaveBackups.list(saveDir: usersSave).first(where: { $0.kind == .local }) {
    _ = try? SaveBackups.restore(engineBackup, saveDir: usersSave)
    expect(read("\(usersSave)/save/slot.bin") == "p1-engine" && read("\(usersSave)/save_user2/slot.bin") == "p2-a" && read("\(usersSave)/save.users") == "nxnative-users-1 3\n",
           "one of the engine's backups holds the first user's save only: the other users' saves stay as they are")
}
// A restore that fails half way puts everything back as it was   // new API
put("\(usersSave)/save/slot.bin", "live-1"); put("\(usersSave)/save_user2/slot.bin", "live-2")   // new API
let beforeFailure = SaveBackups.list(saveDir: usersSave).count   // new API
if let usersBackup = SaveBackups.list(saveDir: usersSave).first(where: { $0.path == withUsers }) {   // new API
    var moves = 0   // new API
    SaveBackups.move = { from, to in   // new API
        moves += 1   // new API
        if moves == 4 { throw CocoaError(.fileWriteUnknown) }   // new API: the fourth move fails, after the live save is set aside
        try FileManager.default.moveItem(atPath: from, toPath: to)   // new API
    }   // new API
    let failed = (try? SaveBackups.restore(usersBackup, saveDir: usersSave)) == nil   // new API
    SaveBackups.move = { try FileManager.default.moveItem(atPath: $0, toPath: $1) }   // new API
    expect(failed && read("\(usersSave)/save/slot.bin") == "live-1" && read("\(usersSave)/save_user2/slot.bin") == "live-2"   // new API
           && read("\(usersSave)/save.users") == "nxnative-users-1 3\n", "a restore that fails half way leaves the save as it was (\(moves) moves)")   // new API
    expect(SaveBackups.list(saveDir: usersSave).count == beforeFailure   // new API
           && !((try? fm.contentsOfDirectory(atPath: usersSave)) ?? []).contains { $0.hasPrefix(".restore-") }, "with no folder left behind")   // new API
}   // new API

// N7, D-U3: Update Now waits while a job runs: the app's update ends by quitting, which would stop the job without asking
expect(!UpdateCenter.canUpdateNow(isInstalling: false, isChecking: false, isUpdatingEngine: false, isJobBusy: true)   // new API
       && UpdateCenter.canUpdateNow(isInstalling: false, isChecking: false, isUpdatingEngine: false, isJobBusy: false), "Update Now is off while a job runs")   // new API

// D-U2: the download is checked from a file, off the main thread, streamed, and can be cancelled   // new API
let updateFolder = URL(filePath: "\(root)/update-check")   // new API
try? fm.createDirectory(at: updateFolder, withIntermediateDirectories: true)   // new API
let goodZip = URL(filePath: "\(root)/archives/good-ditto.zip")   // new API
let goodDigest = try UpdateCenter.sha256(of: goodZip)   // new API
let shasum = await CommandRunner.capture(executable: URL(filePath: "/usr/bin/shasum"), arguments: ["-a", "256", goodZip.path], directory: nil)   // new API
expect(String(decoding: shasum.stdout, as: UTF8.self).hasPrefix(goodDigest + " "), "the checksum of a file, read in pieces, is shasum's")   // new API
func verifyProblem(_ archive: URL, sums: String, size: Int? = nil) async -> String {   // new API
    do {   // new API
        let unpack = updateFolder.appending(path: UUID().uuidString)   // new API
        try fm.createDirectory(at: unpack, withIntermediateDirectories: true)   // new API
        _ = try await Task.detached { try await UpdateCenter.verifyDownload(archive, sums: Data(sums.utf8), version: "9.9.9", expectedSize: size, in: unpack) }.value   // new API
        return "accepted"   // new API
    } catch let error as UpdateCenter.CheckError { return error.message } catch { return "\(type(of: error))" }   // new API
}   // new API
let zipName = goodZip.lastPathComponent   // new API
expect(await verifyProblem(goodZip, sums: "\(String(repeating: "0", count: 64))  \(zipName)\n").contains("checksum"), "a download that does not match SHA256SUMS is refused")   // new API
expect(await verifyProblem(goodZip, sums: "\(goodDigest)  \(zipName)\n", size: 1).contains("size"), "a download of another size than the release's is refused")   // new API
expect(await verifyProblem(goodZip, sums: "\(goodDigest)  \(zipName)\n").contains("signed"), "a release archive that is not the publisher's is refused after it is unpacked")   // new API
let badZip = URL(filePath: "\(root)/archives/" + ((try? fm.contentsOfDirectory(atPath: "\(root)/archives")) ?? []).filter { $0.hasPrefix("bad-") }.sorted()[0])   // new API
expect(await verifyProblem(badZip, sums: "\(try UpdateCenter.sha256(of: badZip))  \(badZip.lastPathComponent)\n").contains("other than the app"), "an archive with more than the app is refused before it is unpacked")   // new API
let cancelled = Task.detached { () -> Bool in   // new API
    withUnsafeCurrentTask { $0?.cancel() }   // new API
    do { _ = try await UpdateCenter.verifyDownload(goodZip, sums: Data("\(goodDigest)  \(zipName)\n".utf8), version: "9.9.9", expectedSize: nil, in: updateFolder); return false }   // new API
    catch { return error is CancellationError }   // new API
}   // new API
expect(await cancelled.value, "a cancelled update stops")   // new API

// D-O3, D-O1: Nextendo's answers, from a scripted server: no network   // new API
final class FakeNextendo: @unchecked Sendable {   // new API
    private let lock = NSLock()   // new API
    private var queues: [String: [(Int, String)]] = [:]   // new API
    private(set) var calls: [String] = []   // new API
    /// What each request sent: its route and body.
    private(set) var bodies: [String] = []
    var stall: Set<String> = []   // new API
    func answer(_ path: String, _ answers: [(Int, String)]) { lock.withLock { queues[path] = answers } }   // new API
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {   // new API
        let path = request.url!.path, bearer = request.value(forHTTPHeaderField: "Authorization") ?? ""   // new API
        if stall.contains(path) { try await Task.sleep(for: .seconds(30)) }   // new API
        let (status, body) = lock.withLock { () -> (Int, String) in   // new API
            calls.append("\(path) \(bearer)")   // new API
            bodies.append("\(path) \(String(decoding: request.httpBody ?? Data(), as: UTF8.self))")
            guard var queue = queues[path], !queue.isEmpty else { return (404, "{}") }   // new API
            let first = queue.count > 1 ? queue.removeFirst() : queue[0]   // new API
            queues[path] = queue   // new API
            return first   // new API
        }   // new API
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)   // new API
    }   // new API
}   // new API
let nextendoDefaults = UserDefaults(suiteName: "\(checkPreferences)/studio-check.nextendo")!   // new API
nextendoDefaults.set(true, forKey: Pref.onlinePlay)   // new API
nextendoDefaults.set("nxc_check", forKey: Pref.nextendoClientID)   // new API
func signedIn(expires: TimeInterval) -> NextendoSession {   // new API
    NextendoSession(tokens: NextendoTokens(access: "A1", refresh: "R1", expires: Date().addingTimeInterval(expires), scope: Nextendo.scopes), profile: NextendoProfile(pid: 5, username: "p"))   // new API
}   // new API
final class FailingStore: NextendoSessionStore {   // new API
    var session: NextendoSession?   // new API
    init(_ session: NextendoSession?) { self.session = session }   // new API
    func load() -> NextendoSession? { session }   // new API
    func save(_ session: NextendoSession?) { self.session = session }   // new API
    var saveFailed: Bool { true }   // new API
}   // new API
@MainActor func nextendoChecks() async {   // new API
    // A game token Nextendo no longer takes is dropped and asked for again; the sign-in stays   // new API
    let server = FakeNextendo()   // new API
    server.answer("/api/oauth/userinfo", [(200, #"{"pid": 5, "username": "p"}"#)])   // new API
    server.answer("/api/nex-token", [(200, #"{"nex_token": "nx2.T1", "expires_in": 86400, "pid": 5}"#), (200, #"{"nex_token": "nx2.T2", "expires_in": 86400, "pid": 5}"#)])   // new API
    server.answer("/api/online-status", [(401, "{}"), (200, #"{"allow": true}"#)])   // new API
    let account = NextendoAccount(defaults: nextendoDefaults, store: MemoryNextendoSessionStore(signedIn(expires: 3000)), send: server.send)   // new API
    await account.refresh(force: true)   // new API
    expect(account.isSignedIn && account.problem == nil && account.status?.allow == true && server.calls.contains("/api/online-status Bearer nx2.T2"),   // new API
           "a game token refused with 401 is asked for again, and the sign-in stays (\(server.calls))")   // new API
    await account.refresh(force: true)   // new API
    expect(server.calls.filter { $0.hasPrefix("/api/nex-token") }.count == 2, "the new game token is the one kept")   // new API

    // An access token Nextendo no longer takes: one renewal; a refused renewal signs out for real   // new API
    let revoked = FakeNextendo()   // new API
    revoked.answer("/api/oauth/userinfo", [(401, "{}")])   // new API
    revoked.answer("/api/nex-token", [(401, "{}")])   // new API
    revoked.answer("/api/oauth/token", [(400, #"{"error": "invalid_grant"}"#)])   // new API
    let gone = NextendoAccount(defaults: nextendoDefaults, store: MemoryNextendoSessionStore(signedIn(expires: 3000)), send: revoked.send)   // new API
    await gone.refresh(force: true)   // new API
    expect(!gone.isSignedIn && gone.problem == .signedOut && revoked.calls.contains { $0.hasPrefix("/api/oauth/token") },   // new API
           "a refused access token is renewed once; a refused renewal signs this Mac out, and says so (\(revoked.calls))")   // new API

    // Nextendo refusing the app (invalid_client, 401 on the token route) is not the person's sign-in ending   // new API
    let refusedApp = FakeNextendo()   // new API
    refusedApp.answer("/api/oauth/token", [(401, #"{"error": "invalid_client"}"#)])   // new API
    let kept = NextendoAccount(defaults: nextendoDefaults, store: MemoryNextendoSessionStore(signedIn(expires: -10)), send: refusedApp.send)   // new API
    await kept.refresh(force: true)   // new API
    expect(kept.isSignedIn && kept.problem == .appRefused("invalid_client"), "a renewal refused for the app keeps the sign-in (\(String(describing: kept.problem)))")   // new API

    // A sign-in the Keychain would not keep is said, not kept quietly in memory   // new API
    let renewed = FakeNextendo()   // new API
    renewed.answer("/api/oauth/token", [(200, #"{"access_token": "A2", "refresh_token": "R2", "expires_in": 3600}"#)])   // new API
    renewed.answer("/api/oauth/userinfo", [(200, #"{"pid": 5, "username": "p"}"#)])   // new API
    renewed.answer("/api/nex-token", [(200, #"{"nex_token": "nx2.T1", "expires_in": 86400, "pid": 5}"#)])   // new API
    renewed.answer("/api/online-status", [(200, #"{"allow": true}"#)])   // new API
    let unsaved = NextendoAccount(defaults: nextendoDefaults, store: FailingStore(signedIn(expires: -10)), send: renewed.send)   // new API
    await unsaved.refresh(force: true)   // new API
    expect(unsaved.isSignedIn && unsaved.problem?.message.contains("Keychain") == true, "a renewal the Keychain did not keep is told (\(unsaved.problem?.message ?? "nothing"))")   // new API

    // Play waits for Nextendo a bounded time, then the game starts offline and the person reads why   // new API
    let silent = FakeNextendo()   // new API
    silent.stall = ["/service-catalog/v1/game-catalog"]   // new API
    let waiting = NextendoAccount(defaults: nextendoDefaults, store: MemoryNextendoSessionStore(signedIn(expires: 3000)), send: silent.send)   // new API
    waiting.onlineStartDeadline = .milliseconds(500)   // new API
    let started = Date()   // new API
    let start = await waiting.onlineStart(for: game)   // new API
    let waited = Date().timeIntervalSince(started)   // new API
    expect(waited < 3 && start.environment == nil && start.notice?.contains("starts offline") == true,   // new API
           "a Nextendo that does not answer delays Play \(Int(waited * 1000)) ms, then the game starts offline with a notice (\(start.notice ?? "none"))")   // new API
}   // new API
// Without an account: a 401 that names invalid_client is the app refused, not a sign-in that ended
let clientCheck = NextendoClient(clientID: "nxc_check", send: { request in
    (Data(#"{"error": "invalid_client"}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
})
do {
    _ = try await clientCheck.refreshed(NextendoTokens(access: "A", refresh: "R", expires: Date(), scope: Nextendo.scopes))
    expect(false, "a refused client gives an error")
} catch {
    expect(error as? NextendoError == .appRefused("invalid_client"), "401 invalid_client on the token route is the app refused, not the person signed out (\(error))")
}
await nextendoChecks()   // new API

// D-L1: the link's file. One that cannot be read now keeps the link off and is left as it is; aside copies never replace one another   // new API
let linkFolder = URL(filePath: "\(root)/link-identity")   // new API
try? fm.createDirectory(at: linkFolder, withIntermediateDirectories: true)   // new API
let linkFile = linkFolder.appending(path: "companion-link.json")   // new API
try? Data("{not json".utf8).write(to: linkFile)   // new API
if case .ready(_, let note) = CompanionHost.prepareIdentity(at: linkFile) { expect(note != nil, "a damaged file is set aside, and the log says so") } else { expect(false, "a damaged file gives a new identity") }   // new API
try? Data("{still not json".utf8).write(to: linkFile)   // new API
_ = CompanionHost.prepareIdentity(at: linkFile)   // new API
let asides = ((try? fm.contentsOfDirectory(atPath: linkFolder.path)) ?? []).filter { $0.contains("damaged") }   // new API
expect(asides.count == 2, "a second damaged file is set aside beside the first, not over it \(asides)")   // new API
_ = chmod(linkFile.path, 0)   // new API
let before = try? fm.attributesOfItem(atPath: linkFile.path)[.modificationDate] as? Date   // new API
if case .unavailable(let why) = CompanionHost.prepareIdentity(at: linkFile) { expect(!why.isEmpty, "a file this Mac cannot read now keeps the link off: \(why)") } else { expect(false, "an unreadable file is not replaced") }   // new API
_ = chmod(linkFile.path, 0o600)   // new API
expect((try? fm.attributesOfItem(atPath: linkFile.path)[.modificationDate] as? Date) == before, "and it is left as it is")   // new API
let lockedFolder = linkFolder.appending(path: "locked")   // new API
try? fm.createDirectory(at: lockedFolder, withIntermediateDirectories: true)   // new API
_ = chmod(lockedFolder.path, 0o500)   // new API
if case .unavailable = CompanionHost.prepareIdentity(at: lockedFolder.appending(path: "companion-link.json")) { expect(true, "an identity that cannot be written keeps the link off: no pairing that would be lost at the next start") } else { expect(false, "an identity that cannot be written keeps the link off") }   // new API
_ = chmod(lockedFolder.path, 0o700)   // new API

// MARK: The P3 residuals of the 2026-12-17 audit (audit-net.md, side session of 2026-12-17)

// N12: a title ID names folders and files, so an entry whose ID is anything but 16 hex digits is not read, from whichever engine's scan
for bad in ["../../../x", "0100000000990000/..", "01000000009900", "010000000099000G", ""] {
    let json = #"{"id": "/l/a", "kind": "packages", "title_id": "\#(bad)", "name": "Alpha", "folder": "/l/a"}"#
    expect((try? JSONDecoder.snakeCase.decode(Game.self, from: Data(json.utf8))) == nil, "a scan entry whose title ID is \"\(bad)\" is not read")
}
let idScan = #"{"version": 1, "games": [{"id": "/l/a", "kind": "packages", "title_id": "0100000000990000", "name": "Alpha", "folder": "/l/a"}, {"id": "/l/x", "kind": "packages", "title_id": "../x", "name": "Path", "folder": "/l/x"}], "errors": []}"#
let idScanned = try JSONDecoder.snakeCase.decode(ScanResult.self, from: Data(idScan.utf8))
expect(idScanned.games.map(\.name) == ["Alpha"] && idScanned.errors.map(\.folder) == ["/l/x"], "it becomes an error of its folder, and the rest of the library shows")
expect(Game.isTitleID("0100000000990000") && Game.isTitleID("01006f8002326000") && !Game.isTitleID("0100000000990000 "), "16 hex digits, either case, nothing else")

// N13: an app put in a game's folder may name any bundle ID: only a game app's is a preferences domain Studio writes, or the Danger Zone removes
for (bundle, kept) in [("io.github.icosisenpai.horizonnative.\(title.lowercased())", true), ("io.github.icosisenpai.horizonnative.\(title.lowercased()).a1b2c3d4e5", true),
                       ("com.apple.Safari", false), ("io.github.icosisenpai.horizonnative.", false), ("io.github.icosisenpai.horizonnative.x/../y", false),
                       ("io.github.icosisenpai.horizonnative.a..b", false), ("io.github.icosisenpai.horizonnativeX", false)] {
    expect((CloudSaves.gameAppDomain(bundle) != nil) == kept, "\(bundle) is \(kept ? "" : "not ")a game app's domain")
}
let hostileApp = "\(root)/hostile/Evil.app"
try? fm.createDirectory(atPath: "\(hostileApp)/Contents", withIntermediateDirectories: true)
try? PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.apple.Safari", "DMTitleID": title], format: .xml, options: 0)
    .write(to: URL(filePath: "\(hostileApp)/Contents/Info.plist"))
var hostileGame = game
hostileGame.macApps = [hostileApp]
expect(CloudSaves.domain(for: hostileGame) == "io.github.icosisenpai.horizonnative.\(title.lowercased())", "an app that names another app's bundle ID gives the game's own domain \(CloudSaves.domain(for: hostileGame) ?? "nil")")
let hostilePlan = RemovalPlan.make(for: hostileGame, libraryFolders: [lib])
expect(!hostilePlan.items.flatMap(\.paths).contains { $0.contains("com.apple.Safari") }, "and the Danger Zone never plans to remove that app's settings")

// N13: two games of one name in iCloud Drive › AetherNX: the second takes "<name> [<title ID>]"
let homonymHome = "\(root)/homonyms"
let homonymRoot = CloudSaves.aetherFolder(home: homonymHome)
let otherTitle = "0100000000880000"
put("\(homonymRoot)/Stray/\(GameManifest.fileName)", #"{"format": 1, "name": "Stray", "titleId": "\#(otherTitle)"}"#)
expect(CloudSaves.owner(of: "\(homonymRoot)/Stray") == otherTitle, "a game folder's owner is its game.json's title ID")
expect(CloudSaves.libraryTarget(homonymRoot, gameName: "Stray", titleID: title, home: homonymHome) == "\(homonymRoot)/Stray [\(title)]",
       "a second game of one name takes its own folder, named with its title ID")
expect(CloudSaves.libraryTarget(homonymRoot, gameName: "Stray", titleID: otherTitle, home: homonymHome) == "\(homonymRoot)/Stray", "the first keeps its folder")
expect(CloudSaves.libraryTarget(homonymRoot, gameName: "Fresh", titleID: title, claimed: ["\(homonymRoot)/Fresh": otherTitle], home: homonymHome) == "\(homonymRoot)/Fresh [\(title)]",
       "a folder the same scan gave another game of that name is not shared either")
put("\(homonymRoot)/Marked/\(CloudFolders.marker)", "\(otherTitle)\n")
expect(CloudSaves.libraryTarget(homonymRoot, gameName: "Marked", titleID: title, home: homonymHome) == "\(homonymRoot)/Marked [\(title)]", "a folder whose marker names another game counts too")
put("\(homonymRoot)/Stray [\(title)]/\(GameManifest.fileName)", #"{"format": 1, "name": "Stray", "titleId": "\#(title)"}"#)
expect(CloudSaves.libraryTarget(homonymRoot, gameName: "Stray", titleID: title, home: homonymHome) == "\(homonymRoot)/Stray [\(title)]", "and that game finds its folder again")
expect(GameManifest.folder(macSetting: nil, libraryFolder: homonymRoot, gameName: "Stray", titleID: title, home: homonymHome) == "\(homonymRoot)/Stray [\(title)]",
       "a game known only on a device takes the same folder")

// D-C8: a choice made for one game stays as chosen, a managed root included; an app that finds its own folder by its marker is routed through that root
let dc8 = "\(root)/dc8"
let dc8App = "\(dc8)/lib/Stray.app"
try? fm.createDirectory(atPath: "\(dc8App)/Contents", withIntermediateDirectories: true)
try? PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "io.github.icosisenpai.horizonnative.\(title.lowercased())", "DMTitleID": title, "DMManagedCloudFolders": true],
                                    format: .xml, options: 0).write(to: URL(filePath: "\(dc8App)/Contents/Info.plist"))
try? fm.createDirectory(atPath: "\(dc8)/Drive/AetherNX", withIntermediateDirectories: true)
let googleRoot = CloudSaves.googleFolder(base: "\(dc8)/Drive")
var managedGame = game
managedGame.macApps = [dc8App]
let dc8Domain = "\(checkPreferences)/studio-check.dc8"
CloudSaves.choose(googleRoot, domain: dc8Domain)
_ = AppModel.planCloudFolders([managedGame], .init(folder: "", automatic: "", googleBase: "\(dc8)/Drive", fallbackOn: false), domain: { _ in dc8Domain })
expect(CloudSaves.setting(domain: dc8Domain) == .folder(googleRoot, inherited: false) && CloudSaves.savedRoots(domain: dc8Domain) == [googleRoot],
       "a managed root chosen for one game stays as chosen, and the app is routed through it (\(CloudSaves.setting(domain: dc8Domain)), \(CloudSaves.savedRoots(domain: dc8Domain)))")
CloudSaves.routes(domain: dc8Domain, primary: nil, fallback: nil); forget(dc8Domain)

// A game that cannot have a folder of its own (both its names are marked for other games) is left as it was: never routed into another game's folder
let takenRoot = "\(dc8)/Drive/AetherNX"
for name in [CloudFolders.folderName(managedGame.name), CloudFolders.folderName(managedGame.name) + " [\(title)]"] { put("\(takenRoot)/\(name)/.aethernx-title", "0100000000990099\n") }
let takenPlan = AppModel.planCloudFolders([managedGame], .init(folder: googleRoot, automatic: "", googleBase: "\(dc8)/Drive", fallbackOn: false), domain: { _ in dc8Domain })
expect(takenPlan.isEmpty && CloudSaves.setting(domain: dc8Domain) == .unset
       && (try? String(contentsOfFile: "\(takenRoot)/\(CloudFolders.folderName(managedGame.name))/.aethernx-title", encoding: .utf8)) == "0100000000990099\n",
       "a game whose folder names are other games' is not routed into one of them (\(takenPlan))")
CloudSaves.routes(domain: dc8Domain, primary: nil, fallback: nil); forget(dc8Domain)

// D-A1: pictures are re-encoded as JPEG or PNG, at most 1024 pixels on a side, named after their kind; anything else is no picture
func pictureData(width: Int, height: Int, alpha: Bool, type: String) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: alpha ? 0.5 : 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let out = NSMutableData()
    let destination = CGImageDestinationCreateWithData(out, type as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return out as Data
}
func pictureSize(_ data: Data) -> (Int, Int) {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return (0, 0) }
    return (image.width, image.height)
}
if let transparent = ArtworkStore.picture(from: pictureData(width: 2048, height: 1024, alpha: true, type: "public.png")) {
    expect(transparent.fileExtension == "png" && pictureSize(transparent.data) == (1024, 512), "a large transparent picture: PNG, 1024 on its longer side \(pictureSize(transparent.data))")
} else { expect(false, "a PNG is a picture") }
if let opaque = ArtworkStore.picture(from: pictureData(width: 300, height: 200, alpha: false, type: "public.tiff")) {
    expect(opaque.fileExtension == "jpg" && pictureSize(opaque.data) == (300, 200) && opaque.data.starts(with: [0xFF, 0xD8, 0xFF]),
           "an opaque TIFF is saved as a JPEG of its own size")
} else { expect(false, "a TIFF is a picture") }
let pdf = NSMutableData()
var pdfBox = CGRect(x: 0, y: 0, width: 200, height: 200)
if let consumer = CGDataConsumer(data: pdf), let pdfContext = CGContext(consumer: consumer, mediaBox: &pdfBox, nil) {
    pdfContext.beginPDFPage(nil); pdfContext.fill(pdfBox); pdfContext.endPDFPage(); pdfContext.closePDF()
}
expect(pdf.length > 0 && ArtworkStore.picture(from: pdf as Data) == nil, "a PDF is no picture for the cache or the game's folder")
expect(ArtworkStore.picture(from: Data(repeating: 0x41, count: 4096)) == nil, "nor is anything else")

final class ArtworkAnswers: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [OnlineArt?]
    private(set) var asked = 0
    init(_ answers: [OnlineArt?]) { self.answers = answers }
    func next() -> OnlineArt? { lock.withLock { asked += 1; return answers.isEmpty ? nil : answers.removeFirst() } }
    var count: Int { lock.withLock { asked } }
}
@MainActor func artworkChecks() async {
    UserDefaults.standard.register(defaults: [Pref.downloadArtwork: true, Pref.setupCompleted: true])   // the registration domain: nothing is written
    var found = OnlineArt()
    found.source = "check"; found.hasIcon = true; found.iconFile = "icon.png"; found.format = OnlineArt.currentFormat
    let answers = ArtworkAnswers([nil, found])
    let store = ArtworkStore(folder: URL(filePath: "\(root)/artwork-cache"), monitorsNetwork: false)
    store.fetcher = { _, _, folder in
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return answers.next()
    }
    func settle(_ count: Int) async { for _ in 0..<200 where answers.count < count { try? await Task.sleep(for: .milliseconds(10)) }; try? await Task.sleep(for: .milliseconds(50)) }
    store.request(game)
    await settle(1)
    expect(answers.count == 1 && store.info(for: game) == nil, "a lookup that reached no service records nothing")
    store.request(game)
    await settle(2)
    expect(answers.count == 1, "and it is not asked again at once")
    store.retryUnreachableAfter = 0
    store.request(game)
    await settle(2)
    expect(answers.count == 2 && store.info(for: game)?.source == "check", "but once the wait is over (or the network is back), it is asked for again (\(answers.count) lookups)")
    expect(store.icon(for: game)?.hasSuffix("/\(title)/icon.png") == true, "a picture is found by the name it was saved with \(store.icon(for: game) ?? "none")")
    var old = found
    old.format = nil
    expect(!old.isCurrent && found.isCurrent, "pictures saved as the services sent them are asked for again")
}
await artworkChecks()

// N5, then M3 of the apps audit of 2026-12-19: a phone set to install without asking does so only on the device the person allowed for it, by
// its UDID. Its name decides nothing: iOS gives an app "iPhone", and a second device may be called "iPhone" too
let ownPhone = AppleDevice(udid: "U1", identifier: "iPhone17,1", name: "iPhone", model: "iPhone", kind: "iPhone", os: "26.0", connection: "network", paired: true)
var otherPhone = ownPhone
otherPhone.udid = "U2"
var allowedPhone = PairedPhone(id: "P1", name: "Jane's iPhone", token: "t", paired: Date(), installsWithoutAsking: true, key: Data(repeating: 1, count: 32), keyID: "k",
                               installDevice: "U1")
expect(allowedPhone.autoInstalls(on: ownPhone.udid) && !allowedPhone.autoInstalls(on: otherPhone.udid),
       "two devices both named \"iPhone\": only the one allowed installs without asking")
expect(CompanionHost.device(named: "iPhone", kind: "iPhone", approved: "U1", chosen: otherPhone, among: [otherPhone, ownPhone])?.udid == "U1",
       "the request of a phone with a device allowed goes to that device, not to the one chosen in Settings")
expect(CompanionHost.device(named: "iPhone", kind: "iPad", approved: "U1", chosen: nil, among: [otherPhone, ownPhone]) == nil,
       "an iPad's request never goes to the iPhone allowed for another request")
allowedPhone.installDevice = nil
expect(!allowedPhone.autoInstalls(on: ownPhone.udid), "turned on in Settings with no device allowed yet: asked at the Mac once")

// N8: the updater takes a release signed with the publisher's Developer ID Application certificate and notarized; the requirement compiles, as csreq reads it too
var compiledRequirement: SecRequirement?
expect(SecRequirementCreateWithString(UpdateCenter.publisherRequirement as CFString, [], &compiledRequirement) == errSecSuccess, "the publisher requirement compiles")
for part in [#"certificate 1[field.1.2.840.113635.100.6.2.6]"#, #"certificate leaf[field.1.2.840.113635.100.6.1.13]"#, #"leaf[subject.OU] = "6KV8L8WQ9D""#, "notarized",
             #"identifier "io.github.icosisenpai.aethernx""#] {
    expect(UpdateCenter.publisherRequirement.contains(part), "the requirement asks for \(part)")
}
let csreq = await CommandRunner.capture(executable: URL(filePath: "/usr/bin/csreq"), arguments: ["-r", "=" + UpdateCenter.publisherRequirement, "-b", "/dev/null"], directory: nil)
expect(csreq.status == 0, "csreq compiles it (\(csreq.stderr.trimmingCharacters(in: .whitespacesAndNewlines)))")

// N9: the release page and downloads GitHub's answer names are the project's own on https://github.com, and nothing else is opened
for (url, under, ok) in [("https://github.com/iCosiSenpai/AetherNX/releases/tag/v1.4.0", "/iCosiSenpai/AetherNX/releases", true),
                         ("https://github.com/iCosiSenpai/AetherNX/releases/download/v1.4.0/AetherNX-1.4.0.zip", "/iCosiSenpai/AetherNX/releases/download/", true),
                         ("http://github.com/iCosiSenpai/AetherNX/releases/tag/v1", "/iCosiSenpai/AetherNX/releases", false),
                         ("https://github.com.example.net/iCosiSenpai/AetherNX/releases/tag/v1", "/iCosiSenpai/AetherNX/releases", false),
                         ("https://example.net/iCosiSenpai/AetherNX/releases/tag/v1", "/iCosiSenpai/AetherNX/releases", false),
                         ("file:///Applications/Calculator.app", "/iCosiSenpai/AetherNX/releases", false),
                         ("https://github.com/iCosiSenpai/AetherNX/releases/../../evil/repo", "/iCosiSenpai/AetherNX/releases", false),
                         ("https://user@github.com/iCosiSenpai/AetherNX/releases/tag/v1", "/iCosiSenpai/AetherNX/releases", false),
                         ("https://github.com:8443/iCosiSenpai/AetherNX/releases/tag/v1", "/iCosiSenpai/AetherNX/releases", false),
                         ("https://github.com/iCosiSenpai/AetherNXEvil/releases", "/iCosiSenpai/AetherNX/releases", false),
                         ("https://github.com/iCosiSenpai/AetherNX/releases/%2e%2e/%2e%2e/evil", "/iCosiSenpai/AetherNX/releases", false)] {
    expect(UpdateCenter.isProjectURL(URL(string: url)!, under: under) == ok, "\(url) is \(ok ? "" : "not ")opened")
}

// N9: the new version, opened once this one has quit, makes a marker; without it (it did not open, or did not start in time) the previous version is put back and opened
let ended = Process()
ended.executableURL = URL(filePath: "/usr/bin/true")
try ended.run(); ended.waitUntilExit()
func relaunchCase(_ name: String, opener script: String) async -> (app: String, failed: String, keptGone: Bool, opened: String) {
    let base = "\(root)/relaunch/\(name)"
    let made = "\(base)/made", app = "\(base)/Applications/AetherNX.app", previous = "\(made)/previous/AetherNX.app"
    put("\(app)/version", "new"); put("\(previous)/version", "old")
    let opener = "\(base)/open"
    put(opener, "#!/bin/sh\necho \"$@\" >> \"\(base)/opened\"\n" + script)
    _ = chmod(opener, 0o755)
    _ = await CommandRunner.capture(executable: URL(filePath: "/bin/sh"), arguments: ["-c", UpdateCenter.relaunchScript, app, String(ended.processIdentifier), previous,
                                                                                       "\(made)/\(UpdateCenter.startedMarker)", opener, "4"], directory: nil)
    return (read("\(app)/version"), read("\(made)/previous/failed.app/version"), !fm.fileExists(atPath: made), read("\(base)/opened"))
}
let startedCase = await relaunchCase("starts", opener: "[ \"$1\" = --env ] && : > \"${2#AETHERNX_UPDATE_STARTED=}\"\nexit 0\n")
expect(startedCase.app == "new" && startedCase.keptGone, "a new version that starts stays, and the previous one is removed (\(startedCase))")
let refused = await relaunchCase("refused", opener: "[ \"$1\" = --env ] && exit 1\nexit 0\n")
expect(refused.app == "old" && refused.failed == "new" && refused.opened.hasSuffix("/Applications/AetherNX.app\n"),
       "one that does not open is set aside, and the previous one is put back and opened (\(refused))")
let silent = await relaunchCase("silent", opener: "exit 0\n")
expect(silent.app == "old" && silent.failed == "new", "as is one that opens and never says it started (\(silent))")
let elsewhereBase = "\(root)/relaunch/elsewhere"
put("\(elsewhereBase)/Applications/AetherNX.app/version", "new"); put("\(elsewhereBase)/kept/AetherNX.app/version", "kept")
put("\(elsewhereBase)/open", "#!/bin/sh\necho \"$@\" >> \"\(elsewhereBase)/opened\"\nexit 0\n"); _ = chmod("\(elsewhereBase)/open", 0o755)
_ = await CommandRunner.capture(executable: URL(filePath: "/bin/sh"), arguments: ["-c", UpdateCenter.relaunchScript, "\(elsewhereBase)/Applications/AetherNX.app",
                                                                                   String(ended.processIdentifier), "\(elsewhereBase)/kept/AetherNX.app", "\(elsewhereBase)/started",
                                                                                   "\(elsewhereBase)/open", "2"], directory: nil)
expect(read("\(elsewhereBase)/kept/AetherNX.app/version") == "kept" && read("\(elsewhereBase)/Applications/AetherNX.app/version") == "new"
       && read("\(elsewhereBase)/opened").hasSuffix("/Applications/AetherNX.app\n"), "a previous version given at any other place is neither moved nor removed: the app is only opened")
let markerFolder = "\(root)/relaunch/marker"
try? fm.createDirectory(atPath: markerFolder, withIntermediateDirectories: true)
UpdateCenter.reportStarted(environment: [UpdateCenter.startedVariable: "\(markerFolder)/started"])
UpdateCenter.reportStarted(environment: [UpdateCenter.startedVariable: "\(markerFolder)/other"])
UpdateCenter.reportStarted(environment: [UpdateCenter.startedVariable: "relative/started"])
UpdateCenter.reportStarted(environment: [UpdateCenter.startedVariable: "\(markerFolder)/missing/started"])
expect(entries(markerFolder) == ["started"], "the new version makes the marker it is given, and nothing else \(entries(markerFolder))")

// D-O4: one presence loop for every game started online: it shows the game started last, and offline only once none runs
let secondGame = scanGame(#"{"id": "/l/second", "kind": "packages", "title_id": "0100000000880000", "name": "Second", "folder": "/l/second"}"#)
final class Running: @unchecked Sendable { var first = true, second = true }
@MainActor func presenceChecks() async {
    let server = FakeNextendo()
    let account = NextendoAccount(defaults: nextendoDefaults, store: MemoryNextendoSessionStore(signedIn(expires: 3000)), send: server.send)
    account.presenceDelays = (.milliseconds(20), .milliseconds(60))
    let running = Running()
    account.follow(game) { running.first }
    try? await Task.sleep(for: .milliseconds(5))
    account.follow(secondGame) { running.second }
    func presence() -> [String] { server.bodies.filter { $0.hasPrefix("/api/presence") } }
    try? await Task.sleep(for: .milliseconds(250))
    expect(presence().last?.contains("0100000000880000") == true && !presence().contains { $0.contains(#""status":0"#) }, "two games online: the one started last is shown \(presence())")
    running.second = false
    try? await Task.sleep(for: .milliseconds(250))
    expect(presence().last?.contains(title.lowercased()) == true && !presence().contains { $0.contains(#""status":0"#) },
           "the second game ended: the first is shown, and the player is not shown offline while it plays \(presence())")
    running.first = false
    try? await Task.sleep(for: .milliseconds(300))
    expect(presence().filter { $0.contains(#""status":0"#) }.count == 1 && presence().last?.contains(#""status":0"#) == true, "once none runs, offline once \(presence())")

    // N11: online play turned off is not a sign-out, but nothing of the sign-in stays in memory; on again, it is read back
    account.setOn(false)
    expect(account.session == nil && !account.isSignedIn, "online play off: the sign-in is not in memory")
    account.setOn(true)
    expect(account.isSignedIn, "on again: the sign-in kept in the store is read back")
}
await presenceChecks()

// N11: the sign-in goes to the data protection keychain when the app may use it, else to the file keychain; one an earlier version kept there moves over
final class FakeKeychain: @unchecked Sendable {
    private let lock = NSLock()
    var allowsDataProtection: Bool
    private(set) var items: [String: Data] = [:]
    init(allowsDataProtection: Bool) { self.allowsDataProtection = allowsDataProtection }
    func put(_ data: Data, dataProtection: Bool) { lock.withLock { items[dataProtection ? "dp" : "file"] = data } }
    var kinds: [String] { lock.withLock { items.keys.sorted() } }
    private func which(_ query: [String: Any]) -> String? {
        let dp = query[kSecUseDataProtectionKeychain as String] as? Bool == true
        return dp && !allowsDataProtection ? nil : dp ? "dp" : "file"
    }
    var calls: KeychainCalls {
        KeychainCalls(
            copy: { query in self.lock.withLock { guard let k = self.which(query) else { return (errSecMissingEntitlement, nil) }; return self.items[k].map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil) } },
            add: { item in self.lock.withLock { guard let k = self.which(item) else { return errSecMissingEntitlement }; if self.items[k] != nil { return errSecDuplicateItem }; self.items[k] = item[kSecValueData as String] as? Data; return errSecSuccess } },
            update: { query, changes in self.lock.withLock { guard let k = self.which(query) else { return errSecMissingEntitlement }; guard self.items[k] != nil else { return errSecItemNotFound }; self.items[k] = changes[kSecValueData as String] as? Data; return errSecSuccess } },
            delete: { query in self.lock.withLock { guard let k = self.which(query) else { return errSecMissingEntitlement }; return self.items.removeValue(forKey: k) != nil ? errSecSuccess : errSecItemNotFound } })
    }
}
let keptSession = signedIn(expires: 3000)
let fileOnly = FakeKeychain(allowsDataProtection: false)
let fileStore = KeychainNextendoSessionStore(bundleID: "studio.check", keychain: fileOnly.calls)
fileStore.save(keptSession)
expect(fileOnly.kinds == ["file"] && fileStore.usesDataProtection == false && !fileStore.saveFailed && fileStore.load() == keptSession,
       "an app the data protection keychain refuses keeps the sign-in in the file keychain \(fileOnly.kinds)")
let upgraded = FakeKeychain(allowsDataProtection: true)
upgraded.put(try JSONEncoder().encode(keptSession), dataProtection: false)
let movingStore = KeychainNextendoSessionStore(bundleID: "studio.check", keychain: upgraded.calls)
expect(movingStore.load() == keptSession && upgraded.kinds == ["dp"], "one that may use it finds a sign-in an earlier version kept, and moves it over \(upgraded.kinds)")
movingStore.save(nil)
expect(upgraded.kinds.isEmpty, "Sign Out removes it")


// MARK: The four themes: the choice, its migration, and the facts the themes write

let themeDefaults = UserDefaults(suiteName: "\(checkPreferences)/studio-check.theme")!
themeDefaults.removeObject(forKey: StudioTheme.key)
expect(StudioTheme.stored(in: themeDefaults) == .none && StudioTheme.stored(in: themeDefaults).effective == .applePremium,
       "no choice yet (a new person, or an update from a version without themes): Apple Premium is shown, nothing is written")
themeDefaults.set("someFutureTheme", forKey: StudioTheme.key)
expect(StudioTheme.stored(in: themeDefaults) == .unknown("someFutureTheme") && StudioTheme.stored(in: themeDefaults).effective == .applePremium,
       "a theme of a later version: the proposed one shows")
expect(themeDefaults.string(forKey: StudioTheme.key) == "someFutureTheme", "and the unknown value is left where it is, for that version")
for theme in StudioTheme.allCases {
    StudioTheme.choose(theme, in: themeDefaults)
    expect(StudioTheme.stored(in: themeDefaults) == .chosen(theme) && StudioTheme.effective(themeDefaults.string(forKey: StudioTheme.key)) == theme, "\(theme.displayName) is kept as chosen")
}
expect(StudioTheme.allCases.map(\.rawValue) == ["applePremium", "nextGenConsole", "luxuryGaming", "neoJapanese"], "the stored IDs are the stable ones")
expect(StudioTheme.allCases.map(\.displayName) == ["Apple Premium", "Next-Gen Console", "Luxury Gaming", "Neo Japanese"], "the boards' names")
expect(Set(StudioTheme.allCases.map(\.shortcut)).count == 4, "one shortcut per theme")
expect([StudioRoute.home, .library, .favorites, .recents].map(\.menuNumber) == [1, 2, 3, 4], "⌘1 to ⌘4: Home, Library, Favorites, Recents")
themeDefaults.removeObject(forKey: StudioTheme.key)
CFPreferencesAppSynchronize("\(checkPreferences)/studio-check.theme" as CFString)

expect(GameFacts.playTime(seconds: 32 * 3600 + 18 * 60) == "32 h 18 min" && GameFacts.playTime(seconds: 36 * 3600 + 2 * 60) == "36 h 02 min",
       "play time in hours and two-digit minutes")
expect(GameFacts.playTime(seconds: 45 * 60) == "45 min" && GameFacts.playTime(seconds: 30) == nil, "under an hour, and nothing for less than a minute")
var rome = Calendar(identifier: .gregorian); rome.timeZone = TimeZone(identifier: "Europe/Rome")!
let factsNow = ISO8601DateFormatter().date(from: "2026-12-18T12:00:00+01:00")!
let lastNight = ISO8601DateFormatter().date(from: "2026-12-17T21:40:00+01:00")!
expect(GameFacts.day(lastNight, now: factsNow, calendar: rome, locale: Locale(identifier: "en_US"), withTime: false) == "Yesterday", "played last night: Yesterday")
expect(GameFacts.day(lastNight, now: factsNow, calendar: rome, locale: Locale(identifier: "en_GB"), withTime: true) == "Yesterday, 21:40", "with the time")
expect(GameFacts.day(factsNow.addingTimeInterval(-3600), now: factsNow, calendar: rome, locale: Locale(identifier: "en_US"), withTime: false) == "Today", "an hour ago: Today")
expect(s2.platformName == "Nintendo Switch 2" && s1.platformName == "Nintendo Switch", "the platform from the title ID")

expect(StudioPresentation.initials("MacSenpai") == "MS" && StudioPresentation.initials("Ada Lovelace") == "AL" && StudioPresentation.initials("player") == "P",
       "an avatar's two letters")

// A picture placed as CSS places a background: cover, then the spare part shared by the position
let cover = ArtworkImage(path: nil, mode: .cover, position: .css(50, 20)).place(CGSize(width: 1080, height: 1080), in: CGSize(width: 1115, height: 412))
expect(abs(cover.width - 1115) < 0.01 && abs(cover.minY - (412 - 1115) * 0.2) < 0.01 && cover.minX == 0, "cover at 50% 20%: full width, 20% of the spare height above \(cover)")
let fit = ArtworkImage(path: nil, mode: .fit, position: .center).place(CGSize(width: 442, height: 577), in: CGSize(width: 600, height: 535))
expect(abs(fit.height - 535) < 0.01 && abs(fit.width - 442 * 535 / 577) < 0.01, "fit keeps the whole picture \(fit)")

// The open panel's size an older Add Games panel stored (1313 points wide): forgotten once, and only once (G01)
let panelDefaults = UserDefaults(suiteName: "\(checkPreferences)/studio-check.panel")!
panelDefaults.set("{1313, 448}", forKey: "NSNavPanelExpandedSizeForOpenMode")
StudioPanel.forgetStoredSize(in: panelDefaults)
expect(panelDefaults.object(forKey: "NSNavPanelExpandedSizeForOpenMode") == nil && panelDefaults.bool(forKey: StudioPanel.sizeResetKey),
       "the stored panel size is forgotten, and the reset recorded")
panelDefaults.set("{900, 520}", forKey: "NSNavPanelExpandedSizeForOpenMode")   // a size the person gave the panel later
StudioPanel.forgetStoredSize(in: panelDefaults)
expect(panelDefaults.string(forKey: "NSNavPanelExpandedSizeForOpenMode") == "{900, 520}", "a size made after the reset is the person's: kept")
expect(!StudioPanel.sizeResetKey.contains(".") && !PreferencesPane.key.contains(".") && !ApplePremium.sidebarExpandedKey.contains("."),
       "the new defaults keys have no dot (a dotted @AppStorage key redraws without end)")

// Settings is a place of the window: Back returns where it was opened from, and the pane is kept
let settingsDefaults = UserDefaults(suiteName: "\(checkPreferences)/studio-check.settings")!
let settingsSelection = StudioSelection(defaults: settingsDefaults)
settingsSelection.route = .favorites
settingsSelection.route = .settings
settingsSelection.settingsPane = .updates
settingsSelection.leaveSettings()
expect(settingsSelection.route == .favorites && !StudioRoute.settings.showsGames, "Back from Settings goes to the place it was opened from")
expect(StudioSelection(defaults: settingsDefaults).settingsPane == .updates, "Settings opens at the pane it was left at")

// MARK: Motion and the setup's walk

expect(MotionGate.level(preference: .full, reduceMotion: false, lowPower: false, thermal: .nominal) == .full, "full motion by default")
expect(MotionGate.level(preference: .full, reduceMotion: true, lowPower: false, thermal: .nominal) == .reduced, "Reduce Motion reduces it")
expect(MotionGate.level(preference: .full, reduceMotion: false, lowPower: true, thermal: .nominal) == .reduced, "Low Power Mode reduces it")
expect(MotionGate.level(preference: .full, reduceMotion: false, lowPower: false, thermal: .serious) == .reduced
       && MotionGate.level(preference: .full, reduceMotion: false, lowPower: false, thermal: .critical) == .reduced
       && MotionGate.level(preference: .full, reduceMotion: false, lowPower: false, thermal: .fair) == .full, "a hot Mac reduces it, a warm one does not")
expect(MotionGate.level(preference: .off, reduceMotion: true, lowPower: true, thermal: .critical) == .off
       && MotionGate.level(preference: .reduced, reduceMotion: false, lowPower: false, thermal: .nominal) == .reduced, "the setting is never raised")
expect(MotionGate.Level(stored: nil) == .full && MotionGate.Level(stored: "reduced") == .reduced && MotionGate.Level(stored: "off") == .off
       && MotionGate.Level(stored: "later") == .full && MotionGate.Level.off.stored == "off", "the Motion setting as stored")
expect(MotionGate.ambientRuns(level: .full, windowVisible: true, miniaturized: false, appActive: true, gameRunning: false), "ambient motion runs in a window that is seen")
for (what, visible, miniaturized, active, game, level) in [("occluded or ordered out", false, false, true, false, MotionGate.Level.full),
                                                            ("miniaturized", true, true, true, false, .full), ("in an inactive app", true, false, false, false, .full),
                                                            ("while a game runs", true, false, true, true, .full), ("with reduced motion", true, false, true, false, .reduced),
                                                            ("with motion off", true, false, true, false, .off)] {
    expect(!MotionGate.ambientRuns(level: level, windowVisible: visible, miniaturized: miniaturized, appActive: active, gameRunning: game), "and stops \(what)")
}
expect(MotionGate.themeAmbientRuns(ambientRuns: true, inputRecent: true) && !MotionGate.themeAmbientRuns(ambientRuns: true, inputRecent: false)
       && !MotionGate.themeAmbientRuns(ambientRuns: false, inputRecent: true), "a theme's ambient motion needs the gate open and some input lately")
expect(!MotionGate.themeAmbientRuns(ambientRuns: true, inputRecent: true, covered: true), "and holds while the setup's stage covers the theme")
let lastInput = ContinuousClock.now
expect(!MotionGate.settled(since: lastInput, now: lastInput.advanced(by: .seconds(599))) && MotionGate.settled(since: lastInput, now: lastInput.advanced(by: .seconds(600))),
       "a theme's ambient motion settles to a still frame ten minutes after the last input")
for theme in StudioTheme.allCases {
    let tokens = ThemeMotion.tokens(for: theme)
    let off = tokens.resolved(for: .off), reduced = tokens.resolved(for: .reduced), full = tokens.resolved(for: .full)
    expect(off.quick == nil && off.standard == nil && off.page == nil && off.emphasis == nil && off.pageMove == nil && off.entrance == nil && off.ambient == nil,
           "\(theme.rawValue): Motion off animates nothing")
    expect(reduced.quick != nil && reduced.page != nil && reduced.pageMove == .crossFade && reduced.entrance == nil && reduced.ambient == nil,
           "\(theme.rawValue): reduced motion cross-fades, nothing travels, nothing runs on its own")
    expect(full.page != nil && full.pageMove != nil && full.entrance != nil, "\(theme.rawValue): full motion has its page move and its entrance")
    expect(full.ambient == theme.ambientKind && ThemeMotion.tokens(for: theme, light: .off).ambient == nil,
           "\(theme.rawValue): its own ambient light at full strength, none when the setting is off")
    if case .spring = full.pageMove?.curve {
        expect(theme == .nextGenConsole, "\(theme.rawValue): only Next-Gen Console's pages overshoot")
    }
    expect(full.entrance?.bounce == nil || theme == .nextGenConsole, "\(theme.rawValue): no part of a page bounces outside Next-Gen Console")
}
expect(PageMove.crossFade.arrive == .zero && PageMove.crossFade.leave == .zero && PageMove.crossFade.arriveScale == 1 && PageMove.crossFade.leaveScale == 1,
       "the reduced page move only fades")
expect(ThemeMotion.tokens(for: .neoJapanese).pageMove?.arrive.width ?? 0 > 0, "Neo Japanese turns its pages: the new one comes from the right")
for theme in StudioTheme.allCases {
    let move = ThemeMotion.tokens(for: theme).pageMove
    expect(move?.leave == .zero && move?.leaveScale == 1 && (move?.leaveDuration ?? 1) < (move?.duration ?? 0),
           "\(theme.rawValue): the old page only fades, and faster than the new one arrives")
}

let setupDomain = "\(checkPreferences)/studio-check.setup"
let setupDefaults = UserDefaults(suiteName: setupDomain)!
for key in [Pref.setupStep, Pref.setupArtwork, Pref.downloadArtwork] { setupDefaults.removeObject(forKey: key) }
expect(SetupStep.keys < SetupStep.library && SetupStep.allCases.count == 9 && SetupStep.allCases.first == .welcome && SetupStep.allCases.last == .done,
       "nine steps, the keys before the library so the first scan can read packages with them")
let walk = SetupFlow(mode: .firstRun, defaults: setupDefaults)
expect(walk.step == .welcome && walk.visited == [.welcome] && !walk.canClose && !walk.showsTheme, "a first run starts at Welcome, cannot be closed, draws no theme yet")
walk.go(to: .network)
walk.go(to: .engine)
expect(setupDefaults.integer(forKey: Pref.setupStep) == SetupStep.engine.rawValue && walk.direction == 1, "a first run keeps where it is")
setupDefaults.set(false, forKey: Pref.downloadArtwork)   // the setting as it stands (the registration domain answers true for every suite)
walk.downloadsArtwork = true
expect(setupDefaults.bool(forKey: Pref.setupArtwork) && !setupDefaults.bool(forKey: Pref.downloadArtwork),
       "the artwork choice is held until Done, not written as the setting (D-6)")
let resumed = SetupFlow(mode: .firstRun, defaults: setupDefaults)
expect(resumed.step == .engine && resumed.downloadsArtwork && resumed.visited == [.welcome, .network, .engine], "quit and opened again, it goes on where it was")
expect(resumed.canJump(to: .network) && !resumed.canJump(to: .keys), "a first run's rail goes back to a visited step, not ahead")
expect(walk.isFirstVisit, "a step seen for the first time plays its one-time flourishes")
walk.go(to: .network)
expect(walk.direction == -1 && walk.visited.contains(.engine), "back: the content travels the other way, and the steps seen stay seen")
expect(!walk.isFirstVisit, "a step seen again in the walk is there at rest")
walk.go(to: .theme)
expect(walk.isFirstVisit, "and a new one plays them again")
expect(walk.showsTheme, "from the Theme step on, the theme is drawn under the stage")
SetupFlow.forgetWalk(in: setupDefaults)
expect(setupDefaults.object(forKey: Pref.setupStep) == nil && setupDefaults.object(forKey: Pref.setupArtwork) == nil, "Done forgets the walk")
setupDefaults.set(true, forKey: Pref.downloadArtwork)
let again = SetupFlow(mode: .again, defaults: setupDefaults)
expect(again.step == .welcome && again.canClose && again.canJump(to: .done) && again.showsTheme && again.downloadsArtwork,
       "a walk again starts from the current settings, can be closed and jumps anywhere")
again.downloadsArtwork = false
expect(!setupDefaults.bool(forKey: Pref.downloadArtwork) && setupDefaults.object(forKey: Pref.setupStep) == nil,
       "and writes the artwork choice at once, as Settings does, without keeping a place")
for key in [Pref.setupStep, Pref.setupArtwork, Pref.downloadArtwork] { setupDefaults.removeObject(forKey: key) }
CFPreferencesAppSynchronize(setupDomain as CFString)

// MARK: The apps audit of 2026-12-19 (plan-context/research/mandate-2026-12-19/audit-apps.md)

// M1: a queued build that asks first stops the queue until it is answered
expect(AppModel.queueMayStart(paused: false, pendingDevice: false, jobRunning: false, asking: false, queued: 2), "the queue starts its next build")
expect(!AppModel.queueMayStart(paused: false, pendingDevice: false, jobRunning: false, asking: true, queued: 2),
       "a question on screen (a large engine download, Time Machine snapshots) holds the queue: the next build does not take its place")
expect(!AppModel.queueMayStart(paused: true, pendingDevice: false, jobRunning: false, asking: false, queued: 1)
       && !AppModel.queueMayStart(paused: false, pendingDevice: false, jobRunning: true, asking: false, queued: 1)
       && !AppModel.queueMayStart(paused: false, pendingDevice: true, jobRunning: false, asking: false, queued: 1)
       && !AppModel.queueMayStart(paused: false, pendingDevice: false, jobRunning: false, asking: false, queued: 0), "nor after a stop, during a job or a device list, or with nothing queued")
expect(AppModel.QueuedBuild(gameID: "g", gameName: "G", target: .mac).confirmed == false, "a queued build asks its questions when it starts, unless it was answered")

// M2: quitting waits for a removal or a copy to end, and for a job only until the kill delay
expect(AppDelegate.waitsBeforeQuitting(jobRunning: false, beforeDeadline: false, fileWork: true), "a removal under way is finished before AetherNX quits, however long")
expect(AppDelegate.waitsBeforeQuitting(jobRunning: true, beforeDeadline: true, fileWork: false) && !AppDelegate.waitsBeforeQuitting(jobRunning: true, beforeDeadline: false, fileWork: false),
       "a stopped job is waited for until the kill delay")
expect(!AppDelegate.waitsBeforeQuitting(jobRunning: false, beforeDeadline: true, fileWork: false), "nothing running: it quits")

// M4: a mod is copied under a hidden name and renamed into place; a copy that fails leaves nothing
let m4Root = "\(root)/mods-m4"
let m4Mods = "\(m4Root)/Mods"
try? fm.removeItem(atPath: m4Root)
put("\(m4Root)/src/GoodMod/romfs/Data/a.bin", "a")
put("\(m4Root)/src/BadMod/romfs/Data/a.bin", "a")
put("\(m4Root)/src/BadMod/romfs/Data/b.bin", "b")
try? fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: "\(m4Root)/src/BadMod/romfs/Data/b.bin")   // unreadable: the copy fails half-way
let m4Failures = ModInstaller.install([URL(filePath: "\(m4Root)/src/GoodMod"), URL(filePath: "\(m4Root)/src/BadMod")], into: m4Mods)
let m4Left = ((try? fm.contentsOfDirectory(atPath: m4Mods)) ?? []).sorted()
expect(m4Failures.count == 1 && m4Left == ["GoodMod"], "a mod that copies is in place, one that fails half-way leaves no folder, visible or partial \(m4Left)")
expect(ModInstaller.partialFolder(for: URL(filePath: "/x/Mods/Big Mod")).lastPathComponent == ".Big Mod.partial", "the copy's hidden name, which the mods list skips")
try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: "\(m4Root)/src/BadMod/romfs/Data/b.bin")
try? fm.removeItem(atPath: m4Root)

// M5: the stage covers the theme until the hand-off; Increase Contrast and Reduce Transparency are taken
expect(SetupStage.veil(handingOff: false) == 1 && SetupStage.veil(handingOff: true) == 0, "no theme ghosting behind the setup: the stage is opaque until the hand-off")
for skin in [SetupSkin.aether] + StudioTheme.allCases.map(SetupSkin.theme) {
    let contrasted = skin.adjusted(contrast: .increased, reduceTransparency: false)
    let solid = skin.adjusted(contrast: .standard, reduceTransparency: true)
    expect(contrasted.secondaryOpacity > skin.secondaryOpacity && contrasted.line != skin.line && contrasted.card != skin.card,
           "\(skin.kind): Increase Contrast makes secondary text, hairlines and cards stronger")
    expect(solid.card != skin.card && solid.secondaryOpacity == skin.secondaryOpacity, "\(skin.kind): Reduce Transparency makes the cards solid")
    expect(skin.adjusted(contrast: .standard, reduceTransparency: false) == skin, "\(skin.kind): neither setting, the skin as it is")
}

// Setup step changes within budget: every part of a change fits one short window (spec §3.1)
for kind in [SetupSkin.Kind.aether] + StudioTheme.allCases.map(SetupSkin.Kind.theme) {
    for direction in [1, -1] {
        let entrance = SetupStage.entrance(kind, direction: direction)
        expect(entrance.duration <= SetupStage.changeWindow && entrance.stagger == 0,
               "\(kind) \(direction > 0 ? "forward" : "back"): the parts arrive together within \(SetupStage.changeWindow) s")
    }
}
expect(SetupStage.entrance(.aether, direction: 1).duration > SetupStage.entrance(.aether, direction: -1).duration, "forward arrives a little slower than back")

// L7: VoiceOver hears the new step
expect(SetupStage.announcement(.engine) == "Step 3 of 9: Engine" && SetupStage.announcement(.done) == "Step 9 of 9: Done", "a step change is announced: \(SetupStage.announcement(.engine))")

// What's New (State/WhatsNew.swift): which releases a launch shows, and which version it records as seen
func version(_ text: String) -> ReleaseVersion { ReleaseVersion(text)! }
let catalogue = [version("2.1.0"), version("2.2.0")]
expect(version("2.10.0") > version("2.9.0") && version("2.2") == version("2.2.0") && ReleaseVersion("2.x") == nil, "versions compare by their numbers")
let firstRunPlan = WhatsNewPolicy.plan(current: version("2.2.0"), lastSeen: nil, setupCompleted: false, catalogue: catalogue)
expect(firstRunPlan == WhatsNewPlan(show: [], record: version("2.2.0")), "a first run shows nothing and records its version as seen")
let fromLastPlan = WhatsNewPolicy.plan(current: version("2.2.0"), lastSeen: nil, setupCompleted: true, catalogue: catalogue)
expect(fromLastPlan == WhatsNewPlan(show: [version("2.2.0")], record: version("2.2.0")),
       "an update from 2.1.0 (completed setup, no record) shows 2.2.0 and records it")
let skippedPlan = WhatsNewPolicy.plan(current: version("2.2.0"), lastSeen: version("2.0.0"), setupCompleted: true, catalogue: catalogue)
expect(skippedPlan.show == [version("2.2.0"), version("2.1.0")] && skippedPlan.record == version("2.2.0"),
       "an install that skipped versions sees each version's highlights, newest first")
let sameVersion = WhatsNewPolicy.plan(current: version("2.2.0"), lastSeen: version("2.2.0"), setupCompleted: true, catalogue: catalogue)
expect(sameVersion == WhatsNewPlan(show: [], record: nil), "the same version shows nothing and leaves the record")
let downgrade = WhatsNewPolicy.plan(current: version("2.1.0"), lastSeen: version("2.2.0"), setupCompleted: true, catalogue: catalogue)
expect(downgrade == WhatsNewPlan(show: [], record: nil), "a downgrade shows nothing and keeps the newer record")
let reopened = WhatsNewPolicy.reopen(current: version("2.1.5"), catalogue: catalogue)
expect(reopened == [version("2.1.0")], "Help reopens the newest release the build has, when it has no entry of its own")
expect(ReleaseNotesText.section(of: version("2.1.0"), in: "# Changelog\n\n## 2.1.0\n\nOne.\n- two\n\n## 2.0.0\n\nOld.\n") == "One.\n- two",
       "the notes of a version are its section of the changelog")
expect(ReleaseNotesText.section(of: version("2.2.0"), in: "## 2.1.0\n\nOne.\n") == nil, "a version the changelog lacks has no notes")
expect(WhatsNewCatalog.releases(for: [version("2.1.0"), version("2.2.0")]).map(\.version) == [version("2.2.0"), version("2.1.0")],
       "the catalogue lists the releases shown, newest first")
// A patch release (x.y.1 and on) says what it fixed, which may be one thing
expect(WhatsNewCatalog.releases.allSatisfy { ($0.version.parts[2] > 0 ? 1...6 : 3...6).contains($0.highlights.count) },
       "each release has three to six highlights, a patch at least one")
expect(WhatsNewCatalog.releases.flatMap(\.settings).allSatisfy { WhatsNewControl.hasControl($0.setting) },
       "every setting a release reviews has its real control, ambient light's the one AmbientLightControl draws")

// B7: the cached settings of a removed game app are cleared only for the domains whose file went
expect(RemovalPlan.preferencesFile("io.example.game", home: URL(filePath: "/Users/someone")) == "/Users/someone/Library/Preferences/io.example.game.plist",
       "a domain's file is in ~/Library/Preferences")
expect(AppModel.domainsToForget(["moved", "kept"], fileExists: { $0 == "kept" }) == ["moved"],
       "a domain whose move to the Trash failed keeps its settings: defaults delete is not run for it")

// L3: the library is read again when the keys change in a way the scan sees
let noKeys = KeysStatus(path: "", isAutomatic: true, state: .notSet)
let goodKeys = KeysStatus(path: "/k/prod.keys", isAutomatic: true, state: .ok(count: 100))
expect(AppModel.keysChangeNeedsScan(old: noKeys, new: goodKeys) && AppModel.keysChangeNeedsScan(old: goodKeys, new: noKeys)
       && AppModel.keysChangeNeedsScan(old: goodKeys, new: KeysStatus(path: "/other/prod.keys", isAutomatic: false, state: .ok(count: 100))),
       "keys that became usable, stopped being, or another file: the library is read again")
expect(!AppModel.keysChangeNeedsScan(old: goodKeys, new: goodKeys) && !AppModel.keysChangeNeedsScan(old: noKeys, new: KeysStatus(path: "/x", isAutomatic: false, state: .missing)),
       "nothing the scan sees changed: no new scan")

// B6: a keys file is read only when it is small enough to be one
let bigKeys = "\(root)/big.keys"
fm.createFile(atPath: bigKeys, contents: Data(("header_key = " + String(repeating: "0", count: 64) + "\n").utf8) + Data(count: KeysStatus.maxFileSize))
expect(KeysStatus.check(bigKeys) == .invalid, "a file of more than a megabyte (a package dropped by mistake) is refused without reading it")
try? fm.removeItem(atPath: bigKeys)

// L4: a team ID typed wrong signs with no team, not with another
expect(DeviceCenter.team(chosen: "ABC", among: [SigningTeam(id: "A1B2C3D4E5", name: "Me", identity: "x")]) == nil,
       "a mistyped team ID is refused, not replaced by the only team")

// B2: no backup or export of a save whose cloud sync was cut off
let cutSave = "\(root)/sb-cut"
put("\(cutSave)/save/slot.bin", "v1")
try? fm.createDirectory(atPath: "\(cutSave)/save.pull", withIntermediateDirectories: true)
expect((try? SaveBackups.backUp(saveDir: cutSave)) == nil, "Back Up Now waits for the game's next start after a cut-off sync")
try? fm.createDirectory(atPath: "\(root)/sb-cut-export", withIntermediateDirectories: true)
expect((try? SaveExport.export(saveDir: cutSave, gameName: "Cut", into: URL(filePath: "\(root)/sb-cut-export"))) == nil
       && ((try? fm.contentsOfDirectory(atPath: "\(root)/sb-cut-export")) ?? ["?"]).isEmpty, "as does Export a Copy (and so Delete Saved Data's copy first)")
try? fm.removeItem(atPath: cutSave)

// B3: the app's archive has a ceiling on what it unpacks to, mods have none
if let release = try? Data(contentsOf: URL(filePath: "\(root)/archives/good-ditto.zip")) {
    expect(UpdateCenter.zipEntries(release) != nil && UpdateCenter.zipEntries(release, maxUnpacked: 16) == nil,
           "an archive that unpacks to more than its ceiling is refused before ditto runs")
}

// Ambient light (AmbientLight): one setting, on by default, each theme its own light, strength by setting
expect(AmbientLight(stored: nil) == .full && AmbientLight(stored: "nonsense") == .full && AmbientLight(stored: "subtle") == .subtle,
       "ambient light is on by default, and an unknown value is the default")
expect(AmbientLight.off.gain == 0 && AmbientLight.subtle.gain == 0.5 && AmbientLight.full.gain == 1, "subtle is half the strength of full")
expect(AmbientLight.preferenceKey == "studioAmbientLight" && !AmbientLight.preferenceKey.contains("."), "the setting has a key with no dot")
let themeAmbients = StudioTheme.allCases.map { ThemeMotion.tokens(for: $0, light: .full).ambient }
expect(themeAmbients == [.bannerLight, .kenBurns, .goldDust, .dappledLight], "each theme draws its own light, in the theme order")
for theme in StudioTheme.allCases {
    expect(ThemeMotion.tokens(for: theme, light: .subtle).ambientGain == 0.5 && ThemeMotion.tokens(for: theme, light: .full).ambientGain == 1,
           "\(theme.rawValue): the strength follows the setting")
    for level in [MotionGate.Level.reduced, .off] {
        expect(ThemeMotion.tokens(for: theme, light: .full).resolved(for: level).ambient == nil, "\(theme.rawValue): nothing runs with motion \(level.stored)")
    }
}
// Migration of the two switches of 2.1.0
expect(AmbientLight.migrated(stored: nil, bannerLight: true, goldDust: nil) == .full, "a person who had the banner light on keeps the light on")
expect(AmbientLight.migrated(stored: nil, bannerLight: nil, goldDust: true) == .full, "and one who had the gold dust on")
expect(AmbientLight.migrated(stored: nil, bannerLight: false, goldDust: nil) == .off, "a person who turned the switches off keeps the light off")
expect(AmbientLight.migrated(stored: nil, bannerLight: nil, goldDust: nil) == nil, "a person who never touched them gets the default: nothing stored")
expect(AmbientLight.migrated(stored: "subtle", bannerLight: true, goldDust: nil) == nil, "a setting already stored is never overwritten")
// The light's colours: a coloured picture keeps its hue at full brightness, a grey one gives white light, none gives the theme's own
let redTint = ArtworkTint(dominant: .init(red: 0.3, green: 0.04, blue: 0.05), vivid: .init(red: 0.8, green: 0.1, blue: 0.1))
let redLight = AmbientBackdropView.light(redTint, fallback: .white)
expect(redLight.vivid.brightnessComponent > 0.99 && redLight.vivid.redComponent > redLight.vivid.greenComponent && redLight.vivid.saturationComponent <= 0.73
       && redLight.dominant.brightnessComponent > 0.99, "a red picture lights the banner in a bright red, never so saturated that it looks painted")
let greyTint = ArtworkTint(dominant: .init(red: 0.4, green: 0.4, blue: 0.4), vivid: .init(red: 0.4, green: 0.4, blue: 0.4))
expect(AmbientBackdropView.light(greyTint, fallback: .red).vivid.saturationComponent < 0.05, "a grey picture gives white light")
expect(AmbientBackdropView.light(nil, fallback: .systemBlue).vivid == .systemBlue, "a game without a picture has the theme's own light")
expect(AmbientBackdropView.leaves != nil && AmbientBackdropView.beam(.white) != nil, "the leaves' shadow and the beams can be drawn")
func plain(_ value: CGFloat) -> CGImage {
    AmbientLayerView.image(width: 40, height: 40, scale: 1) { context, rect in
        context.setFillColor(CGColor(srgbRed: value, green: value, blue: value, alpha: 1))
        context.fill(rect)
    }!
}
expect((ArtworkTint.sample(plain(0.9))?.lightness ?? 0) > 0.85 && (ArtworkTint.sample(plain(0.1))?.lightness ?? 1) < 0.15,
       "a light picture is known as light: Next-Gen Console darkens the ground under its white title")
let lightDomain = "\(checkPreferences)/studio-check.ambient"
let lightDefaults = UserDefaults(suiteName: lightDomain)!
lightDefaults.removeObject(forKey: AmbientLight.preferenceKey)
lightDefaults.set(true, forKey: "studioGoldDust")
lightDefaults.set(false, forKey: "studioBannerLight")
expect(AmbientLight.migrate(in: lightDefaults) == .full && lightDefaults.string(forKey: AmbientLight.preferenceKey) == "full",
       "the migration writes the setting once")
expect(lightDefaults.object(forKey: "studioGoldDust") == nil && lightDefaults.object(forKey: "studioBannerLight") == nil,
       "and removes both retired switches")
expect(AmbientLight.migrate(in: lightDefaults) == nil, "a second start migrates nothing")
lightDefaults.removeObject(forKey: AmbientLight.preferenceKey)
CFPreferencesAppSynchronize(lightDomain as CFString)

// Nit: the window's selection is kept under keys with no dot, the dotted ones of earlier versions moved once
let selectionDomain = "\(checkPreferences)/studio-check.selection"
let selectionDefaults = UserDefaults(suiteName: selectionDomain)!
selectionDefaults.set(["0100AAAA00000000"], forKey: "studio.favorites")
selectionDefaults.set("0100BBBB00000000", forKey: "studio.selectedGame")
let migrated = StudioSelection(defaults: selectionDefaults)
expect(migrated.favorites == ["0100AAAA00000000"] && migrated.selectedID == "0100BBBB00000000" && selectionDefaults.object(forKey: "studio.favorites") == nil,
       "the favorites and the selection of an earlier version are kept, under their new keys")
expect(StudioSelection.Keys.renamed.allSatisfy { !$0.1.contains(".") }, "no key of the selection has a dot (@AppStorage would loop on it)")
for (old, new) in StudioSelection.Keys.renamed { selectionDefaults.removeObject(forKey: old); selectionDefaults.removeObject(forKey: new) }
CFPreferencesAppSynchronize(selectionDomain as CFString)

// MARK: Prepare's sheet: the options of one build (BuildOptions, PrepareDraft)

let optionsDomain = "\(checkPreferences)/studio-check.options"
let optionDefaults = UserDefaults(suiteName: optionsDomain)!
optionDefaults.set("it", forKey: Pref.language)
optionDefaults.set(true, forKey: Pref.pipelineArchive)
optionDefaults.set(true, forKey: Pref.keepExtracted)
let fromSettings = BuildOptions.settings(optionDefaults)
expect(fromSettings == BuildOptions(language: "it"), "a game with no choices of its own starts from Settings \(fromSettings)")
var ownOptions = fromSettings
ownOptions.pipelineArchive = false
ownOptions.playWhenReady = true
ownOptions.keep(for: harbor, optionDefaults)
expect(BuildOptions.of(harbor, optionDefaults) == ownOptions && BuildOptions.of(game, optionDefaults) == fromSettings, "the choices are kept for their game only")
optionDefaults.set("fr", forKey: Pref.language)
expect(BuildOptions.of(harbor, optionDefaults).language == "it" && BuildOptions.of(game, optionDefaults).language == "fr", "a later change in Settings reaches only the games that follow it")
BuildOptions.settings(optionDefaults).keep(for: harbor, optionDefaults)
expect(BuildOptions.of(harbor, optionDefaults).language == "fr" && optionDefaults.object(forKey: Pref.gameBuildOptions) == nil, "the choices of Settings are not kept: the game follows Settings again")
expect((try? JSONDecoder().decode(BuildOptions.self, from: Data(#"{"language":"de"}"#.utf8))) == BuildOptions(language: "de"), "choices of a version that knew fewer read with the defaults")
optionDefaults.set(Data("not JSON".utf8), forKey: Pref.gameBuildOptions)
expect(BuildOptions.of(harbor, optionDefaults) == BuildOptions.settings(optionDefaults), "choices that cannot be read are Settings'")
for key in [Pref.language, Pref.pipelineArchive, Pref.keepExtracted, Pref.gameBuildOptions] { optionDefaults.removeObject(forKey: key) }
CFPreferencesAppSynchronize(optionsDomain as CFString)
expect(![Pref.asksBeforeBuild, Pref.keepsAwake, Pref.gameBuildOptions].contains { $0.contains(".") }, "the new settings' keys have no dot")

MainActor.assumeIsolated {
    // A read-only model with no engine folder: nothing scans, builds or is written
    Library.isReadOnly = true
    let standard = UserDefaults.standard
    let quietKeys: [String: Any] = [Pref.checkUpdatesAtLaunch: false, Pref.companionLink: false, Pref.onlinePlay: false, Pref.downloadArtwork: false,
                                    Pref.libraryFolders: [String](), Pref.asksBeforeBuild: true]
    for (key, value) in quietKeys { standard.set(value, forKey: key) }
    let draftDomain = "\(checkPreferences)/studio-check.draft"
    let draftDefaults = UserDefaults(suiteName: draftDomain)!
    let model = AppModel()
    let ns2 = scanGame(#"{"id": "/r/ns2", "kind": "dump", "title_id": "0400000000E90000", "name": "Quay", "folder": "/r/ns2", "capabilities": {"generation": 2, "engines": {"horizonnative": {"mac": true, "ios": false}}}}"#)
    let result = try! JSONDecoder.snakeCase.decode(ScanResult.self, from: Data(#"{"games": [], "errors": []}"#.utf8))
    var loaded = result
    loaded.games = [harbor, ns2]
    model.loadSnapshot(loaded)
    let selection = StudioSelection(defaults: draftDefaults)
    let presentation = StudioPresentation(model: model, selection: selection)

    presentation.prepare(harbor, target: .mac)
    expect(presentation.sheet == .prepare(harbor.id, .mac) && presentation.draft?.target == .mac && model.job == nil && model.buildQueue.isEmpty,
           "Prepare opens its sheet and starts nothing")
    if let draft = presentation.draft {
        expect(draft.engineID == EngineResolver.automatic && draft.rows(for: harbor).first == .target, "with the engine the game follows")
        draft.moveRow(1)
        expect(draft.row == .target, "a controller starts on the first row")
        draft.moveRow(-1)
        expect(draft.row == .target, "and stops at the ends")
        draft.engineID = EngineRecord.builtIn
        expect(draft.usesBuiltIn(harbor) && draft.rows(for: harbor) == [.target, .engine, .language, .pipelineArchive, .keepExtracted, .playWhenReady],
               "AetherNX takes every option of a Mac app \(draft.rows(for: harbor))")
        draft.row = .playWhenReady
        draft.change(by: 1)
        expect(draft.options.playWhenReady, "right turns a switch on")
        draft.change(by: -1)
        expect(!draft.options.playWhenReady, "left turns it off")
        draft.target = .device
        expect(draft.engineID == EngineResolver.automatic, "another destination takes the engine chosen for it")
        expect(draft.rows(for: harbor) == [.target, .engine, .device, .language, .showFPS, .pipelineArchive], "an install asks for the device, and always keeps the files \(draft.rows(for: harbor))")
        expect(draft.targets(for: ns2) == [.mac] && draft.targets(for: harbor).count == BuildTarget.menuOrder.count, "a Switch 2 game is made for the Mac only")
        if model.engine == nil {
            expect(draft.problem(for: harbor) != nil, "with no engine folder it says why it cannot start")
            draft.start()
            expect(presentation.sheet != nil && model.job == nil && selection.chosenEngine(for: harbor, at: .mac) == nil, "and starts, closes and keeps nothing")
        }
    }
    presentation.close()
    expect(presentation.sheet == nil && presentation.draft == nil, "Cancel leaves no draft behind")

    // The bar's panels
    presentation.popover = .destination
    presentation.movePopover(1)
    presentation.movePopover(1)
    presentation.choosePopover()
    expect(selection.destination == Destination.allCases[1] && presentation.popover == nil, "the keys choose where to play, and the panel closes")
    selection.destination = .mac
    presentation.popover = .profile
    presentation.movePopover(1)
    expect(presentation.profileHighlight == .saves, "with nothing played, the profile's rows start at the cloud saves")
    expect(presentation.profileItems.count == 12, "nine places in rows of three, under the three services")
    for _ in 0..<20 { presentation.movePopover(1) }
    expect(presentation.profileHighlight == .addGames, "and end at Add Games")
    presentation.open(.search)
    expect(presentation.popover == nil, "a sheet closes the panel")
    presentation.close()
    presentation.activate(.place(.engines))
    expect(selection.route == .engines, "a place of the panel is shown")

    let facts = ProfileFacts(["a": PlayRecord(seconds: 3600, sessions: 2, lastPlayed: nil), "b": PlayRecord(seconds: 0, sessions: 0, lastPlayed: nil)])
    expect(facts.seconds == 3600 && facts.gamesPlayed == 1 && facts.sessions == 2, "the profile counts the games played, not every record")
    Library.isReadOnly = false

    // The profile's picture: a centred square of the image, kept beside AetherNX's own files; the image is only read
    let pictureFile = URL(filePath: "\(root)/profile/profile.png"), source = URL(filePath: "\(root)/profile-source.png")
    let context = CGContext(data: nil, width: 1200, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 1200, height: 600))
    let sourceOut = CGImageDestinationCreateWithURL(source as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(sourceOut, context.makeImage()!, nil)
    CGImageDestinationFinalize(sourceOut)
    let sourceBytes = try? Data(contentsOf: source)
    let picture = ProfilePicture(file: pictureFile)
    expect(picture.image == nil && picture.choose(source) && picture.image?.width == 512 && picture.image?.height == 512, "a wide picture becomes a square of 512 pixels")
    expect(ProfilePicture(file: pictureFile).image?.width == 512 && (try? Data(contentsOf: source)) == sourceBytes, "kept for the next start, the original untouched")
    try? "text".write(toFile: "\(root)/profile-text.png", atomically: true, encoding: .utf8)
    expect(!picture.choose(URL(filePath: "\(root)/profile-text.png")) && picture.problem == .notAPicture && picture.image != nil, "a file that is no picture changes nothing, and says so")
    picture.remove()
    expect(picture.image == nil && !fm.fileExists(atPath: pictureFile.path), "Remove Picture deletes the copy")
    for key in quietKeys.keys { standard.removeObject(forKey: key) }
    for (key, _) in draftDefaults.persistentDomain(forName: draftDomain) ?? [:] { draftDefaults.removeObject(forKey: key) }
    CFPreferencesAppSynchronize(draftDomain as CFString)
}
// MARK: Engine updates: the engines command's answer and the automatic path (docs/engines.md, Updates; State/EngineAutoUpdate.swift)

let updatesJSON = #"""
{"schema": 1, "engines": [
 {"id": "d2r-metal", "installed": "2.1.0", "catalogued": "2.1.0", "upstream": "2.2.1", "checked_at": 1790000000.5, "cached": false,
  "updatable": true, "target": "2.2.1", "verify": "ed25519-manifest", "key": "update", "reason": null,
  "hold": "version 2.2.1 needs the game at 1.0.35.0, and the verified record covers 1.0.34.0: AetherNX does not install it by itself", "previous": "2.0.0"},
 {"id": "bowshot", "installed": "0.3.1", "catalogued": "0.3.1", "upstream": "0.3.2", "checked_at": 1790000000, "cached": true,
  "updatable": false, "target": null, "verify": "sha256", "key": "not-verified",
  "reason": "a newer version exists upstream (0.3.2), not verified by AetherNX yet: AetherNX does not install it by itself", "previous": null},
 {"id": "nxnative", "installed": "cc2f8af486a3", "catalogued": "173427ead3b0", "upstream": "cc2f8af486a3", "updatable": false,
  "key": "kept", "reason": "cc2f8af486a3 is newer than 173427ead3b0: it is kept"},
 {"id": 5, "updatable": "yes"}
]}
"""#
let updateRows = EngineUpdateRow.decode(Data(updatesJSON.utf8)) ?? []
expect(updateRows.map(\.id) == ["d2r-metal", "bowshot", "nxnative"], "engines updates --json: each row that reads is kept, one that does not is left out")
expect(updateRows[0].state == .available && updateRows[0].hold != nil && updateRows[0].previous == "2.0.0" && updateRows[0].checkedAt == 1790000000.5,
       "d2r-metal: an update that is there but held for its game version, with the version Roll Back returns to")
expect(updateRows[1].state == .notVerified && updateRows[1].reasonText?.contains("not verified by AetherNX yet") == true && updateRows[1].previous == nil,
       "bowshot: a newer version upstream, shown as not verified with its reason, and nothing to roll back to")
// The row's own Update, with the engine as `engines --json` gives it: a commit is installed under its first 12 digits and catalogued whole
func installedEngine(_ id: String, active: String, catalogued: String) -> EngineRecord? {
    EngineCatalog.decode(Data(#"{"engines": [{"id": "\#(id)", "name": "N", "role": "generalist engine", "verdict": "a", "status": "installed", "installed": {"active": "\#(active)", "versions": ["\#(active)"]}, "download": {"repo": "x/y", "version": "\#(catalogued)"}}]}"#.utf8))?.records.first
}
let pinnedCommit = "0123456789abcdef0123456789abcdef01234567"
expect(installedEngine("nxnative", active: "0123456789ab", catalogued: pinnedCommit)?.hasUpdate == false, "an engine at its pinned commit has no update")
expect(installedEngine("nxnative", active: "fedcba987654", catalogued: pinnedCommit)?.offersCatalogued(nil) == true, "at another commit the catalogued one is offered until the check says which is newer")
expect(installedEngine("nxnative", active: "fedcba987654", catalogued: pinnedCommit)?.offersCatalogued(updateRows[2]) == false, "and not when it says the installed one is kept")
expect(installedEngine("bowshot", active: "0.3.2", catalogued: "0.3.1")?.hasUpdate == false && installedEngine("bowshot", active: "0.3.0", catalogued: "0.3.1")?.offersCatalogued(nil) == true
       && installedEngine("bowshot", active: "0.3.0", catalogued: "0.3.1")?.offersCatalogued(updateRows[1]) == false,
       "a release past the catalogued one is not updated back to it")
expect(updateRows[2].state == .other && updateRows[2].reasonText?.contains("kept") == true, "nxnative: a kept commit is neither up to date nor an update")
expect(EngineUpdateRow.decode(Data("not json".utf8)) == nil, "an answer that is not JSON is not read at all")

// The daily check: the setting, the idle Mac, a read-only copy, and a day since the last check
let clock = Date(timeIntervalSince1970: 1_800_000_000)
expect(EngineAutoUpdate.isSameVersion("0.2.1", "0.2.1") && !EngineAutoUpdate.isSameVersion("0.2.1", "0.2.10") && !EngineAutoUpdate.isSameVersion("", "0.2.1"),
       "a version that another one starts with is not that version")
expect(EngineAutoUpdate.isSameVersion("0123456789ab", "0123456789abcdef0123456789abcdef01234567") && !EngineAutoUpdate.isSameVersion("fedcba987654", "0123456789abcdef0123456789abcdef01234567"),
       "a commit is known by its first digits")
expect(!EngineAutoUpdate.checkDue(enabled: false, lastCheck: nil, now: clock, idle: true, readOnly: false), "the setting off: no check")
expect(!EngineAutoUpdate.checkDue(enabled: true, lastCheck: nil, now: clock, idle: false, readOnly: false), "a job, a queued build or a playing game: no check")
expect(!EngineAutoUpdate.checkDue(enabled: true, lastCheck: nil, now: clock, idle: true, readOnly: true), "a read-only library: no check")
expect(EngineAutoUpdate.checkDue(enabled: true, lastCheck: nil, now: clock, idle: true, readOnly: false), "never checked: due")
expect(!EngineAutoUpdate.checkDue(enabled: true, lastCheck: clock.addingTimeInterval(-23 * 3600), now: clock, idle: true, readOnly: false), "checked 23 hours ago: not yet")
expect(EngineAutoUpdate.checkDue(enabled: true, lastCheck: clock.addingTimeInterval(-24 * 3600), now: clock, idle: true, readOnly: false), "checked a day ago: due")
expect(EngineAutoUpdate.installs(updateRows).isEmpty, "a held update and an unverified one are never installed by themselves")

// One look, end to end: a stand-in aethernx prints the answer; the host records what the automatic path installs
let autoFolder = "\(root)/engineauto"
let lookJSON = #"""
{"schema": 1, "engines": [
 {"id": "bowshot", "installed": "0.3.1", "catalogued": "0.3.1", "upstream": "0.3.2", "updatable": true, "target": "0.3.2", "verify": "ed25519-manifest", "key": "update"},
 {"id": "d2r-metal", "installed": "2.1.0", "catalogued": "2.1.0", "upstream": "2.2.1", "updatable": true, "target": "2.2.1", "verify": "ed25519-manifest", "key": "update",
  "hold": "version 2.2.1 needs the game at 1.0.35.0"},
 {"id": "nxnative", "installed": "cc2f8af486a3", "catalogued": "173427ead3b0", "updatable": false, "key": "not-verified", "reason": "a newer version exists upstream"}
]}
"""#
put("\(autoFolder)/updates.json", lookJSON)
put("\(autoFolder)/aethernx", "#!/bin/sh\ncat \"$(dirname \"$0\")/updates.json\"\n")
try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: "\(autoFolder)/aethernx")

@MainActor
final class FakeEngineHost: EngineAutoUpdateHost {
    var engineFolder: URL?
    var autoUpdateEnabled = true
    var isIdleForEngines = true
    var installed: [String] = []
    init(engineFolder: URL) { self.engineFolder = engineFolder }
    var installs = true
    func runEngineUpdate(_ id: String) async -> Bool {
        installed.append(id)
        if installs { put("\(autoFolder)/updates.json", lookJSON.replacingOccurrences(of: #""installed": "0.3.1""#, with: #""installed": "0.3.2""#)) }
        return true
    }
}

let autoDomain = "studio.check.engineauto"
let autoDefaults = UserDefaults(suiteName: autoDomain)!
let host = FakeEngineHost(engineFolder: URL(filePath: autoFolder, directoryHint: .isDirectory))
let looker = EngineUpdates(defaults: autoDefaults)
looker.attach(host)
host.isIdleForEngines = false
await looker.look()
expect(host.installed.isEmpty && looker.checkedAt == nil, "a job, a queued build or a playing game: no check and no install")
host.isIdleForEngines = true
host.autoUpdateEnabled = false
await looker.look()
expect(host.installed.isEmpty && looker.checkedAt == nil, "the setting off: nothing is checked or installed")
host.autoUpdateEnabled = true
await looker.look()
expect(host.installed == ["bowshot"], "the automatic path installs the update nothing holds, and not the held or the unverified one")
expect(looker.rows.count == 3 && looker.checkedAt != nil, "the look read the engines once")
expect(looker.lastUpdate?.contains("bowshot") == true, "the quiet line says what was updated, and when")
await looker.look()
expect(host.installed == ["bowshot"], "a day has not passed: no second check or install")
let restored = EngineUpdates(defaults: autoDefaults)
expect(restored.checkedAt != nil && restored.lastUpdate?.contains("bowshot") == true, "the time of the last check and the quiet line are kept across a restart")
autoDefaults.removePersistentDomain(forName: autoDomain)
// The command that ends well without a new version (there was nothing to do) is not an update
put("\(autoFolder)/updates.json", lookJSON.replacingOccurrences(of: #""key": "update"}"#, with: #""key": "update", "checked_at": 1790000000}"#))
host.installs = false
let idle = EngineUpdates(defaults: autoDefaults)
idle.attach(host)
await idle.look()
expect(host.installed == ["bowshot", "bowshot"] && idle.lastUpdate == nil, "an update that installed nothing is not said")
expect(idle.checkedAt == Date(timeIntervalSince1970: 1_790_000_000), "the time shown is when the engines' projects were asked, not when the cache was read")
try? fm.removeItem(atPath: "\(autoFolder)/aethernx")
await idle.check(engine: URL(filePath: autoFolder, directoryHint: .isDirectory), refresh: true)
expect(idle.error != nil && idle.checkedAt == Date(timeIntervalSince1970: 1_790_000_000), "a check that failed says so and keeps the time of the last one")
autoDefaults.removePersistentDomain(forName: autoDomain)

// 16. The chooser: two saves that differ, either side chosen, an identical pair, a failed copy, the device a header names, the requests for a
//     waiting save, and the title folders of games not in the library
do {
    let fm = FileManager.default
    func choiceFixture(_ name: String, title: String, other: String) throws -> (root: URL, game: URL) {
        let root = layoutFolder(name)
        let game = root.appendingPathComponent("Quest", isDirectory: true)
        try putFile(game.appendingPathComponent(layoutID + "/save.dmsync"), title)
        try putFile(root.appendingPathComponent(layoutID + "/save.dmsync"), other)
        return (root, game)
    }
    func backupsHold(_ game: URL, prefix: String, text: String) -> Bool {
        let names = (try? fm.contentsOfDirectory(atPath: game.appendingPathComponent("Backups").path)) ?? []
        return names.contains { $0.hasPrefix(prefix) && fileText(game.appendingPathComponent("Backups/" + $0)) == text }
    }

    // a. the other place's save is chosen: it takes the game's place, the replaced one goes to Backups, the other's original leaves its place
    let a = try choiceFixture("choose-other", title: "T-saved", other: "X-saved")
    let placesA = CloudFolders.conflictPlaces(game: a.game, titleID: layoutID)
    expect(placesA.count == 2 && placesA[0].url.path.hasPrefix(a.game.path) && placesA[1].url.path.hasPrefix(a.root.path),
           "two saves that differ: the one the game reads first, then the other place")
    expect(placesA.count == 2 && placesA[0].size == 7 && placesA[0].device == nil && placesA[0].modified != nil, "a save's size and time are read; no device is named")
    do { try CloudFolders.choose(a.root.appendingPathComponent(layoutID + "/save.dmsync"), game: a.game, titleID: layoutID) } catch { expect(false, "choosing the other place's save failed: \(error)") }
    expect(fileText(a.game.appendingPathComponent(layoutID + "/save.dmsync")) == "X-saved", "the chosen save ends in the game's title folder")
    expect(backupsHold(a.game, prefix: "replaced ", text: "T-saved"), "the save it replaces goes to Backups, not deleted")
    expect(!exists(a.root.appendingPathComponent(layoutID + "/save.dmsync")) && CloudFolders.conflictPlaces(game: a.game, titleID: layoutID).isEmpty,
           "the other place's original leaves its place, and the places agree now")

    // b. the game's own save is kept: the other goes to Backups as a copy, its original leaves its place
    let b = try choiceFixture("choose-own", title: "T-own", other: "X-own")
    do { try CloudFolders.choose(b.game.appendingPathComponent(layoutID + "/save.dmsync"), game: b.game, titleID: layoutID) } catch { expect(false, "keeping the game's save failed: \(error)") }
    expect(fileText(b.game.appendingPathComponent(layoutID + "/save.dmsync")) == "T-own", "the game's own save stays in place")
    expect(backupsHold(b.game, prefix: "other ", text: "X-own") && !exists(b.root.appendingPathComponent(layoutID + "/save.dmsync")),
           "the other save is a backup, and its original is out of the place it was in")

    // b2. three places, three saves: the one chosen takes the game's place, and both others are backups and out of their places
    let b2 = try choiceFixture("choose-of-three", title: "T-three", other: "X-three")
    try putFile(b2.root.appendingPathComponent("Other/.aethernx-title"), layoutID + "\n")
    try putFile(b2.root.appendingPathComponent("Other/" + layoutID + "/save.dmsync"), "Y-three")
    expect(CloudFolders.conflictPlaces(game: b2.game, titleID: layoutID).count == 3, "three saves that differ are three places")
    do { try CloudFolders.choose(b2.root.appendingPathComponent("Other/" + layoutID + "/save.dmsync"), game: b2.game, titleID: layoutID) } catch { expect(false, "choosing one of three failed: \(error)") }
    expect(fileText(b2.game.appendingPathComponent(layoutID + "/save.dmsync")) == "Y-three" && backupsHold(b2.game, prefix: "replaced ", text: "T-three")
           && backupsHold(b2.game, prefix: "other ", text: "X-three") && !exists(b2.root.appendingPathComponent(layoutID + "/save.dmsync"))
           && !exists(b2.root.appendingPathComponent("Other/" + layoutID + "/save.dmsync")) && CloudFolders.conflictPlaces(game: b2.game, titleID: layoutID).isEmpty,
           "one choice among three settles all three, and keeps the two not chosen")

    // c. identical saves are not a choice at all
    let c = try choiceFixture("identical", title: "same", other: "same")
    expect(CloudFolders.conflictPlaces(game: c.game, titleID: layoutID).isEmpty, "identical saves in two places are not a conflict")
    do { try CloudFolders.choose(c.root.appendingPathComponent(layoutID + "/save.dmsync"), game: c.game, titleID: layoutID); expect(false, "a choice between identical saves must say there is nothing to choose") }
    catch { expect(error as? CloudFolders.SaveChoiceError == .gone, "a choice between identical saves says there is nothing to choose, and changes nothing") }

    // d. a copy that fails: both saves stay where they were, and the failure says so
    let d = try choiceFixture("copy-fails", title: "T-d", other: "X-d")
    let otherD = d.root.appendingPathComponent(layoutID + "/save.dmsync").path
    chmod(otherD, 0)
    defer { chmod(otherD, 0o644) }
    do { try CloudFolders.choose(URL(fileURLWithPath: otherD), game: d.game, titleID: layoutID); expect(false, "a save that cannot be read must not be chosen") }
    catch { expect(error as? CloudFolders.SaveChoiceError == .copy, "a failed copy is reported as one, and nothing is changed") }
    chmod(otherD, 0o644)
    expect(fileText(d.game.appendingPathComponent(layoutID + "/save.dmsync")) == "T-d" && fileText(d.root.appendingPathComponent(layoutID + "/save.dmsync")) == "X-d",
           "after a failed copy both saves are where they were")
    expect(!fm.fileExists(atPath: d.game.appendingPathComponent(layoutID + "/choosing.save.dmsync").path)
           && ((try? fm.contentsOfDirectory(atPath: d.game.appendingPathComponent(layoutID).path)) ?? []).allSatisfy { !$0.hasPrefix("choosing") },
           "no half-made copy is left in the title folder")

    // e. the device a header names
    let header = layoutFolder("header").appendingPathComponent("header.dmsync")
    var bytes = Data("DMSYNC1\n".utf8) + Data(count: 136 - 8)
    let device = Data("Mac16,9".utf8)
    bytes.replaceSubrange(80..<(80 + device.count), with: device)
    try bytes.write(to: header)
    expect(CloudFolders.savePlace(header).device == "Mac16,9", "the device the header names is shown")

    // f. a waiting save the service does not fetch: not a download, and the scan says so
    expect(!CloudFolders.requestDownload(URL(fileURLWithPath: "\(root)/cloud-layout/nowhere/save.dmsync")),
           "a request for a save that is not there is refused, so the note says it is not downloading")

    // g. title folders of games not in the library, counted and never moved
    let g = layoutFolder("unlisted")
    try putFile(g.appendingPathComponent("Known/0100BBBB00000000/save.dmsync"), "k")
    try putFile(g.appendingPathComponent("Gone/0100AAAA00000000/save.dmsync"), "g")
    try putFile(g.appendingPathComponent("0100CCCC00000000/save.dmsync"), "old")
    let unlisted = CloudSaves.unlistedTitleFolders(root: g.path, libraryIDs: ["0100BBBB00000000"])
    expect(unlisted.count == 2 && exists(g.appendingPathComponent("Gone/0100AAAA00000000/save.dmsync")),
           "title folders of games not in the library are counted and stay where they are")
}

// MARK: The Companion's signature that ends (CompanionExpiry): said two days before, for a free account only, and not for ever after
func expiryRecord(_ days: Double, kind: String) -> Data {
    let ends = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: 1_800_000_000).addingTimeInterval(days * 86400))
    return Data(#"{"device": "0", "device_name": "Test iPhone", "version": "2.2.0", "expires": "\#(ends)", "team_kind": "\#(kind)"}"#.utf8)
}
let expiryNow = Date(timeIntervalSince1970: 1_800_000_000)
expect(CompanionExpiry.read(expiryRecord(1.5, kind: "free"), now: expiryNow)?.device == "Test iPhone", "a free signature with a day and a half left is said")
expect(CompanionExpiry.read(expiryRecord(-3, kind: "free"), now: expiryNow) != nil, "and one that has ended")
expect(CompanionExpiry.read(expiryRecord(5, kind: "free"), now: expiryNow) == nil && CompanionExpiry.read(expiryRecord(-30, kind: "free"), now: expiryNow) == nil
       && CompanionExpiry.read(expiryRecord(1, kind: "paid"), now: expiryNow) == nil && CompanionExpiry.read(Data("{}".utf8), now: expiryNow) == nil,
       "not with days left, not a month after, not for a paid team, not without a date")

// MARK: The guided install of AetherNX Companion (UI/CompanionInstall/CompanionGuide.swift): the steps a person still has, from a status

func guideReport(_ json: String) throws -> CompanionStatusReport {
    try JSONDecoder.snakeCase.decode(CompanionStatusReport.self, from: Data(json.utf8))
}

// A status of a Mac with everything in place but the Companion, as `./aethernx companion status --json` writes it (synthetic values)
let guideMissing = """
{"version": 1, "ok": false, "items": [
 {"key": "xcode", "state": "ok", "ok": true, "code": "companion.xcode_ok", "reason": "Xcode 27.3", "reason_i18n": {"code": "companion.xcode_ok", "args": {"version": "Xcode 27.3"}}},
 {"key": "xcode_selected", "state": "ok", "ok": true, "code": "companion.xcode_selected", "reason": "the command-line tools use Xcode"},
 {"key": "xcode_license", "state": "ok", "ok": true, "code": "companion.license_ok", "reason": "Xcode is ready"},
 {"key": "ios_platform", "state": "ok", "ok": true, "code": "companion.platform_ok", "reason": "the iOS platform is installed"},
 {"key": "xcodegen", "state": "ok", "ok": true, "code": "companion.xcodegen_ok", "reason": "XcodeGen is installed"},
 {"key": "account", "state": "ok", "ok": true, "code": "companion.account_ok", "reason": "a signing certificate is on this Mac"},
 {"key": "team_kind", "state": "unknown", "ok": false, "code": "companion.team_unknown", "reason": "known after the first install"},
 {"key": "device", "state": "ok", "ok": true, "code": "companion.device_ok", "reason": "iPhone is connected"},
 {"key": "os", "state": "ok", "ok": true, "code": "companion.os_ok", "reason": "iPhone runs iOS 27.2"},
 {"key": "developer_mode", "state": "ok", "ok": true, "code": "companion.developer_mode_on", "reason": "Developer Mode is on"},
 {"key": "companion", "state": "missing", "ok": false, "code": "companion.not_installed", "reason": "AetherNX Companion is not on iPhone yet", "fix": "run the install", "fix_i18n": {"code": "companion.fix_install", "args": {}}},
 {"key": "expiry", "state": "unknown", "ok": false, "code": "companion.expiry_unknown", "reason": "known after an install"}
], "device": {"udid": "00000000-0000000000000000", "name": "iPhone", "os": "27.2"}, "companion": null}
"""

do {
    let report = try guideReport(guideMissing)
    expect(report.version == 1 && report.items.count == 12, "the status of the CLI decodes: its version and its items")
    expect(report.check("companion")?.reasonI18N?.code == nil && report.check("xcode")?.reasonI18N?.code == "companion.xcode_ok",
           "a reason's code and arguments decode with it (reason_i18n)")
    let plan = CompanionGuide.plan(report, pairedPhone: false, trustConfirmed: false)
    expect(plan.current == .install, "with the Companion missing, the guide is on the install step")
    expect(plan.skipped == [.xcode, .account, .connect, .developerMode], "the steps already done are skipped: a developer sees fewer")
    expect(plan.steps == [.install, .trust, .pair, .done], "the steps shown are the ones still to do, and done comes last")
    expect(plan.blockers.map(\.key) == ["companion"], "what is missing on the step is its own status item, with its fix")
    expect(plan.blockers.first?.fixLine?.text == "run the install", "the fix is the one the CLI gives")

    let trusted = CompanionGuide.plan(report, pairedPhone: false, trustConfirmed: true)
    expect(trusted.current == .install, "trust confirmed does not skip the install while the Companion is missing")

    let installed = try guideReport(guideMissing.replacingOccurrences(of: "\"key\": \"companion\", \"state\": \"missing\", \"ok\": false",
                                                                  with: "\"key\": \"companion\", \"state\": \"ok\", \"ok\": true"))
    let afterInstall = CompanionGuide.plan(installed, pairedPhone: false, trustConfirmed: false)
    expect(afterInstall.current == .trust, "with the Companion on the device, the guide waits for the person's trust")
    expect(afterInstall.blockers.isEmpty, "the trust step names no status item: no command can read it")
    let trustedAndPaired = CompanionGuide.plan(installed, pairedPhone: true, trustConfirmed: true)
    expect(trustedAndPaired.isFinished && trustedAndPaired.steps == [.done], "trusted and paired, the guide is finished")

    // The Companion missing is what the install is for: it never keeps Install from being pressed; a step before it does
    expect(CompanionGuide.canInstall(plan, hasReport: true) && !CompanionGuide.canInstall(plan, hasReport: false),
           "with everything before it in place, Install can be pressed though the Companion is not on the device yet")
    expect(!CompanionGuide.canInstall(CompanionGuide.plan(nil, pairedPhone: false, trustConfirmed: false), hasReport: true), "and not while a step before it waits")
    // The steps done stay in the walk, so the count never starts again
    let started = CompanionGuide.walk([], plan: plan), later = CompanionGuide.plan(report, pairedPhone: false, trustConfirmed: true)
    expect(started == [.install, .trust, .pair, .done] && CompanionGuide.walk(started, plan: later) == started, "a step that is done stays in the walk")
    expect(CompanionGuide.plan(report, pairedPhone: true, trustConfirmed: false).skipped.contains(.trust), "a phone that paired has opened the app: its developer is trusted")
    let none = CompanionGuide.plan(nil, pairedPhone: false, trustConfirmed: false)
    expect(none.current == .xcode && none.blockers.isEmpty, "before any status, the guide starts at Xcode with nothing to list")

    expect(CompanionFailure(kind: "app_ids") == .appIds && CompanionFailure(kind: "nonsense") == .other,
           "each failure kind of the install is explained, and an unknown one falls back to other")
    expect(CompanionFailure.allCases.allSatisfy { !$0.why.isEmpty && !$0.fix.isEmpty } && CompanionFailure.allCases.count == 13,
           "every failure kind has its reason and its fix, written out for the person's language")

    let soonJSON = guideMissing.replacingOccurrences(of: ", \"companion\": null", with: "")
        .replacingOccurrences(of: "\"device\": {", with: "\"companion\": {\"version\": \"0.2.0\", \"expires\": \"2027-01-08T00:00:00Z\", \"days_left\": 1.5, \"team_kind\": \"free\", \"device_name\": \"iPhone\", \"warn\": true}, \"device\": {")
    let soon = try guideReport(soonJSON)
    expect(CompanionGuide.shouldWarn(soon) && soon.companion?.daysLeft == 1.5, "the notice shows from two days before the end, from the record")
} catch {
    expect(false, "the guide's status decodes (\(error))")
}

// MARK: The audit of 2026-12-22, evening: the app with a stand-in aethernx (synthetic answers, each call written to calls.log)

let standIn = "\(root)/standin"
put("\(standIn)/scripts/build_ipa_from_nsp.py", "")
put("\(standIn)/VERSION", "2.2.0\n")
put("\(standIn)/aethernx", #"""
#!/bin/bash
here="$(cd "$(dirname "$0")" && pwd)"
echo "$*" >> "$here/calls.log"
case "$1 $2" in
  "scan --json") cat "$here/scan.json";;
  "engines --json") cat "$here/engines.json";;
  "engines updates") cat "$here/updates.json";;
  "engines update") cp "$here/updated.json" "$here/updates.json";;
  "engines install") sleep 0.4;;
  "engines uninstall") echo '{"schema": 1, "engines": []}' > "$here/updates.json";;
  "devices --json") cat "$here/devices.json";;
  "companion status") cat "$here/status.json"; exit 1;;
  "companion install")
    case "$(cat "$here/install")" in
      teams) echo "aethernx: several signing teams on this Mac" >&2; exit 1;;
      coded) echo "aethernx: x" >&2; echo '{"ev": "error", "msg": "the coded one"}' >&2; exit 1;;
      several) case "$*" in *--team*) exit 0;; esac; echo '{"ev": "error", "msg": "several", "msg_i18n": {"code": "install.several_teams", "args": {}}}' >&2; exit 1;;
      *) echo '{"ev": "stage", "k": 1, "n": 2, "name": "Signing", "step": ""}'; sleep 1; cp "$here/installed.json" "$here/status.json";;
    esac;;
  "build "*|"install "*) sleep 0.4;;
  *) exit 2;;
esac
"""#)
try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: "\(standIn)/aethernx")
func standInGame(_ name: String, _ title: String) -> String {
    #"{"id": "\#(standIn)/\#(name)", "kind": "dump", "title_id": "\#(title)", "name": "\#(name)", "folder": "\#(standIn)/\#(name)", "work_dir": "\#(standIn)/\#(name)/w", "extracted_versions": ["1"], "capabilities": {"generation": 1, "engines": {"horizonnative": {"mac": true, "ios": true}, "nxnative": {"mac": true, "ios": true}}}}"#
}
put("\(standIn)/scan.json", #"{"games": [\#(standInGame("Alder", "0100000000A10000")), \#(standInGame("Birch", "0100000000B10000")), \#(standInGame("Cedar", "0100000000C10000"))], "errors": []}"#)
put("\(standIn)/engines.json", #"""
{"schema": 1, "engines": [
 {"id": "horizonnative", "name": "AetherNX", "role": "built-in", "verdict": "built-in", "status": "built-in", "build": ["build"], "platforms": ["macos", "ios"]},
 {"id": "nxnative", "name": "nxnative", "role": "generalist engine", "verdict": "a", "status": "installed", "adapter": "nxnative", "build": ["build", "--engine", "nxnative"],
  "platforms": ["macos", "ios"], "installed": {"active": "1", "versions": ["1"]}, "download": {"repo": "x/y", "version": "2"}}]}
"""#)
let rowOfUpdate = #"{"schema": 1, "engines": [{"id": "nxnative", "installed": "1", "updatable": true, "target": "2", "key": "update"}]}"#
put("\(standIn)/updates.json", rowOfUpdate)
put("\(standIn)/updated.json", #"{"schema": 1, "engines": [{"id": "nxnative", "installed": "2", "updatable": false, "key": "up-to-date", "previous": "1"}]}"#)
put("\(standIn)/devices.json", #"{"devices": [{"udid": "DEVICE-1", "identifier": "I", "name": "Test iPhone", "model": "iPhone", "kind": "iPhone", "os": "27.2", "connection": "cable", "paired": true, "developer_mode": true}], "teams": [{"id": "AAAAAAAAAA", "name": "One", "identity": "x"}, {"id": "BBBBBBBBBB", "name": "Two", "identity": "y"}]}"#)
put("\(standIn)/status.json", guideMissing)
put("\(standIn)/installed.json", guideMissing.replacingOccurrences(of: "\"key\": \"companion\", \"state\": \"missing\", \"ok\": false", with: "\"key\": \"companion\", \"state\": \"ok\", \"ok\": true"))
put("\(standIn)/install", "teams")
func standInCalls(_ prefix: String) -> [String] {
    ((try? String(contentsOfFile: "\(standIn)/calls.log", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init).filter { $0.hasPrefix(prefix) }
}

@MainActor func eventually(_ seconds: Double = 15, _ condition: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !condition(), Date() < end { try? await Task.sleep(for: .milliseconds(50)) }
    return condition()
}

@MainActor func auditOfTheEvening() async {
    _ = NSApplication.shared   // a job's end asks whether AetherNX is in front
    let standard = UserDefaults.standard
    let settings: [String: Any] = [Pref.checkUpdatesAtLaunch: false, Pref.companionLink: false, Pref.onlinePlay: false, Pref.downloadArtwork: false, Pref.notifyBuilds: false,
                                   Pref.setupCompleted: true, Pref.whatsNewSeen: "99.0.0", Pref.enginePath: standIn, Pref.libraryFolders: [standIn], Pref.signingTeam: "AAAAAAAAAA"]
    for (key, value) in settings { standard.set(value, forKey: key) }
    let choices = UserDefaults(suiteName: "\(checkPreferences)/studio-check.evening")!
    let model = AppModel()
    let presentation = StudioPresentation(model: model, selection: StudioSelection(defaults: choices))
    expect(await eventually { model.games.count == 3 && model.engines.records.count == 2 }, "the stand-in's library and engines are read")
    guard model.games.count == 3 else { return }
    let alder = model.games[0], birch = model.games[1], cedar = model.games[2]

    // The queue: the pause after a stop is of the builds that waited then
    model.build(alder, target: .mac)
    model.build(birch, target: .mac)
    model.job?.cancel()
    expect(await eventually { model.queuePaused }, "a stop pauses the builds that wait")
    model.buildQueue.forEach { model.removeFromQueue($0) }
    expect(!model.queuePaused, "with none left the pause is over")
    model.build(alder, target: .mac)
    model.build(cedar, target: .mac)
    expect(await eventually { model.job?.gameID == cedar.id }, "so a build queued later starts by itself when the one before it ends")
    expect(await eventually { model.job?.isRunning != true && model.buildQueue.isEmpty }, "and ends")

    // An engine installed for a build: that build goes before the ones that waited meanwhile (audit of 2.3.0)
    let installedFirst = standInCalls("build ").count
    model.installEngine("nxnative", for: alder, target: .mac) { ok in if ok { model.build(alder, target: .mac) } }
    model.build(birch, target: .mac)
    expect(await eventually { standInCalls("build ").count == installedFirst + 2 && model.job?.isRunning != true }, "an engine's install, its build and the queued one all run")
    expect(standInCalls("build ").suffix(2).map { $0.contains("Alder") } == [true, false], "the build the engine was installed for is the first \(standInCalls("build ").suffix(2))")

    // A game is not started while its build moves: the original of its app is deleted at the end
    var moving = birch
    moving.workMovesTo = "\(standIn)/moved/Birch/w"
    moving.macApps = ["\(standIn)/none/Birch.app"]
    model.moveBuild(moving)
    model.play(moving)
    expect(model.job?.kind == .move && model.errorMessage?.contains("Birch") == true && !model.isOpen(moving), "Play says that the build is moving, and starts nothing")
    expect(await eventually { model.job?.isRunning != true }, "the move ends")
    model.errorMessage = nil
    model.dismissJob()

    // One of two copies of a game removed with everything: what the two share by their title ID stays for the other
    var copy = alder
    copy.id = "\(standIn)/Alder copy"
    copy.folder = copy.id
    copy.titleId = birch.titleId   // the library's Birch is the other copy
    put("\(copy.folder)/game.bin", "g"); put("\(standIn)/shared-save/save/slot.bin", "progress")
    expect(AppModel.hasAnotherCopy(of: copy, in: model.games) && !AppModel.hasAnotherCopy(of: birch, in: model.games), "a second copy is known by its title ID, and a game is no copy of itself")
    let everything = [RemovalPlan.Item(kind: .gameFiles, paths: ["\(copy.folder)/game.bin"], size: 1), RemovalPlan.Item(kind: .saves, paths: ["\(standIn)/shared-save"], size: 1)]
    expect(model.remove(everything, of: copy, permanently: true, forgetsGame: true), "the copy is removed")
    expect(await eventually { model.removingGameID == nil }, "and the removal ends")
    expect(!fm.fileExists(atPath: "\(copy.folder)/game.bin") && read("\(standIn)/shared-save/save/slot.bin") == "progress", "its files go, the save the other copy plays stays")
    expect(model.remove([everything[1]], of: copy, permanently: true, forgetsGame: false), "the save alone, asked for by name, still goes")
    expect(await eventually { model.removingGameID == nil && !fm.fileExists(atPath: "\(standIn)/shared-save") }, "and is gone")

    // A link's question does not take the place of the one on screen
    model.confirmation = Confirmation(title: "mine", message: "", actionTitle: "OK") {}
    StudioLinks.handle(.play(titleID: "0100000000A10000"), model: model, presentation: presentation, selection: presentation.selection) {}
    expect(model.confirmation?.title == "mine", "a link from outside leaves the question being answered")
    model.confirmation = nil

    // Settings › Engines: an engine's row after its Update, and after its removal
    await model.engineUpdates.check(engine: model.engine, refresh: true)
    expect(model.engineUpdates.row("nxnative")?.state == .available, "an engine's update is offered")
    model.startEngineUpdate("nxnative")
    expect(await eventually { model.engineUpdates.row("nxnative")?.state == .upToDate }, "after Update its row says so, and no longer offers the update just installed")
    expect(model.engineUpdates.row("nxnative")?.previous == "1", "with the version Roll Back returns to")
    await model.engineUpdates.engineChanged("nxnative", engine: nil)
    expect(model.engineUpdates.row("nxnative") == nil, "an engine changed here keeps nothing of what was read before")
    let unread = EngineUpdates(defaults: choices), asked = standInCalls("engines updates").count
    await unread.engineChanged("nxnative", engine: model.engine)
    expect(standInCalls("engines updates").count == asked, "updates never read are not read by an install either")

    // An install a phone asks for, and Install Again: the engine the Install button resolves
    presentation.selection.setEngine("nxnative", for: alder, at: .iPhone)
    expect(presentation.engine(for: alder, at: .iPhone).buildEngine == "nxnative" && model.deviceEngine?(alder) == "nxnative" && model.deviceEngine?(birch) == nil,
           "a device's install takes the engine chosen for the game")
    model.devices.refresh(engine: model.engine)
    expect(await eventually { model.devices.devices.count == 1 }, "the device is listed")
    let link = URL(filePath: "\(root)/evening-link.json")
    var paired = LinkIdentity.new()
    let phone = PairedPhone(id: "P", name: "Phone", token: "t", paired: Date(), installsWithoutAsking: false, key: Data(count: 32), keyID: "k")
    paired.phones = [phone]
    paired.save(link)
    model.companion.stand = .init(identityFile: link, name: "Test Mac")
    model.companion.setOn(true)
    model.companion.approve(InstallRequest(phone: phone, requestID: nil, game: alder, device: model.devices.devices[0]), always: false)
    expect(await eventually { standInCalls("install ").last?.contains("--engine nxnative") == true }, "and so does the one a phone asks for")
    model.companion.setOn(false)
    expect(await eventually { model.job?.isRunning != true }, "that install ends")

    // The Companion's install
    let run = model.companionInstall
    run.install(engine: model.engine, device: "DEVICE-1", team: nil)
    expect(await eventually { !run.isRunning } && run.phase == .failed(.other) && run.said.last?.text == "several signing teams on this Mac",
           "an install the tool refuses before Xcode runs says why")
    put("\(standIn)/install", "coded")
    run.install(engine: model.engine, device: "DEVICE-1", team: nil)
    expect(await eventually { !run.isRunning } && run.said.map(\.text) == ["the coded one"], "with its code's text when the tool gives one")
    put("\(standIn)/install", "several")
    run.install(engine: model.engine, device: "DEVICE-1", team: nil, otherwise: "BBBBBBBBBB")
    expect(await eventually { run.phase == .succeeded } && standInCalls("companion install").suffix(2).map { $0.contains("--team") } == [false, true],
           "a renewal leaves the team to the tool, and names Settings' only when the tool cannot tell")
    put("\(standIn)/install", "works")
    let before = standInCalls("companion install").count
    run.install(engine: model.engine, device: "DEVICE-1", team: model.devices.selectedTeam)
    run.install(engine: model.engine, device: "DEVICE-1", team: model.devices.selectedTeam)
    expect(run.isRunning && model.holdsUpdates && !model.isJobBusy, "while it runs an update waits, and builds do not")
    await run.check(engine: model.engine)   // a look that began before the install ended
    expect(await eventually { run.phase == .succeeded && run.report?.check("companion")?.ok == true }, "once it ended the status is read again: Renew's page shows the new end")
    let made = standInCalls("companion install")
    expect(made.count == before + 1 && made.last == "companion install --progress json --device DEVICE-1 --team AAAAAAAAAA", "it runs once, for that device and with the team of Settings \(made.last ?? "")")
    run.forgetLast()
    expect(run.phase == .idle && run.said.isEmpty, "the guide opened again does not tell the last install's end as this one's")
    expect(CompanionInstallRun.arguments(device: "", team: nil) == ["companion", "install", "--progress", "json"], "nothing is named when nothing is known")

    // What's New from Help while a release waits for the window: shown once
    model.whatsNewDue = WhatsNewPlan(show: WhatsNewCatalog.versions, record: ReleaseVersion("2.2.0"))
    presentation.openWhatsNew()
    expect(presentation.sheet == .whatsNew(WhatsNewCatalog.versions) && model.whatsNewDue == nil && standard.string(forKey: Pref.whatsNewSeen) == "2.2.0", "What's New opened by hand shows what was due, and it is not shown again")
    presentation.close()
    presentation.openWhatsNew()
    expect({ if case .whatsNew(let shown) = presentation.sheet { shown.count <= 1 } else { false } }(), "then it shows this version's")
    presentation.close()

    // Why an engine's download or install failed, for the page that started it
    let clone = Job(title: "d", gameID: nil, target: nil)
    clone.kind = .aethernx
    _ = clone.handle(line: "fatal: unable to access", isError: true)
    clone.finish(status: 128)
    expect(AppModel.engineFailure(of: clone, engine: nil) == "fatal: unable to access" && AppModel.engineFailure(of: clone, engine: "nxnative") == nil, "AetherNX's download says why it stopped")
    let get = Job(title: "i", gameID: nil, target: nil)
    get.engineID = "nxnative"
    get.kind = .engine
    get.finish(status: 1)
    expect(AppModel.engineFailure(of: get, engine: "nxnative") != nil && AppModel.engineFailure(of: get, engine: nil) == nil, "an engine's install says it on its own row")
    let tools = Job(title: "s", gameID: nil, target: nil)
    tools.kind = .setup
    tools.finish(status: 1)
    expect(AppModel.engineFailure(of: tools, engine: nil) == nil, "another job's failure is not the engine's")

    for key in Array(settings.keys) + ["engineCheckedAt"] { standard.removeObject(forKey: key) }
    for (key, _) in choices.persistentDomain(forName: "\(checkPreferences)/studio-check.evening") ?? [:] { choices.removeObject(forKey: key) }
}
await auditOfTheEvening()

// The guide of the Companion: a device too old, when it reads the status by itself, a signature that has ended
do {
    let old = try guideReport(guideMissing.replacingOccurrences(of: "\"key\": \"os\", \"state\": \"ok\", \"ok\": true", with: "\"key\": \"os\", \"state\": \"missing\", \"ok\": false"))
    let plan = CompanionGuide.plan(old, pairedPhone: false, trustConfirmed: false)
    expect(plan.current == .connect && plan.blockers.map(\.key) == ["os"] && !CompanionGuide.canInstall(plan, hasReport: true), "a device whose system is too old is told so before the install")
    let away = try guideReport(guideMissing.replacingOccurrences(of: "\"key\": \"os\", \"state\": \"ok\", \"ok\": true", with: "\"key\": \"os\", \"state\": \"blocked\", \"ok\": false")
        .replacingOccurrences(of: "\"key\": \"device\", \"state\": \"ok\", \"ok\": true", with: "\"key\": \"device\", \"state\": \"missing\", \"ok\": false"))
    expect(CompanionGuide.plan(away, pairedPhone: false, trustConfirmed: false).blockers.map(\.key) == ["device"], "with no device only the device is missing")
    let there = try guideReport(guideMissing.replacingOccurrences(of: "\"key\": \"companion\", \"state\": \"missing\", \"ok\": false", with: "\"key\": \"companion\", \"state\": \"ok\", \"ok\": true"))
    let empty = try guideReport(guideMissing)
    func checks(_ report: CompanionStatusReport?, paired: Bool = false, trusted: Bool = false, installing: Bool = false) -> Bool {
        CompanionGuide.keepsChecking(CompanionGuide.plan(report, pairedPhone: paired, trustConfirmed: trusted), installing: installing)
    }
    expect(checks(nil) && checks(away) && checks(empty), "the open guide looks again while a step the status reads waits")
    expect(!checks(there) && !checks(there, trusted: true) && !checks(there, paired: true, trusted: true) && !checks(away, installing: true), "never for the trust, the pairing or a guide that is done, nor during the install")
    func record(_ days: String) throws -> CompanionStatusReport.Installed {
        try JSONDecoder.snakeCase.decode(CompanionStatusReport.Installed.self, from: Data("{\"version\": \"2.2.0\", \"expires\": \"2027-01-08T00:00:00Z\", \"days_left\": \(days), \"team_kind\": \"free\", \"device_name\": \"iPhone\", \"warn\": true}".utf8))
    }
    let (ended, soon, unknown) = (try record("-0.5"), try record("1.5"), try record("null"))
    expect(ended.hasEnded && !soon.hasEnded && !unknown.hasEnded, "a signature that ended is not one that ends within two days")
} catch {
    expect(false, "the evening's statuses decode (\(error))")
}

// Work that a cloud file holds: a start does not wait for ever
let heldSince = Date()
await GameExtras.run(within: .milliseconds(200)) { Thread.sleep(forTimeInterval: 3) }
expect(Date().timeIntervalSince(heldSince) < 2, "a game's start goes on when its mods folder does not answer")
let answeredSince = Date()
await GameExtras.run(within: .seconds(20)) {}
expect(Date().timeIntervalSince(answeredSince) < 5, "and at once when it does")

// An IPA's copy: whole, over an older one, or not at all
put("\(root)/ipa/Game.ipa", "new")
put("\(root)/ipa/out/Game.ipa", "old")
try StudioPresentation.copyWhole(URL(filePath: "\(root)/ipa/Game.ipa"), to: URL(filePath: "\(root)/ipa/out/Game.ipa"))
expect((try? String(contentsOfFile: "\(root)/ipa/out/Game.ipa", encoding: .utf8)) == "new", "an exported IPA takes the place of the older one")
expect((try? StudioPresentation.copyWhole(URL(filePath: "\(root)/ipa/none.ipa"), to: URL(filePath: "\(root)/ipa/out/None.ipa"))) == nil
       && (try? fm.contentsOfDirectory(atPath: "\(root)/ipa/out")) == ["Game.ipa"], "a copy that fails leaves nothing")

// MARK: The state audit of 2.3.0 (plan-context/research/mandate-2026-12-23/state.md)

// Another user's sync state, journal and backups lie beside the saves and are not part of them (dm/host/save_sync.c: <save>.sync, .pull, -backups, .lock)
let syncedSave = "\(root)/sb-synced/\(title)"
put("\(syncedSave)/save/slot.bin", "p1-a"); put("\(syncedSave)/save_user2/slot.bin", "p2-a"); put("\(syncedSave)/save_user2.size", "1 1\n")
put("\(syncedSave)/save_user2.sync", "state a"); put("\(syncedSave)/save_user2.lock", ""); put("\(syncedSave)/save_user2-backups/2026-01-01 10.00.00 local/save/slot.bin", "p2-old")
expect(SaveBackups.parts(saveDir: syncedSave) == ["save", "save_user2", "save_user2.size"], "a save's parts are the saves, their size notes and the user list \(SaveBackups.parts(saveDir: syncedSave))")
let syncedBackup = try SaveBackups.backUp(saveDir: syncedSave, now: Date(timeIntervalSince1970: 1_900_000_200))
put("\(syncedSave)/save_user2/slot.bin", "p2-b"); put("\(syncedSave)/save_user2.sync", "state b"); put("\(syncedSave)/save_user2-backups/2026-02-02 10.00.00 local/save/slot.bin", "p2-newer")
put("\(syncedBackup)/save_user2.sync", "state a")   // as a backup made before this version has it
if let entry = SaveBackups.list(saveDir: syncedSave).first(where: { $0.path == syncedBackup }) { _ = try SaveBackups.restore(entry, saveDir: syncedSave) }
expect(read("\(syncedSave)/save_user2/slot.bin") == "p2-a" && read("\(syncedSave)/save_user2.sync") == "state b",
       "a restore leaves the other user's sync state, so the restored save counts as changed and is sent, not replaced by the cloud's")
expect(fm.fileExists(atPath: "\(syncedSave)/save_user2-backups/2026-02-02 10.00.00 local/save/slot.bin"), "and that user's own backups")
put("\(syncedSave)/save_user2.pull", "kept")
expect(SaveBackups.syncInterrupted(saveDir: syncedSave) && (try? SaveBackups.backUp(saveDir: syncedSave)) == nil, "a cut-off sync of another user's save waits for the next start too")
try? fm.removeItem(atPath: "\(syncedSave)/save_user2.pull")
// Back Up Now cut off half way
put("\(syncedSave)/save-backups/\(SaveBackups.unfinishedPrefix)X/save/slot.bin", "half")
expect(!SaveBackups.list(saveDir: syncedSave).contains { $0.name.hasPrefix(SaveBackups.unfinishedPrefix) }, "a copy that did not end is no backup")
_ = try SaveBackups.backUp(saveDir: syncedSave, now: Date(timeIntervalSince1970: 1_900_000_300))
expect(!entries("\(syncedSave)/save-backups").contains { $0.hasPrefix(SaveBackups.unfinishedPrefix) }, "and the next backup removes it")

// A folder of iCloud Drive › AetherNX picked by hand for several games: the Danger Zone takes one game's part of it
let sharedRoot = "\(root)/shared-cloud/AetherNX"
put("\(sharedRoot)/Saves/\(title)/save.dmsync", "mine"); put("\(sharedRoot)/Saves/\(otherTitle)/save.dmsync", "another game's"); put("\(sharedRoot)/Stray/\(title)/save.dmsync", "own")
expect(CloudSaves.holdsOtherTitles("\(sharedRoot)/Saves", titleID: title) && !CloudSaves.holdsOtherTitles("\(sharedRoot)/Stray", titleID: title), "a folder of several games' saves is told from a game's own")
expect(RemovalPlan.cloudFolders(in: [sharedRoot], titleID: title) == ["\(sharedRoot)/Saves/\(title)", "\(sharedRoot)/Stray"],
       "removing a game's iCloud saves never takes another game's \(RemovalPlan.cloudFolders(in: [sharedRoot], titleID: title))")
// A hand-picked library folder inside one called AetherNX (the engine's own folder is) stays every game's
var unmanaged = game
unmanaged.macApps = []
_ = AppModel.planCloudFolders([unmanaged], .init(folder: "\(sharedRoot)/Saves/", automatic: "", googleBase: "", fallbackOn: false, isRunning: { _ in false }), domain: { _ in dc8Domain })
expect(!fm.fileExists(atPath: "\(sharedRoot)/Saves/\(CloudFolders.marker)") && read("\(sharedRoot)/Stray/\(title)/save.dmsync") == "own" && read("\(sharedRoot)/Saves/\(title)/save.dmsync") == "mine",
       "no save is moved into it, and it is not marked as one game's")
CloudSaves.routes(domain: dc8Domain, primary: nil, fallback: nil); forget(dc8Domain)
// The same root given with a panel's trailing slash is the managed root; a running game is left alone
_ = AppModel.planCloudFolders([managedGame], .init(folder: "\(root)/slash/Drive/AetherNX/", automatic: "", googleBase: "\(root)/slash/Drive/", fallbackOn: false, isRunning: { _ in false }), domain: { _ in dc8Domain })
expect(CloudSaves.savedRoots(domain: dc8Domain).isEmpty, "a root that is not there routes nothing")
try? fm.createDirectory(atPath: "\(root)/slash/Drive/AetherNX", withIntermediateDirectories: true)
let slashInput = AppModel.CloudPlanInput(folder: "\(root)/slash/Drive/AetherNX/", automatic: "", googleBase: "\(root)/slash/Drive/", fallbackOn: false, isRunning: { _ in false })
var runningInput = slashInput
runningInput.isRunning = { $0 == dc8Domain }
expect(AppModel.planCloudFolders([managedGame], runningInput, domain: { _ in dc8Domain }).isEmpty && entries("\(root)/slash/Drive/AetherNX").isEmpty, "a game that runs when its turn comes keeps its folder and its route")
expect(AppModel.planCloudFolders([managedGame], slashInput, domain: { _ in dc8Domain }).count == 1 && CloudSaves.savedRoots(domain: dc8Domain) == ["\(root)/slash/Drive/AetherNX"],
       "a root picked in a panel, with its trailing slash, is known for the root it is \(CloudSaves.savedRoots(domain: dc8Domain))")
CloudSaves.routes(domain: dc8Domain, primary: nil, fallback: nil); forget(dc8Domain)

// D-G6, second half: game.json only in a cloud root of the layout, not in any folder whose parent is called AetherNX
let gitHome = "\(root)/dg6"
expect(GameManifest.folder(macSetting: .folder("\(gitHome)/AetherNX/saves", inherited: false), libraryFolder: "", gameName: "X", home: gitHome) == nil
       && GameManifest.folder(macSetting: .folder("\(gitHome)/Dropbox/AetherNX/X", inherited: true), libraryFolder: "", gameName: "X", home: gitHome) == nil,
       "a folder picked by hand in one called AetherNX gets no game.json, and no picture there is replaced")
let gitAccount = "\(gitHome)/Library/CloudStorage/GoogleDrive-a@example.com"
for name in ["My Drive/AetherNX", ".shortcut-targets-by-id", ".Trash"] { try? fm.createDirectory(atPath: "\(gitAccount)/\(name)", withIntermediateDirectories: true) }
expect(GameManifest.folder(macSetting: .folder("\(gitAccount)/My Drive/AetherNX/X", inherited: true), libraryFolder: "", gameName: "X", home: gitHome) == "\(gitAccount)/My Drive/AetherNX/X",
       "a game's folder in Google Drive › AetherNX does")
expect(CloudSaves.isProviderRoot("\(gitHome)/My Drive/AetherNX", home: gitHome, googleBase: "\(gitHome)/My Drive/") && !CloudSaves.isProviderRoot("\(gitHome)/My Drive/AetherNX", home: gitHome, googleBase: "")
       && !CloudSaves.isProviderRoot("AetherNX", home: gitHome, googleBase: ""), "and so does the My Drive chosen in Settings, wherever Google Drive mirrors it")
try? fm.moveItem(atPath: "\(gitAccount)/My Drive", toPath: "\(gitAccount)/Mój dysk")
expect(CloudSaves.googleAccounts(home: gitHome, volumes: "\(gitHome)/none").map(\.myDrive) == ["\(gitAccount)/Mój dysk"], "a My Drive in another language is found beside Google Drive's hidden folders")

// An IPA another game of the library lists too: two game folders of one name share a folder of the builds folder
var withIPA = game, besideIt = game
withIPA.ipas = ["\(lib)/some.ipa", "\(lib)/mine.ipa"]
put("\(lib)/mine.ipa", "PK")
besideIt.id = "/l/other"; besideIt.titleId = otherTitle; besideIt.ipas = ["\(lib)/some.ipa"]
expect(names(RemovalPlan.make(for: withIPA, libraryFolders: [], others: [besideIt]), .apps).filter { $0.hasSuffix(".ipa") } == ["mine.ipa"], "an IPA that may be another game's is not removed with this one")

// Which game an open app is: the library's app, a copy of it elsewhere, another engine's app; never an app of someone else
let elsewhereApp = "\(root)/copies/Applications/Stray.app"
try? fm.createDirectory(atPath: "\(elsewhereApp)/Contents", withIntermediateDirectories: true)
try? PropertyListSerialization.data(fromPropertyList: ["DMTitleID": title], format: .xml, options: 0).write(to: URL(filePath: "\(elsewhereApp)/Contents/Info.plist"))
let withEngineApp = scanGame(#"{"id": "/l/a", "kind": "packages", "title_id": "\#(title)", "name": "A", "folder": "/l/a", "mac_apps": ["/l/a/A.app"], "capabilities": {"generation": 1, "engines": {"nxkit": {"mac": true, "ios": false, "apps": ["/l/a/A (nxkit).app"]}}}}"#)
let known = PlayLog.apps(of: [withEngineApp])
expect(known == ["/l/a/A.app": title, "/l/a/A (nxkit).app": title], "another engine's app is followed as the game's own \(known)")
expect(PlayLog.key(ofAppAt: URL(filePath: elsewhereApp), bundleID: "io.github.icosisenpai.horizonnative.\(title.lowercased())", known: known) == title,
       "a copy of the app in Applications is the game: its save is not restored under it")
expect(PlayLog.key(ofAppAt: URL(filePath: elsewhereApp), bundleID: "com.example.other", known: known) == nil
       && PlayLog.key(ofAppAt: URL(filePath: elsewhereApp), bundleID: "io.github.icosisenpai.horizonnative.x", known: ["/b": otherTitle]) == nil, "someone else's app is not, nor a game the library has not")

// The play log with a record this version cannot read: the others stay, and the whole is kept aside
let logDefaults = UserDefaults(suiteName: "\(checkPreferences)/studio-check.playlog")!
let mixedLog = Data(#"{"0100000000990000": {"seconds": 3600, "sessions": 2, "days": {}}, "0100000000880000": {"seconds": "later format"}}"#.utf8)
logDefaults.set(mixedLog, forKey: "playLog")
expect(PlayLog.stored(in: logDefaults).mapValues(\.seconds) == [title: 3600] && logDefaults.data(forKey: PlayLog.unreadableKey) == mixedLog, "one unreadable record does not wipe every game's hours")
logDefaults.set(Data("not JSON".utf8), forKey: "playLog")
expect(PlayLog.stored(in: logDefaults).isEmpty && logDefaults.data(forKey: PlayLog.unreadableKey) == Data("not JSON".utf8), "a damaged log is kept aside before a new one is written")

// A check of the engines dated in the future, made while the Mac's clock was wrong
expect(EngineAutoUpdate.checkDue(enabled: true, lastCheck: Date().addingTimeInterval(400 * 86_400), now: Date(), idle: true, readOnly: false), "a check dated next year does not put the daily one off until then")

// Online play turned off while Nextendo renews the sign-in: it is no sign-out, so the renewed tokens are kept
@MainActor func renewalChecks() async {
    let server = FakeNextendo(), store = MemoryNextendoSessionStore(signedIn(expires: -10))
    server.answer("/api/oauth/token", [(200, #"{"access_token": "A2", "refresh_token": "R2", "expires_in": 3600}"#)])
    let account = NextendoAccount(defaults: nextendoDefaults, store: store, send: { request in
        try? await Task.sleep(for: .milliseconds(150))
        return try await server.send(request)
    })
    let asking = Task { await account.refresh(force: true) }
    try? await Task.sleep(for: .milliseconds(50))
    account.setOn(false)
    await asking.value
    expect(account.session == nil && account.problem == nil && store.load()?.tokens.refresh == "R2", "the renewed sign-in is in the store, not in memory, and nothing went wrong")
    account.setOn(true)
}
await renewalChecks()

// A direction held on a controller when AetherNX goes behind (a game started) stops there: its release is never told
@MainActor func gamepadChecks() async {
    let pad = Gamepad()
    var moves = 0
    pad.onEvent = { if $0 == .left { moves += 1 } }
    pad.hold(.left)
    try? await Task.sleep(for: .milliseconds(700))
    expect(moves >= 2, "a held direction repeats (\(moves))")
    NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
    let stopped = moves
    try? await Task.sleep(for: .milliseconds(500))
    expect(moves == stopped, "and stops once AetherNX is not in front (\(moves - stopped) more)")
}
await gamepadChecks()

print("studio check: \(failures) failed")
exit(failures == 0 ? 0 : 1)
