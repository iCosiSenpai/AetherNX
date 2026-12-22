import ActivityKit
import SwiftUI
import WidgetKit

// The job's Live Activity: the Lock Screen and the Dynamic Island (compact, minimal, expanded). The stale state is the system's: the activity's stale
// date (Core/LiveActivity.swift, JobFreshness) turns `context.isStale` on, and a stale view shows the last stage and when it was last seen, never a
// progress bar. A tap opens the Mac's page.

struct JobLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: JobActivityAttributes.self) { context in
            JobLockScreenView(attributes: context.attributes, state: context.state, stale: context.isStale)
                .activityBackgroundTint(Palette.widget(SnapshotStore.shared().read()?.theme).window)
                .activitySystemActionForegroundColor(Palette.widget(SnapshotStore.shared().read()?.theme).accent)
                .widgetURL(CompanionRoute.url(.mac))
        } dynamicIsland: { context in
            let palette = Palette.widget(SnapshotStore.shared().read()?.theme)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    CoverView(titleId: context.attributes.titleId, palette: palette, corner: 12)
                        .frame(width: 52, height: 52)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: context.attributes.gameName)
                            .font(.headline)
                            .lineLimit(1)
                        Text(verbatim: JobCopy.headline(context.state))
                            .font(.subheadline)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    JobPercent(state: context.state, stale: context.isStale)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    JobDetail(state: context.state, stale: context.isStale)
                }
            } compactLeading: {
                CoverView(titleId: context.attributes.titleId, palette: palette, corner: 6)
                    .frame(width: 22, height: 22)
            } compactTrailing: {
                JobCompact(state: context.state, stale: context.isStale)
            } minimal: {
                JobMinimal(state: context.state, stale: context.isStale, palette: palette)
            }
            .keylineTint(palette.accent)
            .widgetURL(CompanionRoute.url(.mac))
        }
    }
}

struct JobLockScreenView: View {
    let attributes: JobActivityAttributes
    let state: JobActivityState
    let stale: Bool

    var body: some View {
        let palette = Palette.widget(SnapshotStore.shared().read()?.theme)
        HStack(alignment: .top, spacing: 12) {
            CoverView(titleId: attributes.titleId, palette: palette, corner: 10)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: attributes.gameName)
                    .font(.headline)
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                Text(verbatim: JobCopy.headline(state))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                JobDetail(state: state, stale: stale)
                    .foregroundStyle(palette.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(attributes.gameName). \(JobCopy.headline(state)). \(JobCopy.line(state, stale: stale))"))
    }
}

/// The words of a job, from its state: its headline, and the line under it.
enum JobCopy {
    static func headline(_ state: JobActivityState) -> String {
        switch state.outcome {
        case .running:
            state.kind == .install ? String(localized: "Installing on \(state.device ?? "")") : String(localized: "Building")
        case .succeeded:
            state.kind == .install ? String(localized: "Installed on \(state.device ?? "")") : String(localized: "The build is done.")
        case .failed:
            String(localized: "Failed")
        case .cancelled:
            String(localized: "Stopped")
        }
    }

    /// The stage, the time left, or the last time the Mac was heard, as the job stands. A stale running job shows no progress.
    static func line(_ state: JobActivityState, stale: Bool) -> String {
        switch state.outcome {
        case .running where stale:
            String(localized: "Last seen at \(state.updatedAt.formatted(date: .omitted, time: .shortened))")
        case .running:
            state.stageIndex > 0 ? String(localized: "Step \(state.stageIndex) of \(state.stageCount): \(state.stage)") : String(localized: "Starting…")
        case .succeeded:
            ""   // the headline says it all
        case .failed:
            state.detail.isEmpty ? String(localized: "It stopped with an error: AetherNX on the Mac says why.") : state.detail
        case .cancelled:
            String(localized: "It was stopped on the Mac.")
        }
    }
}

/// The detail under a job's headline: the stage and, while it runs and is live, the progress bar and the time left.
struct JobDetail: View {
    let state: JobActivityState
    let stale: Bool

    var body: some View {
        let palette = Palette.widget(SnapshotStore.shared().read()?.theme)
        VStack(alignment: .leading, spacing: 4) {
            let line = JobCopy.line(state, stale: stale)
            if !line.isEmpty {
                Text(verbatim: line)
                    .font(.caption)
                    .lineLimit(2)
            }
            if state.outcome == .running, !stale, let progress = state.progress {
                ProgressView(value: progress)
                    .tint(palette.accent)
                if let minutes = state.minutesLeft {
                    Text("About \(minutes) min left in this step")
                        .font(.caption2)
                }
            }
        }
    }
}

private struct JobPercent: View {
    let state: JobActivityState
    let stale: Bool

    var body: some View {
        if state.outcome == .running, !stale, let progress = state.progress {
            Text(verbatim: "\(Int((progress * 100).rounded()))%")
                .font(.headline.monospacedDigit())
        }
    }
}

private struct JobCompact: View {
    let state: JobActivityState
    let stale: Bool

    var body: some View {
        if state.outcome == .running, !stale, state.stageCount > 0 {
            Text(verbatim: "\(state.stageIndex)/\(state.stageCount)")
                .font(.caption.monospacedDigit())
        } else {
            Image(systemName: JobCopy.symbol(state, stale: stale))
                .font(.caption)
        }
    }
}

private struct JobMinimal: View {
    let state: JobActivityState
    let stale: Bool
    let palette: Palette

    var body: some View {
        if state.outcome == .running, !stale, let progress = state.progress {
            Gauge(value: progress) {
                Image(systemName: "hammer")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(palette.accent)
        } else {
            Image(systemName: JobCopy.symbol(state, stale: stale))
        }
    }
}

extension JobCopy {
    /// The symbol of a job's state: the ones of the Mac's page (JobProgressView), and a clock for a running job that went stale.
    static func symbol(_ state: JobActivityState, stale: Bool) -> String {
        switch state.outcome {
        case .running where stale: "clock"
        case .running: state.kind == .install ? "arrow.down.app" : "hammer"
        case .succeeded: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        case .cancelled: "stop.circle"
        }
    }
}
