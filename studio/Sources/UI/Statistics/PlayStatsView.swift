import Charts
import SwiftUI

/// The play statistics: today, this week, the current and the longest streak, the most played game, and a bar per day for the last four
/// weeks, drawn with the theme's palette. Two sizes: `.panel` is about 420 points wide (a profile panel), `.page` takes the page it is given
/// (a sheet, Details). Usage: `PlayStatsView(log: model.playLog)` for the whole library, or `PlayStatsView(log: model.playLog, game: game)` for
/// one game; it reads the log when it appears and when the log changes, and starts no timer. The names come from the model's games.
struct PlayStatsView: View {
    enum Style { case panel, page }

    let log: PlayLog
    var game: Game?
    var style: Style = .page
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette

    private var stats: PlayStatistics { log.statistics(game: game) }

    var body: some View {
        let stats = stats
        VStack(alignment: .leading, spacing: style == .panel ? 12 : 18) {
            if !stats.hasPlay {
                Text("Nothing played yet. Each game you start from AetherNX is counted here, day by day, from now on.")
                    .font(.callout).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                metrics(stats)
                chart(stats)
                footnotes(stats)
            }
        }
        .foregroundStyle(palette.ink)
    }

    // MARK: Figures

    private func metrics(_ stats: PlayStatistics) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 10) {
            tile("Today", value: Self.duration(stats.today))
            tile("This week", value: Self.duration(stats.thisWeek))
            tile("Current streak", value: Self.streak(stats.currentStreak), caption: stats.currentStreak > 0 ? "days in a row" : nil)
            tile("Longest streak", value: Self.streak(stats.longestStreak), caption: stats.longestStreak > 0 ? "days in a row" : nil)
        }
    }

    private func tile(_ title: LocalizedStringKey, value: String, caption: LocalizedStringKey? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(palette.secondary)
            Text(verbatim: value).font(.system(size: style == .panel ? 17 : 21, weight: .semibold)).monospacedDigit()
            if let caption { Text(caption).font(.caption2).foregroundStyle(palette.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: palette.controlRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: palette.controlRadius, style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func chart(_ stats: PlayStatistics) -> some View {
        let title = game.map { String(localized: "Play time of \($0.name), last four weeks") } ?? String(localized: "Play time, last four weeks")
        return Chart(stats.lastFourWeeks) { day in
            BarMark(x: .value("Day", day.date, unit: .day), y: .value("Hours", day.seconds / 3600))
                .foregroundStyle(palette.accent)
                .cornerRadius(3)
        }
        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
        .chartYAxis { AxisMarks(position: .leading) { _ in AxisGridLine(); AxisValueLabel() } }
        .frame(height: style == .panel ? 120 : 200)
        .accessibilityChartDescriptor(PlayChartDescriptor(days: stats.lastFourWeeks, title: title))
    }

    private func footnotes(_ stats: PlayStatistics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if game == nil, let key = stats.mostPlayedKey {
                let name = model.games.first { PlayLog.key(for: $0) == key }?.name ?? key
                Text("Most played: \(name) (\(Self.duration(stats.mostPlayedSeconds)))")
            }
            Text("Total: \(Self.duration(stats.total)) · Sessions: \(stats.sessions)")
            if stats.before > 0 {
                Text("\(Self.duration(stats.before)) of it was counted before the days were recorded, so it has no day.")
                    .foregroundStyle(palette.secondary)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Text

    /// "3 h 20 min", or "0 min" under a minute.
    static func duration(_ seconds: Double) -> String {
        GameFacts.playTime(seconds: seconds) ?? String(localized: "\(0) min")
    }

    /// The number of days of a streak; none is said as "None" (its caption, "days in a row", is left out).
    static func streak(_ count: Int) -> String {
        count == 0 ? String(localized: "None") : "\(count)"
    }
}

/// The bar chart as a VoiceOver reader gets it: the days in order, each with its hours, and the axes named.
struct PlayChartDescriptor: AXChartDescriptorRepresentable {
    let days: [PlayStatistics.Day]
    let title: String

    func makeChartDescriptor() -> AXChartDescriptor {
        let labels = days.map { $0.date.formatted(date: .abbreviated, time: .omitted) }
        let peak = max(1, (days.map(\.seconds).max() ?? 0) / 3600)
        let xAxis = AXCategoricalDataAxisDescriptor(title: String(localized: "Day"), categoryOrder: labels)
        let yAxis = AXNumericDataAxisDescriptor(title: String(localized: "Hours played"), range: 0...peak, gridlinePositions: []) { value in
            PlayStatsView.duration(value * 3600)
        }
        let points = zip(labels, days).map { label, day in
            AXDataPoint(x: label, y: day.seconds / 3600, label: PlayStatsView.duration(day.seconds))
        }
        let series = AXDataSeriesDescriptor(name: title, isContinuous: false, dataPoints: points)
        return AXChartDescriptor(title: title, summary: nil, xAxis: xAxis, yAxis: yAxis, additionalAxes: [], series: [series])
    }
}
