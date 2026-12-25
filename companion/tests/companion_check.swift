import CryptoKit
import CoreGraphics
import Foundation
@testable import CompanionCore

// Checks of the companion's game-folder logic (companion/Sources/Core), compiled for the Mac. test_companion.py passes a scratch folder;
// there is no window, iCloud or game file here.

var failures = 0
func expect(_ ok: Bool, _ what: String) {
    print(ok ? "ok    \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}

let root = URL(filePath: CommandLine.arguments[1])
let fm = FileManager.default
let title = "0100A1B2C3D40000"

// MARK: game.json

let studioJSON = """
{
  "bundleId" : "io.github.icosisenpai.horizonnative.0100abcd12340000",
  "format" : 1,
  "icon" : "icon.jpg",
  "name" : "Starfall Tactics",
  "titleId" : "0100abcd12340000",
  "version" : "1.2.0"
}
"""
let manifest = GameManifest.decode(Data(studioJSON.utf8))
expect(manifest?.name == "Starfall Tactics" && manifest?.titleId == "0100ABCD12340000" && manifest?.version == "1.2.0" && manifest?.icon == "icon.jpg",
       "the game.json Studio writes, its title ID in upper case")
expect(GameManifest.decode(Data(#"{"format": 2, "name": "X", "titleId": "0100ABCD12340000"}"#.utf8)) == nil, "a later format is not read")
expect(GameManifest.decode(Data(#"{"format": 1, "name": "X", "titleId": "0100ABCD"}"#.utf8)) == nil
       && GameManifest.decode(Data(#"{"format": 1, "name": " ", "titleId": "0100ABCD12340000"}"#.utf8)) == nil, "no title ID or no name: not a description")
expect(GameManifest.decode(Data(#"{"format": 1, "name": "X", "titleId": "0100ABCD12340000", "icon": "../x.png"}"#.utf8))?.icon == nil,
       "the icon is a file of the folder, never a path")

// MARK: The save header (dm/host/save_sync.c)

let saved = Date(timeIntervalSince1970: 1_800_000_000)
var packed = SaveHeader.encode(entries: 7, hash: String(repeating: "ab", count: 16), saved: saved, titleId: title, device: "iPhone17,1")
expect(packed.count == SaveHeader.size && SaveHeader.size == 144, "a header is 144 bytes")
packed.append(Data("DMSYNCE\n".utf8))
let header = SaveHeader(packed)
expect(header?.entries == 7 && header?.saved == saved && header?.titleId == title && header?.device == "iPhone17,1" && header?.hash == String(repeating: "ab", count: 16),
       "every field read back")
expect(header?.deviceKind == "iPhone" && SaveHeader(SaveHeader.encode(entries: 0, hash: "", saved: saved, titleId: title, device: "Mac16,9"))?.deviceKind == "Mac",
       "the kind of device it came from")
expect(SaveHeader(Data("DMSYNC2\n".utf8) + packed.dropFirst(8)) == nil && SaveHeader(packed.prefix(100)) == nil, "another magic or a cut header is no save")
let restoredAt = Date(timeIntervalSince1970: 1_900_000_000)
let restoredHeader = SaveHeader(SaveHeader.encode(entries: 1, hash: "", saved: saved, titleId: title, device: "iPad14,3", restored: restoredAt))
expect(header?.restored == nil && restoredHeader?.restored == restoredAt && restoredHeader?.device == "iPad14,3" && restoredHeader?.saved == saved,
       "the restore time: none in a save as a device sent it, read back where a Restore wrote it")
var longName = SaveHeader.encode(entries: 0, hash: "", saved: saved, titleId: title, device: "x")
longName.replaceSubrange(80..<143, with: Data(repeating: UInt8(ascii: "M"), count: 63))
expect(SaveHeader(longName).map { $0.device.count == 63 && $0.restored == nil } == true, "a file from before with a device name over its 56 bytes: the name whole, no restore time")

// MARK: A whole packed save

// Packed by the engine's own ss_pack (dm/host/save_sync.c): save/a, the folders save/empty and save/sub, save/sub/b with a guest name, save_device/d.
let engineSave = Data(base64Encoded: "RE1TWU5DMQoBAAAABQAAADEzY2NiMTY0YmU3ZjNlNjI4YWI0NzhiZDMwOWU0MWQ4ZPFTZQAAAAAwMTAwQTFCMkMzRDQwMDAwAAAAAAAAAABNYWMxNiw5AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAGAAAAAAAFAAAAAAAAAADxU2UAAAAAc2F2ZS9haGVsbG8BAAoAAAAAAAAAAAAAAAAA6NQCawAAAABzYXZlL2VtcHR5AQAIAAAAAAAAAAAAAAAAAOjUAmsAAAAAc2F2ZS9zdWICAAoAAQAAAAIAAAAAAAAAZPFTZQAAAABzYXZlL3N1Yi9iQnh5AgANAAAAAAADAAAAAAAAADLxU2UAAAAAc2F2ZV9kZXZpY2UvZGRldkRNU1lOQ0UK")!
let engineHash = "13ccb164be7f3e628ab478bd309e41d8"   // as the engine's ss_read gives it
let whole = PackedSave.check(engineSave)
expect(whole?.files == 3 && whole?.header.entries == 5 && whole?.header.hash == engineHash && whole?.header.device == "Mac16,9" && whole?.header.restored == nil,
       "a save the engine packed is whole: its files, and the hash the engine gave it")
var flipped = engineSave
flipped[flipped.count - 12] ^= 1
expect(PackedSave.check(engineSave.dropLast()) == nil && PackedSave.check(engineSave + Data([0])) == nil && PackedSave.check(flipped) == nil,
       "a file cut short, a byte too many and a flipped byte are refused")
expect(PackedSave.check(PackedSave.pack(files: [(path: "save/../out", contents: Data([1]))], saved: saved, titleId: title, device: "x")) == nil
       && PackedSave.check(PackedSave.pack(files: [(path: "elsewhere/a", contents: Data([1]))], saved: saved, titleId: title, device: "x")) == nil,
       "a path that leaves the save is refused")
let marked = SaveHeader.marking(engineSave, restored: restoredAt)
expect(marked.flatMap(PackedSave.check)?.header.restored == restoredAt && marked.flatMap(PackedSave.check)?.header.hash == engineHash && marked?.count == engineSave.count,
       "the restore time written into it: still whole, the same hash")
expect(marked.map { SaveHeader.sameSave($0, engineSave) && $0 != engineSave } == true && !SaveHeader.sameSave(flipped, engineSave),
       "the same save but for the restore time; another byte, another save")

// MARK: Cheat files (dm/host/hle_cheats.c, parse_file)

let cheatText = """
prose before any header
{Master}
580F0000 01234560
[-- Section --]
[Infinite HP]
04000000 01234568 00000063
[Max Gold] 04000000 0123456C 0098967F
[Max Gold]
04000000 01234570 0098967F
[Typo]
this is not code
[]
04000000 00000000 00000001
[\(String(repeating: "é", count: 70))]
04000000 00000000 00000002
"""
let entries = CheatFile.parse(cheatText)
expect(entries.map(\.kind) == [.master, .label, .cheat, .cheat, .cheat, .broken, .cheat], "masters, labels, cheats and a broken one \(entries.map(\.kind))")
expect(entries.map(\.key).prefix(5) == ["Master", "-- Section --", "Infinite HP", "Max Gold", "Max Gold #2"], "a duplicate's key counts the earlier entries of its name")
expect(entries.last.map { $0.name.utf8.count <= 127 && $0.name.allSatisfy { $0 == "é" } } == true, "a long name is cut at 127 bytes, on a character")
expect(CheatFile.buildId(ofFileNamed: "0123456789abcdef.txt") == "0123456789ABCDEF" && CheatFile.buildId(ofFileNamed: "notes.txt") == nil
       && CheatFile.buildId(ofFileNamed: "0123456789ABCDEF.enabled") == nil, "a cheat file is named by its build ID")
let cheatFile = CheatFile(buildId: "0123456789ABCDEF", url: root, entries: entries)
let previous: Set<String> = ["Infinite HP", "From another build"]
let written = String(decoding: cheatFile.enabledData(on: ["Max Gold #2", "Infinite HP", "From another build"], previous: previous), as: UTF8.self)
expect(written == "Infinite HP\nMax Gold #2\nFrom another build\n", "<build ID>.enabled: the file's order, then keys it does not have \(written.debugDescription)")
expect(CheatFile.enabled(in: Data("A\r\n\nB #2\n".utf8)) == ["A", "B #2"] && CheatFile.enabled(in: nil).isEmpty, "the toggles read back; no file, none on")

// MARK: A library folder (the demo library, written as Studio and the engine write a real one)

let library = root.appending(path: "AetherNX")
try! DemoLibrary.write(to: library, now: saved)
try? fm.createDirectory(at: library.appending(path: "Holiday Photos"), withIntermediateDirectories: true)
try? fm.createDirectory(at: library.appending(path: ".Trash"), withIntermediateDirectories: true)
var games = LibraryReader.read(root: library)
expect(games.map(\.name) == ["Echo Garden", "Lantern Keep", "Moonlit Kart", "Starfall Tactics"], "the game folders, by name; other folders are none \(games.map(\.name))")
let echo = games.first { $0.name == "Echo Garden" }
expect(echo?.isDescribed == false && echo?.titleId == "0100BEEF12340000" && echo?.save?.header?.deviceKind == "iPad",
       "a folder with no game.json: its folder's name, the title ID from its save folder")
var star = games.first { $0.name == "Starfall Tactics" }!
expect(star.iconURL?.lastPathComponent == "icon.png" && star.manifest?.version == "1.2.0", "game.json and the picture beside it")
expect(star.save?.header?.saved == saved.addingTimeInterval(-2 * 3600) && star.save?.header?.device == "Mac16,9", "when and where the cloud's save was made")
let demoHash = "ebbcae923c29b4b440700a7825cd7bb3"   // the engine's ss_read gives this hash for the same twelve files
expect(star.save.flatMap { try? Data(contentsOf: $0.url) }.flatMap(PackedSave.check).map { $0.files == 12 && $0.header.hash == demoHash } == true,
       "the demo's saves are whole packed saves, with the hash the engine gives them")
expect(star.orderedMods.map(\.name) == ["HD Portraits", "Classic Soundtrack", "Speed Patch"] && star.modsOn == 1, "mods in mods.json's order, one on")
expect(star.mods.first { $0.name == "Speed Patch" }.map { !$0.usable && $0.hasCode } == true, "a code mod is not usable")
expect(games.first { $0.name == "Lantern Keep" }?.mods.first?.usable == true, "Atmosphère's layout is a mod too")
expect(star.cheatCount == 4 && star.cheatsOnCount == 2 && star.cheatsMasterOn, "the cheats and the ones on")

// MARK: Changes

GameActions.setMod("HD Portraits", on: false, in: star)
star = LibraryReader.readGame(star.url)!
expect(star.modsOn == 0 && star.modState.off == ["Classic Soundtrack", "HD Portraits"], "a mod turned off goes into mods.json")
let modsJSON = (try? JSONSerialization.jsonObject(with: Data(contentsOf: star.modsFolder.appending(path: "mods.json")))) as? [String: Any]
expect(modsJSON?["format"] as? Int == 1 && (modsJSON?["order"] as? [String])?.first == "HD Portraits", "mods.json as Studio reads it")
GameActions.orderMods(["Speed Patch", "Classic Soundtrack", "HD Portraits"], in: star)
star = LibraryReader.readGame(star.url)!
expect(star.orderedMods.map(\.name) == ["Speed Patch", "Classic Soundtrack", "HD Portraits"], "a new order")
let file = star.cheats[0]
GameActions.setCheat("Unlock All Classes", on: true, file: file, in: star)
GameActions.setCheat("Infinite HP", on: false, file: file, in: star)
star = LibraryReader.readGame(star.url)!
expect(star.cheatsOn == [file.buildId + "/Max Gold #2", file.buildId + "/Unlock All Classes"], "cheats on and off in <build ID>.enabled \(star.cheatsOn)")
GameActions.setCheatsMaster(on: false, in: star)
star = LibraryReader.readGame(star.url)!
expect(!star.cheatsMasterOn && fm.fileExists(atPath: star.cheatsFolder.appending(path: ".cheats-off-\(title)").path), "the master switch is the host's flag file")
GameActions.setCheatsMaster(on: true, in: star)
star = LibraryReader.readGame(star.url)!
expect(star.cheatsMasterOn && star.cheatsOnCount == 2, "on again, each cheat's switch kept")
let backup = GameActions.backUp(star)
expect(backup.map { fm.fileExists(atPath: $0.path) && $0.deletingLastPathComponent().lastPathComponent == "Backups" } == true, "a backup in the game's Backups folder")
expect(GameActions.backUp(star) == backup, "the same save is backed up once")
star = LibraryReader.readGame(star.url)!
expect(star.backups.count == 1 && star.backups.first?.header?.device == "Mac16,9", "the backups listed, with their header")

// MARK: Restore

func named(_ name: String, in game: GameFolder) -> SaveBackup { game.backups.first { $0.url.lastPathComponent == name }! }
let cloudBefore = try! Data(contentsOf: star.saveFile!)
try! engineSave.write(to: star.backupsFolder.appending(path: "older.dmsync"))
star = LibraryReader.readGame(star.url)!
let restoredNow = Date(timeIntervalSince1970: 1_900_000_000)
let firstRestore = GameActions.restore(named("older.dmsync", in: star), in: star, now: restoredNow)
star = LibraryReader.readGame(star.url)!
var cloudNow = try! Data(contentsOf: star.saveFile!)
expect(firstRestore == .success(backup) && backup.flatMap { try? Data(contentsOf: $0) } == cloudBefore, "a restore keeps the save it replaces: here the copy Back Up Now had made")
expect(star.save?.header?.hash == engineHash && star.save?.header?.restored == restoredNow && star.save?.header?.device == "Mac16,9",
       "the backup is the cloud's save, with the time of the restore in its header")
expect(PackedSave.check(cloudNow) != nil && SaveHeader.sameSave(cloudNow, engineSave) && cloudNow != engineSave, "whole, and the backup byte for byte but for that time")
expect(star.backups.count == 2 && fm.fileExists(atPath: star.backupsFolder.appending(path: "older.dmsync").path), "the backup itself stays in Backups")
let secondRestore = GameActions.restore(named(backup!.lastPathComponent, in: star), in: star, now: restoredNow.addingTimeInterval(60))
star = LibraryReader.readGame(star.url)!
var keptSecond: URL?
if case .success(let kept) = secondRestore { keptSecond = kept }
expect(keptSecond.flatMap { try? Data(contentsOf: $0) } == cloudNow && star.backups.count == 3, "the first save put back: the restored one it replaces goes to Backups, as it was")
expect(star.save?.header?.hash == demoHash && star.save?.header?.restored == restoredNow.addingTimeInterval(60), "and the first save is the cloud's again")
expect(GameActions.backUp(star) == backup && LibraryReader.readGame(star.url)!.backups.count == 3, "a save put back and its backup are one backup")
cloudNow = try! Data(contentsOf: star.saveFile!)
try! engineSave.dropLast(3).write(to: star.backupsFolder.appending(path: "cut.dmsync"))
try! Data(contentsOf: games.first { $0.name == "Moonlit Kart" }!.saveFile!).write(to: star.backupsFolder.appending(path: "foreign.dmsync"))
try! PackedSave.pack(files: [], saved: saved, titleId: title, device: "Mac16,9").write(to: star.backupsFolder.appending(path: "hollow.dmsync"))
star = LibraryReader.readGame(star.url)!
expect(GameActions.restore(named("cut.dmsync", in: star), in: star) == .failure(.damaged) && GameActions.restore(named("foreign.dmsync", in: star), in: star) == .failure(.otherTitle)
       && GameActions.restore(named("hollow.dmsync", in: star), in: star) == .failure(.empty)
       && GameActions.restore(SaveBackup(url: star.backupsFolder.appending(path: "gone.dmsync"), header: nil, size: 0), in: star) == .failure(.backupMissing),
       "a cut file, another game's save, an empty one and a missing one are refused")
expect((try? Data(contentsOf: star.saveFile!)) == cloudNow && LibraryReader.readGame(star.url)!.backups.count == 6, "and nothing was replaced or copied for them")
var lantern = games.first { $0.name == "Lantern Keep" }!
try! fm.createDirectory(at: lantern.backupsFolder, withIntermediateDirectories: true)
try! PackedSave.pack(files: [(path: "save/slot01.sav", contents: Data("lantern".utf8))], saved: saved, titleId: "0100c0ffee120000", device: "iPhone17,1")
    .write(to: lantern.backupsFolder.appending(path: "first.dmsync"))
lantern = LibraryReader.readGame(lantern.url)!
expect(lantern.save == nil && GameActions.restore(lantern.backups[0], in: lantern, now: restoredNow) == .success(nil), "a game with no save in the cloud yet: nothing to keep first")
lantern = LibraryReader.readGame(lantern.url)!
expect(lantern.save?.header?.restored == restoredNow && lantern.save?.url.deletingLastPathComponent().lastPathComponent == "0100C0FFEE120000" && lantern.backups.count == 1,
       "its save is now in the title's folder")

// MARK: iCloud Drive's placeholders

let pending = library.appending(path: "Faraway")
try? fm.createDirectory(at: pending.appending(path: "0100DDDD00000000"), withIntermediateDirectories: true)
try? Data().write(to: pending.appending(path: ".game.json.icloud"))
try? Data().write(to: pending.appending(path: "0100DDDD00000000/.save.dmsync.icloud"))
let faraway = LibraryReader.readGame(pending)
expect(faraway?.pending == ["game.json", "0100DDDD00000000/save.dmsync"] && faraway?.save?.pending == true && faraway?.name == "Faraway",
       "files not on the device yet: listed, asked for, named by the folder meanwhile \(faraway?.pending ?? [])")
try? fm.createDirectory(at: pending.appending(path: "Backups"), withIntermediateDirectories: true)
try? PackedSave.pack(files: [(path: "save/a", contents: Data([1]))], saved: saved, titleId: "0100DDDD00000000", device: "Mac16,9").write(to: pending.appending(path: "Backups/kept.dmsync"))
let far = LibraryReader.readGame(pending)!
expect(GameActions.restore(far.backups[0], in: far) == .failure(.cloudPending) && !fm.fileExists(atPath: pending.appending(path: "0100DDDD00000000/save.dmsync").path),
       "the cloud's save not on this device yet: it cannot be kept first, so nothing replaces it")

// MARK: The layout before (docs/frontends.md, The cloud saves layout)

// A save held directly in a game folder is the layout before: the cloud's save is <title ID>/save.dmsync, so the companion does not read it
let beforeLayout = library.appending(path: "Before")
try? fm.createDirectory(at: beforeLayout, withIntermediateDirectories: true)
try? Data("{\"bundleId\": \"io.github.icosisenpai.horizonnative.0100eeee00000000\", \"format\": 1, \"name\": \"Before\", \"titleId\": \"0100EEEE00000000\", \"version\": \"1.0.0\"}".utf8).write(to: beforeLayout.appending(path: "game.json"))
try? PackedSave.pack(files: [(path: "save/a", contents: Data([2]))], saved: saved, titleId: "0100EEEE00000000", device: "Mac16,9")
    .write(to: beforeLayout.appending(path: "save.dmsync"))
let before = LibraryReader.readGame(beforeLayout)
expect(before?.save == nil && before?.saveFile?.deletingLastPathComponent().lastPathComponent == "0100EEEE00000000" && before?.saveFile?.lastPathComponent == "save.dmsync",
       "a save held directly in a game folder is not the cloud's save: the companion reads <title ID>/save.dmsync")

// MARK: The live link: its lines (docs/companion.md, How it talks to the Mac)

var helloLine = LinkLine.phone("hello")
helloLine.format = LinkWire.format
helloLine.phone = "P1"
helloLine.token = "t"
expect(helloLine.encoded() == #"{"do":"hello","format":2,"phone":"P1","token":"t"}"#, "a line is one JSON object: its keys sorted, the ones it does not have left out")
if case .line(let back)? = LinkMessage.parse(helloLine.encoded() + "\n") {
    expect(back == helloLine, "read back as it was written")
} else {
    expect(false, "a line of the link is read")
}
if case .line(let later)? = LinkMessage.parse(#"{"link": "hello", "format": 1, "name": "Mac", "a key of a later build": [1, 2]}"#) {
    expect(later.link == "hello" && later.name == "Mac", "a key this build does not know is skipped, the line kept")
} else {
    expect(false, "a line with a key of a later build is read")
}
if case .event(let event)? = LinkMessage.parse(#"{"ev": "stage", "k": 3, "n": 7, "name": "sign for the device", "step": "", "t": 12.5}"#) {
    expect(event["k"] as? Int == 3 && event["name"] as? String == "sign for the device", "an event of the script is kept as the script wrote it")
} else {
    expect(false, "an event of the script is read")
}
expect(LinkMessage.parse("[12:00:01] plain text") == nil && LinkMessage.parse(#"{"other": 1}"#) == nil && LinkMessage.parse(#"{"link": "job", "state": 5}"#) == nil,
       "plain text, an object that is no line, a key of the wrong kind: skipped")

var lineBuffer = LineBuffer()
expect(lineBuffer.append(Data("{\"a\":1}\n{\"b\"".utf8)) == ["{\"a\":1}"], "a line is whole at its newline")
expect(lineBuffer.append(Data(":2}\n\n".utf8)) == ["{\"b\":2}"], "a line that came in two pieces; an empty line is none")
expect(lineBuffer.append(Data(repeating: 0x41, count: LinkWire.maxLine + 1)) == nil, "a line longer than the limit ends the connection")

// MARK: The live link: its keys

// The pairing code: 16 symbols of Crockford's base32 (80 bits), so that trying every code against a recorded or forged handshake is out of reach
let sample = "7KQ2M9XAB3CDEF0H"
expect(LinkKeys.code(typed: " 7kq2-m9xa b3cd-ef0h ") == sample && LinkKeys.code(typed: "7KQ2M9XAB3CDEFOH") == sample
       && LinkKeys.code(typed: "7KQ2M9XAB3CDEF0") == nil && LinkKeys.code(typed: sample + "1") == nil && LinkKeys.code(typed: "7KQ2M9XAB3CDEF0U") == nil
       && LinkKeys.code(typed: "\u{FF17}KQ2M9XAB3CDEF0H") == nil, "the code as typed: 16 symbols, any case, with or without spaces and dashes, O read as 0")
expect(LinkKeys.code(typed: "1111222233334444") == LinkKeys.code(typed: "ilIL222233334444"), "I and L are read as 1")
expect(LinkKeys.grouped(sample) == "7KQ2-M9XA-B3CD-EF0H", "shown in groups of four")   // new API
let codes = Set((0..<200).map { _ in LinkKeys.newCode() })
expect(codes.allSatisfy { $0.count == 16 && LinkKeys.code(typed: $0) == $0 } && codes.count == 200, "a new code is 16 symbols, and never the same one")
expect(LinkKeys.pairingKey(code: sample).count == 32 && LinkKeys.pairingKey(code: sample) == LinkKeys.pairingKey(code: sample)
       && LinkKeys.pairingKey(code: sample) != LinkKeys.pairingKey(code: "7KQ2M9XAB3CDEF0J"), "the pairing key comes from the code alone")
expect(LinkKeys.newKey().count == 32 && LinkKeys.newKey() != LinkKeys.newKey() && LinkKeys.same("abc", "abc") && !LinkKeys.same("abc", "abd") && !LinkKeys.same("abc", "abcd"),
       "a key is 32 random bytes; tokens compared whole")
expect(LinkKeys.newKeyID() != LinkKeys.newKeyID() && LinkKeys.newKeyID().hasPrefix("aethernx-link-2."), "each phone's key has an identity of its own")   // new API
let macKey = LinkPairing.newKey(), phoneKey = LinkPairing.newKey()   // new API
let linkSecret = LinkPairing.Secret(key: LinkKeys.newKey(), token: LinkKeys.newToken(), identity: LinkKeys.newKeyID())   // new API
let linkBox = try? LinkPairing.seal(linkSecret, mine: macKey, theirs: phoneKey.publicKey.rawRepresentation, code: sample)   // new API
expect(linkBox != nil && linkBox.flatMap { try? LinkPairing.open($0, mine: phoneKey, theirs: macKey.publicKey.rawRepresentation, code: sample) } == linkSecret,   // new API
       "the phone's own key, its identity and token, sealed by the Mac, are opened by the phone that typed the code")   // new API
expect(linkBox.flatMap { try? LinkPairing.open($0, mine: phoneKey, theirs: macKey.publicKey.rawRepresentation, code: "7KQ2M9XAB3CDEF0J") } == nil, "not with another code")   // new API
expect(linkBox.flatMap { try? LinkPairing.open($0, mine: LinkPairing.newKey(), theirs: macKey.publicKey.rawRepresentation, code: sample) } == nil,   // new API
       "not by one who recorded the pairing and tries the right code: the phone's own private key is needed")   // new API
// A pairing kept by a build from before each phone had a key of its own: it is dropped, and the person pairs again   // new API
let legacy = MemoryPairingStore([MacPairing(mac: "OLD", name: "Old Mac", key: LinkKeys.newKey(), keyID: nil, token: "t", paired: Date())])   // new API
MainActor.assumeIsolated {   // new API
    expect(MacLink(store: legacy, phoneID: "P", deviceName: "iPhone", deviceKind: "iPhone").pairings.isEmpty && legacy.load().isEmpty,   // new API
           "a pairing made with the shared key of format 1 is dropped: that key no longer opens anything")   // new API
}   // new API

// The line buffer stays linear: a peer that sends many short lines costs time in proportion to what it sends. Measured as a ratio, not against a clock,
// so a slow machine or an unoptimized build passes: four times the lines in one chunk cost about four times as long when the rest is copied once per call,
// sixteen times when it was copied once per line. Each size takes its best of five runs.
func emptyLinesTime(_ bytes: Int) -> TimeInterval {
    (0..<5).map { _ in
        var buffer = LineBuffer()
        let start = Date()
        _ = buffer.append(Data(repeating: 0x0A, count: bytes))
        return Date().timeIntervalSince(start)
    }.min()!
}
let smallBulk = emptyLinesTime(64 * 1024), largeBulk = emptyLinesTime(256 * 1024)
expect(largeBulk < max(smallBulk, 0.001) * 10, "256 KiB of empty lines is cut in \(Int(largeBulk * 1000)) ms, 64 KiB in \(Int(smallBulk * 1000)) ms: four times the lines, at most ten times as long")

// MARK: The live link: a job as the phone follows it

var jobLine = LinkLine.mac("job")
jobLine.id = "J1"
jobLine.state = "running"
jobLine.kind = "install"
jobLine.target = "device"
jobLine.titleId = title.lowercased()
jobLine.game = "Starfall Tactics"
jobLine.title = "Installing on iPhone"
var unknownState = jobLine
unknownState.state = "paused"
expect(BuildProgress(LinkLine.mac("hello")) == nil && BuildProgress(unknownState) == nil, "another line, or a state this build does not know, is no job")
let stageLines = [
    #"{"ev": "stage_end", "k": 1, "name": "rewrite", "ok": true, "summary": "9 modules", "elapsed": 14.2}"#,
    #"{"ev": "stage_end", "k": 2, "name": "iOS shaders", "ok": true, "summary": "cached", "elapsed": 3.1}"#,
    #"{"ev": "stage", "k": 3, "n": 7, "name": "sign for the device", "step": "", "t": 20.0}"#,
]
func apply(_ lines: [String], to job: inout BuildProgress) {
    for line in lines {
        if case .event(let event)? = LinkMessage.parse(line) { job.apply(event) }
    }
}
if var followed = BuildProgress(jobLine) {
    expect(followed.isRunning && followed.isInstall && followed.titleId == title && followed.fraction == nil, "a job line: a running install, its title ID in upper case, no progress yet")
    apply(stageLines, to: &followed)
    expect(followed.stageIndex == 3 && followed.stageCount == 7 && followed.stageName == "sign for the device" && followed.finished.map(\.index) == [1, 2],
           "Step 3 of 7: sign for the device, two stages behind it")
    expect(followed.fraction.map { abs($0 - 2.0 / 7.0) < 0.0001 } == true, "two stages of seven done")
    apply([#"{"ev": "progress", "k": 3, "name": "sign for the device", "step": "", "done": 1, "total": 2, "frac": 0.5, "eta": 40}"#], to: &followed)
    expect(followed.fraction.map { abs($0 - 2.5 / 7.0) < 0.0001 } == true && followed.eta == 40, "and half of the third")
    apply([#"{"ev": "say", "msg": "[12:00:03] [RED] signing failed: no team"}"#, #"{"ev": "a later event", "x": 1}"#], to: &followed)
    expect(followed.failure == "signing failed: no team" && followed.lastMessage == "[RED] signing failed: no team" && followed.stageIndex == 3,
           "a [RED] line is why it stopped; an event this build does not know changes nothing")
    var endedLine = jobLine
    endedLine.state = "failed"
    endedLine.message = "The install stopped."
    followed.update(endedLine)
    expect(followed.state == .failed && followed.failure == "The install stopped." && followed.stageIndex == 3, "the job's end: the Mac's own words for why, what the events built kept")
    endedLine.id = "J2"
    endedLine.state = "succeeded"
    followed.update(endedLine)
    expect(followed.state == .failed, "another job's line changes nothing")
} else {
    expect(false, "a job line makes a job")
}

// MARK: The live link: the phone's end with a scripted Mac (no connection; link_check.swift has the real one)

// MacLink lives on the main actor, and this file's top level is not async: the main thread says so itself.
MainActor.assumeIsolated {
    MainActor.assumeIsolated {
    let scripted = MacLink(store: MemoryPairingStore(), phoneID: "P1", deviceName: "iPhone", deviceKind: "iPhone")
        var endedJobs: [BuildProgress] = []
        scripted.onJobEnded = { endedJobs.append($0) }
        expect(!scripted.isConnected && scripted.status == .off && !scripted.requestInstall(titleId: title), "no Mac: nothing to ask")
        scripted.play([#"{"link": "hello", "format": 1, "mac": "M1", "name": "Studio Mac", "app": "1.1.0"}"#, jobLine.encoded()] + stageLines, from: "A Mac")
        expect(scripted.status == .connected("Studio Mac") && scripted.job?.stageIndex == 3 && scripted.job?.game == "Starfall Tactics", "the Mac's name from its hello, its job and where it is")
        expect(scripted.requestInstall(titleId: title.lowercased()) && scripted.answers[title]?.state == "asked", "an install asked of the scripted Mac")
        var succeededLine = jobLine
        succeededLine.state = "succeeded"
        scripted.play([succeededLine.encoded(), succeededLine.encoded()], from: "A Mac")
        expect(scripted.job?.state == .succeeded && endedJobs.map(\.id) == ["J1"], "a job that ends while it is followed is announced, once")
        scripted.dismissJob()
        expect(scripted.job == nil, "a job that ended is put away")
    }

    // MARK: Nextendo Network (dm/ios/Sources/Nextendo.swift, compiled into this check by test_companion.py): the sign-in, the routes against canned answers, the signed catalog. No network, no Keychain.

    /// An async call run to its end from this top-level code, which is not async: on the cooperative pool, while this thread waits.
    final class Outcome<T>: @unchecked Sendable {
        var result: Result<T, Error>?
    }
    func blocking<T>(_ work: @escaping @Sendable () async throws -> T) -> Result<T, Error> {
        let outcome = Outcome<T>()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do { outcome.result = .success(try await work()) } catch { outcome.result = .failure(error) }
            done.signal()
        }
        done.wait()
        return outcome.result!
    }

    /// Canned answers by path, and the requests they answered.
    final class CannedNextendo: @unchecked Sendable {
        private let lock = NSLock()
        var answers: [String: (Int, String, [String: String])] = [:]
        private(set) var requests: [URLRequest] = []

        func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
            lock.lock()
            defer { lock.unlock() }
            requests.append(request)
            let path = request.url?.path ?? ""
            guard let answer = answers[path] else { throw NextendoError.network("no answer for \(path)") }
            return (Data(answer.1.utf8), HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: "HTTP/1.1", headerFields: answer.2)!)
        }

        var last: URLRequest? { lock.lock(); defer { lock.unlock() }; return requests.last }
    }

    func formFields(_ request: URLRequest?) -> [String: String] {
        let body = request?.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
        var out: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? "" }
            if parts.count == 2 { out[parts[0]] = parts[1] }
        }
        return out
    }

    let rfc = NextendoAuthorization(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", state: "s1")
    expect(rfc.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "the PKCE challenge of RFC 7636's own example")
    let fresh = NextendoAuthorization()
    expect(fresh.verifier.count == 43 && fresh.verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } && fresh.verifier != NextendoAuthorization().verifier,
           "a new verifier: 43 base64url characters, never the same twice")
    let signInURL = URLComponents(url: rfc.url(clientID: "nxc_test"), resolvingAgainstBaseURL: false)!
    let signInItems = Dictionary(uniqueKeysWithValues: (signInURL.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    expect(signInURL.host == "nextendo.network" && signInURL.path == "/api/oauth/authorize" && signInItems["client_id"] == "nxc_test"
           && signInItems["response_type"] == "code" && signInItems["redirect_uri"] == "aethernx://oauth/callback" && signInItems["code_challenge"] == rfc.challenge
           && signInItems["code_challenge_method"] == "S256" && signInItems["scope"] == Nextendo.scopes && signInItems["state"] == "s1",
           "the sign-in page asks for a code with PKCE, the app's redirect, its scopes and the state")
    expect((try? rfc.code(from: URL(string: "aethernx://oauth/callback?code=C0DE&state=s1")!)) == "C0DE", "the code of the answer to this sign-in")
    func codeError(_ callback: String) -> NextendoError? {
        do { _ = try rfc.code(from: URL(string: callback)!); return nil } catch { return error as? NextendoError }
    }
    expect(codeError("aethernx://oauth/callback?code=C0DE&state=other") == .stateMismatch, "an answer to another sign-in is refused")
    expect(codeError("aethernx://oauth/callback?error=access_denied&state=s1") == .declined, "the player said no")
    expect(codeError("https://example.org/callback?code=C0DE&state=s1") == .badResponse, "a redirect that is not the app's")
    expect(Nextendo.isClientID("nxc_AbC-12_x") && !Nextendo.isClientID("nxc_") && !Nextendo.isClientID("abc") && !Nextendo.isClientID("nxc_a b"),
           "a client ID as the developer portal gives it")
    expect(Nextendo.sameVersion("1.8", "1.8.0") && Nextendo.sameVersion("4.0.1", " 4.0.1") && !Nextendo.sameVersion("4.0.0", "4.0.1") && !Nextendo.sameVersion("1.10", "1.1"),
           "versions compare by their numbers")

    let clock = Date(timeIntervalSince1970: 1_800_000_000)
    let canned = CannedNextendo()
    let client = NextendoClient(clientID: "nxc_test", send: { try canned.send($0) }, now: { clock })
    canned.answers["/api/oauth/token"] = (200, #"{"access_token": "A1", "refresh_token": "R1", "token_type": "Bearer", "expires_in": 3600, "scope": "game.matchmaking identity"}"#, [:])
    let signedIn = try? blocking { try await client.exchange(code: "C0DE", verifier: rfc.verifier) }.get()
    let exchange = canned.last
    expect(signedIn == NextendoTokens(access: "A1", refresh: "R1", expires: clock.addingTimeInterval(3600), scope: "game.matchmaking identity") && signedIn?.allowsOnlinePlay == true,
           "a code exchanged for tokens that last an hour")
    expect(exchange?.httpMethod == "POST" && exchange?.value(forHTTPHeaderField: "X-Nextendo-Client-Id") == "nxc_test"
           && exchange?.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded"
           && formFields(exchange) == ["grant_type": "authorization_code", "client_id": "nxc_test", "code": "C0DE", "code_verifier": rfc.verifier,
                                       "redirect_uri": "aethernx://oauth/callback"],
           "the exchange is a form with the verifier and the same redirect, and names the app")
    canned.answers["/api/oauth/token"] = (200, #"{"access_token": "A2", "refresh_token": "R2", "expires_in": 3600}"#, [:])
    let renewed = try? blocking { try await client.refreshed(signedIn!) }.get()
    expect(renewed?.access == "A2" && renewed?.refresh == "R2" && renewed?.scope == "game.matchmaking identity" && formFields(canned.last)["refresh_token"] == "R1",
           "a renewal sends the refresh token and keeps the new one")
    func failure<T>(_ result: Result<T, Error>) -> NextendoError? {
        if case .failure(let error) = result { return error as? NextendoError }
        return nil
    }
    canned.answers["/api/oauth/token"] = (400, #"{"error": "invalid_grant"}"#, [:])
    expect(failure(blocking { try await client.refreshed(signedIn!) }) == .signedOut, "a refused renewal means signing in again")
    canned.answers["/api/oauth/token"] = (403, #"{"error": "access_denied", "code": "app_suspended"}"#, [:])
    expect(failure(blocking { try await client.refreshed(signedIn!) }) == .appRefused("app_suspended"), "a suspended app, as Nextendo names it")
    canned.answers["/api/oauth/token"] = (429, "", ["Retry-After": "30"])
    expect(failure(blocking { try await client.refreshed(signedIn!) }) == .rateLimited(30), "too many requests, with the wait Nextendo asks for")
    canned.answers["/api/oauth/token"] = (503, "", [:])
    expect(failure(blocking { try await client.refreshed(signedIn!) }) == .unavailable, "a server that does not answer as it should")

    canned.answers["/api/oauth/userinfo"] = (200, #"{"scope": "identity", "pid": 1234567890, "username": "player", "friend_code": "SW-0000-0000-0001"}"#, [:])
    let profile = try? blocking { try await client.profile(access: "A1") }.get()
    expect(profile == NextendoProfile(pid: 1_234_567_890, username: "player", friendCode: "SW-0000-0000-0001") && profile?.name == "player"
           && canned.last?.value(forHTTPHeaderField: "Authorization") == "Bearer A1" && canned.last?.url?.query == nil,
           "who signed in, asked with the token in its header and never in the address")
    canned.answers["/api/nex-token"] = (200, #"{"nex_token": "nx2.T0K3N", "pid": 1234567890, "friend_code": "SW-0000-0000-0001", "username": "player", "expires_in": 86400}"#, [:])
    let gameToken = try? blocking { try await client.gameToken(access: "A1") }.get()
    expect(gameToken == NextendoGameToken(token: "nx2.T0K3N", expires: clock.addingTimeInterval(86_400), pid: 1_234_567_890, username: "player"),
           "a game token for 24 hours, with the account it belongs to")
    canned.answers["/api/nex-token"] = (200, #"{"nex_token": "nx2.A B", "pid": 1234567890}"#, [:])
    expect(failure(blocking { try await client.gameToken(access: "A1") }) == .badResponse, "a token that is not one word of printable ASCII is not passed on")
    canned.answers["/api/nex-token"] = (200, #"{"nex_token": "nx2.T0K3N"}"#, [:])
    expect(failure(blocking { try await client.gameToken(access: "A1") }) == .badResponse, "a token with no account is not passed on")
    canned.answers["/api/nex-token"] = (403, "{}", [:])
    expect(failure(blocking { try await client.gameToken(access: "A1") }) == .missingScope, "no game token without game.matchmaking")
    canned.answers["/api/online-status"] = (200, #"{"allow": false, "reason": "discord_unlinked"}"#, [:])
    let onlineStatus = try? blocking { try await client.onlineStatus(gameToken: "NX2") }.get()
    expect(onlineStatus == NextendoOnlineStatus(allow: false, reason: "discord_unlinked") && canned.last?.value(forHTTPHeaderField: "Authorization") == "Bearer NX2",
           "the account's status, asked with the game token")
    canned.answers["/api/developers/network-config"] = (200, #"""
    {"server_host": "nex.nextendo.network", "nat_host": "nat.nextendo.network", "npln": {"nextrupees": {"hosts": ["a.npln.srv.nintendo.net"], "port": 443}},
     "ca_pem": "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"}
    """#, [:])
    let network = try? blocking { try await client.networkConfig(access: "A1") }.get()
    expect(network == NextendoNetworkConfig(serverHost: "nex.nextendo.network", natHost: "nat.nextendo.network",
                                            caPEM: "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n")
           && canned.last?.value(forHTTPHeaderField: "Authorization") == "Bearer A1", "where the game's connections go, asked with the access token")
    canned.answers["/api/developers/network-config"] = (200, #"{"server_host": "nex.nextendo.network -o x", "ca_pem": "-----BEGIN CERTIFICATE-----"}"#, [:])
    expect(failure(blocking { try await client.networkConfig(access: "A1") }) == .badResponse, "a server that is not a host name is not passed on")
    canned.answers["/api/developers/network-config"] = (200, #"{"server_host": "nex.nextendo.network"}"#, [:])
    expect(failure(blocking { try await client.networkConfig(access: "A1") }) == .badResponse, "no roots, no online play: TLS would fail")
    expect(Nextendo.isHostName("nex.nextendo.network") && Nextendo.isHostName("a-1.b") && !Nextendo.isHostName("Nex.nextendo.network") && !Nextendo.isHostName("nextendo")
           && !Nextendo.isHostName("-a.b") && !Nextendo.isHostName("a..b") && !Nextendo.isHostName("a.b/c"), "host names")
    canned.answers["/api/presence"] = (200, #"{"ok": true, "platform": "emulator", "pf": 1}"#, [:])
    _ = blocking { try await client.publishPresence(access: "A1", status: 2, titleID: "0100152000022000") }
    let presence = canned.last.flatMap { $0.httpBody }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    expect(canned.last?.httpMethod == "POST" && canned.last?.value(forHTTPHeaderField: "Content-Type") == "application/json"
           && canned.last?.value(forHTTPHeaderField: "Authorization") == "Bearer A1" && presence?["status"] as? Int == 2
           && presence?["app_id"] as? String == "0100152000022000" && presence?["platform"] as? String == "emulator" && presence?.count == 3,
           "what friends see: in a game, which one, from an emulator")
    _ = blocking { try await client.publishPresence(access: "A1", status: 0, titleID: nil) }
    expect(canned.last.flatMap { $0.httpBody }.map { String(decoding: $0, as: UTF8.self) }.map { !$0.contains("app_id") } == true, "offline names no game")
    canned.answers["/api/nex-session"] = (200, #"{"ok": true, "session_id": "s"}"#, [:])
    _ = blocking { try await client.markSession(gameToken: "nx2.T0K3N") }
    expect(canned.last?.url?.path == "/api/nex-session" && canned.last?.httpMethod == "POST" && canned.last?.value(forHTTPHeaderField: "Authorization") == "Bearer nx2.T0K3N",
           "the device's session, with the game token")
    if let gameToken, let network {
        let environment = Nextendo.gameEnvironment(token: gameToken, network: network, rootsFile: "/r/nextendo-roots.pem", version: "4.0.1")
        expect(environment == ["DM_ONLINE": "nextendo", "DM_NEXTENDO_TOKEN": "nx2.T0K3N", "DM_NEXTENDO_PID": "1234567890", "DM_NEXTENDO_NAME": "player",
                               "DM_NEXTENDO_SERVER": "nex.nextendo.network", "DM_NEXTENDO_NAT": "nat.nextendo.network", "DM_NEXTENDO_CA": "/r/nextendo-roots.pem",
                               "DM_NEXTENDO_VERSION": "4.0.1"], "a game's environment, as the engine reads it (docs/frontends.md)")
        let bare = Nextendo.gameEnvironment(token: NextendoGameToken(token: "nx2.T", expires: clock, pid: 7, username: nil),
                                            network: NextendoNetworkConfig(serverHost: "nex.nextendo.network", natHost: nil, caPEM: ""), rootsFile: "/r.pem", version: nil)
        expect(Set(bare.keys) == ["DM_ONLINE", "DM_NEXTENDO_TOKEN", "DM_NEXTENDO_PID", "DM_NEXTENDO_SERVER", "DM_NEXTENDO_CA"], "and without what Nextendo did not give")
    } else {
        expect(false, "a game token and a network configuration to build an environment with")
    }

    let catalogKey = Curve25519.Signing.PrivateKey()
    let catalogKeyText = catalogKey.publicKey.rawRepresentation.base64EncodedString()
    func catalogEnvelope(_ payload: String, keyID: String = Nextendo.catalogKeyID, signedBy key: Curve25519.Signing.PrivateKey = catalogKey, tamper: Bool = false) -> Data {
        let bytes = Data(payload.utf8)
        let signature = try! key.signature(for: bytes)
        let sent = tamper ? Data(payload.replacingOccurrences(of: "4.0.1", with: "4.0.0").utf8) : bytes
        return Data(#"{"key_id": "\#(keyID)", "payload": "\#(sent.base64EncodedString())", "signature": "\#(signature.base64EncodedString())"}"#.utf8)
    }
    let catalogPayload = #"""
    {"revision": 7, "document_type": "game_catalog", "schema_version": 1, "issued_at": "2027-01-15T08:00:00.123456Z", "expires_at": "2027-01-15T20:00:00.381129Z",
     "games": [
      {"title_ids": ["0100152000022000"], "name": "Mario Kart 8 Deluxe", "enabled": true, "protocol": "nex", "required_capabilities": ["versions.exact.v1"],
       "versions": {"policy": "exact", "accepted": ["4.0.1"], "recommended": "4.0.1"}},
      {"title_ids": ["0100aaaa00000000"], "name": "Paused Game", "enabled": false, "versions": {"policy": "exact", "accepted": ["1.0.0"], "recommended": "1.0.0"}},
      {"title_ids": ["0100bbbb00000000"], "name": "Newer Rules", "enabled": true, "required_capabilities": ["versions.range.v2"]},
      {"title_ids": "not a list", "name": "Odd Entry"}
     ]}
    """#
    let catalog = try? NextendoCatalog(verifying: catalogEnvelope(catalogPayload), key: catalogKeyText, now: clock)
    expect(catalog?.revision == "7" && catalog?.games.count == 3 && catalog?.expires == Nextendo.date("2027-01-15T20:00:00Z")
           && catalog?.issued == Nextendo.date("2027-01-15T08:00:00Z"),
           "a signed catalog is read, its times with fractions of a second, an entry of an unknown shape left out")
    func catalogError(_ envelope: Data, now: Date = clock) -> NextendoError? {
        do { _ = try NextendoCatalog(verifying: envelope, key: catalogKeyText, now: now); return nil } catch { return error as? NextendoError }
    }
    expect(catalogError(catalogEnvelope(catalogPayload, tamper: true)) == .untrustedCatalog, "a changed catalog fails its signature")
    expect(catalogError(catalogEnvelope(catalogPayload, signedBy: Curve25519.Signing.PrivateKey())) == .untrustedCatalog, "a catalog signed by another key")
    expect(catalogError(catalogEnvelope(catalogPayload, keyID: "catalog-key-2")) == .untrustedCatalog, "a catalog that names another key")
    expect(catalogError(catalogEnvelope(catalogPayload), now: Nextendo.date("2027-01-16T00:00:00Z")!) == .untrustedCatalog, "a catalog whose time is over")
    expect(catalogError(catalogEnvelope(catalogPayload.replacingOccurrences(of: "game_catalog", with: "npln_title_index"))) == .untrustedCatalog,
           "a signed document of another kind")
    if let catalog {
        expect(catalog.availability(titleID: "0100152000022000", version: "4.0.1") == .ready, "Mario Kart 8 Deluxe at 4.0.1 is taken")
        expect(catalog.availability(titleID: "0100152000022000", version: "4.0.0") == .needsVersion("4.0.1")
               && catalog.availability(titleID: "0100152000022000", version: nil) == .needsVersion("4.0.1"), "another version, or one not read yet, needs 4.0.1")
        expect(catalog.availability(titleID: "0100AAAA00000000", version: "1.0.0") == .paused, "an entry that is not open now, by a title ID in upper case")
        expect(catalog.availability(titleID: "0100BBBB00000000", version: "1.0.0") == .unsupported, "an entry that needs what this build cannot do")
        expect(catalog.availability(titleID: "0100F2C0115B6000", version: "1.4.2") == .notListed, "a game Nextendo does not list")
        expect(catalog.availability(titleID: "0400C3F00006E000", version: "1.8", guideVersion: "1.8.0") == .ready
               && catalog.availability(titleID: "0400C3F00006E000", version: "1.7.0", guideVersion: "1.8.0") == .needsVersion("1.8.0"),
               "Mario Kart World, opened by the guide (its profile's nextendo_version) and not in the catalog, at 1.8.0")
        expect(catalog.availability(titleID: "0400C3F00006E000", version: "1.8.0") == .notListed && catalog.availability(titleID: "0400C3F00006E000", version: "1.8.0", guideVersion: " ") == .notListed,
               "without a guide version, a game the catalog does not list is not listed")
        expect(catalog.availability(titleID: "0100152000022000", version: "4.0.1", guideVersion: "9.9.9") == .ready, "the catalog's entry wins over a guide version")
    } else {
        expect(false, "the signed catalog")
    }

    let sessionStore = MemoryNextendoSessionStore()
    sessionStore.save(NextendoSession(tokens: signedIn!, profile: profile))
    let roundTrip = try? JSONDecoder().decode(NextendoSession.self, from: JSONEncoder().encode(sessionStore.load()!))
    expect(roundTrip == sessionStore.load(), "a session survives the store's encoding")
    sessionStore.save(nil)
    expect(sessionStore.load() == nil, "signing out forgets it")

    // MARK: The tools' messages by code (ToolText.swift, docs/frontends.md: Messages in the player's language)

    do {
        // The engine's and the tool's Italian tables, as the apps bundle them, read from a folder of their own
        let repo = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let italian = root.appending(path: "tables/it.lproj")
        try? fm.createDirectory(at: italian, withIntermediateDirectories: true)
        for source in [repo.appending(path: "dm/i18n/it.lproj/Engine.strings"), repo.appending(path: "dm/i18n/it.lproj/Engine.stringsdict"),
                       repo.appending(path: "studio/Resources/it.lproj/Tools.strings"), repo.appending(path: "studio/Resources/it.lproj/Tools.stringsdict")] {
            try? fm.copyItem(at: source, to: italian.appending(path: source.lastPathComponent))
        }
        let tables = Bundle(url: italian)!
        let noBase = ToolMessage(code: "build.no_base", args: ["folder": .text("/Giochi/Zelda"), "title_id": .text("0100000000010000")])
        expect(ToolText.render("no base game NSP found in /Giochi/Zelda (title ID 0100000000010000)", noBase, bundle: tables)
               == "nessun NSP del gioco base trovato in /Giochi/Zelda (title ID 0100000000010000)", "a scan error in the app's language, by its code")
        let failed = ToolMessage(code: "run.tool_failed", args: ["reason": .message(ToolMessage(code: "run.tool_exit", args: ["tool": .text("nx_extract"), "status": .text("6")])),
                                                                 "log": .text("/tmp/x.log")])
        expect(ToolText.render(failed, bundle: tables) == "nx_extract: codice di uscita 6 (output completo: /tmp/x.log)", "a message inside a message")
        let one = ToolMessage(code: "summary.files_size", args: ["count": .integer(1), "size_ibytes": .integer(3 << 20)])
        let many = ToolMessage(code: "summary.files_size", args: ["count": .integer(2), "size_ibytes": .integer(3 << 20)])
        expect(ToolText.render(one, bundle: tables)?.hasPrefix("1 file, ") == true && ToolText.render(many, bundle: tables)?.hasPrefix("2 file, ") == true,
               "a counted message takes its form by the count, and a size in binary units")
        expect(ToolText.render(ToolMessage(code: "build.tools_missing", args: ["tools": .list(["zstd", "make"])]), bundle: tables)?.hasPrefix("strumenti non trovati: zstd") == true,
               "a list as the language joins one")
        expect(ToolText.render("english", ToolMessage(code: "build.no_such_code"), bundle: tables) == "english", "a code the tables do not have: the English")
        expect(ToolText.render("english", ToolMessage(code: "build.no_base", args: ["folder": .text("/x")]), bundle: tables) == "english",
               "an argument missing: the English, never a sentence with a hole")
        expect(ToolText.render("english", ToolMessage(code: "summary.files_size", args: ["count": .text("2"), "size_ibytes": .integer(1)]), bundle: tables) == "english",
               "a count that is not a number: the English")
        let event = try! JSONSerialization.jsonObject(with: Data(#"{"ev": "stage", "name": "extract v0", "name_i18n": {"code": "stage.extract", "args": {"name": "v0"}}, "step": "x", "step_i18n": {"code": 7}}"#.utf8)) as! [String: Any]
        expect(ToolLine(event, "name") == ToolLine("extract v0", ToolMessage(code: "stage.extract", args: ["name": .text("v0")])) && ToolLine(event, "step").message == nil,
               "a field with its code from an event; a code that is not one is ignored")
        expect(ToolStage(ToolLine(event, "name")) == .extract && ToolStage(ToolLine("sign for the device")) == .sign && ToolStage(ToolLine("something new")) == nil
               && ToolStage(ToolLine("nothing like it", ToolMessage(code: "install.stage_copy"))) == .copyGameFiles
               && ToolStage(ToolLine("copy the game files", ToolMessage(code: "engines.stage_verify_nxkit"))) == .copyGameFiles,
               "a stage told by its code, else by its English name")
        struct Scan: Decodable { var reasonI18N: ToolMessage? }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let scanned = try? decoder.decode(Scan.self, from: Data(#"{"reason_i18n": {"code": "engines.titles_only", "args": {"engine": "X", "titles": ["0100"], "size_bytes": 5}}}"#.utf8))
        expect(scanned?.reasonI18N == ToolMessage(code: "engines.titles_only", args: ["engine": .text("X"), "titles": .list(["0100"]), "size_bytes": .integer(5)]),
               "a message decoded from the scan's JSON keeps its argument names as written")
        let stderr = "aethernx: no such folder: /x\n" + #"{"ev": "error", "msg": "no such folder: /x", "msg_i18n": {"code": "cli.no_such_folder", "args": {"folder": "/x"}}}"#
        expect(ToolText.error(stderr: stderr, bundle: tables) == ToolText.render(ToolMessage(code: "cli.no_such_folder", args: ["folder": .text("/x")]), bundle: tables)
               && ToolText.error(stderr: stderr, bundle: tables) != "no such folder: /x", "why a command stopped, from its JSON error line")
        expect(ToolText.error(stderr: "Traceback\nValueError: x\n") == "ValueError: x", "without one, the last line it wrote")

        var jobLine = LinkLine.mac("job")
        jobLine.id = "J"
        jobLine.state = "running"
        var job = BuildProgress(jobLine)!
        job.apply(event)
        job.apply(["ev": "say", "msg": "[12:00:00] [RED] no base game NSP found in /x (title ID 01)",
                   "msg_i18n": ["code": "build.no_base", "args": ["folder": "/x", "title_id": "01"]]])
        expect(job.stage.message?.code == "stage.extract" && job.failure == "no base game NSP found in /x (title ID 01)" && job.failureMessage?.code == "build.no_base",
               "the phone keeps the codes of the stage and the failure, to show them in its own language")
    }

    // MARK: The look (Appearance.swift): the choice, the motion, and the Mac's look the phone follows

    let lookDefaults = UserDefaults(suiteName: "companion-check-look-\(UUID().uuidString)")!
    expect(Appearance.chosen(in: lookDefaults) == .applePremium && Appearance.motion(in: lookDefaults) == .full && !Appearance.followsMac(in: lookDefaults),
           "a phone that made no choice shows Apple Premium, full motion, and does not follow the Mac")
    lookDefaults.set("neoJapanese", forKey: Appearance.themeKey)
    lookDefaults.set("reduced", forKey: Appearance.motionKey)
    lookDefaults.set(true, forKey: Appearance.followKey)
    expect(Appearance.chosen(in: lookDefaults) == .neoJapanese && Appearance.motion(in: lookDefaults) == .reduced && Appearance.followsMac(in: lookDefaults),
           "the stored choice, motion and follow flag are read back")
    lookDefaults.set("studioSomething", forKey: Appearance.themeKey)
    lookDefaults.set("loud", forKey: Appearance.motionKey)
    expect(Appearance.chosen(in: lookDefaults) == .applePremium && Appearance.motion(in: lookDefaults) == .full,
           "a value that is not one of the four looks, or of the three motion levels, is the default")
    expect(Appearance.resolved(.full, reduceMotion: true) == .reduced && Appearance.resolved(.full, reduceMotion: false) == .full,
           "Reduce Motion in iOS makes full motion reduced, and full stays full without it")
    expect(Appearance.resolved(.off, reduceMotion: true) == .off && Appearance.resolved(.reduced, reduceMotion: false) == .reduced,
           "off stays off with Reduce Motion, and reduced stays reduced")
    expect(Appearance.effective(chosen: .luxuryGaming, follows: true, paired: true, macTheme: .neoJapanese) == .neoJapanese,
           "following a paired Mac, the phone takes the Mac's look")
    expect(Appearance.effective(chosen: .luxuryGaming, follows: false, paired: true, macTheme: .neoJapanese) == .luxuryGaming,
           "not following, the phone keeps its own choice, whatever the Mac shows")
    expect(Appearance.effective(chosen: .luxuryGaming, follows: true, paired: false, macTheme: .neoJapanese) == .luxuryGaming,
           "not paired, the Mac's last look is not followed")
    expect(Appearance.effective(chosen: .luxuryGaming, follows: true, paired: true, macTheme: nil) == .luxuryGaming,
           "a Mac that says no look (an older Studio) leaves the phone's choice in place")
    lookDefaults.set(true, forKey: Appearance.followKey)
    Appearance.choose(.neoJapanese, in: lookDefaults)
    expect(Appearance.effective(chosen: Appearance.chosen(in: lookDefaults), follows: Appearance.followsMac(in: lookDefaults), paired: true, macTheme: .nextGenConsole)
           == .neoJapanese, "a look picked while the phone follows the Mac shows at once: the phone stops following")
    Appearance.storeMacTheme(.nextGenConsole, in: lookDefaults)
    expect(Appearance.macTheme(in: lookDefaults) == .nextGenConsole, "the Mac's look is kept for the phone")
    Appearance.storeMacTheme(nil, in: lookDefaults)
    expect(Appearance.macTheme(in: lookDefaults) == nil && lookDefaults.object(forKey: Appearance.macThemeKey) == nil,
           "a hello with no look of the Mac's forgets the stored one")
    expect(CompanionTheme.allCases.map(\.rawValue) == ["applePremium", "nextGenConsole", "luxuryGaming", "neoJapanese"],
           "the four looks keep Studio's raw values, so the link's theme names them")
    expect([Appearance.themeKey, Appearance.motionKey, Appearance.followKey, Appearance.macThemeKey].allSatisfy { !$0.contains(".") }, "no preference key has a dot in it")

    // MARK: Live Activities and widgets (LiveActivity.swift, JobActivityMapping.swift): the job's state, the stale rule, the snapshot and the neutral state

    let stageText: (ToolLine) -> String = { $0.text }
    var live = BuildProgress(jobLine)!   // the running install of the checks above
    apply(stageLines, to: &live)
    apply([#"{"ev": "progress", "k": 3, "name": "sign for the device", "step": "", "frac": 0.5, "eta": 150}"#], to: &live)
    let running = JobActivityState.make(from: live, device: "Test iPhone", stageText: stageText)
    expect(running.outcome == .running && running.kind == .install && running.stageIndex == 3 && running.stageCount == 7 && running.stage == "sign for the device",
           "a running install is at step 3 of 7, with its stage's name")
    expect(running.progress.map { abs($0 - 2.5 / 7.0) < 0.0001 } == true && running.minutesLeft == 3 && running.device == "Test iPhone",
           "progress over the whole job, three minutes left for 150 s (rounded up), the phone's name for the device")
    var buildLine = jobLine
    buildLine.id = "B1"
    buildLine.kind = "build"
    buildLine.target = nil
    let build = JobActivityState.make(from: BuildProgress(buildLine)!, device: "Test iPhone", stageText: stageText)
    expect(build.kind == .build && build.device == nil && build.stageIndex == 0 && build.stage.isEmpty && build.minutesLeft == nil,
           "a build is not an install: no device, and no stage before the first one")
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    expect(!JobFreshness.isStale(updatedAt: t0, now: t0.addingTimeInterval(120)) && JobFreshness.isStale(updatedAt: t0, now: t0.addingTimeInterval(121)),
           "a running job is stale only after its window: not at 120 s without a word, stale at 121 s")
    expect(JobFreshness.staleDate(after: t0) == t0.addingTimeInterval(120) && JobFreshness.isLive(running, now: running.updatedAt),
           "the activity's stale date is the window after the last word; a job just heard of is live")
    var endedLine = jobLine
    endedLine.state = "failed"
    endedLine.message = "The install stopped."
    var failedJob = live
    failedJob.update(endedLine)
    let failed = JobActivityState.make(from: failedJob, device: "Test iPhone", stageText: stageText)
    expect(failed.outcome == .failed && failed.detail == "The install stopped." && failed.minutesLeft == nil && failed.outcome.isEnded,
           "a failed job keeps the Mac's words for why, and shows no time left")
    var doneJob = live
    var doneLine = jobLine
    doneLine.state = "succeeded"
    doneJob.update(doneLine)
    // A tool's error can be pages long, and iOS drops an activity's update over 4 KB: the job would stay "running" on the Lock Screen
    var longLine = failedJob
    longLine.apply(["ev": "say", "msg": "[RED] " + String(repeating: "a long error of xcodebuild, ", count: 1000)])
    let long = JobActivityState.make(from: longLine, device: "Test iPhone", stageText: { _ in String(repeating: "段階", count: 3000) })
    expect(long.outcome == .failed && long.detail.hasSuffix("…") && ((try? JSONEncoder().encode(long))?.count ?? .max) < 4096, "a long failure still fits in a Live Activity")
    let succeeded = JobActivityState.make(from: doneJob, device: "Test iPhone", stageText: stageText)
    expect(succeeded.outcome == .succeeded && succeeded.progress == 1 && succeeded.detail.isEmpty && succeeded.device == "Test iPhone",
           "a succeeded job is full, with no detail, and names the device of an install")
    expect(JobFreshness.isRecent(succeeded, now: succeeded.updatedAt.addingTimeInterval(JobFreshness.bannerAfterEnd)) && !JobFreshness.isRecent(succeeded, now: succeeded.updatedAt.addingTimeInterval(JobFreshness.bannerAfterEnd + 1)),
           "a finished job is news for the banner's window, then not")
    var stoppedLine = jobLine
    stoppedLine.state = "cancelled"
    var stoppedJob = live
    stoppedJob.update(stoppedLine)
    expect(JobActivityState.make(from: stoppedJob, device: nil, stageText: stageText).outcome == .cancelled, "a cancelled job is cancelled")

    var freshJob = running
    freshJob.updatedAt = t0
    let snapshot0 = CompanionSnapshot(written: t0, theme: "luxuryGaming",
                                   mac: CompanionSnapshot.Mac(name: "Studio Mac", connected: true, job: running),
                                   games: [CompanionSnapshot.Game(titleId: title, name: "Starfall Tactics", lastSaved: t0, hasCover: false)])
    expect(MacHeadline.of(nil, now: t0) == .notPaired && MacHeadline.of(CompanionSnapshot(written: t0, theme: nil, mac: nil, games: []), now: t0) == .notPaired,
           "no snapshot, or one with no Mac, is not paired")
    var liveSnapshot = snapshot0
    liveSnapshot.mac?.job = freshJob
    expect(MacHeadline.of(liveSnapshot, now: t0.addingTimeInterval(10)) == .running(name: "Studio Mac", freshJob),
           "a connected Mac with a job heard of within the window is running, with its stage and progress")
    expect(MacHeadline.of(liveSnapshot, now: t0.addingTimeInterval(200)) == .lastSeen(name: "Studio Mac", at: freshJob.updatedAt),
           "the same job past the window is last seen: no progress is claimed")
    expect(MacHeadline.of(liveSnapshot, now: t0.addingTimeInterval(13 * 3600)) == .notConnected(name: "Studio Mac"), "after half a day it is just not connected")
    expect(MacHeadline.changes(liveSnapshot, after: t0.addingTimeInterval(10)).count == 2 && MacHeadline.changes(liveSnapshot, after: t0.addingTimeInterval(200)).count == 1,
           "the widget's timeline has an entry at each moment the headline changes by itself")
    var offSnapshot = liveSnapshot
    offSnapshot.mac?.connected = false
    expect(MacHeadline.of(offSnapshot, now: t0.addingTimeInterval(10)) == .notConnected(name: "Studio Mac"), "a Mac not connected says so")
    var idleSnapshot = snapshot0
    idleSnapshot.mac?.job = nil
    expect(MacHeadline.of(idleSnapshot, now: t0) == .ready(name: "Studio Mac"), "a connected Mac with no job is ready")
    expect(MacHeadline.of(idleSnapshot, now: t0.addingTimeInterval(600)) == .lastSeen(name: "Studio Mac", at: t0),
           "an app iOS suspended writes nothing more: connected is believed only for the stale window")

    // The shared snapshot, the App Group store and the neutral state (SnapshotStore): without a group nothing is written or read
    let noGroup = SnapshotStore(root: nil)
    expect(!noGroup.isAvailable && !noGroup.write(snapshot0) && noGroup.read() == nil && noGroup.coverURL(titleId: title) == nil && !noGroup.storeCover(Data([1, 2, 3]), titleId: title),
           "no App Group: nothing is written, nothing is read, no cover is kept")
    expect(WidgetContent.of(noGroup.read()) == .neutral && MacHeadline.of(noGroup.read(), now: t0) == .notPaired,
           "no App Group: the widgets' neutral state, and the Mac reads as not paired")
    let shared = root.appending(path: "shared")
    try? fm.createDirectory(at: shared, withIntermediateDirectories: true)
    let store = SnapshotStore(root: shared)
    expect(store.isAvailable && store.write(snapshot0) && store.read() == snapshot0, "the snapshot is written and read back unchanged")
    expect(store.coverURL(titleId: title) == nil && store.storeCover(Data([0xFF, 0xD8, 0xFF]), titleId: title.lowercased()) && store.coverURL(titleId: title) != nil,
           "a game's cover is kept under its title ID in upper case, and found")
    var newer = snapshot0
    newer.format = 2
    store.write(newer)
    expect(store.read() == nil, "a snapshot of another layout is read as nothing, so the widgets show their neutral state")
    store.write(snapshot0)
    let shapeOf = liveSnapshot.shape
    expect(shapeOf.mac?.job?.progress == nil && shapeOf.written == Date.distantPast && shapeOf.mac?.job?.updatedAt == .distantPast && shapeOf.mac?.job?.stage == liveSnapshot.mac?.job?.stage,
           "the shape of a snapshot leaves out what changes with each tick, so the widgets reload only for a change of shape")
    let many = (0..<14).map { index in CompanionSnapshot.Game(titleId: String(format: "0100A1B2C3D%05d", index), name: "Game \(index)",
                                                              lastSaved: index % 3 == 0 ? nil : t0.addingTimeInterval(Double(index)), hasCover: false) }
    let recent = CompanionSnapshot(written: t0, theme: nil, mac: nil, games: many).recentGames
    expect(recent.count == CompanionSnapshot.gameLimit && recent.first?.name == "Game 13" && recent.last?.name == "Game 6",
           "the widgets get the twelve most recently saved games first, then the games with no save by name")

    // The companion's own links (CompanionRoute): the game's page, its play, and the Mac's page; a pairing link is not one of them
    expect(CompanionRoute.read(URL(string: "aethernx-companion://game/0100a1b2c3d40000")!) == .game(titleId: title), "a game's page link reads its title ID in upper case")
    expect(CompanionRoute.read(URL(string: "aethernx-companion://game/0100a1b2c3d40000/play")!) == .play(titleId: title), "a play link reads the same title ID")
    expect(CompanionRoute.read(URL(string: "aethernx-companion://mac")!) == .mac, "the Mac's page link")
    expect(CompanionRoute.read(URL(string: "aethernx-companion://game/xyz")!) == nil && CompanionRoute.read(URL(string: "aethernx-companion://game/0100A1B2C3D40000/other")!) == nil,
           "a link with no valid title ID, or another path, is no route")
    expect(CompanionRoute.read(URL(string: "aethernx-companion://pair?v=2&code=ABCD")!) == nil, "a pairing link is not a companion route")
    expect(CompanionRoute.url(.play(titleId: title))?.absoluteString == "aethernx-companion://game/0100A1B2C3D40000/play", "a play link is built from the title ID")

    // MARK: The phone's Mac page state (MacLink.swift): a job goes when its Mac is forgotten; an answer of an old connection is not news on a new one

    let scripted = MacLink(store: MemoryPairingStore(), phoneID: "phone-check", deviceName: "Check iPhone", deviceKind: "iPhone")
    var seenChanges: [Bool] = []
    scripted.onJobChanged = { job in seenChanges.append(job != nil) }
    scripted.play([
        #"{"link": "hello", "format": 1, "mac": "demo", "name": "Demo Mac", "app": "1.1.0"}"#,
        #"{"link": "job", "id": "demo-job", "state": "running", "kind": "install", "target": "device", "titleId": "0100A1B2C3D40000", "game": "Starfall Tactics", "title": "Installing on iPhone"}"#,
        #"{"link": "answer", "id": "none", "state": "started"}"#,
    ], from: "Demo Mac")
    expect(scripted.job?.isRunning == true && seenChanges.last == true, "a job line reaches the app's Live Activity hook")
    scripted.forget("demo")
    expect(scripted.job == nil && seenChanges.last == false, "forgetting the Mac whose job it was drops the job, so no banner or activity is left for it")
    scripted.play([#"{"link": "job", "id": "demo-job-2", "state": "succeeded", "kind": "build", "title": "Building"}"#], from: "Demo Mac")
    expect(scripted.job?.state == .succeeded, "a job that ended before the phone looked is shown once, as the last job")
    scripted.play([#"{"link": "hello", "format": 1, "mac": "demo", "name": "Demo Mac", "app": "1.1.0"}"#], from: "Demo Mac")
    expect(scripted.answers.isEmpty, "a new connection starts with no answers of the old one")
}

// MARK: The introduction's wheel (Core/IntroLayout.swift), on the devices' sizes inside their safe areas

do {
    let phones = [("iPhone SE", CGSize(width: 375, height: 647)), ("iPhone", CGSize(width: 402, height: 778)), ("iPhone Pro Max", CGSize(width: 440, height: 860))]
    let sideways = [("iPhone SE on its side", CGSize(width: 667, height: 375)), ("iPhone on its side", CGSize(width: 750, height: 382)), ("iPad on its side", CGSize(width: 1194, height: 790))]
    let pads = [("iPad mini", CGSize(width: 744, height: 1089)), ("iPad", CGSize(width: 834, height: 1166)), ("iPad in a third of the screen", CGSize(width: 375, height: 1000))]
    for (name, size) in phones + sideways + pads {
        for page in [0, 1, 2, 3, nil] as [Int?] {
            let place = IntroLayout.place(in: size, page: page, largeText: false)
            let height = size.height - IntroLayout.footer - (place.beside ? 0 : place.side + 8), width = size.width - (place.beside ? place.side + 32 : 0)
            if place.side == 0 || place.side < IntroLayout.smallest || height < (place.beside ? 280 : 370) || width < 320 || place.side + 16 > (place.beside ? size.height - IntroLayout.footer : size.width) {
                expect(false, "\(name), page \(page.map(String.init) ?? "any"): the wheel and the page both have room (\(place), \(width) x \(height) for the page)")
            }
        }
    }
    expect(phones.allSatisfy { !IntroLayout.place(in: $0.1, page: 0, largeText: false).beside } && sideways.allSatisfy { IntroLayout.place(in: $0.1, page: 0, largeText: false).beside }
           && pads.allSatisfy { !IntroLayout.place(in: $0.1, page: 0, largeText: false).beside }, "the wheel is above the pages upright, beside them on the side")
    expect((phones + sideways.dropLast()).allSatisfy { IntroLayout.place(in: $0.1, page: 0, largeText: true).side == 0 } && IntroLayout.place(in: pads[1].1, page: 0, largeText: true).side > 0,
           "at the largest text sizes a phone's screen is all the words', an iPad has room for both")
    expect(IntroLayout.place(in: CGSize(width: 320, height: 300), page: 0, largeText: false).side == 0 && IntroLayout.place(in: .zero, page: 2, largeText: false).side == 0, "a window too small has no wheel, and none has a negative one")
    // Two chips of a page never share a seat: 45 degrees apart at least, which is more than a chip's width on the inner ring
    let apart = (0..<IntroLayout.pages).allSatisfy { page in
        (0..<4).allSatisfy { chosen in
            let out = (0..<4).map { IntroLayout.seat($0, page: page, chosen: chosen) }.filter(\.isOut).map(\.angle)
            return out.indices.allSatisfy { i in out.indices.allSatisfy { j in i == j || abs(remainder(out[i] - out[j], 360)) >= 45 } }
        }
    }
    expect(apart, "the chips of a page never overlap")
    expect((0..<4).allSatisfy { remainder(IntroLayout.seat($0, page: 1, chosen: $0).angle + 90, 360) == 0 }, "the chosen look is at the top of the wheel")
    expect(IntroLayout.reached(0, progress: 0.3) == 0 && IntroLayout.reached(0, progress: 0.4) == 1 && IntroLayout.reached(2, progress: 0) == 2 && IntroLayout.reached(3, progress: 3.2) == 3 && IntroLayout.reached(0, progress: -0.4) == 0,
           "a page comes in once a third of it is seen, and stays in when one goes back")
}

// MARK: What's New: which releases a launch shows (Core/WhatsNewPolicy.swift, shared with Studio)
do {
    let v = { (text: String) in ReleaseVersion(text)! }
    let catalogue = [v("2.2.0"), v("2.1.0")]
    expect(ReleaseVersion("2.10.0")! > ReleaseVersion("2.9.0")! && ReleaseVersion("2.2")! == ReleaseVersion("2.2.0")!,
           "versions compare by their numbers, and a missing number is zero")
    expect(ReleaseVersion("two") == nil && ReleaseVersion("") == nil, "a version that is not numbers is no version")
    let firstRun = WhatsNewPolicy.plan(current: v("2.2.0"), lastSeen: nil, setupCompleted: false, catalogue: catalogue)
    expect(firstRun.show.isEmpty && firstRun.record == v("2.2.0"), "a first run shows nothing and records the version as seen")
    let fromBefore = WhatsNewPolicy.plan(current: v("2.2.0"), lastSeen: nil, setupCompleted: true, catalogue: catalogue)
    expect(fromBefore.show == [v("2.2.0")] && fromBefore.record == v("2.2.0"), "an install with its setup done and no record is an update: 2.2.0 is shown")
    let skipped = WhatsNewPolicy.plan(current: v("2.2.0"), lastSeen: v("2.0.0"), setupCompleted: true, catalogue: catalogue)
    expect(skipped.show == [v("2.2.0"), v("2.1.0")], "skipped versions are shown each, newest first")
    let same = WhatsNewPolicy.plan(current: v("2.2.0"), lastSeen: v("2.2.0"), setupCompleted: true, catalogue: catalogue)
    expect(same.show.isEmpty, "the same version shows nothing")
    let downgrade = WhatsNewPolicy.plan(current: v("2.1.0"), lastSeen: v("2.2.0"), setupCompleted: true, catalogue: catalogue)
    expect(downgrade.show.isEmpty, "a downgrade shows nothing")
    expect(WhatsNewPolicy.reopen(current: v("2.2.0"), catalogue: catalogue) == [v("2.2.0")]
           && WhatsNewPolicy.reopen(current: v("2.1.5"), catalogue: catalogue) == [v("2.1.0")],
           "reopening shows the newest entry not newer than the build")
}

// MARK: The games the Companion holds (Core/HeldGames.swift)
do {
    let docs = root.appending(path: "player/Documents"), packed = root.appending(path: "player/Frameworks")
    func module(_ folder: URL, _ title: String, name: String, named: String? = nil) {
        let framework = folder.appending(path: (named ?? title) + ".framework")
        try! fm.createDirectory(at: framework.appending(path: "dm"), withIntermediateDirectories: true)
        let info: [String: Any] = ["DMTitleID": title, "CFBundleDisplayName": name, "CFBundleShortVersionString": "1.0.1"]
        try! PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: framework.appending(path: "Info.plist"))
        try! Data("code".utf8).write(to: framework.appending(path: "DmIOS"))
    }
    let other = "0100F00DF00D0000", home = docs.appending(path: "Games/\(title)")
    expect(HeldGames.scan(documents: docs, frameworks: packed).isEmpty, "no games inside: none is listed")
    module(packed, title, name: "Packed"); module(packed, other, name: "Another"); module(home, title, name: "Copied by the Mac")
    module(packed, "0100F00DF00D1000", name: "Misnamed", named: "0100F00DF00D2000")
    try! fm.createDirectory(at: packed.appending(path: "Other.framework"), withIntermediateDirectories: true)
    let held = HeldGames.scan(documents: docs, frameworks: packed)
    expect(held.map(\.name) == ["Another", "Copied by the Mac"], "the games of the app and of Documents, the Mac's copy first, no other framework")
    let mine = held.first { $0.titleId == title }!
    expect(mine.home.path == home.path && mine.version == "1.0.1" && !mine.hasFiles, "a game's folder is Documents/Games/<title ID>, and it says that its files are missing")
    let made = ["save/slot", "save-backups/one", "save_user2/slot", "save_user2.sync", "save_device/x", "save.users", "system/mii/db", "sdmc/file", "album/shot.png", "Mods/m/x"]
    for name in ["romfs.img", "log.txt"] + made {
        let file = home.appending(path: name)
        try! fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data("x".utf8).write(to: file)
    }
    expect(HeldGames.scan(documents: docs, frameworks: nil).first?.hasFiles == true, "the copied files are found")
    var known = GameFolder(url: root.appending(path: "library/Known"))
    known.titleId = title.lowercased()
    let merged = HeldGames.merge([known], held: held)
    expect(merged.count == 2 && merged.contains { $0.titleId == other && $0.name == "Another" }, "a game with no folder in the library is listed all the same, one with a folder once")
    let told = HeldGames.told(held, documents: docs)
    expect(told.first { $0.titleId == title }?.fixed == nil && told.first { $0.titleId == other }?.fixed == true && (told.first { $0.titleId == title }?.size ?? 0) > 0,
           "the Mac hears which games are here, what they take, and which came inside the app \(told)")
    expect(HeldGames.remove(other, asked: Date(), among: held, documents: docs) == "fixed", "a game of the app's own is not taken out")
    expect(HeldGames.remove("0100F00DF00DFFF0", asked: Date(), among: held, documents: docs) == "absent", "nor one that is not here")
    expect(HeldGames.remove(title, asked: Date(timeIntervalSinceNow: -3600), among: held, documents: docs) == "newer" && fm.fileExists(atPath: mine.framework.path),
           "a removal asked before the game was installed again leaves the new copy")
    expect(HeldGames.remove(title.lowercased(), asked: Date(timeIntervalSinceNow: 5), among: held, documents: docs) == "done", "a game is removed as the Mac asked")
    expect(Set((try? fm.contentsOfDirectory(atPath: home.path)) ?? []) == Set(made.map { String($0.split(separator: "/")[0]) }), "its code and files are gone; every player's save, and what they made, stay")
}

// MARK: Writes in a folder another device may have deleted

do {
    let library = root.appending(path: "writes"), game = library.appending(path: "Gone"), fm = FileManager.default
    try! fm.createDirectory(at: library, withIntermediateDirectories: true)
    expect(!FileAccess.write(Data("{}".utf8), to: game.appending(path: "Mods/mods.json")) && !fm.fileExists(atPath: game.path), "a game deleted elsewhere is not made again by a switch")
    try! fm.createDirectory(at: game, withIntermediateDirectories: true)
    expect(FileAccess.write(Data("{}".utf8), to: game.appending(path: "Mods/mods.json")), "a game that is there gets the folder that is missing")
    let save = game.appending(path: "save.dmsync"), copy = game.appending(path: "Backups/one.dmsync")
    try! Data("save".utf8).write(to: save)
    expect(FileAccess.copy(save, to: copy) && FileAccess.read(copy) == Data("save".utf8), "a backup is copied")
    expect(!FileAccess.copy(game.appending(path: "none"), to: game.appending(path: "Backups/two.dmsync")), "a copy that fails says so")
    expect((try! fm.contentsOfDirectory(atPath: game.appending(path: "Backups").path)) == ["one.dmsync"], "and leaves no part of it")
}

// MARK: The colours of a picture, for the light over it

do {
    func picture(_ colors: [(CGFloat, CGFloat, CGFloat)]) -> CGImage {
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (index, color) in colors.enumerated() {
            context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
            context.fill(CGRect(x: 0, y: index * 64 / colors.count, width: 64, height: 64 / colors.count))
        }
        return context.makeImage()!
    }
    let blue = ArtworkTint.sample(picture([(0.1, 0.2, 0.9)]))!
    expect(blue.vivid.blue > 0.8 && blue.vivid.red < 0.2 && blue.dominant.blue > 0.8, "a blue picture gives blue light \(blue)")
    let grey = ArtworkTint.sample(picture([(0.5, 0.5, 0.5)]))!
    expect(abs(grey.vivid.red - grey.vivid.blue) < 0.02 && abs(grey.lightness - 0.5) < 0.05, "a grey one has no hue to give \(grey)")
    let mixed = ArtworkTint.sample(picture([(0.1, 0.1, 0.12), (0.1, 0.1, 0.12), (0.1, 0.1, 0.12), (0.95, 0.4, 0.1)]))!
    expect(mixed.vivid.red > 0.85 && mixed.vivid.blue < 0.25, "the light is the picture's lively part, not its dark ground \(mixed)")
}

print("companion check: \(failures) failed")
exit(failures == 0 ? 0 : 1)
