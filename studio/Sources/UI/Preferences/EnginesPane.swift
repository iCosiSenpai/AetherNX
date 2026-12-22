import SwiftUI
import UniformTypeIdentifiers

/// Settings › Engines: every engine of `aethernx engines --json` with its state on this Mac. The built-in engine; the engines AetherNX
/// downloads from their official repositories, each with Install (or Update to the catalogued version), Check, Remove and its folder, through
/// the job system so Activity and the row show the real progress; then the projects that were studied or found here and are not driven, and
/// those left out, each with why. A blocklisted repository is never listed. Each row says what the engine makes, its license, how far its
/// claims were checked and by whom, and what it would send and how that is switched off.
struct PreferencesEnginesPane: View {
    @Environment(AppModel.self) private var model
    @AppStorage(EngineAutoUpdate.settingKey) private var autoUpdate = true   // read here for the footer; the switch is AutoEngineUpdateSwitch

    var body: some View {
        let records = model.engines.records
        let downloadable = records.filter { !$0.isBuiltIn && $0.isDownloadable }
        Form {
            Section {
                PreferenceNote(.info, "For each game version, AetherNX recommends the engine with the best recorded verification of it, and the built-in engine on a tie. When you prepare a game whose engine this Mac does not have, AetherNX downloads it from its official repository, checks it and installs it first. A game's Details › Engine says why, and lets you choose another.")
                if !model.canStartJob, model.engine != nil {
                    PreferenceNote(.working, "A job is running: installs, checks and removals wait until it ends.")
                }
            }
            Section {
                AutoEngineUpdateSwitch()
                HStack {
                    Button("Check Now") { Task { await model.engineUpdates.check(engine: model.engine, refresh: true) } }
                        .disabled(model.engineUpdates.isChecking || model.engine == nil)
                    Spacer()
                    if let date = model.engineUpdates.checkedAt {
                        Text("Checked \(date.formatted(.relative(presentation: .named)))").font(.callout).foregroundStyle(.secondary)
                    }
                }
                if let line = model.engineUpdates.lastUpdate { PreferenceNote(.ok, verbatim: line) }
                if let error = model.engineUpdates.error { PreferenceNote(.warning, verbatim: error) }
            } header: {
                Text("Updates")
            } footer: {
                if autoUpdate {
                    Text("AetherNX checks once a day, when no job runs, no build is queued and no game plays. It installs a newer engine by itself only when its publisher's signature is pinned in AetherNX and the game version it needs is the one the verified record covers. Anything else waits for your click.")
                } else {
                    Text("AetherNX looks for newer engines only when you choose Check Now, and never installs one by itself.")
                }
            }
            Section {
                ForEach(records.filter(\.isBuiltIn)) { EngineCatalogRow(record: $0) }
            } header: {
                Text("Built in")
            }
            if !downloadable.isEmpty {
                Section {
                    ForEach(downloadable) { EngineCatalogRow(record: $0) }
                } header: {
                    Text("Engines AetherNX downloads")
                } footer: {
                    Text("Each comes from its official repository on GitHub and is checked before it is installed: its publisher's signature where there is one, else the checksums pinned in AetherNX, else its pinned commit. Its reports are switched off before it runs. Nothing is sent about you or your games.")
                }
            }
            Section {
                ForEach(records.filter { !$0.isBuiltIn && !$0.isDownloadable && $0.verdict != "c" }) { EngineCatalogRow(record: $0) }
            } header: {
                Text("Found or studied, not driven by AetherNX")
            } footer: {
                Text("AetherNX only checks whether these are on this Mac: it reads nothing in them and runs nothing of them.")
            }
            Section {
                ForEach(records.filter { $0.verdict == "c" }) { EngineCatalogRow(record: $0) }
            } header: {
                Text("Left out")
            } footer: {
                if model.engines.blocklisted > 0 {
                    Text("Each with the reason it was left out. AetherNX also never suggests, links or downloads the \(model.engines.blocklisted) repositories on its blocklist.")
                } else {
                    Text("Each with the reason it was left out.")
                }
            }
            if let nxkit = model.engines.record("nxkit"), !nxkit.isUsable {
                Section {
                    HStack {
                        Text("An nxkit release you downloaded yourself, with its SHA256SUMS and SHA256SUMS.sig, installs with the same checks.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 12)
                        Button("Install from a Download…") { chooseRelease() }
                            .disabled(!model.canStartJob)
                    }
                }
            }
            if let error = model.engines.error {
                Section { PreferenceNote(.warning, verbatim: Redaction.redact(error)) }
            }
        }
        .task {
            model.engines.load(engine: model.engine)
            // Each row says whether it is up to date: the engines command's own answer of the day, asked again only by Check Now
            if autoUpdate, model.engineUpdates.rows.isEmpty { await model.engineUpdates.check(engine: model.engine, refresh: false) }
        }
    }

    private func chooseRelease() {
        let panel = StudioPanel.open(message: String(localized: "Choose the nxkit release you downloaded: its folder or ZIP."),
                                     detail: String(localized: "With its SHA256SUMS and SHA256SUMS.sig. AetherNX checks the signature before anything is copied."))
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.folder, .zip]
        StudioPanel.present(panel) { [model] urls in if let url = urls.first { model.installNxkit(from: url) } }
    }
}

