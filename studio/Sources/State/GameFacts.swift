import CoreGraphics
import Foundation

/// What is known about a game beyond the scan, from a source that can vouch for it. Every field is optional: a theme that would show
/// one leaves its place out when it is missing, and never writes a stand-in (no invented genre, no made-up Japanese title).
struct GameMetadata: Equatable, Sendable {
    /// The genre, as a source states it.
    var genre: String?
    /// The title as published in Japan, for a theme that sets it vertically. Only a known title, never a transliteration.
    var japaneseTitle: String?
    /// A picture of the game's subject with a transparent background, for a theme that sets it over a disc.
    var cutout: String?
    /// Where the subject of the wide picture is (0…1 on each axis, from the top left), when a source knows it.
    var focus: CGPoint?
    /// The series and the subtitle, when a source gives them apart. Without them the themes write the full name.
    var franchise: String?
    var subtitle: String?

    static let none = GameMetadata()
}

/// The facts the four themes write about a game, worked out once from real state: the scan, the play log, the engine choice and the
/// metadata source. A missing fact is nil; nothing is filled in to fill a layout.
struct GameFacts: Equatable {
    /// The full name, as the game's data has it: what VoiceOver reads and what a tooltip shows.
    var title: String
    /// The series and the subtitle, when a source gives them apart; never guessed from the name (a colon in a name is not a series).
    var franchise: String?
    var subtitle: String?
    /// "Nintendo Switch" or "Nintendo Switch 2", from the title ID.
    var platform: String
    var genre: String?
    var japaneseTitle: String?
    var cutout: String?
    var focus: CGPoint?
    /// "32 h 18 min"; nil when never played.
    var playTime: String?
    /// "Yesterday"; nil when never played.
    var lastPlayedDay: String?
    /// "Yesterday, 21:40"; nil when never played.
    var lastPlayed: String?
    /// The engine that builds and plays the game at the chosen destination.
    var engine: String?
    var version: String?

    /// The name without its series when the series is known apart, else the full name: where a list has room for one line.
    var shortTitle: String { subtitle ?? title }

    /// "32 h 18 min", "7 h 20 min", "45 min": hours and zero-padded minutes, the same in every language the app has.
    static func playTime(seconds: Double) -> String? {
        guard seconds >= 60 else { return nil }
        let minutes = Int(seconds / 60)
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return String(localized: "\(rest) min", comment: "Time played, under an hour: 45 min (min: the language's short word for minutes)") }
        return String(localized: "\(hours) h \(String(format: "%02d", rest)) min",
                      comment: "Time played: 32 h 18 min; the minutes always have two digits (h, min: the language's short words for hours and minutes)")
    }

    /// "Today", "Yesterday", the weekday within a week, else the date; with the time when `withTime`. The day and the time are both read in the calendar's time zone.
    static func day(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current, withTime: Bool) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        let day: String
        switch days {
        case 0: day = String(localized: "Today")
        case 1: day = String(localized: "Yesterday")
        case 2..<7: day = date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.wide)).capitalized(with: locale)
        default: day = date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        }
        guard withTime else { return day }
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        return String(localized: "\(day), \(time)")
    }
}

extension Game {
    /// The console the game is for, as the platform is named: the facts line and the platform tags of the themes.
    var platformName: String { isSwitch2 ? "Nintendo Switch 2" : "Nintendo Switch" }
}
