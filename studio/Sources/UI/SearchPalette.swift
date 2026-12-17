import SwiftUI

/// ⌘K: find a game by name or title ID. The arrows move through the results, Return selects one (Cinema and the Gallery
/// follow), ⌘Return shows every match in the Gallery.
struct SearchPalette: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @State private var text = ""
    @State private var highlighted: Game.ID?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        let results = matches
        let homonyms = LibraryQuery.homonyms(model.games)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(text: $text, prompt: Text("Title or title ID")) { Text("Search the library") }
                    .textFieldStyle(.plain)
                    .font(.system(size: 18))
                    .focused($fieldFocused)
                    .onSubmit { choose(highlighted ?? results.first?.id) }
                    .onKeyPress(.downArrow) { moveHighlight(1, in: results); return .handled }
                    .onKeyPress(.upArrow) { moveHighlight(-1, in: results); return .handled }
            }
            .padding(16)
            Divider()
            if results.isEmpty {
                Text(text.isEmpty ? "Your library is empty." : "No game matches “\(text)”.")
                    .foregroundStyle(.secondary)
                    .padding(16)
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
                                                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(highlighted == game.id ? Color.accentColor.opacity(0.35) : .clear))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(game.id)
                                .accessibilityAddTraits(highlighted == game.id ? .isSelected : [])
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: highlighted) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
            Divider()
            HStack {
                Text("↑ ↓ to move, ↵ to select").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Show All in Gallery") {
                    selection.query = text
                    selection.view = .gallery
                    presentation.close()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(text.isEmpty)
                Button("Cancel") { presentation.close() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 440)
        .onAppear { fieldFocused = true; highlighted = results.first?.id }
        .onChange(of: text) { _, _ in highlighted = matches.first?.id }
    }

    private var matches: [Game] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return LibraryQuery.visible(model.games, hidden: selection.hiddenGames).filter { $0.matchesSearch(query) }.sorted(by: StudioSelection.titleOrder)
    }

    private func moveHighlight(_ step: Int, in results: [Game]) {
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == highlighted } ?? -1
        highlighted = results[min(max(index + step, 0), results.count - 1)].id
    }

    private func choose(_ id: Game.ID?) {
        guard let id else { return }
        selection.selectedID = id
        presentation.close()
    }
}
