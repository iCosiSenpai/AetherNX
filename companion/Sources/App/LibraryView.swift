import SwiftUI

/// The games of the library folder, in the look on screen: a grouped list (Apple Premium), a hero and a row of covers (Next-Gen Console), a list
/// with a gold bar on the game last opened (Luxury Gaming), and numbered rules (Neo Japanese). A cover or a row opens the game's page.
struct LibraryView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(MacLink.self) private var link
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @State private var picking = false
    /// The game last opened: the look marks it (the hero, the gold bar), and it is the one shown before any is opened.
    @State private var lastOpened: GameFolder.ID?

    var body: some View {
        content
            .navigationTitle(store.title)
            .navigationBarTitleDisplayMode(palette.theme == .applePremium ? .large : .inline)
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
        if store.hasLoaded && store.games.isEmpty {
            ScrollView { empty.padding(.top, 80) }
                .background(palette.window.ignoresSafeArea())
        } else {
            switch palette.theme {
            case .applePremium: AppleLibrary(games: store.games, open: open)
            case .nextGenConsole: ConsoleLibrary(games: store.games, featured: featured, open: open)
            case .luxuryGaming: LuxuryLibrary(games: store.games, lastOpened: lastOpened, open: open)
            case .neoJapanese: NeoLibrary(games: store.games, open: open)
            }
        }
    }

    /// The game the look shows as the current one: the last opened, else the first of the library.
    private var featured: GameFolder? {
        store.games.first { $0.id == lastOpened } ?? store.games.first
    }

    /// Opens a game's page from a cover, a row or the hero, and remembers it as the one last opened.
    private func open(_ id: GameFolder.ID, from source: GameRoute.Source) {
        lastOpened = id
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

/// The line under the title: where the library is and how many of its games are on this device.
private struct LibrarySummary: View {
    @Environment(LibraryStore.self) private var store
    @Environment(GamePlayer.self) private var player

    var body: some View {
        let onDevice = store.games.filter { $0.manifest?.bundleId != nil || player.game($0.titleId) != nil }.count
        VStack(alignment: .leading, spacing: 2) {
            Label(store.isDemo ? String(localized: "Invented games, in this app's own folder") : store.source == .none ? String(localized: "On this device") : String(localized: "iCloud Drive › \(store.title)"),
                  systemImage: store.isDemo ? "sparkles" : store.source == .none ? "iphone" : "icloud")
            Text("\(store.games.count) games · \(onDevice) on iPhone or iPad")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// The Mac's job above the games: tap it for the Mac's page (JobBanner in MacView.swift). Shown by every look above its first game.
private struct JobLine: View {
    @Environment(MacLink.self) private var link
    @Environment(Navigator.self) private var navigator

    var body: some View {
        // a job that ended long ago is not news: it stays on the Mac's page as the last one, not in the library's banner
        if let job = link.job, job.isRunning || Date().timeIntervalSince(job.seen) <= JobFreshness.bannerAfterEnd {
            JobBanner(job: job) { navigator.openMac() }
        }
    }
}

// MARK: - Apple Premium: grouped rows on the grey

private struct AppleLibrary: View {
    let games: [GameFolder]
    let open: (GameFolder.ID, GameRoute.Source) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        List {
            Section {
                JobLine()
                ForEach(games) { game in
                    Button { open(game.id, .cover) } label: {
                        GameRow(game: game)
                            .zoomSource(GameRoute(id: game.id).sourceID)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(palette.surface)
                }
            } header: {
                LibrarySummary()
                    .textCase(nil)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(palette.window)
    }
}

// MARK: - Next-Gen Console: a hero for the current game and a row of covers

private struct ConsoleLibrary: View {
    let games: [GameFolder]
    let featured: GameFolder?
    let open: (GameFolder.ID, GameRoute.Source) -> Void
    @Environment(LibraryStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                JobLine()
                if let featured {
                    ConsoleHero(game: featured, open: open)
                        .animation(motion.animation(.select), value: featured.id)
                }
                VStack(alignment: .leading, spacing: 12) {
                    ThemedHeading("Library")
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(games) { game in
                                Button { open(game.id, .cover) } label: {
                                    ConsoleCover(game: game, focused: game.id == featured?.id)
                                        .zoomSource(GameRoute(id: game.id).sourceID)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 2)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 20)
        }
        .safeAreaInset(edge: .bottom) { ConsoleFooter(title: store.title) }
        .background(palette.window)
    }
}

/// The current game in large: its picture under the ground, its name, its state, Play and Details.
private struct ConsoleHero: View {
    let game: GameFolder
    let open: (GameFolder.ID, GameRoute.Source) -> Void
    @Environment(LibraryStore.self) private var store
    @Environment(GamePlayer.self) private var player
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @State private var notAnswering = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            GameIcon(game: game, cornerScale: 0, initialsAt: .topLeading, initialsScale: 0.14)
                .frame(maxWidth: .infinity)
                .aspectRatio(1.35, contentMode: .fit)
                .overlay(LinearGradient(stops: [.init(color: palette.window.opacity(0), location: 0.3), .init(color: palette.window.opacity(0.94), location: 1)], startPoint: .top, endPoint: .bottom))
                .clipShape(.rect(cornerRadius: palette.radius, style: .continuous))
            VStack(alignment: .leading, spacing: 10) {
                Text(player.game(game.titleId) != nil ? "Plays here" : game.manifest?.bundleId != nil ? "Installed on iPhone or iPad" : "Not on iPhone or iPad yet")
                    .font(.caption.weight(.bold))
                    .textCase(.uppercase)
                    .tracking(1.6)
                    .foregroundStyle(palette.headingInk)
                Text(verbatim: game.name)
                    .font(palette.titleFont)
                    .foregroundStyle(palette.ink)
                    .lineLimit(3)
                if let version = game.manifest?.version {
                    Text("Version \(version)")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { actions }
                    VStack(alignment: .leading, spacing: 10) { actions }
                }
                .padding(.top, 4)
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zoomSource(GameRoute(id: game.id, source: .feature).sourceID)
        .accessibilityElement(children: .contain)
        .alert("This game's app does not answer yet", isPresented: $notAnswering) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Open it from the Home Screen. Game apps built by a later AetherNX open from here: they learn the link aethernx-\(game.titleId?.lowercased() ?? "…")://.")
        }
    }

    @ViewBuilder
    private var actions: some View {
        Button { play() } label: { Label("Play", systemImage: "play.fill") }
            .buttonStyle(ThemedButtonStyle(role: .primary))
            .disabled(game.titleId == nil)
            .frame(minWidth: 140)
        Button { open(game.id, .feature) } label: { Text("Details") }
            .buttonStyle(ThemedButtonStyle())
            .frame(minWidth: 120)
    }

    private func play() {
        if let here = player.game(game.titleId) {
            store.message = player.start(here, settings: false, cloud: store.cloudFolder(of: game))
            return
        }
        guard let id = game.titleId, let url = URL(string: "aethernx-\(id.lowercased())://play") else { return }
        openURL(url) { accepted in
            if !accepted { notAnswering = true }
        }
    }
}

/// A cover of the row: the picture, its name under it, and a ring where the current game is.
private struct ConsoleCover: View {
    let game: GameFolder
    let focused: Bool
    @Environment(\.palette) private var palette
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 124

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GameIcon(game: game)
                .frame(width: size, height: size)
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: palette.radius, style: .continuous).strokeBorder(palette.focus, lineWidth: focused ? 3 : 0))
            Text(game.name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(focused ? palette.ink : palette.secondary)
                .lineLimit(2)
                .frame(width: size + 8, alignment: .leading)
                .multilineTextAlignment(.leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(focused ? .isSelected : [])
        .accessibilityHint(Text("Opens the game's page"))
    }
}

/// The footer status bar: the Mac's state and the count, as a console shows its own.
private struct ConsoleFooter: View {
    let title: String
    @Environment(MacLink.self) private var link
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            Label(link.isConnected ? String(localized: "Connected") : String(localized: "Not connected"),
                  systemImage: link.isConnected ? "macbook.and.iphone" : "macbook")
            Spacer(minLength: 8)
            Text(verbatim: title)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(palette.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(palette.window)
        .overlay(alignment: .top) { Rectangle().fill(palette.separator).frame(height: 1) }
    }
}

// MARK: - Luxury Gaming: a list on near black, the game last opened barred in gold

private struct LuxuryLibrary: View {
    let games: [GameFolder]
    let lastOpened: GameFolder.ID?
    let open: (GameFolder.ID, GameRoute.Source) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        List {
            Section {
                JobLine()
                ForEach(games) { game in
                    Button { open(game.id, .cover) } label: {
                        GameRow(game: game)
                            .zoomSource(GameRoute(id: game.id).sourceID)
                            .padding(.leading, 6)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(game.id == lastOpened ? palette.selection : palette.surface)
                    .listRowSeparatorTint(palette.separator)
                    .overlay(alignment: .leading) {
                        if game.id == lastOpened { Rectangle().fill(palette.accent).frame(width: 3).allowsHitTesting(false) }
                    }
                }
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    ThemedHeading("Library")
                    Spacer()
                    Text(verbatim: "\(games.count)")
                        .font(palette.headingFont)
                        .foregroundStyle(palette.headingInk)
                }
                .textCase(nil)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(palette.window)
    }
}

// MARK: - Neo Japanese: numbered rows between rules

private struct NeoLibrary: View {
    let games: [GameFolder]
    let open: (GameFolder.ID, GameRoute.Source) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                JobLine()
                    .padding(.bottom, 12)
                ThemedHeading("Library")
                    .padding(.bottom, 4)
                ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                    Button { open(game.id, .cover) } label: {
                        HStack(alignment: .center, spacing: 14) {
                            NumberLabel(number: index + 1, of: games.count)
                                .frame(minWidth: 84, alignment: .leading)
                            GameRow(game: game)
                        }
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .zoomSource(GameRoute(id: game.id).sourceID)
                        .overlay(alignment: .bottom) { Rectangle().fill(palette.separator).frame(height: 1) }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
        }
        .safeAreaInset(edge: .bottom) { LibrarySummary().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 8) }
        .background(palette.window)
    }
}

// MARK: - A game's row

/// One game: its picture, name, what its save last did and its chips. Its text takes Dynamic Type; the chips wrap under it when they must.
struct GameRow: View {
    let game: GameFolder
    @Environment(\.palette) private var palette
    @ScaledMetric(relativeTo: .body) private var art: CGFloat = 60
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility sizes the art goes above the text, so titles keep the row's full width.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            GameIcon(game: game)
                .frame(width: art, height: art)
            VStack(alignment: .leading, spacing: 4) {
                Text(game.name)
                    .font(.headline)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                Label(saveLine, systemImage: game.save == nil ? "icloud.slash" : "icloud")
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .labelStyle(CompactLabel())
                    .multilineTextAlignment(.leading)
                GameChips(game: game)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.secondary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Short, for a narrow row: when and from which kind of device, beside a cloud.
    private var saveLine: String {
        guard let save = game.save else { return String(localized: "No cloud save") }
        if save.pending { return String(localized: "Coming from iCloud…") }
        guard let header = save.header else { return String(localized: "Not the engine's save") }
        return "\(header.saved.formatted(.relative(presentation: .named))) · \(header.deviceKind)"
    }
}

/// The version, the mods and cheats on, and whether the game is described: small chips, wrapping under the name at large sizes.
struct GameChips: View {
    let game: GameFolder

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            VStack(alignment: .leading, spacing: 6) { chips }
        }
    }

    @ViewBuilder
    private var chips: some View {
        if let version = game.manifest?.version { Chip(text: Text(verbatim: version), systemImage: nil) }
        if game.modsOn > 0 {
            Chip(text: Text(verbatim: "\(game.modsOn)"), systemImage: "puzzlepiece.extension")
                .accessibilityLabel(Text("\(game.modsOn) mods"))
        }
        if game.cheatsOnCount > 0 && game.cheatsMasterOn {
            Chip(text: Text(verbatim: "\(game.cheatsOnCount)"), systemImage: "wand.and.stars")
                .accessibilityLabel(Text("\(game.cheatsOnCount) cheats"))
        }
        if !game.isDescribed { Chip(text: Text("Not described"), systemImage: "questionmark") }
    }
}
