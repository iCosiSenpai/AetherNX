import SwiftUI

/// A game's page: open its app, and its saves, mods and cheats as its folder holds them.
struct GameView: View {
    let id: GameFolder.ID
    @Environment(LibraryStore.self) private var store
    @Environment(MacLink.self) private var link
    @Environment(GamePlayer.self) private var player
    @Environment(\.openURL) private var openURL
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @ScaledMetric(relativeTo: .body) private var cover: CGFloat = 112
    @State private var notAnswering = false
    @State private var editMode: EditMode = .inactive
    /// The backup a row's Restore asked for. The page asks to confirm, not the row: a List makes its rows as they come on screen, and one off screen shows no alert.
    @State private var restoring: SaveBackup?
    /// A backup or a restore is being written.
    @State private var savesWorking = false
    /// Why a game the Companion holds could not start.
    @State private var failure: String?
    @State private var removing = false

    var body: some View {
        if let game = store.game(id) {
            ScrollViewReader { proxy in
                List {
                    header(game)
                    SavesSection(game: game, restoring: $restoring, working: $savesWorking).id("saves")
                    ModsSection(game: game, editMode: $editMode).id("mods")
                    CheatsSections(game: game).id("cheats")
                    folderSection(game).id("folder")
                }
                .scrollContentBackground(.hidden)
                .background(palette.window)
                .listRowBackground(palette.surface)
                .onAppear {
                    // `-section saves|mods|cheats|folder` scrolls there (screenshots, and checking a page in the Simulator)
                    let args = ProcessInfo.processInfo.arguments
                    if let i = args.firstIndex(of: "-section"), i + 1 < args.count {
                        let section = args[i + 1]
                        Task { try? await Task.sleep(for: .milliseconds(300)); proxy.scrollTo(section, anchor: .top) }
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .navigationTitle(game.name)
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await store.reload() }
            .alert("This game's app does not answer yet", isPresented: $notAnswering) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Open it from the Home Screen. Game apps built by a later AetherNX open from here: they learn the link aethernx-\(game.titleId?.lowercased() ?? "…")://.")
            }
            .alert(Text(verbatim: "AetherNX"), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
            .alert("Remove This Game?", isPresented: $removing) {
                Button("Remove", role: .destructive) {
                    if let here = player.game(game.titleId), !HeldGames.remove(here) { failure = String(localized: "Some of the game's files could not be removed.") }
                    Task { await store.reload() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Its code and files leave this device. Its saves stay, for when you install it again from the Mac.")
            }
            .alert("Restore This Backup?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), presenting: restoring) { backup in
                Button("Restore", role: .destructive) {
                    savesWorking = true
                    Task { await store.restore(backup, in: game); savesWorking = false }
                }
                Button("Cancel", role: .cancel) {}
            } message: { backup in
                let saved = backup.header.map { $0.saved.formatted(date: .abbreviated, time: .shortened) } ?? backup.url.deletingPathExtension().lastPathComponent
                Text("The save in iCloud is replaced by this one, saved \(saved). A copy of the save it replaces is kept in Backups. Each device takes the restored save at the game's next start and keeps its own in its backups; a device with progress it has not sent asks which one to play.")
            }
        } else {
            ContentUnavailableView("This Game Is Gone", systemImage: "questionmark.folder", description: Text("Its folder is no longer in the library."))
        }
    }

    private func header(_ game: GameFolder) -> some View {
        Section {
            switch palette.theme {
            case .applePremium: appleHeader(game)
            case .nextGenConsole: consoleHeader(game)
            case .luxuryGaming: luxuryHeader(game)
            case .neoJapanese: neoHeader(game)
            }
            // Offered once this device paired with a Mac: before that the Mac's page, from the library, is where the link starts
            if let title = game.titleId, link.isConnected || !link.pairings.isEmpty {
                InstallFromMac(titleId: title)
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
        // the hero and the install action are one block: no rule between them (a List draws one at half width)
        .listRowSeparator(.hidden)
    }

    /// The state of the game on this device, as a line with its symbol.
    private func installLabel(_ game: GameFolder) -> some View {
        Label(player.game(game.titleId) != nil ? "Plays here" : game.manifest?.bundleId != nil ? "Installed on iPhone or iPad" : "Not on iPhone or iPad yet",
              systemImage: player.game(game.titleId) != nil ? "play.circle" : game.manifest?.bundleId != nil ? "iphone" : "macbook")
            .labelStyle(CompactLabel())
            .font(.footnote)
            .foregroundStyle(palette.secondary)
    }

    @ViewBuilder
    private func playButton(_ game: GameFolder) -> some View {
        Button {
            play(game)
        } label: {
            Label("Play", systemImage: "play.fill")
        }
        .buttonStyle(ThemedButtonStyle(role: .primary))
        .disabled(game.titleId == nil)
        .animation(motion.animation(.press), value: game.titleId)
        if let here = player.game(game.titleId) {
            Button {
                failure = player.start(here, settings: true, cloud: store.cloudFolder(of: game))
            } label: {
                Label("Game Settings", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(ThemedButtonStyle())
        }
    }

    /// Apple Premium: the cover beside the name on a white card, Play below.
    private func appleHeader(_ game: GameFolder) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 16) {
                GameIcon(game: game)
                    .frame(width: 96, height: 96)
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 4) {
                    Text(game.name)
                        .font(palette.titleFont)
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let version = game.manifest?.version {
                        Text("Version \(version)")
                            .font(.subheadline)
                            .foregroundStyle(palette.secondary)
                    }
                    installLabel(game)
                }
            }
            playButton(game)
        }
        .padding(.vertical, 4)
    }

    /// Next-Gen Console: the picture as a band under the ground, the name over its foot, Play across.
    private func consoleHeader(_ game: GameFolder) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ZStack(alignment: .bottomLeading) {
                GameIcon(game: game, cornerScale: 0, initialsAt: .topLeading, initialsScale: 0.14)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1.35, contentMode: .fit)
                    .overlay(LinearGradient(stops: [.init(color: palette.window.opacity(0), location: 0.3), .init(color: palette.window.opacity(0.94), location: 1)], startPoint: .top, endPoint: .bottom))
                VStack(alignment: .leading, spacing: 8) {
                    installLabel(game)
                        .textCase(.uppercase)
                        .tracking(1.6)
                        .font(.caption.weight(.bold))
                    Text(game.name)
                        .font(palette.titleFont)
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let version = game.manifest?.version {
                        Text("Version \(version)")
                            .font(.subheadline)
                            .foregroundStyle(palette.secondary)
                    }
                }
                .padding(16)
            }
            .clipShape(.rect(cornerRadius: palette.radius, style: .continuous))
            playButton(game)
        }
        .padding(.vertical, 4)
    }

    /// Luxury Gaming: the cover and the serif name, a row of figures with rules between them, and the gold Play.
    private func luxuryHeader(_ game: GameFolder) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom, spacing: 16) {
                GameIcon(game: game)
                    .frame(width: cover, height: cover)
                    .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
                VStack(alignment: .leading, spacing: 6) {
                    installLabel(game)
                        .textCase(.uppercase)
                        .tracking(2)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.headingInk)
                    Text(game.name)
                        .font(palette.titleFont)
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            figures(game)
            playButton(game)
        }
        .padding(.vertical, 4)
    }

    /// The figures of a game in two rows of two, each with a rule above it: the version, the save, the mods and the cheats on.
    private func figures(_ game: GameFolder) -> some View {
        let cells: [(LocalizedStringKey, String)] = [
            ("Version", game.manifest?.version ?? "–"),
            ("Saves", game.save == nil ? String(localized: "None") : String(localized: "In iCloud")),
            ("Mods", "\(game.modsOn)"),
            ("Cheats", "\(game.cheatsOnCount)"),
        ]
        return Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<2, id: \.self) { row in
                GridRow {
                    ForEach(0..<2, id: \.self) { column in
                        let cell = cells[row * 2 + column]
                        VStack(alignment: .leading, spacing: 4) {
                            Text(cell.0)
                                .font(.caption)
                                .foregroundStyle(palette.secondary)
                            Text(verbatim: cell.1)
                                .font(.headline)
                                .foregroundStyle(palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                        .accessibilityElement(children: .combine)
                        .overlay(alignment: .top) { Rectangle().fill(palette.separator).frame(height: 1) }
                    }
                }
            }
        }
    }

    /// Neo Japanese: the game's number in the library, its name (set vertically when it is a short Japanese title), the state and Play.
    private func neoHeader(_ game: GameFolder) -> some View {
        let number = store.games.firstIndex { $0.id == game.id } ?? 0
        return VStack(alignment: .leading, spacing: 14) {
            NumberLabel(number: number + 1, of: store.games.count)
            HStack(alignment: .top, spacing: 16) {
                GameIcon(game: game)
                    .frame(width: 96, height: 96)
                if isJapaneseTitle(game.name) {
                    VerticalTitle(text: game.name)
                        .font(palette.titleFont)
                        .foregroundStyle(palette.ink)
                } else {
                    Text(game.name)
                        .font(palette.titleFont)
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if let version = game.manifest?.version {
                    Text("Version \(version)")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondary)
                }
                installLabel(game)
            }
            playButton(game)
        }
        .padding(.vertical, 4)
    }

    private func play(_ game: GameFolder) {
        if let here = player.game(game.titleId) {
            failure = player.start(here, settings: false, cloud: store.cloudFolder(of: game))
            return
        }
        guard let id = game.titleId, let url = URL(string: "aethernx-\(id.lowercased())://play") else { return }
        openURL(url) { accepted in
            if !accepted { notAnswering = true }
        }
    }

    private func folderSection(_ game: GameFolder) -> some View {
        Section {
            LabeledContent("Folder") {
                Text(store.isDemo ? String(localized: "Demo › \(game.url.lastPathComponent)") : store.cloudFolder(of: game) == nil ? String(localized: "On this device") : String(localized: "iCloud Drive › \(store.title) › \(game.url.lastPathComponent)"))
                    .multilineTextAlignment(.trailing)
            }
            if let id = game.titleId {
                LabeledContent("Title ID") { Text(verbatim: id).font(.callout.monospaced()) }
            }
            if let here = player.game(game.titleId), here.framework.path.hasPrefix(here.home.path) {   // one packed in the app leaves only with it
                Button(role: .destructive) { removing = true } label: { Label("Remove This Game…", systemImage: "trash") }
            }
            if !game.pending.isEmpty {
                LabeledContent("Coming from iCloud") { Text(verbatim: game.pending.joined(separator: ", ")).multilineTextAlignment(.trailing) }
            }
        } header: {
            ThemedHeading("This game's folder")
        } footer: {
            if !game.isDescribed {
                Text("No game.json here: AetherNX on the Mac writes it at its next library scan, with the game's name, version and picture.")
            }
        }
    }
}

