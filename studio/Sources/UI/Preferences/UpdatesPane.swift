import AppKit
import SwiftUI

/// Updates: where the app and the engine stand against their newest versions (UpdateCenter), Check Now and Update Now, what an
/// engine update means for the games already built, and the check at launch. When a job runs, Update Now waits for it (the app's
/// update quits AetherNX, which would stop the job), and the pane says so.
struct PreferencesUpdatesPane: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Pref.checkUpdatesAtLaunch) private var checkAtLaunch = true
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @State private var showsNotes = false

    private enum Status: Equatable {
        case checking, installing(String), ready, failed(String), unchecked, current
    }

    private var status: Status {
        let updates = model.updates
        if case .installing(let step) = updates.phase { return .installing(step) }
        if model.isUpdatingEngine { return .installing(String(localized: "Updating the engine…")) }
        if updates.isChecking { return .checking }
        if updates.hasUpdates { return .ready }
        if let error = updates.appError ?? updates.toolsError { return .failed(error) }
        return updates.lastChecked == nil ? .unchecked : .current
    }

    var body: some View {
        let updates = model.updates
        let status = status
        Form {
            Section {
                summary(status)
                if case .installing = status {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .accessibilityLabel(Text("Updating…"))
                    if updates.canCancelInstall {
                        Button("Stop the Update") { updates.cancelInstall() }
                            .help("Stops the download or its check: this version of AetherNX stays as it is")
                    }
                }
                waitingNote
                HStack {
                    Button("Check Now") { model.checkForUpdates(userInitiated: true) }
                        .disabled(updates.phase != .idle || model.isUpdatingEngine)
                    if updates.hasUpdates {
                        Button("Update Now") { model.installUpdates() }
                            .buttonStyle(StudioProminentButtonStyle())
                            .disabled(!UpdateCenter.canUpdateNow(isInstalling: updates.isInstalling, isChecking: updates.isChecking,
                                                                 isUpdatingEngine: model.isUpdatingEngine, isJobBusy: model.isJobBusy))
                    }
                    Spacer()
                    if let date = updates.lastChecked {
                        Text("Checked \(date.formatted(.relative(presentation: .named)))")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            appSection
            engineSection

            Section {
                Toggle("Check for updates at launch", isOn: $checkAtLaunch)
            } footer: {
                Text("The check asks GitHub for a newer app and the engine's Git remote for a newer engine. Nothing is installed before you choose Update Now.")
            }
        }
        // A finding this pane shows is seen: the launch notice (studioUpdateNotice) does not bring it up again
        .onChange(of: updates.findings, initial: true) { _, findings in
            if !findings.isEmpty { model.dismissUpdateNotice() }
        }
    }

    // MARK: The status

    @ViewBuilder
    private func summary(_ status: Status) -> some View {
        switch status {
        case .checking:
            PreferenceNote(.working, "Checking for updates…")
        case .installing(let step):
            PreferenceNote(.working, verbatim: step)
        case .ready:
            PreferenceNote(.ok, text: Text("An update is ready"))
            if let detail = readyDetail { Text(verbatim: detail).foregroundStyle(.secondary) }
        case .failed(let message):
            PreferenceNote(.warning, text: Text("The check for updates did not work: \(message)"))
        case .unchecked:
            PreferenceNote(.info, "Check Now looks for a new version of the app and of the engine that builds your games.")
        case .current:
            PreferenceNote(.ok, text: Text("Everything is up to date"))
        }
    }

    private var readyDetail: String? {
        let updates = model.updates
        let engine = updates.engineUpdateReady
        if let release = updates.appRelease {
            return engine ? String(localized: "AetherNX \(release.version) and a newer engine for your games.")
                          : String(localized: "Version \(release.version) is out. You have \(UpdateCenter.currentVersion).")
        }
        return engine ? String(localized: "A newer engine for your games.") : nil
    }

    /// N7, D-U3: with a job running, Update Now waits: the engine's update is a job of its own, and the app's ends by quitting AetherNX,
    /// which would stop the job without asking. Said, not hidden.
    @ViewBuilder
    private var waitingNote: some View {
        let updates = model.updates
        if updates.hasUpdates, model.isJobBusy, !updates.isInstalling, !model.isUpdatingEngine {
            let job = model.job.flatMap { $0.isRunning ? $0.title : nil } ?? String(localized: "A job")
            PreferenceNote(.warning, text: Text("The update waits until “\(job)” has ended: installing it quits AetherNX, which would stop the job. Update Now is available again then."))
        }
    }

    // MARK: The app

    private var appSection: some View {
        let updates = model.updates
        return Section {
            LabeledContent("Installed") {
                Text("Version \(UpdateCenter.currentVersion)")
                    .monospacedDigit()
            }
            if let release = updates.appRelease {
                PreferenceNote(.ok, text: Text("Version \(release.version) is ready"))
                if updates.isRelease == false {
                    PreferenceNote(.info, "This copy of AetherNX was built on this Mac, so it does not replace itself: Update Now opens the release page to download the new version.")
                }
                if let error = updates.appError {
                    PreferenceNote(.warning, verbatim: error)
                }
                let notes = ReleaseNotes.plain(release.notes)
                if !notes.isEmpty {
                    DisclosureGroup(isExpanded: $showsNotes) {
                        Text(verbatim: notes)
                            .font(.callout)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    } label: {
                        Text("What's New in \(release.version)")
                    }
                }
                Link("Release Page", destination: release.page)
            } else if let error = updates.appError {
                PreferenceNote(.warning, text: Text("Not checked: \(error)"))
            } else if updates.lastChecked != nil {
                PreferenceNote(.ok, "Up to date")
            }
            Button("What's New in AetherNX") {
                presentation.open(.whatsNew(WhatsNewPolicy.reopen(current: ReleaseVersion.current ?? WhatsNewCatalog.versions[0], catalogue: WhatsNewCatalog.versions)))
            }
        } header: {
            Text("AetherNX App")
        }
    }

    // MARK: The engine

    private var engineSection: some View {
        let updates = model.updates
        return Section {
            if model.engine == nil {
                PreferenceNote(.warning, "There is no engine folder yet: choose or download it in Library.")
                Button("Show Library") { selection.settingsPane = .library }
            } else {
                LabeledContent("Installed") {
                    Text("Version \(model.engineVersion ?? "?")")
                        .monospacedDigit()
                }
                if let tools = updates.tools {
                    if tools.behind > 0, !tools.canUpdate {
                        if tools.isTracking {
                            PreferenceNote(.warning, text: Text("This folder has changes of its own (branch \(tools.branch)): update it from Terminal with git."))
                        } else {
                            PreferenceNote(.warning, text: Text("This folder follows no remote branch (branch \(tools.branch)), so Update Now cannot bring it up to date: update it from Terminal with git."))
                        }
                    } else if updates.engineUpdateReady {
                        PreferenceNote(.ok, verbatim: tools.newestVersion.map { String(localized: "Version \($0) is ready") } ?? String(localized: "A newer version is ready"))
                    } else {
                        PreferenceNote(.ok, "Up to date")
                    }
                    if tools.behind > 0 { impact(tools) }
                } else if let error = updates.toolsError {
                    PreferenceNote(.warning, text: Text("Not checked: \(error)"))
                }
            }
        } header: {
            Text("Engine")
        } footer: {
            Text("The engine is the AetherNX folder that builds your games. Its updates come from AetherNX's Git repository; changes from nxnative reach it once AetherNX has adopted them.")
        }
    }

    /// What the engine's update changes for the games already built (UpdateCenter.impact).
    @ViewBuilder
    private func impact(_ tools: UpdateCenter.Tools) -> some View {
        if tools.touchesEngine {
            PreferenceNote(.info, "Games you built keep working as they are. Build a game again to give it the engine's improvements.")
        }
        if tools.touchesShaderChain {
            PreferenceNote(.info, "The shader translation changed: each game's shaders are translated again at its next build, which takes longer once.")
        }
        if tools.touchesApp {
            PreferenceNote(.info, "Some of the changes are for the app itself: they arrive with a new release of the app, not with this update.")
        }
        if !tools.touchesEngine, !tools.touchesShaderChain {
            PreferenceNote(.info, "The games you built need no new build for this update.")
        }
    }
}

/// A release's notes (Markdown) as plain text: headings as lines, list items as bullets, rules left out, and the inline marks
/// (emphasis, code, links, pictures) reduced to their words.
enum ReleaseNotes {
    static func plain(_ markdown: String) -> String {
        var lines: [String] = []
        for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            if line.count >= 3, line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) { continue }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") { line = "• " + line.dropFirst(2) }
            if line.hasPrefix("> ") { line = String(line.dropFirst(2)) }
            line = inline(line)
            if line.isEmpty, lines.last?.isEmpty ?? true { continue }   // one blank line at most, none at the start
            lines.append(line)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    private static func inline(_ text: String) -> String {
        var out = text
        // ![alt](url) → alt, [words](url) → words
        out = out.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        // <https://…> → https://…
        out = out.replacingOccurrences(of: #"<(https?://[^>]+)>"#, with: "$1", options: .regularExpression)
        for mark in ["**", "__", "~~", "`"] { out = out.replacingOccurrences(of: mark, with: "") }
        // *emphasis* and _emphasis_ around words
        out = out.replacingOccurrences(of: #"(^|[\s(])[*_]([^*_\s][^*_]*?)[*_](?=$|[\s).,;:!?])"#, with: "$1$2", options: .regularExpression)
        return out
    }
}