/// One engine: its name and state, what it makes, its license and evidence; its actions; the progress of a job running for it; the last check;
/// and, under Details, its reports and how they are switched off, what it needs, where it comes from and its folder.
private struct EngineCatalogRow: View {
    let record: EngineRecord
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette

    var body: some View {
        let job = model.engineJob(record.id)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                // The words as one element; the buttons and Details stay controls of their own (G29: a combined row swallowed them)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: record.name).font(.system(size: 14, weight: .semibold))
                        EngineStateBadge(text: EngineWords.statusTitle(record), ok: record.isUsable)
                    }
                    Text(verbatim: summary).font(.callout).foregroundStyle(palette.ink).fixedSize(horizontal: false, vertical: true)
                    if let evidence = record.evidence {
                        Text(verbatim: EngineWords.evidence(evidence)).font(.caption).foregroundStyle(palette.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                if job == nil { actions }
            }
            if (record.gamesCount ?? 0) > 1 { EngineGamesButton(record: record) }
            if let job { progress(job) }
            if let failure = model.engineFailure(record.id) { PreferenceNote(.warning, verbatim: failure) }
            if let verification = model.engines.verifications[record.id] { verificationNote(verification) }
            if let update = model.engineUpdates.row(record.id) { updateNote(update) }
            // Why it cannot be used, or was left out, in the command's words
            if ["unsupported here", "wrong revision", "deferred", "excluded"].contains(record.status), let reason = record.reasonText {
                Text(verbatim: reason).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let verdict = EngineWords.verdictNote(record) {
                Text(verbatim: verdict).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            details
        }
    }

    /// "engine for many games · Mac, iPhone and iPad · license MIT"
    private var summary: String {
        [EngineWords.role(record), EngineWords.platforms(record), record.license.map { String(localized: "license \($0)") }].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var actions: some View {
        if record.isDownloadable {
            HStack(spacing: 8) {
                if !record.isInstalled {
                    if let size = record.download?.size {
                        Text(verbatim: EngineWords.size(size)).font(.caption).foregroundStyle(palette.secondary).monospacedDigit()
                    }
                    Button("Install") { model.installEngine(record.id) }
                        .help(Text("Downloads it from its official repository, checks it and installs it"))
                } else {
                    if let update = model.engineUpdates.row(record.id), update.state == .available, let target = update.target {
                        Button("Update to \(EngineRecord.shortVersion(target))") { model.startEngineUpdate(record.id) }
                    } else if record.offersCatalogued(model.engineUpdates.row(record.id)), let version = record.download?.version {
                        Button("Update to \(EngineRecord.shortVersion(version))") { model.installEngine(record.id) }
                    }
                    if model.engineUpdates.row(record.id)?.previous != nil {
                        Button("Roll Back") { model.startEngineRollBack(record.id) }
                    }
                    Button("Check") { model.verifyEngine(record.id) }
                        .help(Text("Checks its installed files again against what was checked at its install"))
                    Button("Remove…", role: .destructive) { model.confirmUninstallEngine(record.id) }
                }
            }
            .controlSize(.small)
            .disabled(!model.canStartJob)
        }
    }

    private func progress(_ job: Job) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let fraction = job.fraction, job.stageFraction != nil {
                ProgressView(value: fraction)
                    .accessibilityValue(Text(fraction.formatted(.percent.precision(.fractionLength(0)))))
            } else {
                ProgressView().progressViewStyle(.linear).accessibilityLabel(Text("In progress, the remaining time is not known"))
            }
            HStack(spacing: 10) {
                Text(verbatim: job.stageCount > 0 ? StageGuide.title(for: job.stage) : job.title)
                if let count = job.count, count.unit == "B", let total = count.total {
                    Text("\(Int64(count.done).formatted(.byteCount(style: .file))) of \(Int64(total).formatted(.byteCount(style: .file)))").monospacedDigit()
                }
                Spacer()
                Button("Stop", role: .destructive) { job.cancel() }.controlSize(.small)
            }
            .font(.caption)
            .foregroundStyle(palette.secondary)
        }
    }

    @ViewBuilder
    private func verificationNote(_ verification: EngineVerification) -> some View {
        if let failed = verification.failed {
            PreferenceNote(.problem, text: Text("The check failed at \(failed.key): \(failed.detail ?? "")"))
        } else if verification.ok {
            PreferenceNote(.ok, text: Text("Every file matched its check, \(verification.date.formatted(date: .omitted, time: .shortened))."))
        }
    }