// MARK: - Saves

private struct SavesSection: View {
    let game: GameFolder
    @Environment(\.palette) private var palette
    /// Set by a row's Restore; the page asks to confirm and starts it (GameView).
    @Binding var restoring: SaveBackup?
    @Binding var working: Bool
    @Environment(LibraryStore.self) private var store

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: game.save == nil ? "icloud.slash" : "icloud")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(minWidth: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text("In iCloud")
                        .font(.body.weight(.medium))
                    ForEach(lines, id: \.self) { line in
                        Text(line).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 2)
            Button {
                working = true
                Task { await store.backUp(game); working = false }
            } label: {
                Label("Back Up Now", systemImage: "clock.arrow.circlepath")
            }
            .disabled(game.save == nil || game.save?.pending == true || working)
            ForEach(game.backups) { backup in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(backup.header.map { $0.saved.formatted(date: .abbreviated, time: .shortened) } ?? backup.url.deletingPathExtension().lastPathComponent)
                        Text(backup.header.map { String(localized: "From \($0.deviceKind) · \(backup.size.formatted(.byteCount(style: .file)))") }
                             ?? backup.size.formatted(.byteCount(style: .file)))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if isInCloud(backup) {
                        Text("In iCloud now")
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Restore") { restoring = backup }
                            .buttonStyle(.borderless)
                            .disabled(backup.header == nil || game.saveFile == nil || game.save?.pending == true || working)
                    }
                    ShareLink(item: backup.url) { Image(systemName: "square.and.arrow.up") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Share"))
                }
            }
        } header: {
            ThemedHeading("Saves")
        } footer: {
            Text("Backups are copies of the cloud's save in this game's Backups folder. Each device also keeps the save a sync replaced. Restore puts a backup back as the cloud's save and keeps a copy of the one it replaces: each device takes it at the game's next start.")
        }
    }

    /// The backup that is the cloud's save now: nothing to restore.
    private func isInCloud(_ backup: SaveBackup) -> Bool {
        guard let hash = backup.header?.hash, !hash.isEmpty else { return false }
        return hash == game.save?.header?.hash
    }

    private var lines: [String] {
        guard let save = game.save else {
            return [String(localized: "No save in the cloud yet. The game sends one after it next saves, once its Cloud saves folder is this game's folder.")]
        }
        if save.pending { return [String(localized: "On its way from iCloud: read again in a moment.")] }
        guard let header = save.header else { return [String(localized: "save.dmsync is there, but it is not a save the engine wrote.")] }
        var text = [
            String(localized: "Saved \(header.saved.formatted(date: .abbreviated, time: .shortened)) on \(header.deviceKind) (\(header.device))"),
            String(localized: "\(Int(header.entries)) files and folders · \(save.size.formatted(.byteCount(style: .file)))"),
        ]
        if let restored = header.restored {
            text.insert(String(localized: "Restored from a backup \(restored.formatted(date: .abbreviated, time: .shortened))"), at: 1)
        }
        return text
    }
}

