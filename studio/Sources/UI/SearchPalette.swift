import SwiftUI

/// ⌘K: find a game by name or title ID. The arrows move through the results, Return selects one (the theme on screen follows),
/// ⌘Return shows every match in the library.
struct SearchPalette: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.studioPalette) private var palette
    @FocusState private var fieldFocused: Bool

    var body: some View {
        @Bindable var presentation = presentation
        let text = presentation.searchText
        let results = matches
        let highlighted = presentation.searchHighlight
        let homonyms = LibraryQuery.homonyms(model.games)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary).accessibilityHidden(true)
                TextField(text: $presentation.searchText, prompt: Text("Title or title ID")) { Text("Search the library") }
                    .textFieldStyle(.plain)
                    .font(.system(size: 18))
                    .focused($fieldFocused)
                    .onSubmit { choose(highlighted ?? results.first?.id) }
                    .onKeyPress(.downArrow) { presentation.moveSearchHighlight(1); return .handled }
                    .onKeyPress(.upArrow) { presentation.moveSearchHighlight(-1); return .handled }
            }
            .padding(16)
            Rectangle().fill(palette.separator).frame(height: 1).accessibilityHidden(true)
            if results.isEmpty {
                Text(emptyText(text))
                    .foregroundStyle(palette.secondary)
                    .padding(16)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(results) { game in
                                Button { choose(game.id) } label: {
                                    HStack(spacing: 12) {
                                        GameArtwork(game: game, kind: .square)
                                            .frame(width: 34, height: 34)
                                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(verbatim: game.name).lineLimit(1)
                                            Text(verbatim: [game.generationName, homonyms[game.id], presentation.status(for: game)].compactMap { $0 }.joined(separator: " · "))
                                                .font(.system(size: 11)).lineLimit(1)
                                                .foregroundStyle(highlighted == game.id ? selectedSecondary : palette.secondary)
                                        }
                                        Spacer()
                                    }
                                    .foregroundStyle(highlighted == game.id ? palette.selectionInk : palette.ink)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(SettingsRowButtonStyle(isCurrent: highlighted == game.id))
                                .help(Text(verbatim: game.name))
                                .id(game.id)
                                .accessibilityAddTraits(highlighted == game.id ? .isSelected : [])
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: highlighted) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
            SheetFooter {
                Text(model.gamepad.isConnected ? "Up and down to move, A to select" : "↑ ↓ to move, ↵ to select")
                    .font(.system(size: 11)).foregroundStyle(palette.secondary)
                Spacer()
                Button("Show All in Library") {
                    selection.query = text
                    selection.gallery.resetFilters()
                    selection.route = .library
                    presentation.close()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(text.isEmpty)
                .fixedSize()   // the hint beside it wraps, the button's name is never cut
                Button("Cancel") { presentation.close() }.keyboardShortcut(.cancelAction)
            }
        }
        .frame(width: 540, height: 460)
        .background(palette.window)
        .onAppear {
            fieldFocused = true
            presentation.searchHighlight = results.first?.id
        }
        .onChange(of: text) { _, _ in presentation.searchHighlight = matches.first?.id }
    }

    /// The second line on the selection's ground: Next-Gen Console's is white, where the theme's own secondary (white) would not show.
    private var selectedSecondary: Color {
        palette.theme == .nextGenConsole ? palette.selectionInk.opacity(0.78) : palette.secondary
    }

    private var matches: [Game] { presentation.searchResults }

    /// Why nothing is listed: a library still being read, one with every game hidden, an empty one, or a search that matches nothing.
    private func emptyText(_ text: String) -> LocalizedStringKey {
        if !text.isEmpty { return "No game matches “\(text)”." }
        if !model.hasScanned || model.isScanning { return "Reading your library…" }
        if !model.games.isEmpty { return "Every game is hidden: Settings › Library shows them again." }
        return "Your library is empty."
    }

    private func choose(_ id: Game.ID?) {
        presentation.chooseSearchResult(id)
    }
}
