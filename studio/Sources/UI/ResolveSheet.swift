import SwiftUI

/// Why a game's button cannot go ahead, and the one action that fixes it, or the destination that can run it.
struct ResolveSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    let game: Game
    let blocker: ActionBlocker

    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: game.name).font(.callout).foregroundStyle(palette.secondary)
            Text(verbatim: blocker.status).font(palette.titleFont).foregroundStyle(palette.ink).accessibilityAddTraits(.isHeader)
            Text(verbatim: blocker.explanation).foregroundStyle(palette.ink).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Close") { presentation.close() }.keyboardShortcut(.cancelAction)
                fix
            }
            .buttonStyle(StudioControlButtonStyle())
        }
        .padding(24)
        .frame(width: 460)
        .background(palette.window)
    }

    @ViewBuilder private var fix: some View {
        switch blocker {
        case .engineMissing:
            Button("Choose Engine Folder…") { presentation.close(); model.chooseEngineFolder() }
            Button("Download Engine") { presentation.close(); model.downloadEngine() }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(model.isJobBusy)
        case .keysMissing:
            Button("Choose prod.keys…") { presentation.close(); model.chooseKeysFile() }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
        case .archive:
            Button("Unpack") { presentation.close(); presentation.startJob(for: game) { model.unpack(game) } }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canStartJob)
        case .diskOffline:
            Button("Read Library Again") { presentation.close(); model.rescan() }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
        case .switch2MobileUnsupported:
            Button("Use Mac") { selection.destination = .mac; presentation.close() }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
        case .noEngine:
            Button("Engines…") { presentation.openSettings(.engines) }
                .buttonStyle(StudioProminentButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
    }
}
