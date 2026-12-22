import SwiftUI

/// Details › Play Statistics: this game's days, streaks and totals, as the page of the play statistics draws them.
struct PlayStatisticsDetails: View {
    @Environment(AppModel.self) private var model
    let game: Game

    var body: some View {
        DetailsGroup(title: "Play Statistics") {
            PlayStatsView(log: model.playLog, game: game, style: .page)
        }
    }
}

/// The play statistics of the whole library, as a sheet of the window (Game › Play Statistics…).
struct StatisticsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: Text("Play Statistics")) {
                Button("Done") { presentation.close() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                PlayStatsView(log: model.playLog, style: .page)
                    .padding(24)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 620, idealWidth: 720, maxWidth: 1000, minHeight: 480, idealHeight: 620, maxHeight: 900)
        .background(palette.window)
        .foregroundStyle(palette.ink)
    }
}

/// The captures of every game, as a sheet of the window (Game › Captures…).
struct CapturesSheet: View {
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: Text("Captures")) {
                Button("Done") { presentation.close() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                CapturesView(game: nil)
                    .padding(24)
                    .frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 680, idealWidth: 860, maxWidth: 1100, minHeight: 480, idealHeight: 640, maxHeight: 900)
        .background(palette.window)
        .foregroundStyle(palette.ink)
    }
}