    /// Up to date, an update there (and why it waits for a click), or a newer version upstream that AetherNX has not verified, with why.
    @ViewBuilder
    private func updateNote(_ row: EngineUpdateRow) -> some View {
        switch row.state {
        case .upToDate:
            PreferenceNote(.ok, "Up to date")
        case .available:
            VStack(alignment: .leading, spacing: 2) {
                PreferenceNote(.info, "Update available")
                if let hold = row.holdText { Text(verbatim: hold).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        case .notVerified:
            VStack(alignment: .leading, spacing: 2) {
                PreferenceNote(.info, "Newer version not verified by AetherNX yet")
                if let reason = row.reasonText { Text(verbatim: reason).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        case .other:
            if let reason = row.reasonText { Text(verbatim: reason).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    /// What the engines command says about it, in its own words (English), with its links: copyable, under Details.
    @ViewBuilder
    private var details: some View {
        let lines = detailLines
        if !lines.isEmpty || record.installed?.folder != nil || !(record.found ?? []).isEmpty {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(line.label).font(.caption.weight(.semibold))
                            Text(verbatim: line.text).font(.caption).foregroundStyle(palette.secondary).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    ForEach(record.found ?? [], id: \.self) { path in
                        HStack {
                            PreferencePath(path).font(.caption)
                            Spacer()
                            Button("Show in Finder") { Finder.reveal(path) }.controlSize(.small)
                        }
                    }
                    if record.isInstalled, let folder = record.installed?.folder {
                        HStack {
                            Text("Folder").font(.caption.weight(.semibold))
                            PreferencePath(folder).font(.caption).foregroundStyle(palette.secondary)
                            Spacer()
                            Button("Show in Finder") { Finder.reveal(folder) }.controlSize(.small)
                        }
                    }
                }
                .padding(.top, 4)
            } label: {
                Text("Details").font(.caption)
            }
        }
    }

    private struct Line {
        let label: LocalizedStringKey
        let text: String
    }

    private var detailLines: [Line] {
        var lines: [Line] = []
        if let reason = record.reasonText, !reason.isEmpty { lines.append(Line(label: "Status", text: reason)) }
        if let telemetry = record.telemetry ?? record.download?.telemetry?.note { lines.append(Line(label: "Reports and how they are switched off", text: telemetry)) }
        if let env = record.download?.telemetry?.env, !env.isEmpty {
            lines.append(Line(label: "Set for every run", text: env.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "  ")))
        }
        if let files = record.download?.telemetry?.files, !files.isEmpty { lines.append(Line(label: "Files written before it runs", text: files.joined(separator: "\n"))) }
        if let requirements = record.requirements, !requirements.isEmpty { lines.append(Line(label: "What it needs", text: requirements.joined(separator: "\n"))) }
        if let note = record.licenseNote { lines.append(Line(label: "License", text: note)) }
        if let download = record.download {
            var from = EngineWords.repository(download)
            if let version = download.version { from += " @ " + EngineRecord.shortVersion(version) }
            if let verify = download.verify { from += " (\(verify))" }
            lines.append(Line(label: "Downloaded from, and checked by", text: from))
        } else if let url = record.source?.url {
            lines.append(Line(label: "Source", text: [url, record.source?.tag, record.source?.revision.map(EngineRecord.shortVersion)].compactMap { $0 }.joined(separator: " · ")))
        }
        if let versions = record.installed?.versions, !versions.isEmpty {
            lines.append(Line(label: "Installed versions", text: versions.map(EngineRecord.shortVersion).joined(separator: ", ")))
        }
        if let evidence = record.evidence, let note = evidence.note { lines.append(Line(label: "Evidence", text: note)) }
        return lines
    }
}

extension EngineWords {
    /// An engine's state on this Mac, at the start of a badge.
    static func statusTitle(_ record: EngineRecord) -> String {
        switch record.status {
        case "built-in": return String(localized: "Built in")
        case "installed":
            if let version = record.installedVersion { return String(localized: "Installed, \(EngineRecord.shortVersion(version))") }
            return String(localized: "Installed")
        case "not installed": return String(localized: "Not installed")
        case "deferred": return String(localized: "Deferred")
        case "detected": return String(localized: "Found on this Mac")
        case "not detected": return String(localized: "Not on this Mac")
        case "excluded": return String(localized: "Excluded")
        case "unsupported here": return String(localized: "Cannot run on this Mac")
        case "wrong revision": return String(localized: "Wrong revision")
        default: return record.status
        }
    }

    /// What its verdict means for the player, where it is not a plain engine for any game.
    static func verdictNote(_ record: EngineRecord) -> String? {
        switch record.verdict {
        case "a-gated": String(localized: "Offered only for the games and builds it was made for, on the devices it asks for.")
        case "a-deferred" where record.isDownloadable: String(localized: "Not recommended yet: it waits on its maturity or a decision. It can still be installed on request.")
        default: nil
        }
    }

    /// "Checked so far: gameplay, its project's own claim".
    static func evidence(_ evidence: EngineRecord.Evidence) -> String {
        switch evidence.by {
        case "this repository": String(localized: "Checked so far: \(level(evidence.level)), by AetherNX")
        case "source project": String(localized: "Checked so far: \(level(evidence.level)), its project's own claim")
        default: String(localized: "Checked so far: \(level(evidence.level))")
        }
    }
}
