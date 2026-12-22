import Foundation

/// The kinds `aethernx engines --json` reports, in the app's language; anything else as the command wrote it.
enum EngineWords {
    static func role(_ role: String) -> String {
        switch role {
        case "built-in": String(localized: "built in")
        case "generalist engine": String(localized: "engine for many games")
        case "variant": String(localized: "Variant")
        case "front end": String(localized: "front end")
        case "port": String(localized: "Port")
        default: role
        }
    }

    /// The role in the player's words, naming the game when the engine covers one: "Variant for The Legend of Zelda: Ocarina of Time". An engine
    /// that covers several (NX 18 with 12 games) says "Variant" and lists them under its games button.
    static func role(_ record: EngineRecord) -> String {
        if record.gamesCount == 1, let name = record.games?.first?.name {
            switch record.role {
            case "variant": return String(localized: "Variant for \(name)")
            case "port": return String(localized: "Port of \(name)")
            default: break
            }
        }
        return role(record.role)
    }

    /// A game's platforms in the words the other lists use: "Mac", "iPhone and iPad", "Mac, iPhone and iPad"; nil when no record names one.
    static func gamePlatforms(_ platforms: [String]?) -> String? {
        let set = Set(platforms ?? [])
        switch (set.contains("mac"), set.contains("ios")) {
        case (true, true): return String(localized: "Mac, iPhone and iPad")
        case (true, false): return String(localized: "Mac only")
        case (false, true): return String(localized: "iPhone and iPad only")
        case (false, false): return nil
        }
    }

    static func status(_ status: String) -> String {
        switch status {
        case "built-in": String(localized: "built in")
        case "installed": String(localized: "installed")
        case "not installed": String(localized: "not installed")
        case "deferred": String(localized: "deferred")
        case "not detected": String(localized: "not detected")
        case "detected": String(localized: "detected")
        case "excluded": String(localized: "excluded")
        case "unsupported here": String(localized: "cannot run on this Mac")
        case "wrong revision": String(localized: "wrong revision")
        default: status
        }
    }

    static func level(_ level: String) -> String {
        switch level {
        case "declared": String(localized: "declared by its authors")
        case "compiled": String(localized: "compiled")
        case "launched": String(localized: "launched")
        case "first frame": String(localized: "first frame drawn")
        case "gameplay": String(localized: "gameplay")
        default: level
        }
    }

    /// The level at the start of a line.
    static func levelTitle(_ level: String) -> String {
        switch level {
        case "declared": String(localized: "Declared by its authors")
        case "compiled": String(localized: "Compiled")
        case "launched": String(localized: "Launched")
        case "first frame": String(localized: "First frame drawn")
        case "gameplay": String(localized: "Gameplay")
        default: level
        }
    }

    /// What it makes: "Mac", "iPhone and iPad" or both.
    static func platforms(_ record: EngineRecord) -> String? {
        switch (record.makesMacApps, record.makesIPAs) {
        case (true, true): String(localized: "Mac, iPhone and iPad")
        case (true, false): String(localized: "Mac only")
        case (false, true): String(localized: "iPhone and iPad only")
        case (false, false): nil
        }
    }

    static func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    /// A catalog name without its parenthesis, as the command names an engine's app ("NX 18" for "NX 18 (kencalx/NX18)").
    static func shortName(_ name: String) -> String {
        guard let cut = name.range(of: " (") else { return name }
        let short = String(name[..<cut.lowerBound])
        return short.isEmpty ? name : short
    }

    /// "github.com/seedds/nxnative": where a download comes from.
    static func repository(_ download: EngineRecord.Download) -> String { "github.com/\(download.repo)" }

    /// The one line a build that installs its engine first says before anything is downloaded.
    static func installFirst(name: String, download: EngineRecord.Download?) -> String {
        guard let download else { return String(localized: "AetherNX first downloads \(name) from its official repository, checks it and installs it, then builds the game with it.") }
        if let bytes = download.size {
            return String(localized: "AetherNX first downloads \(name) (about \(size(bytes))) from \(repository(download)), checks it and installs it, then builds the game with it.")
        }
        return String(localized: "AetherNX first downloads \(name) from \(repository(download)), checks it and installs it, then builds the game with it.")
    }

    /// A download from this size up is asked about before it starts; a smaller one is said in one line.
    static let largeDownload: Int64 = 500_000_000
}

/// A recommendation in the player's words: its evidence, how it matched the version, its date and who recorded it. Never AetherNX's own
/// verification unless this repository recorded it: nxnative's records that HorizonNative inherits read "verified by nxnative".
enum RecommendationText {
    /// "Gameplay at 59.4 fps", "First frame drawn"; nil with no record.
    static func evidence(level: String?, fps: String?) -> String? {
        guard let level else { return nil }
        if let fps { return String(localized: "\(EngineWords.levelTitle(level)) at \(rate(fps)) fps") }
        return EngineWords.levelTitle(level)
    }

    /// A measured rate in the reader's numbers ("59,4" in Italian); a range or any other words as the record wrote them.
    static func rate(_ fps: String) -> String {
        Double(fps).map { $0.formatted(.number.precision(.fractionLength(0...2))) } ?? fps
    }

    /// How the record matched the game's folder.
    static func match(_ match: String?, version: String?) -> String? {
        switch match {
        case "main build": return String(localized: "this exact build")
        case "version": return version.map { String(localized: "version \($0)") } ?? String(localized: "this version")
        case "title": return String(localized: "no version named")
        default: return nil
        }
    }

    /// "18 Dec 2026", from the record's "2026-12-18".
    static func date(_ text: String?) -> String? {
        guard let text, let day = try? Date(text, strategy: Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()) else { return text }
        return day.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt))
    }

    /// Who stands behind the record.
    static func author(by: String?, inheritedFrom: String?) -> String? {
        if let inheritedFrom, !inheritedFrom.isEmpty { return String(localized: "verified by \(inheritedFrom)") }
        switch by {
        case "this repository": return String(localized: "recorded by AetherNX")
        case "source project": return String(localized: "its project's own claim, not reproduced here")
        default: return by
        }
    }

    /// The record's facts on one line: "Gameplay at 59.4 fps · version 1.0.1 · 18 Dec 2026 · recorded by AetherNX".
    static func facts(level: String?, fps: String?, match matched: String?, version: String?, date day: String?, by: String?, inheritedFrom: String?) -> String? {
        let parts = [evidence(level: level, fps: fps), match(matched, version: version), date(day), author(by: by, inheritedFrom: inheritedFrom)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func facts(_ recommendation: GameCapabilities.Recommendation) -> String? {
        facts(level: recommendation.level, fps: recommendation.fps, match: recommendation.match, version: recommendation.version, date: recommendation.date,
              by: recommendation.by, inheritedFrom: recommendation.inheritedFrom)
    }

    static func facts(_ candidate: GameCapabilities.Recommendation.Candidate) -> String? {
        facts(level: candidate.level, fps: candidate.fps, match: candidate.match, version: candidate.version, date: candidate.date, by: candidate.by,
              inheritedFrom: candidate.inheritedFrom)
    }

    /// The recommendation in a sentence, for a game with no record of this version too.
    static func headline(_ recommendation: GameCapabilities.Recommendation, name: String) -> String {
        recommendation.level == nil
            ? String(localized: "No engine has a record of this version: \(name) builds it from its profile, untested.")
            : String(localized: "\(name) has the best recorded verification of this version.")
    }
}
