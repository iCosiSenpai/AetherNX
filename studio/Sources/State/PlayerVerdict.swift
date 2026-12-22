import Foundation
import Observation

/// What the player says of a game after playing it: a word, a few words of their own, and what it was about. Kept in this Mac's preferences
/// only, never sent; the card shows it as theirs, and they change or remove it when they want.
struct PlayerVerdict: Codable, Equatable {
    enum Word: String, Codable, CaseIterable, Identifiable {
        case works, problems, fails
        var id: String { rawValue }

        var title: String {
            switch self {
            case .works: String(localized: "Works well")
            case .problems: String(localized: "Works with problems")
            case .fails: String(localized: "Does not work")
            }
        }

        var systemImage: String {
            switch self {
            case .works: "checkmark.circle.fill"
            case .problems: "exclamationmark.circle.fill"
            case .fails: "xmark.circle.fill"
            }
        }
    }

    var word: Word
    var note = ""
    var date: Date
    /// The game's version and the build it was about: the engine that made the app, its commit, and when it was made.
    var version: String?
    var engine: String?
    var commit: String?
    var made: Date?

    static let noteLimit = 280

    /// A verdict on the game as it is on this Mac now: its version, and the app that plays.
    static func about(_ game: Game, card: GameCompatibility?, app: String?, word: Word, note: String, now: Date = .now) -> PlayerVerdict {
        let built = card?.here?.apps.first { $0.path == app } ?? card?.here?.apps.first
        return PlayerVerdict(word: word, note: String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(noteLimit)), date: now,
                             version: built?.version ?? game.displayVersion, engine: built?.engine, commit: built?.commit, made: CompatibilityText.moment(built?.made))
    }

    /// Whether this word takes the place of `old`: another word or other words; and, when the person pressed the word itself (`said`), the same
    /// one for another version or build of the game, which is how "it still works" is said after an update.
    func replaces(_ old: PlayerVerdict?, said: Bool) -> Bool {
        guard let old else { return said }
        return word != old.word || note != old.note || (said && (version != old.version || engine != old.engine || commit != old.commit || made != old.made))
    }
}

@MainActor
@Observable
final class PlayerVerdicts {
    private(set) var all: [String: PlayerVerdict]
    @ObservationIgnored private let defaults: UserDefaults
    /// No dot in it (PreferencesPane.key).
    static let key = "playerVerdicts"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        all = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: PlayerVerdict].self, from: $0) } ?? [:]
    }

    func verdict(for game: Game) -> PlayerVerdict? { all[PlayLog.key(for: game)] }

    /// Nil removes it.
    func set(_ verdict: PlayerVerdict?, for game: Game) {
        let key = PlayLog.key(for: game)
        guard all[key] != verdict else { return }
        all[key] = verdict
        if all.isEmpty { defaults.removeObject(forKey: Self.key) }
        else if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: Self.key) }
    }
}

enum PlayerVerdictText {
    /// "Version 1.2.1 · made with HorizonNative (0696af07) · 22 Dec 2026": what it was about, and when it was said.
    static func about(_ verdict: PlayerVerdict, engineName: String?) -> String {
        var parts: [String] = []
        if let version = verdict.version { parts.append(String(localized: "Version \(version)")) }
        if let engineName { parts.append(String(localized: "made with \(verdict.commit.map { "\(engineName) (\($0.prefix(8)))" } ?? engineName)")) }
        parts.append(verdict.date.formatted(date: .abbreviated, time: .omitted))
        return parts.joined(separator: " · ")
    }

    /// The text to share, exactly as it is copied: the game, the word, the player's words, what it was about and the Mac. No name, no path.
    static func share(_ verdict: PlayerVerdict, game: Game, mac: GameCompatibility.Here.Mac?, engineName: String?, appVersion: String) -> String {
        var lines = ["\(game.name)\(game.titleId.map { " [\($0)]" } ?? "")", verdict.word.title]
        if !verdict.note.isEmpty { lines.append(Redaction.redact(verdict.note)) }
        lines.append(about(verdict, engineName: engineName))
        let machine = [mac?.chip, mac?.model, mac?.macos.map { "macOS \($0)" }].compactMap { $0 }.joined(separator: ", ")
        if !machine.isEmpty { lines.append(machine) }
        lines.append("AetherNX \(appVersion)")
        return lines.joined(separator: "\n")
    }
}
