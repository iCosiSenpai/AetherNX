import Foundation

/// How long the builds of this Mac took, to say before the next one about how long it takes. A record of finished builds only, in this Mac's
/// preferences; an estimate names what it comes from, and there is none until there is something to go by.
struct BuildTime: Codable, Equatable {
    /// The game (PlayLog.key).
    var game: String
    var target: String
    /// The engine it was built with; nil: the built-in one.
    var engine: String?
    /// The game's files were not unpacked yet: the long build.
    var first: Bool
    /// The packages it read, in bytes.
    var input: Int64
    var seconds: Double
    var date: Date
}

enum BuildTimes {
    static let key = "buildTimes"
    static let limit = 200

    enum Estimate: Equatable {
        /// The same build of the same game, the last time.
        case lastTime(Double)
        /// From other first builds on this Mac, by the size of what they read.
        case fromOthers(Double, count: Int)
    }

    static func all(_ defaults: UserDefaults = .standard) -> [BuildTime] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([BuildTime].self, from: $0) } ?? []
    }

    static func add(_ time: BuildTime, _ defaults: UserDefaults = .standard) {
        guard time.seconds.isFinite, time.seconds > 0 else { return }
        if let data = try? JSONEncoder().encode(Array((all(defaults) + [time]).suffix(limit))) { defaults.set(data, forKey: key) }
    }

    /// `input`: what the build would read. Other games' first builds count from two of them on, with the same engine and target: a game's size
    /// says a good part of its build, not all of it, so the middle one of their rates is used.
    static func estimate(game: String, target: BuildTarget, engine: String?, first: Bool, input: Int64, from times: [BuildTime]) -> Estimate? {
        let alike = times.filter { $0.target == target.rawValue && $0.engine == engine && $0.first == first }
        if let last = alike.last(where: { $0.game == game }) { return .lastTime(last.seconds) }
        guard first, input > 0 else { return nil }
        let rates = alike.filter { $0.input > 0 }.map { $0.seconds / Double($0.input) }.sorted()
        guard rates.count >= 2 else { return nil }
        let middle = rates.count % 2 == 1 ? rates[rates.count / 2] : (rates[rates.count / 2 - 1] + rates[rates.count / 2]) / 2
        return .fromOthers(middle * Double(input), count: rates.count)
    }

    static func text(_ estimate: Estimate) -> String {
        switch estimate {
        case .lastTime(let seconds): String(localized: "about \(duration(seconds)), as last time")
        case .fromOthers(let seconds, let count): String(localized: "about \(duration(seconds)), going by \(count) first builds on this Mac")
        }
    }

    /// In whole minutes, never less than one: an estimate has no seconds.
    static func duration(_ seconds: Double) -> String {
        let minutes = max(1, (seconds / 60).rounded())
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

extension Game {
    /// What a build of it reads, as `firstBuildSpace` measures it: the base with its newest update, or a dump's newest version.
    var buildInput: Int64 { firstBuildSpace - 6 * 1_073_741_824 }
}
