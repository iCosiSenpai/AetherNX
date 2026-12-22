import SwiftUI

/// Activity: the running job with its real stage and progress, the queue behind it, and the diagnostic log with the home
/// folder hidden. Progress is drawn as a bar only when the tool counts it; otherwise it is indeterminate, and an estimated
/// total says so.
struct ActivitySheet: View {
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: Text("Activity")) {
                Button("Done") { presentation.close() }
                    .keyboardShortcut(.cancelAction)
            }
            ActivityContent(layout: StudioFormLayout(leading: 20, trailing: 20, top: 16, bottom: 20))
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 420, idealHeight: 560)
        .background(palette.window)
    }
}

/// Activity's content, in its sheet or on a theme's Activity page: the same job, queue and log. The job and the queue scroll in their
/// own region; the log, once open, takes the rest of the page and follows its newest line. The two regions are stacked, never nested.
struct ActivityContent: View {
    var layout = StudioFormLayout()
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette
    @State private var showsLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 20) {
                    if let job = model.job {
                        JobPanel(job: job)
                    } else if model.buildQueue.isEmpty {
                        Text("Nothing is running.").foregroundStyle(palette.secondary)
                    }
                    if !model.buildQueue.isEmpty { QueuePanel() }
                }
                .frame(maxWidth: layout.maxWidth, alignment: .leading)
                .padding(EdgeInsets(top: layout.top, leading: layout.leading, bottom: 16, trailing: layout.trailing))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
            .frame(maxHeight: showsLog ? 260 : .infinity)
            .fixedSize(horizontal: false, vertical: !showsLog)
            Button { showsLog.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .rotationEffect(.degrees(showsLog ? 90 : 0))
                        .accessibilityHidden(true)
                    Text("Diagnostic log").font(.headline)
                }
                .foregroundStyle(palette.ink)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsLog ? Text("Shown") : Text("Hidden"))
            .padding(.leading, layout.leading)
            .padding(.vertical, 10)
            if showsLog {
                DiagnosticLog()
                    .frame(maxWidth: layout.maxWidth, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, layout.leading)
                    .padding(.trailing, layout.trailing)
                    .padding(.bottom, layout.bottom > 24 ? 24 : layout.bottom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(palette.ink)
    }
}

