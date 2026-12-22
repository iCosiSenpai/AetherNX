import AppKit
import SwiftUI

/// Saves, Mods & Cheats: the library's cloud saves folder, which every built game without a choice of its own follows, and where
/// mods and cheats live. Whether cloud saves are on is said in words; nothing here turns them on until the person chooses a folder.
struct PreferencesSavesPane: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Pref.cloudSavesFolder) private var libraryFolder = ""
    @AppStorage(Pref.cloudSavesGoogleDrive) private var google = ""
    @AppStorage(Pref.cloudSavesFallback) private var fallback = false
    @State private var places: CloudPlaces?
    @State private var census: CloudCensus?
    /// Title-ID folders in the library's AetherNX folder whose game is not in the library: they stay where they are
    @State private var unlisted: Int?
    @State private var accounts: [CloudSaves.GoogleAccount] = []
    /// Whether the cloud service of the library's folder is there; read with the places, never while drawing (it can be slow to answer).
    @State private var provider: CloudSaves.ProviderStatus?
    /// What's New shows the cloud saves folder alone, with this same section (WhatsNewControls), not a copy of it.
    var cloudOnly = false

    /// The cloud places on this Mac, read off the main thread (iCloud Drive and Google Drive can be slow to answer).
    private struct CloudPlaces: Equatable {
        var container: String
        var containerExists: Bool
        var aether: String
        var drive: String
        /// The iCloud folder the fallback uses: the container, else iCloud Drive › AetherNX; empty when iCloud Drive cannot be reached.
        var iCloud: String
        var detectedGoogle: String?
    }

    /// How the built games stand: following the library's folder, with a folder of their own, or off for themselves.
    private struct CloudCensus: Equatable {
        var built = 0
        var following = 0
        var own = 0
        var off = 0
    }

    private var googleBase: String { google.isEmpty ? (places?.detectedGoogle ?? "") : google }
    private var googleTarget: String { CloudSaves.googleFolder(base: googleBase) }
    private var canFallback: Bool {
        guard let places, !googleTarget.isEmpty else { return false }
        return libraryFolder == places.container || libraryFolder == places.aether || (libraryFolder == googleTarget && !places.iCloud.isEmpty)
    }

    var body: some View {
        Form {
            cloudSection
            if !cloudOnly { extrasSection }
        }
        .task { await readPlaces() }
        .task(id: libraryFolder) { await readProvider() }
        .task(id: "\(libraryFolder)|\(google)|\(fallback)|\(model.games.map(\.id).joined(separator: ","))") { await count() }
        .task(id: "\(libraryFolder)|\(model.games.map(\.id).joined(separator: ","))") { await countUnlisted() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await readPlaces()
                await readProvider()
                await count()
            }
        }
    }

    // MARK: Cloud saves

    private var cloudSection: some View {
        Section {
            state
            LabeledContent("Sync saves through") {
            Picker("Sync saves through", selection: Binding(get: { libraryFolder }, set: { choose($0) })) {
                Text("Off").tag("")
                Divider()
                if let places {
                    if places.containerExists || libraryFolder == places.container {
                        Text("AetherNX iCloud container").tag(places.container)
                    }
                    Text("iCloud Drive › AetherNX").tag(places.aether)
                    if !googleTarget.isEmpty {
                        Text("Google Drive › AetherNX").tag(googleTarget)
                    }
                    if !libraryFolder.isEmpty, ![places.container, places.aether, places.drive, googleTarget].contains(libraryFolder) {
                        Text(verbatim: CloudSaves.displayName(libraryFolder)).tag(libraryFolder)
                    }
                } else if !libraryFolder.isEmpty {
                    Text(verbatim: CloudSaves.displayName(libraryFolder)).tag(libraryFolder)
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(places == nil)
            }
            if accounts.count > 1 {
                // Several Google accounts on this Mac: the person picks the one the saves go to (never the first one by itself)
                Picker("Google Drive account", selection: Binding(get: { googleBase }, set: { chooseAccount($0) })) {
                    ForEach(accounts, id: \.myDrive) { account in
                        Text(verbatim: "\(account.account) · \(CloudSaves.displayName(account.myDrive))").tag(account.myDrive)
                    }
                }
                .fixedSize()
            }
            HStack {
                Button("Choose a Folder…") {
                    CloudSavesPanel.pick(startingAt: libraryFolder.isEmpty ? nil : libraryFolder) { url in
                        if let url { choose(url.path(percentEncoded: false)) }
                    }
                }
                Button(google.isEmpty ? "Choose Google Drive…" : "Change Google Drive Folder…", action: chooseGoogleDrive)
                if !libraryFolder.isEmpty {
                    Button("Show in Finder") { Finder.reveal(libraryFolder) }
                }
            }
            if canFallback {
                Toggle(libraryFolder == googleTarget ? "Use iCloud as fallback" : "Use Google Drive as fallback",
                       isOn: Binding(get: { fallback }, set: { fallback = $0; model.applyCloudSavesFolder() }))
            }
        } header: {
            Text("Cloud Saves")
        } footer: {
            Text("Each game gets a folder of its own in the cloud folder, so your other Macs, iPhones and iPads go on with the same save. A game with a choice of its own (its Details, under Saves) keeps it: Off here turns off only the games that follow this setting. A game that is open gets the change once it has closed and the library is read again. The fallback is used while the main folder cannot be reached.")
        }
    }

    /// Whether cloud saves are on, for how many games, and through which folder: in words, never by a switch's look alone.
    @ViewBuilder
    private var state: some View {
        let census = census
        if !libraryFolder.isEmpty {
            switch provider {
            case .ready, nil: EmptyView()
            case .iCloudOffOrSignedOut:
                PreferenceNote(.warning, "iCloud Drive is off or not signed in on this Mac, so the saves do not sync now. Turn it on in System Settings › your Apple Account › iCloud › iCloud Drive; they sync once it is back.")
            case .googleNotRunning:
                PreferenceNote(.warning, "Google Drive for desktop is not running, or not signed in, so the saves do not sync now. They sync once it is back.")
            case .unreachable:
                PreferenceNote(.warning, "The folder is not there now: check that its cloud service is running and syncing. Nothing is made in its place.")
            }
        }
        if libraryFolder.isEmpty {
            if UserDefaults.standard.object(forKey: Pref.cloudSavesFolder) == nil {
                PreferenceNote(.info, "Cloud saves are off: nothing syncs until you choose a folder below.")
            } else {
                PreferenceNote(.info, "Cloud saves are off for the library.")
            }
            if let census, census.own > 0 {
                PreferenceNote(.info, text: Text("Games that sync through a folder of their own: \(census.own)"))
            }
        } else {
            PreferenceNote(.ok, text: Text("Cloud saves are on: games without a choice of their own sync through \(CloudSaves.displayName(libraryFolder))."))
            if let unlisted, unlisted > 0 {
                PreferenceNote(.info, text: Text("Saves of games that are not in your library: \(unlisted)"))
                Button("Show in Finder") { Finder.reveal(libraryFolder) }
            }
            if let census, census.built > 0 {
                PreferenceNote(.info, text: Text("Built games: \(census.built). Following this setting: \(census.following). With a folder of their own: \(census.own). Off for themselves: \(census.off)."))
            }
        }
    }

    private func choose(_ folder: String) {
        if folder == googleTarget, google.isEmpty, let detected = places?.detectedGoogle { google = detected }
        libraryFolder = folder
        model.applyCloudSavesFolder()
    }

    private func chooseAccount(_ myDrive: String) {
        let wasPrimary = !googleTarget.isEmpty && libraryFolder == googleTarget
        google = myDrive
        CloudSaves.prepareRoot(googleTarget)
        if wasPrimary { choose(googleTarget) } else { model.applyCloudSavesFolder() }
    }

    private func chooseGoogleDrive() {
        CloudSavesPanel.pick(startingAt: googleBase.isEmpty ? nil : googleBase) { url in
            guard let url else { return }
            let wasPrimary = !googleTarget.isEmpty && libraryFolder == googleTarget
            google = url.path(percentEncoded: false)
            CloudSaves.prepareRoot(googleTarget)
            if wasPrimary { choose(googleTarget) } else { model.applyCloudSavesFolder() }
        }
    }

    // MARK: Mods and cheats

    private var extrasSection: some View {
        Section {
            Label("Mods: a folder per mod in the game's Mods folder, with a romfs folder inside. Turn them on and off, and order them, in the game's Details. No rebuild: they apply at the game's next start.",
                  systemImage: "puzzlepiece.extension")
            Label("Cheats: Atmosphère cheat files named by the game's build ID, in its Cheats folder. Turn single cheats on and off while playing, from the game's Cheats menu.",
                  systemImage: "wand.and.stars")
        } header: {
            Text("Mods and Cheats")
        } footer: {
            Text("Both folders sit next to the game's save: in iCloud Drive › AetherNX › the game's name when the cloud is on, so every Mac, iPhone and iPad of yours plays with the same ones (an iPhone or iPad app reads them when that folder is its Cloud saves); else on this Mac. Code mods (exefs) and mods that need a loader do not work with the engine.")
        }
    }

    // MARK: Reading

    private func readPlaces() async {
        places = await Task.detached(priority: .userInitiated) {
            let container = CloudSaves.automaticFolder()
            return CloudPlaces(container: container, containerExists: FileManager.default.fileExists(atPath: container),
                               aether: CloudSaves.aetherFolder(), drive: CloudSaves.driveFolder(),
                               iCloud: CloudSaves.preferredICloud(), detectedGoogle: CloudSaves.googleDrive())
        }.value
        accounts = await Task.detached(priority: .userInitiated) { CloudSaves.googleAccounts() }.value
    }

    private func readProvider() async {
        let folder = libraryFolder
        let status = folder.isEmpty ? nil : await Task.detached(priority: .userInitiated) { CloudSaves.providerStatus(root: CloudSaves.providerRoot(of: folder)) }.value
        if folder == libraryFolder { provider = status }
    }

    private func countUnlisted() async {
        let root = libraryFolder
        let ids = Set(model.games.compactMap { $0.titleId?.uppercased() })
        guard !root.isEmpty, CloudSaves.isProviderRoot(root) else { unlisted = nil; return }
        unlisted = await Task.detached(priority: .utility) { CloudSaves.unlistedTitleFolders(root: root, libraryIDs: ids).count }.value
    }

    private func count() async {
        let games = model.games.filter { $0.macApp != nil }
        census = await Task.detached(priority: .utility) {
            var census = CloudCensus()
            for game in games {
                guard let domain = CloudSaves.domain(for: game) else { continue }
                census.built += 1
                switch CloudSaves.setting(domain: domain) {
                case .unset, .folder(_, inherited: true): census.following += 1
                case .folder(_, inherited: false): census.own += 1
                case .off: census.off += 1
                }
            }
            return census
        }.value
    }
}
