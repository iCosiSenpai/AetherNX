import SwiftUI

/// What a page of games has to show, the same decision in every theme: the library still being read, no games at all, every game
/// hidden, no favorites, nothing played, nothing that matches the search and the filters, or games.
enum LibraryPageState: Equatable {
    case reading, noGames, allHidden, noFavorites, nothingPlayed, noMatches, games

    @MainActor static func of(_ route: StudioRoute, model: AppModel, selection: StudioSelection, presentation: StudioPresentation) -> LibraryPageState {
        if model.games.isEmpty { return !model.hasScanned || model.isScanning ? .reading : .noGames }
        let visible = LibraryQuery.visible(model.games, hidden: selection.hiddenGames)
        if visible.isEmpty { return .allHidden }
        if route == .home || !route.showsGames { return .games }
        if !ThemeLibrary.games(for: route, model: model, selection: selection, presentation: presentation).isEmpty { return .games }
        switch route {
        case .favorites: return visible.contains { selection.isFavorite($0.id) } ? .noMatches : .noFavorites
        case .recents: return .nothingPlayed   // Recents takes no search and no filter
        default: return .noMatches
        }
    }

    /// Home shows the Welcome page (reading, Add Games, the requirements) only when there is no game at all.
    var isWelcome: Bool { self == .reading || self == .noGames }

    /// The empty page says which folders the scan did not take (`LibraryScanProblems`): the footer under it need not say it again.
    var showsScanProblems: Bool { self == .noGames || self == .allHidden }
}

/// A page of games with nothing to show, in the theme's type and accent (`style`): its own title for its place ("No games yet" in
/// Library, "No favorites yet" in Favorites, "Nothing played yet" in Recents), why, and the one or two buttons that change it.
/// Home's Welcome page is `WelcomeView`; this is every other case, Home's "all hidden" included.
struct LibraryEmptyPage: View {
    let state: LibraryPageState
    let route: StudioRoute
    let style: WelcomeStyle
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if state == .reading {
                HStack(spacing: 14) {
                    ProgressView().controlSize(.small)
                    Text("Reading your library…").font(.title3)
                }
            } else {
                // The parts arrive one after another with the theme's entrance (none with less motion)
                Text(title)
                    .font(style.titleFont)
                    .tracking(style.titleTracking)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .entrance(0)
                if let message {
                    Text(message)
                        .font(.title3)
                        .opacity(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 620, alignment: .leading)
                        .entrance(1)
                }
                actions
                    .padding(.top, 6)
                    .entrance(2)
                if state.showsScanProblems { LibraryScanProblems().entrance(3) }
            }
        }
        .foregroundStyle(style.text)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: LocalizedStringKey {
        switch state {
        case .reading, .noGames, .games:
            switch route {
            case .favorites: "No favorites yet"
            case .recents: "Nothing played yet"
            default: "No games yet"
            }
        case .allHidden: "All your games are hidden"
        case .noFavorites: "No favorites yet"
        case .nothingPlayed: "Nothing played yet"
        case .noMatches: selection.query.isEmpty ? "No games match these filters." : "No game matches “\(selection.query)”."
        }
    }

    private var message: LocalizedStringKey? {
        switch state {
        case .noGames:
            model.libraryFolders.isEmpty
                ? "Add the folder that holds your game files, or drop it on this window."
                : "No games were found in your library folders. Add the folder that holds them, or drop it on this window."
        case .allHidden: "A hidden game stays on disk with its builds and saves. Show them all again, or one by one in Settings › Library."
        case .noFavorites: "Add a game with its heart, with ⌘D, or with Y on a controller."
        case .nothingPlayed: "The games you play appear here, the latest first."
        case .noMatches: selection.gallery.isFiltering ? "Clear the filters to see every game again." : nil
        case .reading, .games: nil
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 12) {
            switch state {
            case .noGames:
                Button { model.chooseLibraryFolder(selectsGames: true) } label: { Label("Add Games…", systemImage: "plus") }
                    .buttonStyle(WelcomeButtonStyle(style: style))
                    .disabled(model.engine == nil)
                if !model.libraryFolders.isEmpty {
                    Button("Read Library Again") { model.rescan() }
                        .buttonStyle(StudioControlButtonStyle())
                        .disabled(model.engine == nil || model.isScanning)
                }
            case .allHidden:
                Button("Show All Again") { selection.showAllHidden() }
                    .buttonStyle(WelcomeButtonStyle(style: style))
            case .noFavorites, .nothingPlayed:
                Button("Show Library") { selection.route = .library }
                    .buttonStyle(WelcomeButtonStyle(style: style))
            case .noMatches:
                Button("Clear Filters") { selection.gallery.resetFilters(); selection.query = "" }
                    .buttonStyle(WelcomeButtonStyle(style: style))
            case .reading, .games:
                EmptyView()
            }
        }
    }
}

/// The Welcome page's and the empty pages' one strong button: the theme's accent, its label colour, its corner.
struct WelcomeButtonStyle: ButtonStyle {
    let style: WelcomeStyle

    func makeBody(configuration: Configuration) -> some View {
        WelcomeButtonBody(configuration: configuration, style: style)
    }
}

private struct WelcomeButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let style: WelcomeStyle
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(style.buttonRadius, 23), style: .continuous)
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(style.accentLabel)
            .padding(.horizontal, 22)
            .frame(minHeight: 46)
            .background {
                shape.fill(style.accent)
                shape.fill(Color.black.opacity(configuration.isPressed ? 0.15 : 0)).overlay(shape.fill(Color.white.opacity(hovering ? 0.08 : 0)))
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovering = $0 && isEnabled }
    }
}

/// The folders the scan did not take as games, said in the app's words (how many, which folder), the scan's own words behind Details
/// (with the home folder written as ~), and Show in Finder. A scan that failed as a whole says so first.
struct LibraryScanProblems: View {
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let failure = model.scanFailure {
                problem(title: Text("The library could not be read"), detail: Redaction.redact(failure), folder: nil)
            }
            if let first = model.scanErrors.first {
                problem(title: Text("Folders not recognized as games: \(model.scanErrors.count)"),
                        detail: model.scanErrors.map { "\(Redaction.redact($0.folder)): \(Redaction.redact($0.message))" }.joined(separator: "\n"),
                        folder: first.folder)
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
    }

    private func problem(title: Text, detail: String, folder: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(palette.warning).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                title.font(.body.weight(.semibold))
                DisclosureGroup {
                    Text(verbatim: detail)
                        .font(.callout)
                        .foregroundStyle(palette.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                } label: {
                    Text("Details").font(.callout)
                }
            }
            Spacer(minLength: 8)
            if let folder {
                Button("Show in Finder") { Finder.reveal(folder) }
                    .buttonStyle(StudioControlButtonStyle())
                    .controlSize(.small)
            }
        }
        .padding(14)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).strokeBorder(palette.surfaceStroke, lineWidth: 1))
    }
}
