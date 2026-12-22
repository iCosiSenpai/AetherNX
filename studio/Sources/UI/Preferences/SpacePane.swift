import AppKit
import SwiftUI

/// Settings › Disk Space: what the library takes on this Mac, by kind, as a bar and a list sorted by size. The list offers, for what can be
/// made again only, a move to the Trash that says what it frees and what it costs to get back. Games' packages and saves are shown and
/// never offered (Details › Storage and Removal is where they go). The report is read off the main thread and kept for a few minutes;
/// nothing is measured at launch or on a timer.
struct PreferencesSpacePane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette

    var body: some View {
        Form {
            Section {
                if let report = model.space.report {
                    bar(report)
                    legend(report)
                } else {
                    ProgressView("Measuring…").frame(maxWidth: .infinity, alignment: .leading)
                }
            } header: {
                Text("What takes space")
            } footer: {
                Text("Measured for the whole library: the games' packages and saves, their builds and extracted files, the engines, downloads, artwork and logs.")
            }

            if let report = model.space.report {
                let offered = report.items.filter { $0.reason != nil }
                Section {
                    if offered.isEmpty {
                        Text("Nothing here can be made again: there is nothing to remove.").foregroundStyle(.secondary)
                    } else {
                        ForEach(offered) { item in row(item) }
                    }
                } header: {
                    Text("Can be made again")
                } footer: {
                    Text("\(report.offered.fileSize) could be freed. Each move goes to the Trash, so it can be put back until the Trash is emptied.")
                }

                let kept = report.items.filter { $0.reason == nil }
                if !kept.isEmpty {
                    Section {
                        ForEach(kept) { item in row(item) }
                    } header: {
                        Text("Kept")
                    } footer: {
                        Text("Game files, saves and built apps are AetherNX's to keep: they leave only from Details, under its own rules.")
                    }
                }
            }
        }
        .task { refresh(force: false) }
        .toolbar {
            Button { refresh(force: true) } label: { Label("Measure Again", systemImage: "arrow.clockwise") }
                .help("Measure Again")
                .disabled(model.space.isComputing)
        }
    }

    private func refresh(force: Bool) {
        let running = Set(model.games.filter { model.playLog.isRunning($0) || model.jobFor($0)?.isRunning == true }.map(\.id))
        model.space.refresh(games: model.games, running: running, engines: Self.enginesFolder, downloads: FileManager.default.homeDirectoryForCurrentUser,
                            artwork: ArtworkStore.defaultDirectory, downloading: model.isUpdatingEngine, force: force)
    }

    /// The engines' folder, as the engine tool keeps it (AETHERNX_ENGINES names another one, for tests and scratch installs).
    static var enginesFolder: URL {
        if let alt = ProcessInfo.processInfo.environment["AETHERNX_ENGINES"], !alt.isEmpty { return URL(filePath: (alt as NSString).expandingTildeInPath) }
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/AetherNX/engines")
    }

    // MARK: The bar and its legend

    private func bar(_ report: SpaceReport) -> some View {
        let total = max(1, report.total)
        return GeometryReader { geometry in
            HStack(spacing: 1) {
                ForEach(Array(report.shares.enumerated()), id: \.element.id) { index, share in
                    if share.size > 0 {
                        Rectangle()
                            .fill(Self.color(share.category))
                            .frame(width: geometry.size.width * CGFloat(Double(share.size) / Double(total)))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    private func legend(_ report: SpaceReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(report.total.fileSize) in all").font(.headline).monospacedDigit()
            ForEach(Array(report.shares.enumerated()), id: \.element.id) { index, share in
                HStack(spacing: 8) {
                    Circle().fill(Self.color(share.category)).frame(width: 9, height: 9).accessibilityHidden(true)
                    Text(Self.title(share.category))
                    Spacer()
                    Text(verbatim: share.size.fileSize).monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// One colour per category, the same in the bar and the legend, and distinct from each other on every theme's ground (a categorical
    /// palette, not shades of one hue). The legend's figures say which is which, so colour is never the only key.
    static func color(_ category: SpaceCategory) -> Color {
        switch category {
        case .packages: Color(red: 0.23, green: 0.51, blue: 0.96)   // blue
        case .saves: Color(red: 0.06, green: 0.65, blue: 0.47)      // green
        case .builds: Color(red: 0.85, green: 0.47, blue: 0.02)     // orange
        case .extracted: Color(red: 0.86, green: 0.15, blue: 0.15)  // red
        case .engines: Color(red: 0.55, green: 0.36, blue: 0.96)    // violet
        case .downloads: Color(red: 0.02, green: 0.71, blue: 0.83)  // cyan
        case .artwork: Color(red: 0.93, green: 0.28, blue: 0.60)    // pink
        case .logs: Color(red: 0.42, green: 0.45, blue: 0.50)       // gray
        }
    }

    static func title(_ category: SpaceCategory) -> LocalizedStringKey {
        switch category {
        case .packages: "Game packages"
        case .saves: "Saves"
        case .builds: "Builds and built apps"
        case .extracted: "Extracted game files"
        case .engines: "Engines"
        case .downloads: "Downloads"
        case .artwork: "Artwork"
        case .logs: "Logs"
        }
    }

    // MARK: The items

    private func row(_ item: SpaceItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.title).font(.system(size: 13, weight: .medium))
                if item.category != .artwork {   // the artwork row is named for its kind: it says that once
                    Text(Self.title(item.category)).font(.caption).foregroundStyle(.secondary)
                }
                if let reason = item.reason {
                    Text(verbatim: Self.cost(reason)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Text(verbatim: item.size.fileSize).monospacedDigit().foregroundStyle(.secondary)
            if let reason = item.reason {
                Button("Move to Trash…") { offer(item, reason) }
                    .disabled(model.space.isComputing || isRunning(item) || Library.isReadOnly)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func isRunning(_ item: SpaceItem) -> Bool {
        guard let id = item.gameID, let game = model.games.first(where: { $0.id == id }) else { return false }
        return model.playLog.isRunning(game) || model.jobFor(game)?.isRunning == true
    }

    /// What the item's removal costs to get back, said beside it and in its question.
    static func cost(_ reason: SpaceItem.Reason) -> String {
        switch reason {
        case .unfinishedBuild: String(localized: "The next build of this game starts from scratch.")
        case .leftovers: String(localized: "Nothing: these are parts that never finished.")
        case .obsoleteOutputs: String(localized: "Nothing: the build no longer uses them.")
        case .extracted: String(localized: "The next build extracts the files again from the game's packages, which takes a while.")
        case .oldEngine: String(localized: "Going back to this version means downloading it again.")
        case .interruptedEngine: String(localized: "Nothing: an install that did not end never became an engine.")
        case .logs: String(localized: "The bug report of this game has no log of its last run.")
        case .interruptedDownload: String(localized: "Nothing: the download starts again from the beginning.")
        case .artwork: String(localized: "The pictures are fetched again from their sources, when this Mac is online.")
        }
    }

    /// Asks, then moves the item's paths to the Trash. Refused again at the answer, when the game runs by then.
    private func offer(_ item: SpaceItem, _ reason: SpaceItem.Reason) {
        let paths = item.paths
        let freed = String(localized: "Frees \(item.size.fileSize). \(Self.cost(reason))")
        model.confirmation = Confirmation(title: String(localized: "Move “\(item.title)” to the Trash?"),
                                          message: freed,
                                          actionTitle: String(localized: "Move to Trash")) {
            guard !isRunning(item) else {
                model.errorMessage = String(localized: "While the game is open or its build runs, nothing of it can be removed.")
                return
            }
            NSWorkspace.shared.recycle(paths.map { URL(filePath: $0) }) { _, error in
                Task { @MainActor in
                    if let error { model.errorMessage = error.localizedDescription }
                    refresh(force: true)
                }
            }
        }
    }
}
