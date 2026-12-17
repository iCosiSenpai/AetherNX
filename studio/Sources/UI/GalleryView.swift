import SwiftUI

/// Gallery: the whole collection under an editorial title, in a grid that fits the window, each game with its state in words.
/// A bar anchored at the bottom carries the selected game's primary action; the grid leaves room for it so the last row is
/// never under it.
struct GalleryView: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let games: [Game]
    let shown: [Game]
    let size: CGSize
    /// VoiceOver's cursor follows the selection the arrow keys or a controller move.
    @AccessibilityFocusState private var voiceOverFocus: Game.ID?

    var body: some View {
        let margin = StudioStyle.margin(for: size.width)
        let compact = selection.gallery.density == .compact
        let columns = StudioStyle.galleryColumns(for: size.width, compact: compact)
        let selected = shown.first { $0.id == selection.selectedID }
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Collection")
                            .font(.system(size: compact ? 52 : 64, design: .serif).italic())
                            .tracking(-3)
                            .foregroundStyle(StudioStyle.galleryText)
                            .padding(.top, 6)
                            .padding(.bottom, 18)
                            .accessibilityAddTraits(.isHeader)
                        GalleryFilterBar(total: games.count, shown: shown.count)
                            .padding(.bottom, 22)
                        if shown.isEmpty {
                            NoResults()
                        } else {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: StudioStyle.gallerySpacing, alignment: .top), count: columns),
                                      alignment: .leading, spacing: compact ? 22 : 30) {
                                let homonyms = LibraryQuery.homonyms(games)
                                ForEach(shown) { game in
                                    GalleryTile(game: game, isSelected: game.id == selection.selectedID, compact: compact, folderNote: homonyms[game.id])
                                        .accessibilityFocused($voiceOverFocus, equals: game.id)
                                        .id(game.id)
                                }
                            }
                        }
                        LibraryFooter()
                            .padding(.top, 28)
                    }
                    .padding(.horizontal, margin)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.automatic)
                .onChange(of: selection.selectedID) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { proxy.scrollTo(id) }
                    if voiceOverFocus != nil, voiceOverFocus != id { voiceOverFocus = id }
                }
                .onAppear { if let id = selection.selectedID { proxy.scrollTo(id) } }   // the least scroll that shows it: the title stays when it can
            }
            if let selected {
                SelectionDock(game: selected, margin: margin)
            }
        }
        .foregroundStyle(StudioStyle.galleryText)
    }
}

/// Filters, order and density, with the count of what shows. Every control says what it changes.
private struct GalleryFilterBar: View {
    @Environment(StudioSelection.self) private var selection
    let total: Int
    let shown: Int

    var body: some View {
        // One row when the window is wide enough, else the filters above and the order below: nothing is cut to "…"
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                filters
                Spacer(minLength: 12)
                order
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) { filters }
                HStack(spacing: 10) { order; Spacer(minLength: 0) }
            }
        }
        .controlSize(.regular)
    }

    @ViewBuilder private var filters: some View {
        @Bindable var selection = selection
        if !selection.query.isEmpty {   // a search carried over from ⌘K (Show All in Gallery): visible, and one click clears it
            Button { selection.query = "" } label: {
                Label { Text("“\(selection.query)”") } icon: { Image(systemName: "xmark.circle.fill") }
            }
            .buttonStyle(.bordered)
            .fixedSize()
            .help(Text("Clears the search"))
            .accessibilityLabel(Text("Search: \(selection.query). Clear"))
        }
        Picker(selection: $selection.gallery.generation) {
            Text("All Systems").tag(GalleryOptions.Generation.all)
            Text(verbatim: "Switch 1").tag(GalleryOptions.Generation.switch1)
            Text(verbatim: "Switch 2").tag(GalleryOptions.Generation.switch2)
        } label: { Text("System") }
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(Text("System"))
        Picker(selection: $selection.gallery.status) {
            Text("Any State").tag(GalleryOptions.Status.all)
            Text("Ready").tag(GalleryOptions.Status.ready)
            Text("To Prepare").tag(GalleryOptions.Status.needsBuild)
            Text("In Progress").tag(GalleryOptions.Status.inProgress)
            Text("Needs Attention").tag(GalleryOptions.Status.attention)
        } label: { Text("State") }
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(Text("State"))
        Toggle(isOn: $selection.gallery.compatibleOnly) { Text("Runs on \(selection.destination.name)") }
            .toggleStyle(.button)
            .fixedSize()
            .help(Text("Shows only the games this destination can run"))
        Toggle(isOn: $selection.gallery.favoritesOnly) { Label("Favorites", systemImage: "star") }
            .toggleStyle(.button)
            .fixedSize()
    }

    @ViewBuilder private var order: some View {
        @Bindable var selection = selection
        Text(shown == total ? "\(total) games" : "\(shown) of \(total) games")
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .fixedSize()
        Picker(selection: $selection.gallery.sort) {
            Text("Title").tag(GalleryOptions.Sort.title)
            Text("Recently Played").tag(GalleryOptions.Sort.recentlyPlayed)
            Text("Size").tag(GalleryOptions.Sort.size)
        } label: { Text("Sort by") }
        .fixedSize()
        Picker(selection: $selection.gallery.density) {
            Image(systemName: "square.grid.2x2").accessibilityLabel(Text("Comfortable")).tag(GalleryOptions.Density.comfortable)
            Image(systemName: "square.grid.3x3").accessibilityLabel(Text("Compact")).tag(GalleryOptions.Density.compact)
        } label: { Text("Density") }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help(Text("Tile size"))
    }
}

