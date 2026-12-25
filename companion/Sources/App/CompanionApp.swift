import SwiftUI

@main
struct CompanionApp: App {
    @UIApplicationDelegateAdaptor(CompanionDelegate.self) private var delegate
    @State private var store = LibraryStore()
    /// The live link with AetherNX Studio on the Mac (LinkSupport.swift).
    @State private var lifecycle = LinkLifecycle()
    /// The person's look and motion, and the look the Mac last said it shows (Theme/Look.swift).
    @State private var look = LookStore()

    var body: some Scene {
        WindowGroup {
            RootView(lifecycle: lifecycle)
                .environment(store)
                .environment(lifecycle.link)
                .environment(look)
                .environment(GamePlayer.shared)
        }
    }
}

struct RootView: View {
    let lifecycle: LinkLifecycle
    @Environment(LibraryStore.self) private var store
    @Environment(LookStore.self) private var look
    @Environment(GamePlayer.self) private var player
    @Environment(MacLink.self) private var link
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var navigator = Navigator()
    /// The namespace a cover and its page share for the zoom.
    @Namespace private var zoom
    /// A pairing code a link opened from outside (the system Camera, a message) holds: the person says yes before it pairs.
    @State private var offer: LinkPairingLink.Offer?
    /// Keeps the widgets' snapshot in step with the library, the link and the look (SharedSnapshot.swift).
    @State private var shared = SharedSnapshot()
    /// The job whose start the widgets have, and the next word of it on its way to them.
    @State private var jobShown: String?
    @State private var publishing: Task<Void, Never>?
    /// What an update brings (WhatsNew/WhatsNew.swift): shown once, after the first run.
    @State private var whatsNew = WhatsNewStore()