/// One job: its title, the stage in the player's words with what it does, the progress, and Stop or Try Again.
private struct JobPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette
    let job: Job

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: job.title).font(.system(size: 17, weight: .semibold))
                if let game = job.gameID.flatMap({ id in model.games.first { $0.id == id } }) {
                    Text(verbatim: "· \(game.name)").foregroundStyle(palette.secondary).lineLimit(1)
                }
                Spacer()
                Text(job.started, style: job.isRunning ? .timer : .time)
                    .monospacedDigit()
                    .foregroundStyle(palette.secondary)
                    .accessibilityLabel(job.isRunning ? Text("Elapsed time") : Text("Started"))
            }
            // The engine a build installs first, where from and how large: said before the download
            if let notice = job.notice {
                Label { Text(verbatim: notice).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: "arrow.down.circle").foregroundStyle(palette.accent)
                }
                .font(.system(size: 12))
                .foregroundStyle(palette.secondary)
            }
            switch job.state {
            case .running:
                running
            case .succeeded:
                Label { Text("Finished") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.ok) }
                ForEach(job.warnings, id: \.self) { warning in
                    Label { Text(verbatim: Redaction.redact(warning)).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(palette.warning)
                    }
                    .font(.system(size: 12))
                }
            case .cancelled:
                Label("Stopped. The next build picks up the finished steps.", systemImage: "stop.circle")
            case .failed:
                if let diagnosis = model.diagnoses.jobs[job.id] {
                    DiagnosisCard(diagnosis: diagnosis, game: job.gameID.flatMap { id in model.games.first { $0.id == id } }, retry: job.retry)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Label { Text(verbatim: Redaction.redact(job.failureMessage ?? String(localized: "The job stopped with an error."))) } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(palette.warning)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        if let retry = job.retry {
                            Button("Try Again") { retry() }.disabled(!model.canStartJob)
                        }
                    }
                }
            }
            if !job.finishedStages.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(job.finishedStages) { stage in
                            HStack {
                                Image(systemName: stage.ok ? "checkmark" : "xmark").foregroundStyle(stage.ok ? palette.ok : palette.problem).accessibilityHidden(true)
                                Text(verbatim: stage.title)
                                Spacer()
                                Text(Duration.seconds(stage.seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)))
                                    .foregroundStyle(palette.secondary).monospacedDigit()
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
        .background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
    }

    @ViewBuilder private var running: some View {
        let entry = StageGuide.entry(for: job.stage)
        VStack(alignment: .leading, spacing: 8) {
            if job.stageCount > 0 {
                Text("Step \(job.stageIndex) of \(job.stageCount): \(entry?.title ?? job.stage.text)")
                    .font(.system(size: 14, weight: .medium))
                if !job.stepName.isEmpty {
                    Text(verbatim: StageGuide.step(job.step)).font(.system(size: 12)).foregroundStyle(palette.secondary)
                }
                if let detail = entry?.detail {
                    Text(verbatim: detail).font(.system(size: 12)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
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
            .foregroundStyle(palette.secondary)
        }
    }

    /// "1.2 GB of about 4.0 GB", "312 of 1,024 files": a counted total, or an estimate said as one. The unit is a word of its own in each sentence, so a
    /// language puts it where it goes.
    static func describe(_ count: (done: Double, total: Double?, unit: String, estimated: Bool)) -> String {
        func amount(_ value: Double) -> String {
            count.unit == "B" ? Int64(value).formatted(.byteCount(style: .file)) : Int(value).formatted()
        }
        let done = amount(count.done)
        let unit = count.unit == "B" || count.unit.isEmpty ? nil : StageGuide.unit(count.unit)
        guard let total = count.total.map(amount), (count.total ?? 0) > 0 else {
            return unit.map { String(localized: "\(done) \($0)", comment: "A count and what it counts, while a build runs: 312 files") } ?? done
        }
        switch (count.estimated, unit) {
        case (true, let unit?): return String(localized: "\(done) of about \(total) \(unit)", comment: "Progress of a build step: 312 of about 1,024 files")
        case (false, let unit?): return String(localized: "\(done) of \(total) \(unit)", comment: "Progress of a build step: 312 of 1,024 files")
        case (true, nil): return String(localized: "\(done) of about \(total)", comment: "Progress of a build step: 1.2 GB of about 4.0 GB")
        case (false, nil): return String(localized: "\(done) of \(total)", comment: "Progress of a build step: 1.2 GB of 4.0 GB")
        }
    }
}

private struct QueuePanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Waiting").font(.system(size: 15, weight: .semibold))
                Spacer()
                if model.queuePaused {
                    Text("Paused after a stop").foregroundStyle(palette.secondary).font(.system(size: 12))
                    Button("Continue") { model.continueQueue() }
                }
            }
            ForEach(model.buildQueue) { item in
                HStack {
                    Text(verbatim: item.gameName)
                    Text(verbatim: String(localized: item.target.queueTitle)).foregroundStyle(palette.secondary)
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

/// The log of every job, newest at the bottom, with the home folder written as ~ so a copy can be shared. It follows the newest line
/// while it is scrolled to the end; scrolled up, it stays where the person is reading.
private struct DiagnosticLog: View {
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var atEnd = true

    var body: some View {
        let lines = model.activity.suffix(400)
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(lines) { line in
                        Text(verbatim: Redaction.redact(line.text))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(line.kind == .error ? palette.warning : line.kind == .command ? palette.secondary : palette.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .scrollTargetLayout()
                .padding(10)
            }
            .scrollPosition($position, anchor: .bottom)
            .defaultScrollAnchor(.bottom)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 24
            } action: { _, isAtEnd in
                atEnd = isAtEnd
            }
            .onChange(of: lines.last?.id) { _, id in
                guard atEnd, let id else { return }
                if reduceMotion { position.scrollTo(id: id, anchor: .bottom) } else { withAnimation(.easeOut(duration: 0.15)) { position.scrollTo(id: id, anchor: .bottom) } }
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: min(palette.radius, 10), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: min(palette.radius, 10), style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
            HStack {
                Button("Copy Log") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.activity.map { Redaction.redact($0.text) }.joined(separator: "\n"), forType: .string)
                }
                Button("Clear") { model.clearActivity() }
                Spacer()
            }
            .buttonStyle(StudioControlButtonStyle())
            .controlSize(.small)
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
