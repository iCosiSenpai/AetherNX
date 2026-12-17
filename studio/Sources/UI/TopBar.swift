import SwiftUI

/// The bar both views share, as the window's own toolbar (so the window keeps its native controls, dragging, full screen,
/// overflow and keyboard access): the brand, Cinema and Gallery, Search (⌘K), the destination and Activity. Its items
/// never move when the selection changes.
struct StudioToolbar: ToolbarContent {
    let model: AppModel
    @Bindable var selection: StudioSelection
    let presentation: StudioPresentation

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            BrandMark()
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarSpacer(.flexible)
        ToolbarItem(placement: .primaryAction) {
            Picker(selection: $selection.view) {
                ForEach(LibraryView.allCases) { view in Text(view.title).tag(view) }
            } label: {
                Text("View")
            }
            .pickerStyle(.segmented)
            .help(Text("Cinema shows one game large with your recent games (⌘1); Gallery shows your whole collection (⌘2)"))
        }
        ToolbarSpacer(.fixed)
        ToolbarItemGroup(placement: .primaryAction) {
            Button { presentation.open(.search) } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            .help(Text("Search the library (⌘K)"))
            .disabled(model.games.isEmpty)
            Picker(selection: $selection.destination) {
                ForEach(Destination.allCases) { destination in
                    Text(destination.title).tag(destination)   // words, not only a symbol: the toolbar shows the chosen one as it is
                }
            } label: {
                Text("Destination")
            }
            .pickerStyle(.menu)
            .accessibilityLabel(Text("Destination"))   // a toolbar menu picker reports its chevron symbol as its title otherwise
            .accessibilityValue(Text(selection.destination.title))
            .help(Text("Where you play: each game's button prepares and plays for this destination"))
            ActivityButton(model: model, presentation: presentation)
        }
    }
}

private struct BrandMark: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 20, height: 20)
            Text(verbatim: "AetherNX")
                .font(.system(size: 17, weight: .bold))
                .tracking(-0.6)
        }
        .accessibilityHidden(true)   // the window and the app already say it
    }
}

/// Activity, with how many jobs run or wait, or a mark when the last one failed. Its label says it in words for VoiceOver.
private struct ActivityButton: View {
    let model: AppModel
    let presentation: StudioPresentation

    var body: some View {
        let count = (model.job?.isRunning == true ? 1 : 0) + model.buildQueue.count
        let failed = model.job?.state == .failed
        Button { presentation.open(.activity) } label: {
            HStack(spacing: 6) {
                Text("Activity")
                if count > 0 {
                    Text(count, format: .number).monospacedDigit()
                } else if failed {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.yellow)
                }
            }
        }
        .help(Text("Jobs running and waiting, with their progress (⌥⌘L)"))
        .accessibilityLabel(Text("Activity"))
        .accessibilityValue(count > 0 ? Text("\(count) running or waiting") : failed ? Text("The last job failed") : Text("Nothing running"))
    }
}

extension LibraryView {
    var title: LocalizedStringKey {
        switch self {
        case .cinema: "Cinema"
        case .gallery: "Gallery"
        }
    }
}
