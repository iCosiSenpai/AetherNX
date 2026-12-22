import AppKit
import SwiftUI

/// Why something failed, in plain words: what happened, the cause and how sure it is, what to do in order with a button where AetherNX can
/// do it, and under Details what the tool wrote. The same card in Activity, on a game's Details and after a run that ended badly.
struct DiagnosisCard: View {
    let diagnosis: Diagnosis
    var game: Game?
    /// Starts the job again, for the card of a job.
    var retry: (@MainActor () -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette
    @State private var showsDetails = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(verbatim: diagnosis.what).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(palette.warning)
            }
            if let cause = diagnosis.cause { causeLine(cause) }
            if !diagnosis.remedies.isEmpty { remedies }
            if !diagnosis.others.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Also worth a look").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.secondary)
                    ForEach(diagnosis.others) { other in
                        Text(verbatim: other.cause).font(.system(size: 12)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if diagnosis.said != nil || !diagnosis.lines.isEmpty { details }
            // A job can always be started again, also when that is not what helps first
            if let retry, !diagnosis.remedies.contains(where: { $0.action == .retry }) {
                Button("Try Again") { retry() }.disabled(!model.canStartJob).buttonStyle(StudioControlButtonStyle())
            }
        }
        .foregroundStyle(palette.ink)
        .onAppear { showsDetails = diagnosis.certainty == .unknown }   // with no cause to give, what was written is all there is
    }

    private func causeLine(_ cause: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            switch diagnosis.certainty {
            case .certain: Text("The cause").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.secondary)
            case .likely: Text("Most likely").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.secondary)
            case .unknown: EmptyView()
            }
            Text(verbatim: cause).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var remedies: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What to do").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.secondary)
            ForEach(Array(diagnosis.remedies.enumerated()), id: \.element.id) { index, remedy in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "\(index + 1).").font(.system(size: 13)).monospacedDigit().foregroundStyle(palette.secondary).accessibilityHidden(true)
                    Text(verbatim: remedy.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    if let button = RemedyButton.make(remedy, game: game, retry: retry, model: model, presentation: presentation) {
                        Button(action: button.run) { Text(button.title) }
                            .buttonStyle(StudioControlButtonStyle())
                            .controlSize(.small)
                            .disabled(!button.isEnabled)
                            .fixedSize()
                    }
                }
            }
        }
    }

    private var details: some View {
        DisclosureGroup(isExpanded: $showsDetails) {
            VStack(alignment: .leading, spacing: 8) {
                if let said = diagnosis.said { Text(verbatim: Redaction.redact(said)).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                if !diagnosis.lines.isEmpty {
                    Text(verbatim: diagnosis.lines.map { Redaction.redact($0) }.joined(separator: "\n"))
                        .font(.system(size: 11, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.window.opacity(0.6), in: RoundedRectangle(cornerRadius: min(palette.radius, 8), style: .continuous))
                }
                HStack(spacing: 8) {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(diagnosis.text(game: game, appVersion: UpdateCenter.currentVersion), forType: .string)
                        copied = true
                    } label: { if copied { Text("Copied") } else { Text("Copy") } }
                    .help(Text("Copies this explanation and these lines. Your name, your folders and your keys are never in them."))
                    if let guide = GameCompatibility.link(diagnosis.guide) {
                        Button("Open the Guide") { NSWorkspace.shared.open(guide) }
                    }
                }
                .buttonStyle(StudioControlButtonStyle())
                .controlSize(.small)
            }
            .padding(.top, 6)
        } label: {
            Text("Lines from the log").font(.system(size: 12, weight: .medium)).foregroundStyle(palette.secondary)
        }
    }
}

/// The button of a remedy: its words, whether it can act now, and what it does; nil when AetherNX cannot do it here.
@MainActor
struct RemedyButton {
    let title: LocalizedStringKey
    var isEnabled = true
    let run: @MainActor () -> Void

