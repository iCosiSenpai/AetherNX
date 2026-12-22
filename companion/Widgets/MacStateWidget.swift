import SwiftUI
import WidgetKit

// "Mac": whether the Mac is connected and the job it runs, from the snapshot. Small shows the words; the lock screen's rectangular and circular
// families show the same in less room. A tap opens the Mac's page (aethernx-companion://mac). A job is shown live only while its last word is
// within the stale window; an older one is shown as last seen, with no progress (Core/LiveActivity.swift, MacHeadline).

struct MacStateWidget: Widget {
    let kind = "io.github.icosisenpai.aethernx.companion.mac"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SnapshotProvider()) { entry in
            MacStateView(entry: entry)
                .containerBackground(for: .widget) { Palette.widget(entry.theme).window }
                .widgetURL(CompanionRoute.url(.mac))
        }
        .configurationDisplayName("Mac")
        .description("Whether your Mac is connected, and the job it runs. Tap to open the Mac's page.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryCircular])
    }
}

struct MacStateView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let palette = Palette.widget(entry.theme)
        let headline = MacHeadline.of(entry.snapshot, now: entry.date)
        switch family {
        case .accessoryCircular:
            circular(headline)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label(macName(headline), systemImage: "macbook")
                    .font(.headline)
                    .lineLimit(1)
                Text(text(headline))
                    .font(.caption)
                    .lineLimit(2)
                if case .running(_, let job) = headline, let progress = job.progress {
                    ProgressView(value: progress)
                }
            }
            .widgetAccentable()
            .accessibilityElement(children: .combine)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: connectedSymbol(headline))
                    .font(.title3)
                    .foregroundStyle(palette.accent)
                    .accessibilityHidden(true)
                Text(macName(headline))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                Text(text(headline))
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(3)
                if case .running(_, let job) = headline, let progress = job.progress {
                    ProgressView(value: progress)
                        .tint(palette.accent)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func circular(_ headline: MacHeadline) -> some View {
        if case .running(_, let job) = headline, let progress = job.progress {
            Gauge(value: progress) {
                Image(systemName: "hammer")
            } currentValueLabel: {
                Text(verbatim: "\(Int((progress * 100).rounded()))%")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .accessibilityLabel(Text(verbatim: "\(macName(headline)), \(text(headline))"))
        } else {
            Image(systemName: connectedSymbol(headline))
                .font(.title3)
                .widgetAccentable()
                .accessibilityLabel(Text(verbatim: "\(macName(headline)), \(text(headline))"))
        }
    }

    private func macName(_ headline: MacHeadline) -> String {
        switch headline {
        case .notPaired: String(localized: "Mac")
        case .notConnected(let name), .ready(let name), .running(let name, _), .lastSeen(let name, _): name
        }
    }

    private func connectedSymbol(_ headline: MacHeadline) -> String {
        switch headline {
        case .running: "hammer.fill"
        case .ready: "macbook.and.iphone"
        case .lastSeen, .notConnected, .notPaired: "macbook"
        }
    }

    /// The line under the Mac's name: its state, the stage and the progress of a live job, or the last time it was heard.
    private func text(_ headline: MacHeadline) -> String {
        switch headline {
        case .notPaired:
            String(localized: "Pair a Mac in the app")
        case .notConnected:
            String(localized: "Not connected")
        case .ready:
            String(localized: "Connected")
        case .running(_, let job):
            JobCopy.line(job, stale: false)
        case .lastSeen(_, let job):
            String(localized: "Last seen at \(job.updatedAt.formatted(date: .omitted, time: .shortened))")
        }
    }
}

extension SnapshotEntry {
    var snapshot: CompanionSnapshot? {
        if case .ready(let snapshot) = content { return snapshot }
        return nil
    }
}
