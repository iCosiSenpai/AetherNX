import SwiftUI

/// The games of the library folder, in the look on screen. Each look is a page of its own kind (Library/): banners to swipe over a grid of covers (Apple
/// Premium), the game's picture filling the screen with a row of covers at its foot (Next-Gen Console), a showroom for one game over its collection
/// (Luxury Gaming), and a magazine of spreads with an index (Neo Japanese). They share the game that is current, which stays when the look changes.
struct LibraryView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(MacLink.self) private var link
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @State private var picking = false
    /// The game the look shows as the current one; nil before any is looked at (`featured` chooses then).
    @State private var current: GameFolder.ID?

    var body: some View {
        content
            .navigationTitle(store.title)
            .navigationBarTitleDisplayMode(palette.theme == .applePremium ? .large : .inline)
            .sensoryFeedback(.selection, trigger: current) { old, new in old != nil && new != nil }
            .refreshable { await store.reload() }
            .toolbar {
                if !navigator.split {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { navigator.openMac() } label: { Label("Mac", systemImage: link.isConnected ? "macbook.and.iphone" : "macbook") }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { navigator.openSettings() } label: { Label("Settings", systemImage: "gearshape") }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { Task { await store.reload() } } label: { Label("Read Again", systemImage: "arrow.clockwise") }
                        Divider()
                        Button { picking = true } label: { Label("Choose Another Folder…", systemImage: "folder") }
                        if !store.isDemo {
                            Button { store.useDemo() } label: { Label("Look at the Demo Library", systemImage: "sparkles") }
                        }
                        Button(role: .destructive) { store.forget() } label: { Label("Forget This Library", systemImage: "xmark.circle") }
                    } label: {
                        Label("Library", systemImage: "ellipsis.circle")
                    }
                }
            }
            .overlay {
                if store.isLoading && !store.hasLoaded { ProgressView() }
            }
            .onChange(of: store.games.count) {
                // `-game <folder name>` opens that game's page (screenshots, and checking a page in the Simulator)
                let args = ProcessInfo.processInfo.arguments
                if navigator.path.isEmpty, let i = args.firstIndex(of: "-game"), i + 1 < args.count, store.game(args[i + 1]) != nil {
                    navigator.path = [GameRoute(id: args[i + 1])]
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { store.choose(url) }
            }
    }

    @ViewBuilder
    private var content: some View {
        if !store.hasLoaded {
            palette.window.ignoresSafeArea()   // the folder is being read (the overlay turns): no page of a library of no games
        } else if store.games.isEmpty {
            ScrollView { empty.padding(.top, 80) }
                .background(palette.window.ignoresSafeArea())
        } else {
            let shown = Binding<GameFolder.ID?>(get: { featured?.id }, set: { new in
                guard let new, new != featured?.id else { return }
                current = new
                AmbientGate.shared.touched()
            })
            Group {
                switch palette.theme {
                case .applePremium: AppleLibrary(games: store.games, latest: latestFirst, current: shown, open: open)
                case .nextGenConsole: ConsoleLibrary(games: latestFirst, current: shown, open: open)
                case .luxuryGaming: LuxuryLibrary(games: store.games, current: shown, open: open)
                case .neoJapanese: NeoLibrary(games: store.games, current: shown, open: open)
                }
            }
            .onScrollPhaseChange { _, phase in if phase == .interacting { AmbientGate.shared.touched() } }
        }
    }

    /// The current game: the one last looked at, else the one saved last, else the first of the library.
    private var featured: GameFolder? {
        store.games.first { $0.id == current } ?? latestFirst.first
    }

    /// The games saved last first, the others after them in the library's own order: a console's row of recents.
    private var latestFirst: [GameFolder] {
        let saved = store.games.filter { $0.save?.header != nil }.sorted { ($0.save?.header?.saved ?? .distantPast) > ($1.save?.header?.saved ?? .distantPast) }
        return saved + store.games.filter { $0.save?.header == nil }
    }

    /// Opens a game's page from a cover, a row or the hero, which becomes the current one.
    private func open(_ id: GameFolder.ID, from source: GameRoute.Source) {
        current = id
        navigator.path.append(GameRoute(id: id, source: source))
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No Games Here Yet", systemImage: "gamecontroller")
        } description: {
            Text("A game appears once AetherNX on the Mac has made its folder here: choose iCloud Drive › AetherNX in its Settings › Saves, Mods & Cheats › Cloud Saves, then build or install the game.")
        } actions: {
            Button("Choose Another Folder…") { picking = true }
                .buttonStyle(ThemedButtonStyle(role: .primary))
        }
    }
}
