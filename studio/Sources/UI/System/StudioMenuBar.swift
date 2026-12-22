import AppKit
import SwiftUI

/// The menu of the menu bar item: the version, the running job in words with Stop, an install a phone waits on, the window
/// and Activity, the update there is (or a check), and Quit. It is there for when the window is closed or behind a game:
/// everything in it is also in the window.
struct StudioMenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("AetherNX \(UpdateCenter.currentVersion)")
        if let asked = model.companion.request {
            Divider()
            Button("\(asked.phone.name) Asks to Install \(asked.game.name)…") { showWindow() }
        }
        if let job = model.job, job.isRunning {
            Divider()
            if let name = gameName(of: job) { Text(verbatim: name) }
            Text(verbatim: MenuBarStatus.progress(of: job, separator: " · "))
            Button("Stop") { job.cancel() }
        }
        if !model.buildQueue.isEmpty {
            Text("Waiting in the queue: \(model.buildQueue.count)")
        }
        Divider()
        Button("Open AetherNX") { showWindow() }
        Button("Couch Mode") {
            if FullScreen.mainWindow == nil {
                presentation.entersFullScreenOnAppear = true   // full screen once the window is there (G20)
                showWindow()
            } else {
                showWindow()
                if !FullScreen.isMainWindowFullScreen { FullScreen.toggleMainWindow() }
            }
        }
        Button("Activity") {
            showWindow()
            presentation.open(.activity)
        }
        Divider()
        updateItems
        Divider()
        Button("Quit AetherNX") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    @ViewBuilder
    private var updateItems: some View {
        let updates = model.updates
        if case .installing(let step) = updates.phase {
            Text(verbatim: step)
        } else if model.isUpdatingEngine {
            Text("Updating the engine…")
        } else if updates.hasUpdates {
            if let summary = UpdateFinding.summary(updates) { Text(verbatim: summary) }
            // Not while a job runs: the app's update ends by quitting, which would ask to stop the job after the new
            // version is already in place (D-P5), and the engine's update is a job of its own
            Button("Update Now") {
                model.installUpdates()
                showSettings()
            }
            .disabled(model.holdsUpdates || updates.isChecking)
            if model.holdsUpdates { Text("Available when the running job ends") }
        } else {
            Button(updates.isChecking ? "Checking for Updates…" : "Check for Updates…") {
                model.checkForUpdates(userInitiated: true)
                showSettings()
            }
            .disabled(updates.phase != .idle || model.setup?.mode == .firstRun)   // as the app's menu: nothing is asked before the first run's disclosure (D-6)
        }
    }

    private func gameName(of job: Job) -> String? {
        job.gameID.flatMap { id in model.games.first { $0.id == id }?.name }
    }

    /// The main window, in front: it is opened again if it was closed.
    private func showWindow() {
        NSApp.activate()
        openWindow(id: "main")
    }

    /// Settings at Updates, in the main window, where the check and the install show their progress and their errors.
    private func showSettings() {
        showWindow()
        presentation.openSettings(.updates)
    }
}

/// The menu bar item's picture: the brand mark while idle, a progress symbol while a job runs, a download arrow while an
/// update is known. VoiceOver reads the same state in words: the status item takes its spoken title from the image's own
/// description, and ignores a label's text or an accessibility label, so the symbol is made with its description here.
struct StudioMenuBarLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let status = MenuBarStatus(model)
        let words = status.description
        if let symbol = NSImage(systemSymbolName: status.symbol, accessibilityDescription: words) {
            Image(nsImage: symbol)
                .accessibilityLabel(Text(verbatim: words))
        } else {
            Image(systemName: status.symbol)
                .accessibilityLabel(Text(verbatim: words))
        }
    }
}

/// What the menu bar item says: a running job comes first (it ends soon and has a Stop), then an update.
@MainActor
private struct MenuBarStatus {
    enum State { case idle, job(Job), update }

    let state: State

    init(_ model: AppModel) {
        if let job = model.job, job.isRunning {
            state = .job(job)
        } else if model.updates.hasUpdates {
            state = .update
        } else {
            state = .idle
        }
    }

    var symbol: String {
        switch state {
        case .idle: "square.lefthalf.filled"
        case .job: "progress.indicator"
        case .update: "arrow.down.circle.fill"
        }
    }

    /// What VoiceOver says for the item.
    var description: String {
        switch state {
        case .idle: "AetherNX"
        case .job(let job): String(localized: "AetherNX: \(Self.progress(of: job, separator: ", "))")
        case .update: String(localized: "AetherNX: an update is available")
        }
    }

    /// "Building Mac app · 42%", or the title alone while the job's progress is unknown.
    static func progress(of job: Job, separator: String) -> String {
        guard let fraction = job.fraction else { return job.title }
        return job.title + separator + fraction.formatted(.percent.precision(.fractionLength(0)))
    }
}
