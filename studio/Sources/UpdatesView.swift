import AppKit
import SwiftUI

/// The Updates page: is there something new, and one button that installs it. AetherNX is two things that update apart, the app (this window,
/// from its GitHub releases) and the engine (the AetherNX folder that builds the games, from its Git remote), but the player sees one status and
/// one Update Now: the engine first, then the app, which opens again in its new version. nxnative's work arrives as an engine update once
/// AetherNX has synced with it (docs/upstream.md). The launch notice opens this page when something new turns up.
struct UpdatesPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Pref.checkUpdatesAtLaunch) private var checkAtLaunch = true

    var body: some View {
        let updates = model.updates
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Updates")
                    .pageTitle()
                UpdateStatusCard()
                VStack(spacing: 0) {
                    AppPartRow()
                    Divider().padding(.leading, 62)
                    EnginePartRow()
                }
                .studioCard()
                HStack {
                    Toggle("Check for updates at launch", isOn: $checkAtLaunch)
                    Spacer()
                    if let date = updates.lastChecked {
                        Text("Checked \(date.formatted(.relative(presentation: .named)))")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Updates")
    }
}

/// Where things stand, in one sentence, with the one button that does what comes next.
private struct UpdateStatusCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.studioLook) private var look
    @State private var showsNotes = false
    @State private var checks = 0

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
        let status = status
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 18) {
                symbol(status)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(status))
                        .font(.title2.weight(.semibold))
                        .fontDesign(look.theme.titleDesign)
                    if let detail = detail(status) {
                        Text(detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                action(status)
            }
            if case .installing = status {
                ProgressView()
                    .progressViewStyle(.linear)
                    .accessibilityLabel(Text(title(status)))
            }
            if let message = model.updates.appError, status == .ready {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let release = model.updates.appRelease, status == .ready {
                if !model.updates.isRelease {
                    Text("This copy of AetherNX was built on this Mac, so it does not replace itself: Update Now opens the release page to download the new version.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !release.notes.isEmpty {
                    DisclosureGroup(isExpanded: $showsNotes) {
                        Text(Self.notes(release.notes))
                            .font(.callout)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                    } label: {
                        Text("What is new")
                            .font(.callout.weight(.medium))
                    }
                }
            }
        }
        .padding(20)
        .studioCard(cornerRadius: StudioMetrics.heroRadius)
        .overlay {
            if status == .ready {
                RoundedRectangle(cornerRadius: StudioMetrics.heroRadius, style: .continuous)
                    .strokeBorder(.tint.opacity(0.55), lineWidth: 1.5)
            }
        }
        .animation(look.animation(.easeOut(duration: 0.25)), value: status)
        .onChange(of: model.updates.isChecking) { _, checking in if !checking { checks += 1 } }
    }

    private func symbol(_ status: Status) -> some View {
        let name = switch status {
        case .checking: "arrow.triangle.2.circlepath"
        case .installing: "arrow.down.circle"
        case .ready: "arrow.down.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .unchecked: "questionmark.circle"
        case .current: "checkmark.seal.fill"
        }
        let style: AnyShapeStyle = switch status {
        case .failed: AnyShapeStyle(.orange)
        case .current: AnyShapeStyle(.green)
        case .unchecked: AnyShapeStyle(.secondary)
        default: AnyShapeStyle(.tint)
        }
        return ZStack {
            Circle()
                .fill(style)
                .opacity(look.effects ? 0.16 : 0.1)
                .frame(width: 64, height: 64)
            Image(systemName: name)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(style)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.rotate, options: .repeat(.continuous), isActive: look.motion && status == .checking)
                .symbolEffect(.breathe, options: .repeat(.continuous), isActive: look.motion && status == .ready)
                .symbolEffect(.bounce, options: .nonRepeating, value: look.motion && status == .current ? checks : 0)
        }
        .accessibilityHidden(true)
    }

    private func title(_ status: Status) -> LocalizedStringKey {
        switch status {
        case .checking: "Checking for updates…"
        case .installing: "Updating…"
        case .ready: "An update is ready"
        case .failed: "The check for updates did not work"
        case .unchecked: "Not checked yet."
        case .current: "Everything is up to date"
        }
    }

    private func detail(_ status: Status) -> String? {
        let updates = model.updates
        switch status {
        case .checking: return nil
        case .installing(let step): return step
        case .failed(let message): return message
        case .unchecked: return String(localized: "Check Now looks for a new version of the app and of the engine that builds your games.")
        case .current:
            return String(localized: "AetherNX \(UpdateCenter.currentVersion), with the newest engine.")
        case .ready:
            let engine = updates.engineUpdateReady
            let rebuild = updates.tools?.touchesEngine == true
            if let release = updates.appRelease {
                return engine ? String(localized: "AetherNX \(release.version) and a newer engine for your games.")
                              : String(localized: "Version \(release.version) is out. You have \(UpdateCenter.currentVersion).")
            }
            return rebuild ? String(localized: "A newer engine for your games. The games you built keep working; build one again to give it the improvements.")
                           : String(localized: "A newer engine for your games.")
        }
    }

    @ViewBuilder
    private func action(_ status: Status) -> some View {
        switch status {
        case .ready:
            Button {
                model.installUpdates()
            } label: {
                Text("Update Now")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(model.updates.engineUpdateReady && !model.canStartJob && model.updates.appRelease == nil)
            .help(model.isJobBusy ? Text("Wait for the build to finish") : Text("Installs every update: the engine in a few seconds, then the app, which opens again"))
        case .checking, .installing:
            EmptyView()
        case .failed:
            Button("Try Again") { model.checkForUpdates(userInitiated: true) }
                .controlSize(.large)
        case .unchecked:
            Button("Check Now") { model.checkForUpdates(userInitiated: true) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        case .current:
            Button("Check Again") { model.checkForUpdates(userInitiated: true) }
                .controlSize(.large)
        }
    }

    /// The release's notes as written (Markdown), with its headings as plain lines, its list items as bullets and its rules left out: the inline
    /// syntax read here would show "- " and "---" as they are.
    static func notes(_ markdown: String) -> AttributedString {
        let cleaned = markdown.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line -> String? in
            var l = String(line)
            while l.hasPrefix("#") { l.removeFirst() }
            l = l.trimmingCharacters(in: .whitespaces)
            if l.count >= 3, l.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) { return nil }
            if l.hasPrefix("- ") || l.hasPrefix("* ") { l = "• " + l.dropFirst(2) }
            return l
        }.joined(separator: "\n")
        return (try? AttributedString(markdown: cleaned, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(cleaned)
    }
}

/// A line of the two parts that update: its picture, its name and version, and where it stands.
private struct PartRow<Picture: View, Trailing: View>: View {
    let title: LocalizedStringKey
    let version: String?
    @ViewBuilder let picture: Picture
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            picture
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                if let version {
                    Text(version)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 12)
            trailing
                .font(.callout)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

private struct UpToDate: View {
    var body: some View {
        Label("Up to date", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.secondary)
    }
}

private struct AppPartRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let updates = model.updates
        PartRow(title: "AetherNX app", version: String(localized: "Version \(UpdateCenter.currentVersion)")) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .accessibilityHidden(true)
        } trailing: {
            if let release = updates.appRelease {
                Label("Version \(release.version) is ready", systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(.tint)
            } else if updates.appError != nil {
                Label("Not checked", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
                    .help(updates.appError ?? "")
            } else if updates.lastChecked != nil {
                UpToDate()
            }
        }
    }
}

private struct EnginePartRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let updates = model.updates
        PartRow(title: "AetherNX engine", version: model.engine == nil ? nil : String(localized: "Version \(model.engineVersion ?? "?")")) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(.tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
        } trailing: {
            if model.engine == nil {
                Button("Settings…") { model.showSettings(.general) }
                    .help("Choose or download the engine in Settings → General")
            } else if let tools = updates.tools, tools.behind > 0, !tools.canUpdate {
                Label("Changed in this folder", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(Text("This folder has changes of its own (branch \(tools.branch)): update it from Terminal with git."))
            } else if updates.engineUpdateReady {
                Label(updates.tools?.newestVersion.map { String(localized: "Version \($0) is ready") } ?? String(localized: "A newer version is ready"),
                      systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(.tint)
            } else if updates.toolsError != nil {
                Label("Not checked", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
                    .help(updates.toolsError ?? "")
            } else if updates.tools != nil {
                UpToDate()
            }
        }
    }
}

// MARK: - Menu bar

/// The menu bar item: update state at a glance, the running build, and the main actions.
struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let updates = model.updates
        Text("AetherNX \(UpdateCenter.currentVersion)")
        if let job = model.job, job.isRunning {
            Text(job.fraction.map { "\(job.title): \(Int($0 * 100)) %" } ?? job.title)
        }
        Divider()
        if updates.hasUpdates {
            Button("Update Now") {
                show()
                model.installUpdates()
            }
            .disabled(updates.isInstalling || model.isUpdatingEngine)
        } else if updates.lastChecked != nil {
            Text("Everything is up to date")
        }
        Button(updates.isChecking ? "Checking…" : "Check for Updates") { model.checkForUpdates(userInitiated: true) }
            .disabled(updates.phase != .idle)
        Divider()
        Button("Open AetherNX") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Console Mode") {
            openWindow(id: "console")
            NSApp.activate()
        }
        Divider()
        Button("Quit AetherNX") { NSApp.terminate(nil) }
    }

    private func show() {
        openWindow(id: "main")
        NSApp.activate()
        model.showsUpdates = true
    }
}

/// The menu bar item's picture: a down arrow while something can be installed.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.updates.hasUpdates {
            Image(systemName: "arrow.down.circle.fill")
        } else if model.job?.isRunning == true {
            Image(systemName: "hammer.fill")
        } else {
            Image(systemName: "gamecontroller")
        }
    }
}
