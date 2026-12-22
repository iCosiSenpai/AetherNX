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
                if stats.lastFourWeeks.contains(where: { $0.seconds > 0 }) { chart(stats) }   // an empty chart says nothing the tiles do not
                footnotes(stats)
            }
        }
        .foregroundStyle(palette.ink)
    }

    // MARK: Figures

    private func metrics(_ stats: PlayStatistics) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .leading), count: style == .panel ? 2 : 4), alignment: .leading, spacing: 10) {
            tile("Today", value: Self.duration(stats.today))
            tile("This week", value: Self.duration(stats.thisWeek))
            tile("Current streak", value: stats.currentStreak.formatted(), caption: Self.streakCaption(stats.currentStreak))
            tile("Longest streak", value: stats.longestStreak.formatted(), caption: Self.streakCaption(stats.longestStreak))
        }
    }

    private func tile(_ title: LocalizedStringKey, value: String, caption: LocalizedStringKey? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(palette.radius, 12), style: .continuous)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(verbatim: value).font(.system(size: style == .panel ? 17 : 21, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            (caption.map { Text($0) } ?? Text(verbatim: " ")).font(.caption2).foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.8).accessibilityHidden(caption == nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(palette.surface, in: shape)
        .overlay(shape.strokeBorder(palette.surfaceStroke, lineWidth: 1))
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
        .chartYAxis { AxisMarks(position: .leading) { mark in
                AxisGridLine()
                AxisValueLabel { if let hours = mark.as(Double.self) { Text(verbatim: Self.hours(hours)) } }
            } }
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
                Text("Played before AetherNX recorded each day, counted in the total only: \(Self.duration(stats.before))")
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

    /// "2h", "0.5h": a mark of the chart's axis, in the reader's language.
    static func hours(_ hours: Double) -> String {
        Measurement(value: hours, unit: UnitDuration.hours)
            .formatted(.measurement(width: .narrow, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    /// What the number of a streak counts.
    static func streakCaption(_ count: Int) -> LocalizedStringKey { count == 1 ? "day in a row" : "days in a row" }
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
