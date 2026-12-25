import SwiftUI

/// Two saves of one game that differ: the one the game reads now (in its own folder) and the one in another place. Nothing is preselected
/// and nothing is picked by date: each save shows where it is, when it was last changed, the device its header names and its size. A choice
/// copies and checks the chosen save into the game's folder, then the save it replaces and the other place's save go to Backups
/// (`CloudFolders.choose`). A failure leaves the saves where they were and says why. A controller moves along the saves with left and
/// right, A keeps the highlighted one and B closes.
struct SaveChoiceSheet: View {
    @Environment(\.studioPalette) private var palette
    @Environment(StudioPresentation.self) private var presentation
    @Environment(AppModel.self) private var model
    let game: Game
    let titleID: String
    /// The game's folder in its cloud folder (`<game name>`), the folder that holds the title's folder and Backups
    let gameFolder: URL
    /// Folders whose save is read and stays where it is (the one before the layout (CloudFolders.legacyDrive))
    var extra: [URL] = []
    var onChanged: () -> Void = {}
    @State private var places: [CloudFolders.SavePlace] = []
    @State private var loaded = false
    @State private var highlight: Int?
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: Text("Two saves of this game"), subtitle: Text(verbatim: game.name)) {
                Button("Cancel") { presentation.saveChoice = nil }
                    .keyboardShortcut(.cancelAction)
            }
            VStack(alignment: .leading, spacing: 16) {
                Text("The game reads the save in its folder now. Keep the one you want: the other goes to Backups, and nothing is deleted.")
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if loaded, places.count > 1 {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(Array(places.enumerated()), id: \.offset) { index, place in card(place, index: index) }
                    }
                } else if loaded {
                    Text("The saves no longer differ, so there is nothing to choose.").foregroundStyle(palette.secondary)
                }
                if let failure {
                    Text(verbatim: failure).foregroundStyle(palette.problem).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            Spacer(minLength: 0)
        }
        .frame(width: 640, height: 420)
        .background(palette.window)
        .task { await reload() }
        .onAppear { presentation.saveChoiceInput = handle }
        .onDisappear { presentation.saveChoiceInput = nil }
    }

    private func card(_ place: CloudFolders.SavePlace, index: Int) -> some View {
        let focused = highlight == index
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: index == 0 ? String(localized: "Read by the game now") : String(localized: "In another place"))
                .font(palette.headingFont)
                .foregroundStyle(palette.ink)
            Text(verbatim: CloudSaves.displayName(place.url.deletingLastPathComponent().path))
                .font(.caption)
                .foregroundStyle(palette.secondary)
                .lineLimit(2)
            if let modified = place.modified {
                Text("Last changed \(modified.formatted(date: .abbreviated, time: .shortened))")
            }
            Text(verbatim: place.device.map { String(localized: "Device: \($0)") } ?? String(localized: "The save names no device"))
            Text("Size: \(ByteCountFormatter.string(fromByteCount: place.size, countStyle: .file))")
            Spacer(minLength: 8)
            Button("Keep This Save") { choose(index) }
                .buttonStyle(StudioProminentButtonStyle())
                .disabled(busy)
                .accessibilityHint(Text(verbatim: index == 0 ? String(localized: "Read by the game now") : String(localized: "In another place")))
        }
        .font(.callout)
        .foregroundStyle(palette.ink)
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 210, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: palette.radius, style: .continuous)
            .stroke(focused ? palette.focus : palette.surfaceStroke, lineWidth: focused ? 2 : 1))
    }

    /// A controller over the chooser (the window routes its events here while it is shown)
    private func handle(_ event: Gamepad.Event) {
        switch event {
        case .left, .right:
            let count = places.count
            guard count > 1 else { return }
            if let current = highlight {
                highlight = (current + (event == .right ? 1 : count - 1)) % count
            } else {
                highlight = event == .right ? 0 : count - 1
            }
        case .primary:
            if let highlight { choose(highlight) }
        case .back:
            presentation.saveChoice = nil
        default:
            break
        }
    }

    private func reload() async {
        let folder = gameFolder, id = titleID, extra = extra
        places = await Task.detached(priority: .utility) { CloudFolders.conflictPlaces(game: folder, titleID: id, extra: extra) }.value
        loaded = true
    }

    private func choose(_ index: Int) {
        guard !busy, places.indices.contains(index) else { return }
        guard !model.playLog.isRunning(game) else {   // the game started while the sheet was open: its save must not change under it
            failure = String(localized: "Quit \(game.name), then choose the save to keep.")
            return
        }
        busy = true
        failure = nil
        let chosen = places[index].url, folder = gameFolder, id = titleID, extra = extra
        Task {
            let problem: String? = await Task.detached(priority: .utility) {
                do {
                    try CloudFolders.choose(chosen, game: folder, titleID: id, extra: extra)
                    return nil
                } catch let error as CloudFolders.SaveChoiceError {
                    return saveChoiceMessage(error)
                } catch {
                    return saveChoiceMessage(.copy)
                }
            }.value
            busy = false
            if let problem {
                failure = problem
                highlight = nil
                await reload()
            } else {
                onChanged()
                presentation.saveChoice = nil
            }
        }
    }
}

/// What a failed choice says: why, and where the saves are
func saveChoiceMessage(_ error: CloudFolders.SaveChoiceError) -> String {
    switch error {
    case .gone: String(localized: "The saves no longer differ, so there is nothing to choose.")
    case .copy: String(localized: "Nothing was changed: the chosen save could not be copied and checked.")
    case .replace: String(localized: "Both saves are where they were: the chosen save could not be put in its place.")
    case .move: String(localized: "The chosen save is in place, but an old copy could not be moved out of its place: it stays there.")
    }
}