// MARK: - Mods

private struct ModsSection: View {
    let game: GameFolder
    @Binding var editMode: EditMode
    @Environment(\.palette) private var palette
    @Environment(LibraryStore.self) private var store

    var body: some View {
        let mods = game.orderedMods
        Section {
            if mods.isEmpty {
                Text("No mods. Add them on the Mac (the game's page → Mods → Add…), or put a mod's folder, with a romfs folder inside, in Mods with the Files app.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(mods) { mod in
                Toggle(isOn: Binding(get: { game.isOn(mod) }, set: { on in Task { await store.setMod(mod, on: on, in: game) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: mod.name)
                        if !mod.usable {
                            Text(mod.hasCode ? "Code patches: they change when AetherNX on the Mac prepares the game again." : "No romfs or exefs folder inside: not a mod the engine can use.")
                                .font(.footnote)
                                .foregroundStyle(mod.hasCode ? AnyShapeStyle(.secondary) : AnyShapeStyle(palette.warning))
                        } else if mod.hasCode {
                            Text("File changes apply at the next start; code patches when AetherNX on the Mac prepares the game again.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(!mod.usable && !mod.hasCode)
            }
            .onMove { from, to in Task { await store.moveMods(from: from, to: to, in: game) } }
        } header: {
            HStack {
                ThemedHeading("Mods")
                Spacer()
                if mods.count > 1 {
                    Button(editMode.isEditing ? "Done" : "Reorder") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    }
                    .font(.footnote.weight(.semibold))
                    .textCase(nil)
                }
            }
        } footer: {
            if !mods.isEmpty {
                Text("Higher mods win when two change the same file. The Mac app uses them from its next start, once AetherNX on the Mac has read this list; the iPhone and iPad app at Play, when this folder is its Cloud saves.")
            }
        }
    }
}

// MARK: - Cheats

private struct CheatsSections: View {
    let game: GameFolder
    @Environment(\.palette) private var palette
    @Environment(LibraryStore.self) private var store

    var body: some View {
        Section {
            if game.cheats.isEmpty {
                Text("No cheat files. Put Atmosphère cheat files, named by the game's build ID (<build ID>.txt), in this game's Cheats folder.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Toggle(isOn: Binding(get: { game.cheatsMasterOn }, set: { on in Task { await store.setCheatsMaster(on: on, in: game) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("All Cheats")
                        Text("\(game.cheatsOnCount) of \(game.cheatCount) on")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            ThemedHeading("Cheats")
        } footer: {
            if !game.cheats.isEmpty {
                Text("Turned off here, no cheat of the game runs, and each one keeps its switch for later.")
            }
        }
        ForEach(game.cheats) { file in
            Section {
                ForEach(file.entries) { entry in
                    row(entry, file: file)
                }
            } header: {
                Text("Build \(file.buildId)")
                    .font(.footnote.monospaced())
                    .foregroundStyle(palette.headingInk)
            } footer: {
                if file.id == game.cheats.last?.id {
                    Text("Cheats fit one version of the game: the file's name is its build ID. The game reads them when it starts; while it runs on the Mac, its Cheats menu reloads them. The iPhone and iPad app reads this folder at Play, when it is its Cloud saves folder.")
                }
            }
            .disabled(!game.cheatsMasterOn)
        }
    }

    @ViewBuilder
    private func row(_ entry: CheatFile.Entry, file: CheatFile) -> some View {
        switch entry.kind {
        case .cheat:
            Toggle(entry.key, isOn: Binding(get: { game.cheatsOn.contains(file.buildId + "/" + entry.key) },
                                            set: { on in Task { await store.setCheat(entry, on: on, file: file, in: game) } }))
        case .master:
            LabeledContent(entry.key) { Text("Always on") }
        case .label:
            Text(verbatim: entry.name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
        case .broken:
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.name)
                Text("Its lines are not code: the engine skips it.")
                    .font(.footnote)
                    .foregroundStyle(palette.warning)
            }
        }
    }
}