    var body: some View {
        @Bindable var store = store
        let theme = look.effective(paired: !link.pairings.isEmpty)
        let palette = Palette.of(theme)
        let motion = Motion(level: Appearance.resolved(look.motion, reduceMotion: reduceMotion), theme: theme)
        Group {
            if player.running != nil {
                Color.black   // the game has the screen (GamePlayer): the library rests under it
            } else if store.source == .none, player.held.isEmpty {
                WelcomeView()
            } else if sizeClass == .regular {
                SplitRoot()
            } else {
                StackRoot()
            }
        }
        .environment(navigator)
        .environment(whatsNew)
        .environment(\.palette, palette)
        .environment(\.motion, motion)
        .environment(\.zoomSpace, zoom)
        .environment(\.ambientHeld, player.running != nil || navigator.showsMac || navigator.showsSettings)
        .tint(palette.accent)
        .foregroundStyle(palette.ink)
        .preferredColorScheme(palette.colorScheme)
        .background(palette.window.ignoresSafeArea())
        .animation(motion.animation(.page), value: theme)
        .animation(motion.animation(.page), value: store.source == .none)   // the introduction gives way to the library it chose
        .alert(Text(verbatim: "AetherNX"), isPresented: Binding(get: { offer != nil }, set: { if !$0 { offer = nil } }), presenting: offer) { offer in
            Button("Pair") {
                lifecycle.link.pairScanned(offer)
                lifecycle.link.showsPage = true
            }
            Button("Not Now", role: .cancel) {}
        } message: { offer in
            Text("Pair this device with \(offer.mac)? Pair only with a Mac you own, and only with a code its screen shows now.")
        }
        .onOpenURL { url in open(url) }
        .task(id: store.source) { await store.reload() }
        .task {
            lifecycle.link.onMacTheme = { look.noteMacTheme($0) }
            lifecycle.link.onRemove = { title, asked, tell in
                guard player.running == nil else { return tell("failed") }
                let game = player.game(title)
                let state = HeldGames.remove(title, asked: asked, among: player.held, documents: .documentsDirectory)
                tell(state)
                if state == "done", let game { store.message = String(localized: "The Mac removed \(game.name) from this device. Its saves stay here.") }
                Task { await store.reload() }
            }
            // `-page mac|settings` opens that page at launch (screenshots, and checking a page in the Simulator)
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-page"), i + 1 < args.count {
                if args[i + 1] == "settings" { navigator.openSettings() }
                if args[i + 1] == "mac" { navigator.openMac() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard player.running == nil else { return }   // the app is the game's now
            if phase == .active { Task { await store.reload() } }   // iCloud may have brought changes from the Mac meanwhile
            if phase == .background { publishSnapshot(leaving: true) }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in if player.running == nil { lifecycle.phaseChanged(to: phase) } }
        .onChange(of: player.running) { _, game in
            if game != nil { lifecycle.link.stop() } else { lifecycle.phaseChanged(to: scenePhase); Task { await store.reload() } }   // back from the game's settings
        }
        .onChange(of: sizeClass, initial: true) { _, size in navigator.split = size == .regular }
        .onChange(of: store.source, initial: true) { _, source in
            if source != .none { whatsNew.consider(setupCompleted: true) }
            if source == .none, player.held.isEmpty { navigator.showsSettings = false; navigator.showsMac = false }   // the first page is under them
        }
        .onChange(of: store.games, initial: true) { _, _ in publishSnapshot() }
        .onChange(of: player.held, initial: true) { _, _ in shareGames() }
        .onChange(of: link.isConnected) { _, _ in publishSnapshot() }
        .onChange(of: link.connectedMac) { _, _ in publishSnapshot() }
        .onChange(of: link.pairings) { _, _ in publishSnapshot() }
        .onChange(of: link.job) { old, job in
            // An install just ended: the game it brought shows at once, here and in the list the Mac has
            if let job, job.isInstall, !job.isRunning, old?.isRunning == true, player.running == nil { Task { await store.reload(); shareGames() } }
            // A job speaks many times a second: its start and end are told at once, what is between once a second
            guard let job, job.isRunning, jobShown == job.id else { jobShown = link.job?.id; return publishSnapshot() }
            guard publishing == nil else { return }
            publishing = Task {
                try? await Task.sleep(for: .seconds(1))
                publishing = nil
                publishSnapshot()
            }
        }
        .onChange(of: look.effective(paired: !link.pairings.isEmpty), initial: true) { _, theme in player.look = theme }
        .onChange(of: look.effective(paired: !link.pairings.isEmpty)) { _, _ in publishSnapshot() }
        .onChange(of: link.showsPage, initial: true) { _, wanted in
            if wanted {
                navigator.openMac()
                link.showsPage = false
            }
        }
        .alert(Text(verbatim: "AetherNX"), isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
        .sheet(isPresented: $navigator.showsMac) { MacSheet().themed(palette, motion) }
        .sheet(isPresented: $navigator.showsSettings) { SettingsSheet().themed(palette, motion) }
        .sheet(isPresented: Binding(get: { !whatsNewWaits && whatsNew.due != nil }, set: { if !$0 { whatsNew.closed() } })) {
            WhatsNewSheet(releases: CompanionWhatsNewCatalog.releases(for: whatsNew.due ?? [])).themed(palette, motion)
        }
    }
}

extension RootView {
    /// A sheet, alert or pairing question is on screen: What's New waits until none is.
    fileprivate var whatsNewWaits: Bool {
        navigator.showsMac || navigator.showsSettings || offer != nil || store.message != nil
    }

    /// The widgets' snapshot, from what the app has now.
    fileprivate func publishSnapshot(leaving: Bool = false) {
        shared.publish(games: store.games, link: link, theme: look.effective(paired: !link.pairings.isEmpty), leaving: leaving)
    }

    /// The games held here, for the paired Mac to show. Their sizes are read off the main thread.
    fileprivate func shareGames() {
        let held = player.held, link = lifecycle.link
        Task {
            let documents = URL.documentsDirectory
            let (games, free) = await Task.detached(priority: .utility) {
                (HeldGames.told(held, documents: documents), (try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage)
            }.value
            link.share(games, free: free)
        }
    }

    /// A link from outside: a pairing code asks first (the alert above); the companion's own links (a widget's tap) open their page; anything
    /// else of ours says why it cannot pair.
    fileprivate func open(_ url: URL) {
        if let route = CompanionRoute.read(url) {
            go(route)
            return
        }
        if url.scheme == CompanionRoute.scheme, url.host == "game" {   // a game's link that names no game
            store.message = String(localized: "This game is not in your library.")
            return
        }
        let reading = LinkPairingLink.read(url.absoluteString)
        if case .offer(let found) = reading {
            offer = found
        } else {
            store.message = LinkText.reading(reading) ?? ""
        }
    }

    /// A game's page, or its play (the game app's own link, as the game's page does it), or the Mac's page.
    private func go(_ route: CompanionRoute) {
        switch route {
        case .mac:
            navigator.openMac()
        case .game(let titleId), .play(let titleId):
            guard let game = store.games.first(where: { $0.titleId?.uppercased() == titleId }) else {
                store.message = String(localized: "This game is not in your library.")
                return
            }
            if case .play = route {
                if let here = player.game(titleId) {
                    if let why = player.start(here, settings: false, cloud: store.cloudFolder(of: game)) { store.message = why }
                    return
                }
                guard let url = URL(string: "aethernx-\(titleId.lowercased())://play") else { return }
                openURL(url) { accepted in
                    if !accepted { store.message = String(localized: "The game's app is not on this device, so it cannot start.") }
                }
            } else {
                navigator.place = .library   // a page opens in the library's stack (on an iPad, the sidebar's library)
                navigator.path = [GameRoute(id: game.id, source: .feature)]
            }
        }
    }
}

/// An iPhone, or an iPad in a narrow window: the library, and the sheets of the Mac and Settings from its toolbar.
private struct StackRoot: View {
    @Environment(Navigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        NavigationStack(path: $navigator.path) {
            LibraryView()
                .navigationDestination(for: GameRoute.self) { GameDestination(route: $0) }
        }
    }
}

/// An iPad in a regular width: the places in a sidebar, and the place's own stack in the detail, where a game's page opens.
private struct SplitRoot: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette

    var body: some View {
        @Bindable var navigator = navigator
        NavigationSplitView {
            List(selection: Binding<Place?>(get: { navigator.place }, set: { if let place = $0 { navigator.place = place } })) {
                Label("Library", systemImage: "square.grid.2x2").tag(Place.library)
                Label("Mac", systemImage: "macbook").tag(Place.mac)
                Label("Settings", systemImage: "gearshape").tag(Place.settings)
            }
            .navigationTitle("AetherNX")
            .scrollContentBackground(.hidden)
            .background(palette.window)
        } detail: {
            NavigationStack(path: $navigator.path) {
                detail
                    .navigationDestination(for: GameRoute.self) { GameDestination(route: $0) }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch navigator.place {
        case .library: LibraryView()
        case .mac: MacPage()
        case .settings: SettingsPage()
        }
    }
}

/// A game's page, opened from its cover. The transition is the motion setting's: the cover grows into the page in full motion; when reduced, the
/// system's push with the page's content fading in once (iOS 26 has no cross-fade between pages); when off, the system's push alone (UIKit keeps
/// that one moving; the app's own animations are the ones that stop).
private struct GameDestination: View {
    let route: GameRoute
    @Environment(\.motion) private var motion
    @Environment(\.zoomSpace) private var space

    var body: some View {
        switch motion.level {
        case .full:
            if let space {
                GameView(id: route.id).navigationTransition(.zoom(sourceID: route.sourceID, in: space))
            } else {
                GameView(id: route.id).navigationTransition(.automatic)
            }
        case .reduced:
            GameView(id: route.id).modifier(FadeIn()).navigationTransition(.automatic)
        case .off:
            GameView(id: route.id).navigationTransition(.automatic)
        }
    }
}

/// The Mac's page as a sheet on an iPhone: its own stack and a Done.
struct MacSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MacPage()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

/// Settings as a sheet on an iPhone.
struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsPage()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
