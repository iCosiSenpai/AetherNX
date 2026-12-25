import SwiftUI

// What the four libraries share: the line that says where the library is, the Mac's job, a game's state in words, and Play. The pages themselves are
// AppleLibrary, ConsoleLibrary, LuxuryLibrary and NeoLibrary, each with its own structure.

typealias OpenGame = (GameFolder.ID, GameRoute.Source) -> Void

/// Where the library is and how many of its games are on this device.
struct LibrarySummary: View {
    @Environment(LibraryStore.self) private var store
    @Environment(GamePlayer.self) private var player
    @Environment(\.palette) private var palette

    var body: some View {
        let onDevice = store.games.filter { $0.manifest?.bundleId != nil || player.game($0.titleId) != nil }.count
        VStack(alignment: .leading, spacing: 2) {
            Label(store.isDemo ? String(localized: "Invented games, in this app's own folder") : store.source == .none ? String(localized: "On this device") : String(localized: "iCloud Drive › \(store.title)"),
                  systemImage: store.isDemo ? "sparkles" : store.source == .none ? "iphone" : "icloud")
            Text("\(store.games.count) games · \(onDevice) on iPhone or iPad")
        }
        .font(.footnote)
        .foregroundStyle(palette.secondary)
    }
}

/// The Mac's job above the games: tap it for the Mac's page (JobBanner in MacView.swift).
struct JobLine: View {
    @Environment(MacLink.self) private var link
    @Environment(Navigator.self) private var navigator

    var body: some View {
        // a job that ended long ago is not news: it stays on the Mac's page as the last one, not in the library's banner
        if let job = link.job, job.isRunning || Date().timeIntervalSince(job.seen) <= JobFreshness.bannerAfterEnd {
            JobBanner(job: job) { navigator.openMac() }
        }
    }
}

extension GameFolder {
    /// The state of the game on this device, in words.
    @MainActor func stateText(_ player: GamePlayer) -> LocalizedStringKey {
        player.game(titleId) != nil ? "Plays here" : manifest?.bundleId != nil ? "Installed on iPhone or iPad" : "Not on iPhone or iPad yet"
    }

    /// Short, for a narrow place: when it was saved and from which kind of device.
    var saveLine: String {
        guard let save else { return String(localized: "No cloud save") }
        if save.pending { return String(localized: "Coming from iCloud…") }
        guard let header = save.header else { return String(localized: "Not the engine's save") }
        return "\(header.saved.formatted(.relative(presentation: .named))) · \(header.deviceKind)"
    }
}

/// Play in the look's main button: the game this app holds starts here, the game's own app opens through its link.
struct PlayButton: View {
    let game: GameFolder
    @Environment(LibraryStore.self) private var store
    @Environment(GamePlayer.self) private var player
    @Environment(\.openURL) private var openURL
    @State private var notAnswering = false

    var body: some View {
        Button(action: play) { Label("Play", systemImage: "play.fill") }
            .buttonStyle(ThemedButtonStyle(role: .primary))
            .disabled(game.titleId == nil)
            .alert("This game's app does not answer yet", isPresented: $notAnswering) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Open it from the Home Screen. Game apps built by a later AetherNX open from here: they learn the link aethernx-\(game.titleId?.lowercased() ?? "…")://.")
            }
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

/// Play and Details side by side, one under the other where they do not fit.
struct HeroActions: View {
    let game: GameFolder
    let open: OpenGame
    /// The ground of Details over a picture, where the look's own would not be seen.
    var glass = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buttons }
            VStack(alignment: .leading, spacing: 10) { buttons }
        }
        .frame(maxWidth: 420, alignment: .leading)
    }

    @ViewBuilder
    private var buttons: some View {
        PlayButton(game: game)
            .frame(minWidth: 140)
        Button { open(game.id, .feature) } label: { Text("Details") }
            .buttonStyle(ThemedButtonStyle(overPicture: glass))
            .frame(minWidth: 116)
    }
}

/// How a cover or a row answers a finger: it gives a little, in the look's own time.
struct CoverPress: ButtonStyle {
    @Environment(\.motion) private var motion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && motion.level == .full ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(motion.animation(.press), value: configuration.isPressed)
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