private struct GalleryTile: View {
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    let game: Game
    let isSelected: Bool
    let compact: Bool
    /// The folder's name, for a game that shares its name with another.
    var folderNote: String?
    @State private var hovering = false

    var body: some View {
        let status = folderNote.map { "\($0) · \(presentation.status(for: game))" } ?? presentation.status(for: game)
        let favorite = selection.isFavorite(game.id)
        VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .aspectRatio(StudioStyle.galleryAspect, contentMode: .fit)
                    .overlay { GameArtwork(game: game, kind: .wide) }
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if favorite {
                            Image(systemName: "star.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(StudioStyle.galleryAccent)
                                .padding(7)
                                .background(.black.opacity(0.55), in: Circle())
                                .padding(8)
                                .accessibilityHidden(true)
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(StudioStyle.galleryAccent, lineWidth: 3)
                            .padding(-6)
                            .opacity(isSelected ? 1 : 0)
                    }
                    .padding(.bottom, 12)
                Text(verbatim: game.name)
                    .font(.system(size: compact ? 17 : 21, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: status)
                    .font(.system(size: 13))
                    .foregroundStyle(StudioStyle.galleryText.opacity(0.7))
                    .lineLimit(1)
                    .padding(.top, 4)
            }
            .contentShape(Rectangle())
            .opacity(hovering && !isSelected ? 0.92 : 1)
        .onTapGesture(count: 2) { presentation.perform(presentation.action(for: game), for: game) }
        .simultaneousGesture(TapGesture().onEnded { selection.selectedID = game.id })
        .onHover { hovering = $0 }
        .help(game.name)
        .contextMenu {
            Button(presentation.action(for: game).title) { presentation.perform(presentation.action(for: game), for: game) }
                .disabled(!presentation.action(for: game).isActionable)
            Button("Details") { presentation.open(.details(game.id)) }
            Divider()
            Button(favorite ? "Remove from Favorites" : "Add to Favorites") { selection.toggleFavorite(game.id) }
            Button("Show in Finder") { Finder.reveal(game.kind == .archives ? game.id : game.folder) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: favorite ? "\(game.name), \(status), \(String(localized: "favorite"))" : "\(game.name), \(status)"))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityHint(Text("Selects this game; double-click runs its primary action"))
        .accessibilityAction { selection.selectedID = game.id }
        .accessibilityAction(named: presentation.action(for: game).title) { presentation.perform(presentation.action(for: game), for: game) }
        .accessibilityAction(named: Text("Details")) { presentation.open(.details(game.id)) }
        .accessibilityAction(named: favorite ? Text("Remove from Favorites") : Text("Add to Favorites")) { selection.toggleFavorite(game.id) }
    }
}

/// The selected game's bar, anchored at the bottom of the window: its name, its primary action and Details.
private struct SelectionDock: View {
    @Environment(StudioPresentation.self) private var presentation
    let game: Game
    let margin: CGFloat

    var body: some View {
        let action = presentation.action(for: game)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: game.name)
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.8)
                    .lineLimit(1)
                Text(verbatim: presentation.status(for: game))
                    .font(.system(size: 12))
                    .foregroundStyle(StudioStyle.galleryText.opacity(0.65))
                    .lineLimit(1)
            }
            Spacer(minLength: 16)
            PrimaryActionButton(game: game, action: action, fill: StudioStyle.galleryAccent)
            Button { presentation.open(.details(game.id)) } label: { Text("Details") }
                .buttonStyle(SecondaryPillStyle())
                .keyboardShortcut("i", modifiers: .command)
        }
        .padding(.horizontal, margin)
        .padding(.vertical, 14)
        .background(StudioStyle.dock)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Selected game"))
    }
}

/// Under the grid: the free space of the library's disk, and the folders the scan could not read as games, each with Show in Finder.
private struct LibraryFooter: View {
    @Environment(AppModel.self) private var model
    @State private var free: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let free, let first = model.libraryFolders.first {
                Text("\(free.fileSize) free on \(Storage.volumeName(of: first))")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if !model.scanErrors.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(model.scanErrors, id: \.self) { error in
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: URL(filePath: error.folder).lastPathComponent).font(.system(size: 13, weight: .medium))
                                    Text(verbatim: Redaction.redact(error.message)).font(.system(size: 11)).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer()
                                Button("Show in Finder") { Finder.reveal(error.folder) }
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text("\(model.scanErrors.count) folders not recognised as games").font(.system(size: 13))
                }
            }
        }
        .task(id: model.libraryFolders.first) {
            guard let first = model.libraryFolders.first else { free = nil; return }
            free = await Task.detached(priority: .utility) { Storage.space(at: first)?.free }.value
        }
    }
}

private struct NoResults: View {
    @Environment(StudioSelection.self) private var selection

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("No games match")
                .font(.system(size: 22, weight: .semibold))
            Text(selection.query.isEmpty ? "Change the filters to see more of your collection." : "Nothing in your library matches “\(selection.query)” with these filters.")
                .foregroundStyle(.secondary)
            Button("Show All Games") {
                selection.gallery.resetFilters()
                selection.query = ""
            }
            .buttonStyle(SecondaryPillStyle())
        }
        .padding(.vertical, 60)
    }
}
