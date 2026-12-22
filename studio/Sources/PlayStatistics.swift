import Foundation

/// The local day a play is counted on, as "yyyy-MM-dd" in the calendar's time zone. A session is split at each midnight of that zone, so a
/// session over midnight is two days, and a day of 23 or 25 hours (a daylight saving change) is still one day. Pure: no clock, no state.
enum PlayDays {
    /// The day of `date` in `calendar`'s time zone.
    nonisolated static func key(_ date: Date, calendar: Calendar) -> String {
        let parts = gregorian(in: calendar.timeZone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    /// The seconds from `start` to `end` in each local day they touch, in order. Empty when `end` is not after `start`.
    nonisolated static func split(from start: Date, to end: Date, calendar: Calendar) -> [(day: String, seconds: Double)] {
        guard end > start else { return [] }
        var parts: [(day: String, seconds: Double)] = []
        var cursor = start
        while cursor < end {
            let dayStart = calendar.startOfDay(for: cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: dayStart), next > cursor else { break }
            let segmentEnd = min(next, end)
            parts.append((key(cursor, calendar: calendar), segmentEnd.timeIntervalSince(cursor)))
            cursor = segmentEnd
        }
        return parts
    }

    /// The day as a number (days since 1970-01-01 in UTC): consecutive days differ by one, whatever the time zone or a daylight saving change.
    /// Nil for a key that is not a day.
    nonisolated static func number(_ day: String) -> Int? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, day.count == 10 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        guard let date = gregorian(in: TimeZone(identifier: "UTC")!).date(from: components) else { return nil }
        // Gregorian dates that do not exist (2026-02-30) are moved to the next valid day: compare the parts back
        guard self.key(date, calendar: calendarUTC) == day else { return nil }
        return Int((date.timeIntervalSince1970 / 86_400).rounded())
    }

    private nonisolated static var calendarUTC: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private nonisolated static func gregorian(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}

/// What the play log says about the days played: today, this calendar week, the last four weeks day by day, the streaks, and the most
/// played game. Built from the records and the games running now; `only` reads one game's days (its Details). `before` is the time the
/// log had no days for (see PlayRecord.beforeSeconds): it is counted in the total and in nothing else.
struct PlayStatistics: Equatable {
    struct Day: Identifiable, Equatable {
        /// The local day's key (PlayDays.key).
        let key: String
        /// The first moment of the day in the calendar it was read in.
        let date: Date
        let seconds: Double
        var id: String { key }
    }

    /// Seconds played today.
    let today: Double
    /// Seconds played since the first day of this calendar week, today included.
    let thisWeek: Double
    /// Each of the last 28 days, the oldest first, today last.
    let lastFourWeeks: [Day]
    /// The most days in a row with play, ever in the record.
    let longestStreak: Int
    /// Days in a row with play ending today, or yesterday when today has none yet.
    let currentStreak: Int
    /// Every second counted for the games read (days and before the day log).
    let total: Double
    /// The part of `total` the day log has no days for.
    let before: Double
    /// Sessions started (the games read, all time).
    let sessions: Int
    /// The game with the most seconds counted, among all games; nil when nothing was played.
    let mostPlayedKey: String?
    let mostPlayedSeconds: Double

    /// Whether any play is counted in the games read.
    var hasPlay: Bool { total > 0 }

    nonisolated static func make(records: [String: PlayRecord], running: [(key: String, start: Date)] = [], now: Date, calendar: Calendar,
                                 only: String? = nil) -> PlayStatistics {
        // The days of every game, the games running now counted up to now (read only: nothing is written)
        var days: [String: [String: Double]] = [:]
        var totals: [String: Double] = [:]
        var before: [String: Double] = [:]
        var sessions: [String: Int] = [:]
        for (key, record) in records {
            days[key] = record.days
            totals[key] = record.seconds
            before[key] = record.beforeSeconds
            sessions[key] = record.sessions
        }
        for run in running {
            for part in PlayDays.split(from: run.start, to: now, calendar: calendar) {
                days[run.key, default: [:]][part.day, default: 0] += part.seconds
                totals[run.key, default: 0] += part.seconds
            }
        }

        let games = only.map { [$0] } ?? Array(Set(days.keys).union(totals.keys))
        var daySums: [String: Double] = [:]
        var total = 0.0, beforeSum = 0.0, sessionSum = 0
        for game in games {
            for (day, seconds) in days[game] ?? [:] { daySums[day, default: 0] += seconds }
            total += totals[game] ?? 0
            beforeSum += before[game] ?? 0
            sessionSum += sessions[game] ?? 0
        }

        let startOfToday = calendar.startOfDay(for: now)
        let todayKey = PlayDays.key(startOfToday, calendar: calendar)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now).map { calendar.startOfDay(for: $0.start) } ?? startOfToday
        var thisWeek = 0.0
        var day = weekStart
        while day <= startOfToday {
            thisWeek += daySums[PlayDays.key(day, calendar: calendar)] ?? 0
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
            day = next
        }

        var lastFourWeeks: [PlayStatistics.Day] = []
        for back in stride(from: 27, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -back, to: startOfToday) else { continue }
            let key = PlayDays.key(date, calendar: calendar)
            lastFourWeeks.append(Day(key: key, date: date, seconds: daySums[key] ?? 0))
        }

        // Streaks over the days with play, by day number so that no time zone or daylight saving change breaks a run
        let playedNumbers = Set(daySums.compactMap { $0.value > 0 ? PlayDays.number($0.key) : nil }).sorted()
        var longest = 0, run = 0, previous: Int?
        for number in playedNumbers {
            run = previous == number - 1 ? run + 1 : 1
            longest = max(longest, run)
            previous = number
        }
        let playedSet = Set(playedNumbers)
        var current = 0
        if let todayNumber = PlayDays.number(todayKey) {
            var cursor = playedSet.contains(todayNumber) ? todayNumber : todayNumber - 1
            while playedSet.contains(cursor) {
                current += 1
                cursor -= 1
            }
        }

        // The most played game, over every game (not only the one read)
        var most: (key: String, seconds: Double)?
        for (key, seconds) in totals where seconds > 0 {
            if let best = most, best.seconds > seconds || (best.seconds == seconds && best.key < key) { continue }
            most = (key, seconds)
        }

        return PlayStatistics(today: daySums[todayKey] ?? 0, thisWeek: thisWeek, lastFourWeeks: lastFourWeeks, longestStreak: longest,
                              currentStreak: current, total: total, before: beforeSum, sessions: sessionSum,
                              mostPlayedKey: most?.key, mostPlayedSeconds: most?.seconds ?? 0)
    }
}
