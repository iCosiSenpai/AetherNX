import SwiftUI

/// Activity: the running job with its real stage and progress, the queue behind it, and the diagnostic log with the home
/// folder hidden. Progress is drawn as a bar only when the tool counts it; otherwise it is indeterminate, and an estimated
/// total says so.
struct ActivitySheet: View {
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Activity").font(.system(size: 22, weight: .bold))
                Spacer()
                Button("Done") { presentation.close() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(20)
            Divider()
            ActivityContent()
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 420, idealHeight: 560)
    }
}

/// Activity's content, in its sheet or on a theme's Activity page: the same job, queue and log.
struct ActivityContent: View {
    @Environment(AppModel.self) private var model
    @State private var showsLog = false

    var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let job = model.job {
                        JobPanel(job: job)
                    } else if model.buildQueue.isEmpty {
                        Text("Nothing is running.").foregroundStyle(.secondary)
                    }
                    if !model.buildQueue.isEmpty { QueuePanel() }
                    DisclosureGroup(isExpanded: $showsLog) {
                        DiagnosticLog()
                    } label: {
                        Text("Diagnostic log").font(.system(size: 15, weight: .semibold))
                    }
                }
                .padding(20)
            }
    }
}

/// One job: its title, the stage in the player's words with what it does, the progress, and Stop or Try Again.
private struct JobPanel: View {
    @Environment(AppModel.self) private var model
    let job: Job

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: job.title).font(.system(size: 17, weight: .semibold))
                if let game = job.gameID.flatMap({ id in model.games.first { $0.id == id } }) {
                    Text(verbatim: "· \(game.name)").foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(job.started, style: job.isRunning ? .timer : .time)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(job.isRunning ? Text("Elapsed time") : Text("Started"))
            }
            switch job.state {
            case .running:
                running
            case .succeeded:
                Label("Finished", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                ForEach(job.warnings, id: \.self) { warning in
                    Label { Text(verbatim: Redaction.redact(warning)).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.yellow)
                    }
                    .font(.system(size: 12))
                }
            case .cancelled:
                Label("Stopped. The next build picks up the finished steps.", systemImage: "stop.circle")
            case .failed:
                VStack(alignment: .leading, spacing: 8) {
                    Label { Text(verbatim: Redaction.redact(job.failureMessage ?? String(localized: "The job stopped with an error."))) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    if let retry = job.retry {
                        Button("Try Again") { retry() }.disabled(!model.canStartJob)
                    }
                }
            }
            if !job.finishedStages.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(job.finishedStages) { stage in
                            HStack {
                                Image(systemName: stage.ok ? "checkmark" : "xmark").foregroundStyle(stage.ok ? .green : .red).accessibilityHidden(true)
                                Text(verbatim: StageGuide.title(for: stage.name))
                                Spacer()
                                Text(Duration.seconds(stage.seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)))
                                    .foregroundStyle(.secondary).monospacedDigit()
                            }
                            .font(.system(size: 12))
                            .accessibilityElement(children: .combine)
                            .accessibilityValue(stage.ok ? Text("Done") : Text("Failed"))
                        }
                    }
                } label: {
                    Text("\(job.finishedStages.count) steps finished").font(.system(size: 13))
                }
            }
        }
        .padding(16)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder private var running: some View {
        let entry = StageGuide.entry(for: job.stageName)
        VStack(alignment: .leading, spacing: 8) {
            if job.stageCount > 0 {
                Text("Step \(job.stageIndex) of \(job.stageCount): \(entry?.title ?? job.stageName)")
                    .font(.system(size: 14, weight: .medium))
                if !job.stepName.isEmpty {
                    Text(verbatim: StageGuide.step(job.stepName)).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if let detail = entry?.detail {
                    Text(verbatim: detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else if !job.lastMessage.isEmpty {
                Text(verbatim: job.lastMessage).font(.system(size: 13)).lineLimit(2)
            }
            if let fraction = job.fraction, job.stageFraction != nil {
                ProgressView(value: fraction)
                    .accessibilityValue(Text(fraction.formatted(.percent.precision(.fractionLength(0)))))
            } else {
                ProgressView().progressViewStyle(.linear)
                    .accessibilityLabel(Text("In progress, the remaining time is not known"))
            }
            HStack(spacing: 16) {
                if let count = job.count { Text(verbatim: Self.describe(count)) }
                if let eta = job.eta, eta > 0 {
                    Text("About \(Duration.seconds(eta).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))) left")
                }
                Spacer()
                Button("Stop", role: .destructive) { job.cancel() }
                    .help(Text("Stops the job safely. Finished steps are kept for the next build."))
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
    }

    /// "1.2 GB of about 4.0 GB", "312 of 1,024 files": a counted total, or an estimate said as one.
    static func describe(_ count: (done: Double, total: Double?, unit: String, estimated: Bool)) -> String {
        func amount(_ value: Double) -> String {
            count.unit == "B" ? Int64(value).formatted(.byteCount(style: .file)) : Int(value).formatted()
        }
        let unit = count.unit == "B" || count.unit.isEmpty ? "" : " \(StageGuide.unit(count.unit))"
        guard let total = count.total, total > 0 else { return amount(count.done) + unit }
        return count.estimated
            ? String(localized: "\(amount(count.done)) of about \(amount(total))\(unit)")
            : String(localized: "\(amount(count.done)) of \(amount(total))\(unit)")
    }
}

private struct QueuePanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Waiting").font(.system(size: 15, weight: .semibold))
                Spacer()
                if model.queuePaused {
                    Text("Paused after a stop").foregroundStyle(.secondary).font(.system(size: 12))
                    Button("Continue") { model.continueQueue() }
                }
            }
            ForEach(model.buildQueue) { item in
                HStack {
                    Text(verbatim: item.gameName)
                    Text(verbatim: String(localized: item.target.queueTitle)).foregroundStyle(.secondary)
                    Spacer()
                    Button { model.removeFromQueue(item) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Remove \(item.gameName) from the queue"))
                }
                .font(.system(size: 13))
            }
        }
    }
}

/// The log of every job, newest at the bottom, with the home folder written as ~ so a copy can be shared.
private struct DiagnosticLog: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lines = model.activity.suffix(400)
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(lines) { line in
                        Text(verbatim: Redaction.redact(line.text))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(line.kind == .error ? Color.orange : line.kind == .command ? Color.secondary : Color.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(height: 220)
            HStack {
                Button("Copy Log") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.activity.map { Redaction.redact($0.text) }.joined(separator: "\n"), forType: .string)
                }
                Button("Clear") { model.clearActivity() }
                Spacer()
            }
            .font(.system(size: 12))
        }
    }
}

/// What the app hides in text it shows or copies for sharing: the home folder (a person's account name) and lines that look
/// like keys. The tools' own bug report does the same (scripts/bug_report.py); this is for the log on screen.
enum Redaction {
    static func redact(_ text: String, home: String = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)) -> String {
        var out = text
        let trimmedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
        if !trimmedHome.isEmpty, trimmedHome != "/" { out = out.replacingOccurrences(of: trimmedHome, with: "~") }
        // A device's identifier and a signing team identify the person: the command lines in the log name them after these options
        out = out.replacingOccurrences(of: #"(--device|--team|--api-key-id|--api-issuer|--icloud-container)( +)('[^']*'|\S+)"#, with: "$1$2…", options: .regularExpression)
        // A line that carries a key (prod.keys format "name = 32+ hex digits") is never shown
        if out.range(of: #"(?i)\b[a-z0-9_]+\s*=\s*[0-9a-f]{32,}\b"#, options: .regularExpression) != nil {
            return String(localized: "[a line that looks like a key is hidden]")
        }
        return out
    }
}
