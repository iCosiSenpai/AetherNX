import SwiftUI

/// Why a game's button cannot go ahead, and the one action that fixes it, or the destination that can run it.
struct ResolveSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    let game: Game
    let blocker: ActionBlocker
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: game.name).font(.system(size: 13)).foregroundStyle(.secondary)
            Text(verbatim: blocker.status).font(.system(size: 22, weight: .bold))
            Text(verbatim: blocker.explanation).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Close") { presentation.close() }.keyboardShortcut(.cancelAction)
                fix
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    @ViewBuilder private var fix: some View {
        switch blocker {
        case .engineMissing:
            Button("Choose Engine Folder…") { presentation.close(); model.chooseEngineFolder() }
            Button("Download Engine") { presentation.close(); model.downloadEngine() }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isJobBusy)
        case .keysMissing:
            Button("Choose prod.keys…") { presentation.close(); model.chooseKeysFile() }
                .keyboardShortcut(.defaultAction)
        case .archive:
            Button("Unpack") { presentation.close(); presentation.startJob(for: game) { model.unpack(game) } }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canStartJob)
        case .diskOffline:
            Button("Read Again") { presentation.close(); model.rescan() }
                .keyboardShortcut(.defaultAction)
        case .switch2MobileUnsupported:
            Button("Use Mac") { selection.destination = .mac; presentation.close() }
                .keyboardShortcut(.defaultAction)
        case .noEngine:
            Button("Engines…") { presentation.close(); PreferencesPane.show(.engines); openSettings() }
                .keyboardShortcut(.defaultAction)
        }
    }
}
