import Foundation
@testable import AetherNXStudio

// Checks of the features of 2026-12-22: the compatibility card, the player's word and the diagnosis, play statistics (the day log, its migration, midnight, time zones, daylight saving), captures, the
// space report (what is offered and what never is), and the studio:// links. test_studio.py compiles this against the app's sources, with
// synthetic folders only; there is no window, network, Spotlight or game file here.

var failures = 0
func expect(_ ok: Bool, _ what: String) {
    print(ok ? "ok    \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}

let root = CommandLine.arguments[1]
let rome: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Rome")!
    c.firstWeekday = 2
    return c
}()
let newYork: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    c.firstWeekday = 2
    return c
}()
/// A moment in a zone: "2026-03-29 12:00" as that zone's wall clock.
func at(_ text: String, _ calendar: Calendar = rome) -> Date {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.timeZone = calendar.timeZone
    f.dateFormat = "yyyy-MM-dd HH:mm"
    f.locale = Locale(identifier: "en_US_POSIX")
    return f.date(from: text)!
}

// MARK: Play statistics: the day log

let split = PlayDays.split(from: at("2026-12-22 23:30"), to: at("2026-12-23 00:45"), calendar: rome)
expect(split.map(\.day) == ["2026-12-22", "2026-12-23"] && abs(split[0].seconds - 1800) < 0.5 && abs(split[1].seconds - 2700) < 0.5,
       "a session over midnight is split: 30 minutes on the 22nd, 45 on the 23rd")

let springDay = PlayDays.split(from: at("2026-03-29 00:00"), to: at("2026-03-30 00:00"), calendar: rome)
expect(springDay.count == 1 && abs(springDay[0].seconds - 23 * 3600) < 0.5, "a day of 23 hours (spring forward) is one day of 23 hours")
let overDST = PlayDays.split(from: at("2026-03-28 12:00"), to: at("2026-03-30 12:00"), calendar: rome)
expect(overDST.map(\.day) == ["2026-03-28", "2026-03-29", "2026-03-30"] && abs(overDST.reduce(0) { $0 + $1.seconds } - 47 * 3600) < 1,
       "a session across the change keeps its day count and its real length (47 hours)")
let fallDay = PlayDays.split(from: at("2026-10-25 00:00"), to: at("2026-10-26 00:00"), calendar: rome)
expect(fallDay.count == 1 && abs(fallDay[0].seconds - 25 * 3600) < 0.5, "a day of 25 hours (fall back) is one day of 25 hours")

let instant = at("2026-12-22 00:30", rome)
expect(PlayDays.key(instant, calendar: rome) == "2026-12-22" && PlayDays.key(instant, calendar: newYork) == "2026-12-21",
       "the same moment is another day in another time zone: a play is counted on the day of the zone it was played in")
expect(PlayDays.split(from: at("2026-12-22 10:00"), to: at("2026-12-22 09:00"), calendar: rome).isEmpty, "a session that ends before it starts counts nothing")

expect(PlayDays.number("2026-02-28") != nil && PlayDays.number("2026-03-01").map { $0 - (PlayDays.number("2026-02-28") ?? 0) } == 1,
       "consecutive days differ by one, across the month end")
expect(PlayDays.number("2026-02-30") == nil && PlayDays.number("2026-13-01") == nil && PlayDays.number("26-12-22") == nil && PlayDays.number("2026-12-2x") == nil,
       "a day that does not exist or is not a date has no number")

