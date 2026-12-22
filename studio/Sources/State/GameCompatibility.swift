import Foundation

/// What is known of a game's version, as `aethernx scan --json` and `aethernx compatibility --json` give it (docs/frontends.md, What is known of a
/// game): who recorded it running on each platform, how far, with which engine and on which device, the problems recorded, and what this Mac
/// has. The tool decides the state and writes its sentences; the app shows them. A field a newer engine changes is left out, never a guess.
struct GameCompatibility: Decodable, Hashable {
    enum State: String {
        case verified, otherVersion = "other_version", elsewhere, notTried = "not_tried", notPossible = "not_possible"
    }

    /// One recorded verification of the game, of this version or another.
    struct Record: Decodable, Hashable {
        var engine: String
        var name: String
        var engineVersion: String?
        var version: String?
        /// "main build", "version", "title" (it names no version) or "other version".
        var match: String?
        /// "mac", "ios"; empty when the record does not say.
        var platforms: [String]
        var device: String?
        var date: String?
        var level: String?
        var fps: String?
        var problem: String?
        /// "repository" (AetherNX) or "project" (the engine's own).
        var by: String?
        var source: String?

        var isOfThisVersion: Bool { match != "other version" }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            engine = try c.decode(String.self, forKey: .engine)
            name = c.lossyString(.name) ?? engine
            engineVersion = c.lossyString(.engineVersion)
            version = c.lossyString(.version)
            match = c.lossyString(.match)
            platforms = (try? c.decodeIfPresent([String].self, forKey: .platforms)) ?? []
            device = c.lossyString(.device)
            date = c.lossyString(.date)
            level = c.lossyString(.level)
            fps = c.lossyString(.fps)
            problem = c.coded(.problem, .problemI18N)
            by = c.lossyString(.by)
            source = c.lossyString(.source)
        }

        private enum CodingKeys: String, CodingKey { case engine, name, engineVersion, version, match, platforms, device, date, level, fps, problem, problemI18N, by, source }
    }

    /// What is known on one platform.
    struct Platform: Decodable, Hashable {
        /// Nil: a state this app does not know, whose headline still says it.
        var state: State?
        var level: String?
        /// The engine of the record that gives the state.
        var engine: String?
        var headline: String
        var detail: String?
        var records: [Record]

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            state = c.lossyString(.state).flatMap(State.init)
            level = c.lossyString(.level)
            engine = c.lossyString(.engine)
            headline = try c.toolText(.headline, message: .headlineI18N)
            detail = c.coded(.detail, .detailI18N)
            records = ((try? c.decodeIfPresent([Lossy<Record>].self, forKey: .records)) ?? []).compactMap(\.value)
        }

        private enum CodingKeys: String, CodingKey { case state, level, engine, headline, headlineI18N, detail, detailI18N, records }
    }

    /// This Mac: its model, the game's Mac apps, and how its last run ended.
    struct Here: Decodable, Hashable {
        struct Mac: Decodable, Hashable {
            var model: String?
            var chip: String?
            var macos: String?
        }

        struct App: Decodable, Hashable {
            var path: String
            var engine: String
            var version: String?
            var made: String?
            var commit: String?
        }

        struct Run: Decodable, Hashable {
            /// "quit", "crash" or "cut".
            var outcome: String
            var ended: String?
        }

        var mac: Mac?
        var apps: [App]
        var lastRun: Run?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            mac = try? c.decodeIfPresent(Mac.self, forKey: .mac)
            apps = ((try? c.decodeIfPresent([Lossy<App>].self, forKey: .apps)) ?? []).compactMap(\.value)
            lastRun = try? c.decodeIfPresent(Run.self, forKey: .lastRun)
        }

        private enum CodingKeys: String, CodingKey { case mac, apps, lastRun }
    }

    var version: String?
    var mac: Platform
    var ios: Platform
    /// What the game's note leaves open, in English as written.
    var notes: [String]
    var noteSource: String?
    var here: Here?

    func platform(for destination: Destination) -> Platform { destination == .mac ? mac : ios }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.lossyString(.version)
        mac = try c.decode(Platform.self, forKey: .mac)
        ios = try c.decode(Platform.self, forKey: .ios)
        notes = (try? c.decodeIfPresent([String].self, forKey: .notes)) ?? []
        noteSource = c.lossyString(.noteSource)
        here = try? c.decodeIfPresent(Here.self, forKey: .here)
    }

    private enum CodingKeys: String, CodingKey { case version, mac, ios, notes, noteSource, here }

    /// An element that does not decode leaves out itself only.
    struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    /// A link of the tool's shown as one: only a page of GitHub, over HTTPS.
    static func link(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme == "https", url.host() == "github.com" else { return nil }
        return url
    }
}

extension KeyedDecodingContainer {
    /// An optional text of the tools' JSON in the app's language when its message renders, else as written; nil when it is missing, null or empty.
    func coded(_ key: Key, _ message: Key) -> String? {
        lossyString(key).map { ToolText.render($0, (try? decodeIfPresent(ToolMessage.self, forKey: message)) ?? nil) }
    }
}

/// The card's facts in the player's words.
enum CompatibilityText {
    /// "Gameplay at 60 fps · version 1.2.1 · device not stated · 18 Dec 2026".
    static func facts(_ record: GameCompatibility.Record) -> String {
        [RecommendationText.evidence(level: record.level, fps: record.fps),
         record.version.map { String(localized: "version \($0)") } ?? String(localized: "version not stated"),
         record.device ?? String(localized: "device not stated"),
         RecommendationText.date(record.date)].compactMap { $0 }.joined(separator: " · ")
    }

    /// "This version was played · nxnative": the answer, and whose record it is when there is one.
    static func compact(_ platform: GameCompatibility.Platform) -> String {
        guard platform.state == .verified || platform.state == .otherVersion, let id = platform.engine,
              let name = platform.records.first(where: { $0.engine == id })?.name else { return platform.headline }
        return "\(platform.headline) · \(EngineWords.shortName(name))"
    }

    /// "nxnative 173427ea": an engine and the version it was, a commit in short.
    static func engine(_ record: GameCompatibility.Record) -> String {
        let name = EngineWords.shortName(record.name)
        guard let version = record.engineVersion else { return name }
        return "\(name) \(version.count == 12 && version.allSatisfy(\.isHexDigit) ? String(version.prefix(8)) : version)"
    }

    static func author(_ record: GameCompatibility.Record) -> String {
        record.by == "repository" ? String(localized: "Recorded by AetherNX") : String(localized: "Recorded by the engine's own project")
    }

    static func moment(_ iso: String?) -> Date? { iso.flatMap { try? Date($0, strategy: .iso8601) } }
}