    static func make(_ remedy: Diagnosis.Remedy, game: Game?, retry: (@MainActor () -> Void)?, model: AppModel, presentation: StudioPresentation) -> RemedyButton? {
        /// Work of the model's own (a panel, a job) starts with the sheet out of its way.
        func outside(_ title: LocalizedStringKey, enabled: Bool = true, _ run: @escaping @MainActor () -> Void) -> RemedyButton {
            RemedyButton(title: title, isEnabled: enabled) { presentation.close(); run() }
        }
        func settings(_ title: LocalizedStringKey, _ pane: PreferencesPane) -> RemedyButton { RemedyButton(title: title) { presentation.openSettings(pane) } }
        func section(_ title: LocalizedStringKey, _ section: DetailsSection) -> RemedyButton? {
            game.map { game in RemedyButton(title: title) { presentation.open(.detailsSection(game.id, section)) } }
        }
        switch remedy.action {
        case .keys: return outside("Choose prod.keys…") { model.chooseKeysFile() }
        case .addFiles:
            guard let game, game.requiresKeys else { return nil }   // packages: a dump's parts are its own folders
            return outside("Add Update or DLC…") { model.selectedGameID = game.id; model.importPackagesIntoSelectedGame() }
        case .library:
            guard let game else { return nil }
            return outside("Sort the Files…") { model.addGameLocations([URL(filePath: game.folder)], selectsGames: false) }
        case .unpack:
            guard let game, game.kind == .archives else { return nil }
            return RemedyButton(title: "Unpack", isEnabled: model.canStartJob) { presentation.startJob(for: game) { model.unpack(game) } }
        case .showFiles: return game.map { game in RemedyButton(title: "Show in Finder") { Finder.reveal(game.kind == .archives ? game.id : game.folder) } }
        case .diskSpace: return settings("Disk Space…", .space)
        case .buildsFolder: return outside("Choose Builds Folder…") { model.chooseBuildsFolder() }
        case .privacy: return system("x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
        case .softwareUpdate: return system("x-apple.systempreferences:com.apple.Software-Update-Settings.extension")
        case .requirements: return settings("Requirements…", .requirements)
        case .xcode:
            guard let xcode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") else { return settings("Requirements…", .requirements) }
            return RemedyButton(title: "Open Xcode") { NSWorkspace.shared.openApplication(at: xcode, configuration: NSWorkspace.OpenConfiguration()) }
        case .appleAgreement:
            return RemedyButton(title: "Open Apple's Site") { if let url = URL(string: "https://developer.apple.com/account") { NSWorkspace.shared.open(url) } }
        case .retry: return retry.map { retry in RemedyButton(title: "Try Again", isEnabled: model.canStartJob, run: retry) }
        case .prepare:
            guard let game, game.isBuildable else { return nil }
            let target = model.jobFor(game)?.target ?? .mac   // what failed, else the Mac app that ran
            return RemedyButton(title: "Prepare…", isEnabled: model.canQueueBuild) { presentation.prepare(game, target: target) }
        case .buildOptions: return settings("Building Settings…", .building)
        case .chooseEngine: return section("Choose Engine…", .engine)
        case .engines: return settings("Engines…", .engines)
        case .rollbackEngine:
            guard let id = remedy.engine, model.engines.record(id)?.installed?.previous != nil else { return nil }
            return RemedyButton(title: "Roll Back", isEnabled: model.canStartJob) { model.startEngineRollBack(id) }
        case .devices: return settings("iPhone & iPad…", .devices)
        case .play:
            guard let game, presentation.engine(for: game, at: .mac).app != nil else { return nil }
            return outside("Play") { model.play(game, app: presentation.engine(for: game, at: .mac).app) }
        case .playOptions: return section("Play Options…", .playOptions)
        case .mods: return section("Mods and Cheats…", .extras)
        case .saves: return section("Saves…", .saves)
        case .report:
            guard let game, game.isBuildable, game.isExtracted else { return nil }
            return RemedyButton(title: "Make Bug Report…", isEnabled: model.canStartJob) { presentation.startJob(for: game) { model.makeBugReport(game) } }
        case nil: return nil
        }
    }

    private static func system(_ url: String) -> RemedyButton? {
        URL(string: url).map { url in RemedyButton(title: "Open System Settings") { NSWorkspace.shared.open(url) } }
    }
}

/// After a game that closed because of an error, once: what happened and the likely cause, at the bottom of the window with the update's
/// notice (UpdateNotice). It never blocks the window, and goes when it is dismissed, looked at, or the game starts again.
struct RunNotice: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(MotionGate.self) private var gate
    /// The notices lie outside the theme's palette (StudioRootView): the theme on screen gives this one its colours.
    @AppStorage(StudioTheme.key) private var storedTheme: String?

    var body: some View {
        let shown = content
        ZStack {
            if let (game, diagnosis) = shown {
                RunNoticeBanner(game: game, diagnosis: diagnosis) {
                    model.diagnoses.dismissNotice()
                    presentation.open(.detailsSection(game.id, .compatibility))
                } dismiss: { model.diagnoses.dismissNotice() }
                .transition(gate.level == .full ? .move(edge: .bottom).combined(with: .opacity) : .opacity)
            }
        }
        .padding(.top, shown == nil ? -Self.spacing : 0)   // with nothing to say it takes no room among the notices
        .animation(gate.animation(.easeOut(duration: 0.25), reduced: .easeInOut(duration: 0.15)), value: shown?.0.id)
        .studioPalette(StudioPalette.of(StudioTheme.effective(storedTheme)))
    }

    /// Between two notices (UpdateNotice).
    static let spacing: CGFloat = 12

    /// The window is free, and the game is still in the library and closed.
    private var content: (Game, Diagnosis)? {
        guard let id = model.diagnoses.notice, let diagnosis = model.diagnoses.runs[id], let game = model.games.first(where: { $0.id == id }), !model.playLog.isRunning(game),
              model.setup == nil, presentation.sheet == nil, model.gatherRequest == nil, model.companion.request == nil, model.confirmation == nil,
              model.errorMessage == nil else { return nil }
        return (game, diagnosis)
    }
}

private struct RunNoticeBanner: View {
    let game: Game
    let diagnosis: Diagnosis
    let open: () -> Void
    let dismiss: () -> Void
    @Environment(\.studioPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: max(palette.radius, 4), style: .continuous) }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(palette.warning).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(game.name) · \(diagnosis.what)").font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                if let cause = diagnosis.cause { Text(verbatim: cause).font(.system(size: 12)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: 480, alignment: .leading)
            HStack(spacing: 8) {
                Button("What to Do", action: open)
                Button("Dismiss", action: dismiss)
            }
            .buttonStyle(StudioControlButtonStyle())
            .fixedSize()
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .foregroundStyle(palette.ink)
        .background {   // a surface can let the page through: the window's own colour under it keeps the words readable over a banner
            shape.fill(palette.window)
            shape.fill(palette.surface)
        }
        .overlay(shape.strokeBorder(contrast == .increased ? palette.ink.opacity(0.6) : palette.surfaceStroke, lineWidth: 1))
        .compositingGroup()   // one shadow, of the whole notice
        .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
        .accessibilityElement(children: .contain)
        .onAppear { AccessibilityNotification.Announcement("\(game.name). \(diagnosis.what)").post() }
    }
}