// Migration: a record written before the day log has no days; its whole time is "before"
let oldJSON = Data(#"{"seconds": 7200, "sessions": 3, "lastPlayed": 789000000}"#.utf8)
let migrated = try JSONDecoder().decode(PlayRecord.self, from: oldJSON)
expect(migrated.days.isEmpty && migrated.beforeSeconds == 7200 && migrated.sessions == 3, "a record from before the day log decodes with no days: all of it is before")
let mixed = PlayRecord(seconds: 10_000, sessions: 2, lastPlayed: nil, days: ["2026-12-20": 3000, "2026-12-21": 2000])
let roundTrip = try JSONDecoder().decode(PlayRecord.self, from: JSONEncoder().encode(mixed))
expect(roundTrip == mixed && roundTrip.beforeSeconds == 5000, "a record with days keeps them, and the rest is before")
let oddRecord = PlayRecord(seconds: 100, days: ["2026-12-20": 500])
expect(oddRecord.beforeSeconds == 0, "before is never negative")

// MARK: Statistics: today, the week, four weeks, streaks, the most played

let now = at("2026-12-23 10:00")   // a Wednesday
let records: [String: PlayRecord] = [
    "A": PlayRecord(seconds: 10_000, sessions: 4, lastPlayed: now, days: ["2026-12-23": 3600, "2026-12-22": 1800, "2026-12-21": 1800, "2026-12-19": 1800]),
    "B": PlayRecord(seconds: 4000, sessions: 1, lastPlayed: nil, days: ["2026-12-21": 1000, "2026-12-20": 1000, "2026-12-14": 2000]),
]
let stats = PlayStatistics.make(records: records, now: now, calendar: rome)
expect(stats.today == 3600, "today is the seconds of today's day")
// This week: Monday the 21st to today: A 1800 + 1800 + 3600, B 1000 (the 20th is last week)
expect(stats.thisWeek == 8200, "this week runs from Monday (the 21st) to today, over both games")
expect(stats.lastFourWeeks.count == 28 && stats.lastFourWeeks.last?.key == "2026-12-23" && stats.lastFourWeeks.first?.key == "2026-11-26",
       "the last four weeks are 28 days, the oldest first, today last")
expect(stats.lastFourWeeks.first { $0.key == "2026-12-14" }?.seconds == 2000, "a day of four weeks ago is in the list")
expect(stats.total == 14000 && stats.before == 1000, "before is the total less the days: A had 1000 seconds with no day")
expect(stats.sessions == 5, "sessions add up over the games read")
expect(stats.mostPlayedKey == "A" && stats.mostPlayedSeconds == 10_000, "the most played game is the one with the most seconds")

// Streaks: days 19, 20, 21, 22, 23 with play in some game: a run of five that ends today
expect(stats.longestStreak == 5 && stats.currentStreak == 5, "the streak counts days in a row over all games, ending today")
let gap = PlayStatistics.make(records: ["X": PlayRecord(seconds: 3, days: ["2026-12-01": 1, "2026-12-02": 1, "2026-12-03": 1, "2026-12-10": 1])],
                              now: now, calendar: rome)
expect(gap.longestStreak == 3 && gap.currentStreak == 0, "a run of three before a gap, and no current run today or yesterday")
let yesterday = PlayStatistics.make(records: ["X": PlayRecord(seconds: 2, days: ["2026-12-21": 1, "2026-12-22": 1])], now: now, calendar: rome)
expect(yesterday.currentStreak == 2 && yesterday.today == 0, "a streak that ends yesterday still counts as current until midnight")
let across = PlayStatistics.make(records: ["X": PlayRecord(seconds: 2, days: ["2026-03-28": 1, "2026-03-29": 1, "2026-03-30": 1])],
                                 now: at("2026-03-30 12:00"), calendar: rome)
expect(across.longestStreak == 3 && across.currentStreak == 3, "a streak across the daylight saving change is not broken")

// Running games are read up to now, without being written
let live = PlayStatistics.make(records: records, running: [(key: "A", start: now.addingTimeInterval(-600))], now: now, calendar: rome)
expect(live.today == 4200 && live.total == 14600, "a game running now counts up to now")
expect(stats.today == 3600, "the stored records are not changed by a read")

// Midnight: the same records read a minute after midnight show a new today, and the day that ended is yesterday
let midnight = PlayStatistics.make(records: records, now: at("2026-12-24 00:01"), calendar: rome)
expect(midnight.today == 0 && midnight.currentStreak == 5, "a minute after midnight, today is empty and the run of five still counts until today ends")

// One game read: its days only, and its total
let only = PlayStatistics.make(records: records, now: now, calendar: rome, only: "B")
expect(only.total == 4000 && only.today == 0 && only.lastFourWeeks.reduce(0) { $0 + $1.seconds } == 4000, "one game's statistics read that game only")

// Ties: the smaller key wins the most played
let tie = PlayStatistics.make(records: ["Z": PlayRecord(seconds: 5), "M": PlayRecord(seconds: 5)], now: now, calendar: rome)
expect(tie.mostPlayedKey == "M", "a tie in most played goes to the smaller key, every time")
expect(PlayStatistics.make(records: [:], now: now, calendar: rome).hasPlay == false, "no record, no play")

// Week start follows the calendar: a Sunday in a calendar that starts weeks on Sunday
var sundayFirst = rome
sundayFirst.firstWeekday = 1
let sunday = PlayStatistics.make(records: ["Q": PlayRecord(seconds: 60, days: ["2026-12-20": 60, "2026-12-23": 1])], now: now, calendar: sundayFirst)
expect(sunday.thisWeek == 61, "a week starting on Sunday starts on the 20th: both days count")

// MARK: Captures

let albumHome = URL(filePath: "\(root)/captures/home")
let album = albumHome.appending(path: "Pictures/HorizonNative/0100000000990000")
try? FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
FileManager.default.createFile(atPath: album.appending(path: "2026-12-22 10.00.00.png").path, contents: Data(repeating: 1, count: 300))
FileManager.default.createFile(atPath: album.appending(path: "2026-12-23 09.00.00_0100000000990000.PNG").path, contents: Data(repeating: 2, count: 500))
try? FileManager.default.setAttributes([.modificationDate: at("2026-12-22 10:00")], ofItemAtPath: album.appending(path: "2026-12-22 10.00.00.png").path)
try? FileManager.default.setAttributes([.modificationDate: at("2026-12-23 09:00")], ofItemAtPath: album.appending(path: "2026-12-23 09.00.00_0100000000990000.PNG").path)
FileManager.default.createFile(atPath: album.appending(path: "notes.jpg").path, contents: Data(repeating: 3, count: 10))
FileManager.default.createFile(atPath: album.appending(path: ".hidden.png").path, contents: Data(repeating: 4, count: 10))
try? FileManager.default.createDirectory(at: album.appending(path: "folder.png"), withIntermediateDirectories: true)
try? FileManager.default.createSymbolicLink(at: album.appending(path: "link.png"), withDestinationURL: album.appending(path: "notes.jpg"))
let listed = Captures.list(titleID: "0100000000990000", folder: album)
expect(listed.map(\.name) == ["2026-12-23 09.00.00_0100000000990000.PNG", "2026-12-22 10.00.00.png"], "an album lists its PNG files only, newest first")
expect(!listed.contains { $0.name == "link.png" }, "a link in the album is not a capture")
expect(Captures.list(titleID: "0100000000880000", folder: albumHome.appending(path: "nowhere")).isEmpty, "a missing album is empty, not an error")
let all = Captures.list(titleIDs: ["0100000000990000", "0100000000990000", "not a title", "../escape"], home: albumHome)
expect(all.count == 2 && all.allSatisfy { $0.titleID == "0100000000990000" }, "several games: each album once, and no title ID that is not 16 hex digits")
expect(Captures.owns(listed[0], home: albumHome), "a capture of its album is owned")
let outside = Captures.Capture(url: albumHome.appending(path: "elsewhere.png"), titleID: "0100000000990000", date: .now, size: 1)
expect(!Captures.owns(outside, home: albumHome), "a file outside the album is not owned, so it is never trashed")
let wrongName = Captures.Capture(url: album.appending(path: "notes.jpg"), titleID: "0100000000990000", date: .now, size: 1)
expect(!Captures.owns(wrongName, home: albumHome), "a file that is not a PNG is not owned")

// MARK: The space report

let spaceRoot = URL(filePath: "\(root)/space")
let games = spaceRoot.appending(path: "games")
let gameFolder = games.appending(path: "Game")
let work = gameFolder.appending(path: "0100000000990000_build")
let engines = spaceRoot.appending(path: "engines")
let downloads = spaceRoot.appending(path: "home")
let artwork = spaceRoot.appending(path: "caches/Artwork")
let gonePID = 999_999   // above macOS's largest process number (99999): no process has it, where a small one can be a system daemon's
for folder in [gameFolder, work.appending(path: "extract/v1/ExeFS"), work.appending(path: "obsolete/one"), engines.appending(path: "dm/1.0"), engines.appending(path: "dm/0.9"),
               engines.appending(path: "dm/.staging-\(gonePID)-ab"), downloads, artwork, games.appending(path: "Other"), spaceRoot.appending(path: "save"),
               downloads.appending(path: ".AetherNX-download-7"), spaceRoot.appending(path: "noState/tool/9.9")] {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
}
func write(_ path: URL, _ bytes: Int) { FileManager.default.createFile(atPath: path.path, contents: Data(repeating: 7, count: bytes)) }
write(gameFolder.appending(path: "Game.nsp"), 1000)
write(spaceRoot.appending(path: "save/save.dat"), 200)
write(work.appending(path: "extract/v1/ExeFS/main"), 300)
write(work.appending(path: "obsolete/one/old.bin"), 400)
write(work.appending(path: "Game.app.partial"), 500)
write(work.appending(path: "0100000000990000.nso"), 600)
write(spaceRoot.appending(path: "logs-game.log"), 10)
write(engines.appending(path: "dm/1.0/bin"), 700)
write(engines.appending(path: "dm/0.9/bin"), 800)
write(engines.appending(path: "dm/.staging-\(gonePID)-ab/half"), 900)
write(engines.appending(path: "dm/.old-\(gonePID)-ab-1.0/bin"), 900)
write(engines.appending(path: "dm/src-tree.txt"), 50)
write(downloads.appending(path: ".AetherNX-download-7/part"), 1100)
write(artwork.appending(path: "icon.png"), 120)
let engineState = #"{"schema": 1, "active": "1.0", "previous": "0.9", "versions": {"1.0": {}, "0.9": {}, "0.5": {}}}"#
write(engines.appending(path: "dm/state.json"), 0)
try? engineState.write(to: engines.appending(path: "dm/state.json"), atomically: true, encoding: .utf8)
try? FileManager.default.createDirectory(at: engines.appending(path: "dm/0.5"), withIntermediateDirectories: true)

func gameJSON(_ id: String, _ name: String, folder: URL, work: String?, apps: [String], saves: String?, log: String?) -> String {
    let base = #"{"name": "\#(name).nsp", "path": "\#(folder.path)/\#(name).nsp", "size": 1000}"#
    return """
    {"id": "\(id)", "kind": "packages", "title_id": "0100000000990000", "name": "\(name)", "folder": "\(folder.path)",
     "base": \(base), "archives": [], "work_dir": \(work.map { "\"\($0)\"" } ?? "null"), "mac_apps": [\(apps.map { "\"\($0)\"" }.joined(separator: ","))],
     "ipas": [], "save_dir": \(saves.map { "\"\($0)\"" } ?? "null"), "log_file": \(log.map { "\"\($0)\"" } ?? "null")}
    """
}
let game = try JSONDecoder.snakeCase.decode(Game.self, from: Data(gameJSON("g1", "Game", folder: gameFolder, work: work.path, apps: [],
                                                                            saves: spaceRoot.appending(path: "save").path, log: spaceRoot.appending(path: "logs-game.log").path).utf8))
let runningGame = try JSONDecoder.snakeCase.decode(Game.self, from: Data(gameJSON("g2", "Running", folder: games.appending(path: "Other"), work: spaceRoot.appending(path: "other-build").path,
                                                                                   apps: [], saves: nil, log: nil).utf8))
let finishedGame = try JSONDecoder.snakeCase.decode(Game.self, from: Data(gameJSON("g3", "Finished", folder: games.appending(path: "Other"), work: work.path,
                                                                                   apps: [spaceRoot.appending(path: "Finished.app").path], saves: nil, log: nil).utf8))
let report = SpaceReport.make(games: [game, runningGame], running: [runningGame.id], engines: engines, downloads: downloads, artwork: artwork,
                              downloading: false, now: now)
let offeredPaths = report.items.flatMap(\.paths)
expect(!report.items.contains { $0.category == .packages || $0.category == .saves }, "no package and no save is ever offered")
expect(!offeredPaths.contains { $0.hasSuffix(".nsp") || $0.contains("/save/") }, "no package file or save file is among the offered paths")
expect(report.items.contains { $0.reason == .unfinishedBuild && $0.paths == [work.path] }, "an unfinished build is offered: the case of the interrupted preparation")
expect(!report.items.contains { $0.gameID == runningGame.id }, "a game whose build runs is not offered")
expect(report.items.first { $0.reason == .unfinishedBuild }.map { $0.size == Storage.size(of: work.path) } == true,
       "the unfinished build's folder, its partial copy included, is what is offered, at its full size")
expect(report.items.contains { $0.reason == .oldEngine && $0.paths == [engines.appending(path: "dm/0.5").path] },
       "an engine version neither active nor previous is offered")
expect(!report.items.contains { $0.paths.contains(engines.appending(path: "dm/1.0").path) || $0.paths.contains(engines.appending(path: "dm/0.9").path) },
       "the active and the previous engine versions are never offered")
expect(report.items.contains { $0.reason == .interruptedEngine && $0.paths == [engines.appending(path: "dm/.staging-\(gonePID)-ab").path] },
       "a staging folder of an engine install that did not end is offered")
expect(!offeredPaths.contains { $0.contains("/.old-") }, "a version a reinstall set aside is never offered: it can be the only copy")
expect(!offeredPaths.contains { $0.hasSuffix("src-tree.txt") }, "a file in an engine folder that its state does not name is never offered")
expect(report.items.contains { $0.reason == .interruptedDownload && $0.paths == [downloads.appending(path: ".AetherNX-download-7").path] },
       "a partial engine download is offered")
expect(report.items.contains { $0.reason == .artwork }, "the artwork cache is offered: it is fetched again")
expect(report.items.contains { $0.reason == .logs && $0.paths.contains(spaceRoot.appending(path: "logs-game.log").path) }, "a game's log is offered")
expect(report.shares.count == SpaceCategory.allCases.count && report.total > 0, "every category has its share, the bar keeps its places")
expect(report.items.map(\.size) == report.items.map(\.size).sorted(by: >), "the list is sorted by size, the largest first")
expect(report.shares.first { $0.category == .packages }?.size == Storage.size(of: gameFolder.appending(path: "Game.nsp").path)
       && report.shares.first { $0.category == .saves }?.size == Storage.size(of: spaceRoot.appending(path: "save").path),
       "packages and saves are counted in their own shares")

let downloading = SpaceReport.make(games: [], running: [], engines: engines, downloads: downloads, artwork: nil, downloading: true, now: now)
expect(!downloading.items.contains { $0.reason == .interruptedDownload }, "a download under way is not offered")
let noState = URL(filePath: "\(spaceRoot.path)/nostate")
write(noState.appending(path: "tool/9.9/bin"), 10)
let unrecorded = SpaceReport.make(games: [], running: [], engines: noState, downloads: nil, artwork: nil, downloading: false, now: now)
expect(unrecorded.items.isEmpty && unrecorded.shares.first { $0.category == .engines }?.size ?? 0 > 0,
       "an engine folder with no state is counted and nothing in it is offered")

let finished = SpaceReport.make(games: [finishedGame], running: [], engines: noState, downloads: nil, artwork: nil, downloading: false, now: now)
expect(finished.items.contains { $0.reason == .extracted && $0.paths == [work.appending(path: "extract").path] }, "a finished game's extracted files are offered")
expect(finished.items.contains { $0.reason == .obsoleteOutputs }, "a finished game's obsolete outputs are offered")
expect(!finished.items.contains { $0.reason == .unfinishedBuild }, "a finished game's build is not offered as unfinished")

// What an offer may never take along, and what a running process still writes
let nested = try JSONDecoder.snakeCase.decode(Game.self, from: Data(gameJSON("g5", "Nested", folder: games.appending(path: "Other"), work: work.path, apps: [],
                                                                             saves: work.appending(path: "save").path, log: nil).utf8))
let guarded = SpaceReport.make(games: [nested], running: [], engines: noState, downloads: nil, artwork: nil, downloading: false, now: now)
expect(!guarded.items.contains { $0.paths.contains(work.path) }, "a build folder that holds a game's saves is never offered")
expect(SpaceReport.isInUse(".staging-\(getpid())-ab12") && !SpaceReport.isInUse(".staging-x") && !SpaceReport.isInUse("Game.partial"),
       "a staging folder whose process still runs is in use")
write(engines.appending(path: "dm/.staging-\(getpid())-cd/file"), 10)
let installing = SpaceReport.make(games: [], running: [], engines: engines, downloads: nil, artwork: nil, downloading: false, now: now)
expect(!installing.items.contains { $0.paths.contains { $0.contains(".staging-\(getpid())-") } }, "the staging folder of an install under way is not offered")

// The shares add up: the extracted files are their own share, the build is the rest of its folder, a built app outside the folder counts as
// builds, and a path listed twice is counted once
let finishedApp = spaceRoot.appending(path: "Finished.app")
try? FileManager.default.createDirectory(at: finishedApp, withIntermediateDirectories: true)
write(finishedApp.appending(path: "bin"), 250)
let extractSize = Storage.size(of: work.appending(path: "extract").path)
let finishedNow = SpaceReport.make(games: [finishedGame], running: [], engines: noState, downloads: nil, artwork: nil, downloading: false, now: now)
func share(_ r: SpaceReport, _ c: SpaceCategory) -> Int64 { r.shares.first { $0.category == c }?.size ?? 0 }
expect(extractSize > 0 && share(finished, .extracted) == extractSize, "the extracted files are their own share, the size of extract/")
expect(share(finishedNow, .builds) == Storage.size(of: work.path) - extractSize + Storage.size(of: finishedApp.path),
       "the build is the rest of its folder, and a built app outside the folder is counted with the builds")
let twice = try JSONDecoder.snakeCase.decode(Game.self, from: Data(gameJSON("g4", "Finished", folder: games.appending(path: "Other"), work: work.path,
                                                                             apps: [finishedApp.path, finishedApp.path], saves: nil, log: nil).utf8))
let doubled = SpaceReport.make(games: [twice], running: [], engines: noState, downloads: nil, artwork: nil, downloading: false, now: now)
expect(share(doubled, .builds) == share(finishedNow, .builds) && share(doubled, .extracted) == extractSize,
       "a path listed twice is counted once")
expect(finishedNow.offered <= finishedNow.total && finishedNow.total == finishedNow.shares.reduce(0) { $0 + $1.size }, "the offered space fits in the total, and the total is the shares")

// MARK: Links from outside

func link(_ text: String) -> StudioLink? { URL(string: text).flatMap(StudioLink.parse) }
expect(link("aethernx-studio://game/0100000000990000") == .game(titleID: "0100000000990000"), "a game link opens the game's page")
expect(link("aethernx-studio://play/0100000000990abc") == .play(titleID: "0100000000990ABC"), "a play link starts the game, its title ID in capitals")
expect(link("AETHERNX-STUDIO://GAME/0100000000990000") == .game(titleID: "0100000000990000"), "the scheme and the action are not case sensitive")
let hostile = [
    "aethernx-studio://game/0100000000990000/", "aethernx-studio://game/0100000000990000?x=1", "aethernx-studio://game/0100000000990000#f",
    "aethernx-studio://game/../../etc", "aethernx-studio://game/%2E%2E%2F%2E%2E", "aethernx-studio://game/0100000000990000%2Fx",
    "aethernx-studio://game//0100000000990000", "aethernx-studio://evil@game/0100000000990000", "aethernx-studio://game:8080/0100000000990000",
    "aethernx-studio://delete/0100000000990000", "aethernx-studio://game/010000000099000", "aethernx-studio://game/01000000009900000",
    "aethernx-studio://game/0100000000990g00", "aethernx-studio://game/0100000000990000/extra", "aethernx-studio:game/0100000000990000",
    "https://game/0100000000990000", "aethernx://game/0100000000990000", "aethernx-studio://game/0100000000990000%00",
    "aethernx-studio://game/\u{0660}100000000990000", "aethernx-studio://game/0100000000990000 ", "aethernx-studio://game/0100000000990000\n",
    "aethernx-studio://" + String(repeating: "a", count: 200),
]
for text in hostile {
    if let parsed = URL(string: text).flatMap(StudioLink.parse) {
        expect(false, "a hostile link is refused: \(text.prefix(60)) gave \(parsed)")
    }
}
expect(StudioLink.game("0100000000990000") == URL(string: "aethernx-studio://game/0100000000990000"), "the link for a game's page")
expect(StudioLink.game("../x") == nil, "no link is made for a title ID that is not 16 hex digits")

// MARK: What is known of a game: the card, the player's word, and why something failed

func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T? { try? JSONDecoder.snakeCase.decode(T.self, from: Data(json.utf8)) }
let cardJSON = """
{"schema": 1, "title_id": "0100000000990000", "version": "1.3.0", "profile": "registered",
 "mac": {"state": "verified", "level": "gameplay", "engine": "nxnative", "headline": "This version was played", "headline_i18n": {"code": "card.played", "args": {}},
  "detail": "x", "detail_i18n": null, "records": [
   {"engine": "nxnative", "name": "nxnative (seedds, command line)", "engine_version": "173427ead3b0", "version": "1.3.0", "match": "version", "platforms": [], "device": null,
    "date": "2026-12-18", "level": "gameplay", "fps": null, "problem": null, "by": "project", "source": "https://github.com/seedds/nxnative/blob/1/README.md"},
   {"name": "no engine: left out"},
   {"engine": "nx18", "name": "NX 18", "version": "1.2.1", "match": "other version", "platforms": ["mac"], "device": "M4", "date": "2026-11-01", "level": "launched", "by": "project",
    "source": "javascript:alert(1)"}]},
 "ios": {"state": "a new state", "headline": "Something new", "records": []},
 "notes": ["One level is not checked."], "note_source": "https://example.com/x",
 "here": {"mac": {"model": "Mac17,3", "chip": "Apple M5", "macos": "27.2"}, "apps": [
   {"path": "/g/Game.app", "engine": "horizonnative", "version": "1.3.0", "made": "2026-12-20T10:00:00Z", "commit": "0696af0731", "chain": "00"}],
  "last_run": {"outcome": "crash", "exit": 139, "signal": 11, "ended": "2026-12-22T10:00:00Z"}}}
"""
let knownCard = decode(GameCompatibility.self, cardJSON)
expect(knownCard?.mac.state == .verified && knownCard?.mac.records.count == 2, "the card is read, and a record that cannot be read leaves out itself only")
expect(knownCard?.ios.state == nil && knownCard?.ios.headline == "Something new", "a state this app does not know keeps its sentence")
if let known = knownCard {
    let first = known.mac.records[0]
    expect(CompatibilityText.facts(first).contains("device not stated") && !CompatibilityText.facts(first).contains("version not stated"), "what a record does not say is said: \(CompatibilityText.facts(first))")
    expect(CompatibilityText.engine(first) == "nxnative 173427ea", "an engine's commit in short")
    expect(CompatibilityText.compact(known.mac) == "This version was played · nxnative", "the compact line names whose record it is: \(CompatibilityText.compact(known.mac))")
    expect(first.isOfThisVersion && !known.mac.records[1].isOfThisVersion, "a record of another version is told apart")
    expect(GameCompatibility.link(first.source) != nil && GameCompatibility.link(known.mac.records[1].source) == nil && GameCompatibility.link(known.noteSource) == nil,
           "only a page of GitHub over HTTPS is a link")
    expect(known.here?.lastRun?.outcome == "crash", "how the last run ended")
}
expect(decode(Game.self, gameJSON("g6", "Old", folder: gameFolder, work: nil, apps: [], saves: nil, log: nil))?.compatibility == nil, "a scan older than the card has none")

let verdictDefaults = UserDefaults(suiteName: "\(root)/verdicts")!
MainActor.assumeIsolated {
    let verdicts = PlayerVerdicts(defaults: verdictDefaults)
    let long = String(repeating: "a", count: 400)
    let said = PlayerVerdict.about(game, card: knownCard, app: "/g/Game.app", word: .problems, note: "  \(long) ", now: at("2026-12-22 12:00"))
    expect(said.note.count == PlayerVerdict.noteLimit && said.engine == "horizonnative" && said.version == "1.3.0" && said.commit == "0696af0731", "a word on a game keeps the version and the build it is about")
    verdicts.set(said, for: game)
    expect(PlayerVerdicts(defaults: verdictDefaults).verdict(for: game) == said, "it is kept")
    let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
    var shared = said
    shared.note = "slow in \(home)Games"
    let sharedText = PlayerVerdictText.share(shared, game: game, mac: knownCard?.here?.mac, engineName: "HorizonNative", appVersion: "2.2.0")
    expect(!sharedText.contains(home) && sharedText.contains("Apple M5, Mac17,3, macOS 27.2") && sharedText.contains("AetherNX 2.2.0") && sharedText.contains("HorizonNative (0696af07)"),
           "the text to share has the Mac and the versions, never the home folder: \(sharedText)")
    // The same word pressed again: for another version or build it is said anew, for the same one it changes nothing
    var updated = said
    updated.version = "1.4.0"
    expect(updated.replaces(said, said: true) && !updated.replaces(said, said: false) && !said.replaces(said, said: true), "a word given again after an update is about the new version")
    var reworded = said
    reworded.note = "other"
    expect(reworded.replaces(said, said: false) && !said.replaces(nil, said: false) && said.replaces(nil, said: true), "other words are kept as they are written; a word just removed does not come back by itself")
    verdicts.set(nil, for: game)
    expect(verdicts.all.isEmpty && verdictDefaults.data(forKey: PlayerVerdicts.key) == nil, "removed, nothing of it stays")
}

let answer = decode(Diagnosis.self, """
{"schema": 1, "about": "build", "state": "problem", "what": "w", "rule": "disk_full", "certainty": "certain", "cause": "The disk is full.", "said": null,
 "remedies": [{"remedy": "free_space", "action": "disk_space", "text": "Free"}, {"remedy": "new", "action": "a newer action", "text": "New"}, {"text": "no name"}],
 "others": [], "lines": ["error: x"], "guide": null}
""")
expect(answer?.isProblem == true && answer?.certainty == .certain && answer?.remedies.map(\.action) == [.diskSpace, nil], "an answer is read; an action this app does not know has no button")
expect(answer?.text(game: game, appVersion: "2.2.0").contains("The disk is full.") == true, "it can be copied as text")
expect(decode(Diagnosis.self, #"{"state": "fine", "what": "w", "certainty": null, "remedies": [], "others": [], "lines": []}"#)?.isProblem == false, "a run that went well is no problem")
if let forced = decode(Diagnosis.self, #"{"state": "problem", "what": "w", "rule": "run_forced", "certainty": "likely", "cause": "c"}"#), let answer {
    expect(!DiagnosisCenter.isWorthANotice(forced) && DiagnosisCenter.isWorthANotice(answer), "a game closed by force is not told back to the person who closed it")
}

let ended = decode(Diagnosis.self, #"{"state": "problem", "what": "w", "cause": "c", "ended": "2026-12-22T11:00:00Z"}"#)!
expect(DiagnosisCenter.isOf(ended, runClosed: at("2026-12-22 12:01")) && !DiagnosisCenter.isOf(ended, runClosed: at("2026-12-23 12:01")),
       "an old run's log is not taken for the run that just closed (another engine's app writes its own)")
let tool = URL(filePath: "/x/aethernx"), shell = URL(filePath: "/bin/zsh"), git = URL(filePath: "/usr/bin/git")
func kind(_ executable: URL, _ arguments: [String], _ engine: String? = nil) -> String { let k = JobKind.of(executable: executable, arguments: arguments, engineID: engine); return "\(k.0.rawValue) \(k.1 ?? "-")" }
expect(kind(tool, ["build", "/g", "--engine", "nxnative"]) == "build nxnative" && kind(tool, ["build", "/g", "--engine", "auto"], "nx18") == "build nx18" && kind(tool, ["build", "/g"]) == "build -",
       "a build and the engine it uses")
expect(kind(tool, ["engines", "install", "nx18"], "nx18") == "engine nx18" && kind(tool, ["move-build", "/g"]) == "move -" && kind(tool, ["report", "/g"]) == "other -", "the tool's other jobs")
expect(kind(git, ["pull"]) == "aethernx -" && kind(shell, ["-c", "git fsck --no-progress"]) == "aethernx -" && kind(shell, ["-c", "brew install zstd"]) == "setup -", "the engine folder's own jobs, and the setup's")
let failed = ToolLine("[RED] x", ToolMessage(code: "build.disk_full", args: ["gb": .text("20"), "folder": .text("/x")]))
let evidence = DiagnosisCenter.evidence(kind: .build, status: 1, failure: failed, lines: ["a"], engine: nil)
let sent = (evidence["failure"] as? [String: Any])?["msg_i18n"] as? [String: Any]
expect(JSONSerialization.isValidJSONObject(evidence) && sent?["code"] as? String == "build.disk_full" && evidence["status"] as? Int == 1, "what the app saw of a job, as the tool takes it")
MainActor.assumeIsolated {
    let talkative = Job(title: "t", gameID: nil, target: nil)
    for i in 0..<300 { talkative.keep("line \(i)\nsecond \(i)") }
    expect(talkative.lastLines.count == 200 && talkative.lastLines.last == "second 299", "a job keeps its last lines, one by one")
}

print("features check: \(failures) failed")
exit(failures == 0 ? 0 : 1)
