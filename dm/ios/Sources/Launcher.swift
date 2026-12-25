// Launcher: the settings screen shown before the game starts (front_ios.m dm_show_launcher), in the Switch-style card layout it shares with the Mac settings window
// (LauncherRow.swift). In landscape the game's tile, name, publisher, version and Play take the left third and the settings the rest; upright, the game is above them.
// It wears the look AetherNX Companion shows (GameLook.swift). The main page holds the basic settings, a button for each group of the others (Game, Picture, Screen, Sound,
// Controls, Rumble, Performance: the list's sections), which opens the group's own page, then the user, cloud saves, the game folder's mods and cheats, online play and the
// support links. The connected controllers are on the Controls page, the prewarm list and the memory on Performance's. Every row has an info button that says what it is.
// Its settings come from the app's dm/launcher.json (an app of several programs: dm/p<N>/launcher.json), which build_ipa.sh writes for this game from dm/games/settings.tsv
// (dm/games/settings.py): each sets an environment variable the host reads when the game starts. A variable an env file set (Documents/env.txt, the bundle's dm/env.txt;
// main.m lists them in DM_ENV_FILE_KEYS) or the launch environment set is shown, locked. Choices that differ from the game's default are kept in UserDefaults; Reset to
// Tested Defaults shows the defaults, and Play then forgets them. DM_LAUNCHER=0 in Documents/env.txt starts the game at once with the saved choices; DM_SAVED_CHOICES=0
// ignores them (and keeps them). A game controller moves through the screen (LauncherNav): up and down, left and right to change a value, A to choose, B to go back,
// Menu to play.
import AuthenticationServices
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import os

private func info(_ key: String) -> Any? { Bundle.main.object(forInfoDictionaryKey: key) }

func appIcon() -> UIImage? {   // also the in-game menu's header (InGameMenu.swift)
    if let i = UIImage(named: "AppIcon") { return i }
    guard let icons = info("CFBundleIcons") as? [String: Any], let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
          let files = primary["CFBundleIconFiles"] as? [String], let last = files.last else { return nil }
    return UIImage(named: last)
}

/// DM_SAVE_SYNC from an env file or the launch environment wins over the folder picked here (CloudSaves.m dm_cloud_saves_env): the row shows it, fixed
private let cloudOverride: String? = {
    let env = ProcessInfo.processInfo.environment
    let keys = ((env["DM_ENV_FILE_KEYS"] ?? "") + " " + (env["DM_ENV_LAUNCH_KEYS"] ?? "")).split(separator: " ")
    return keys.contains("DM_SAVE_SYNC") ? env["DM_SAVE_SYNC"] : nil
}()

/// Cloud saves: an iCloud Drive folder shared with the Mac app (chosen in its settings window's Cloud saves too). The host brings the save in from there when the game starts
/// and sends it there after each save (dm/host/save_sync.h); the folder is a bookmark (CloudSaves.m).
@MainActor private final class CloudSavesState: ObservableObject {
    @Published var folder = ""
    @Published var container = ""   // automatic iCloud's folder (CloudSaves.h): empty when the build has no iCloud container or iCloud is off
    @Published var auto = true
    @Published var note = ""
    @Published var picking = false
    func refresh() {
        var stale: ObjCBool = false
        folder = dm_cloud_saves_path(&stale) ?? ""
        container = dm_cloud_container_path() ?? ""
        auto = dm_cloud_auto()
        if stale.boolValue && folder.isEmpty { note = String(localized: "The folder chosen before can no longer be read (the app is signed differently now). Choose it again.") }
    }
    /// No folder picked, automatic iCloud on and available: the game syncs through the app's iCloud container
    var usingICloud: Bool { folder.isEmpty && auto && !container.isEmpty }
    /// The folder the save syncs through at Play, as dm_cloud_saves_env sets DM_SAVE_SYNC: the game's Mods and Cheats are beside it (GameExtras.swift). nil: none
    var inUse: String? {
        if let o = cloudOverride { return o.hasPrefix("/") ? o : nil }
        return !folder.isEmpty ? folder : usingICloud ? container : nil
    }
    var on: Bool { !folder.isEmpty || usingICloud }
    var offersICloud: Bool { cloudOverride == nil && !container.isEmpty && !usingICloud }
    func turnOff() { dm_clear_cloud_saves(); dm_cloud_set_auto(false); refresh(); note = "" }
    func useICloud() { dm_clear_cloud_saves(); dm_cloud_set_auto(true); refresh(); note = String(localized: "Saved. The game syncs through iCloud when you press Play.") }
    var status: String {
        if let o = cloudOverride { return o == "0" || o.isEmpty ? String(localized: "Off") : o == "icloud" ? String(localized: "icloud (the Mac's iCloud Drive: off here)") : o }
        return !folder.isEmpty ? (folder as NSString).lastPathComponent : usingICloud ? String(localized: "iCloud (automatic)") : String(localized: "Off")
    }
}

/// The Cloud saves row of the main page: what the save syncs through, and the buttons that change it (each one a controller's stop)
private struct CloudSavesRow: View {
    @ObservedObject var state: CloudSavesState
    let name: String
    let tint: GameTint
    let nav: LauncherNav
    /// Play's save check reads the folder in use until it returns (LauncherView.start): it is not changed meanwhile
    let checking: Bool

    private var explain: String {
        !state.container.isEmpty
            ? String(localized: "Saves sync through iCloud by themselves (iCloud Drive › AetherNX): on the Mac, choose that folder in the app's Cloud Saves. Or choose this game's folder in iCloud Drive › AetherNX (\(GameExtras.folderName(for: name))), which AetherNX on the Mac keeps: its mods and cheats then come with the save. The save comes in when the game starts and goes out after each save; a save that is replaced is kept in save-backups.")
            : String(localized: "Choose this game's folder in iCloud Drive › AetherNX (\(GameExtras.folderName(for: name))), which AetherNX on the Mac keeps: its mods and cheats then come with the save. Any folder in iCloud Drive works for the save, with the same one in the Mac app's Cloud Saves. The save comes in when the game starts and goes out after each save; a save that is replaced is kept in save-backups.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RowLabel(icon: "icloud", changed: cloudOverride == nil && state.on, changedHelp: String(localized: "Cloud saves on")) {
                HStack(spacing: 6) {
                    Text("Cloud saves").opacity(cloudOverride == nil ? 1 : 0.5)
                    InfoButton(title: String(localized: "Cloud saves"), text: explain)
                }
                Text(state.status).font(.footnote).foregroundStyle(.dim).lineLimit(2).truncationMode(.middle)
                if cloudOverride != nil {
                    Label("DM_SAVE_SYNC is set by an env file or at launch, so this start uses it.", systemImage: "lock.fill").font(.footnote).foregroundStyle(.dim)
                } else if !state.note.isEmpty {
                    Text(state.note).font(.footnote).foregroundStyle(.dim).fixedSize(horizontal: false, vertical: true)
                }
            }
            if cloudOverride == nil {
                HStack(spacing: 8) {
                    Button(state.folder.isEmpty ? "Choose Folder…" : "Choose Another Folder…") { state.picking = true }
                        .focusRing(nav.isFocused(.cloud), tint, radius: 8)
                        // The sheet sits on the button, not on a container: SwiftUI hands a container's modifiers to every row, so one tap presented a picker per row (LNPANDY/NX2Apple#315).
                        .sheet(isPresented: $state.picking) {
                            // It opens at the game's own folder in iCloud Drive › AetherNX, where its save, mods and cheats are (GameExtras.suggestedFolder). What the picker does with a
                            // folder that is not there (a game Studio names otherwise) is not checked on a device yet: the player can still go to any folder from it
                            DocumentPicker(types: [.folder], directory: GameExtras.suggestedFolder(gameName: name)) { url in
                                state.picking = false
                                if dm_store_cloud_saves(url) { state.note = String(localized: "Saved. The game uses this folder when you press Play."); state.refresh() }
                                else { state.note = String(localized: "That folder could not be remembered. Try a different one.") }
                            } onCancel: { state.picking = false }
                        }
                    if state.offersICloud {
                        Button("Use iCloud Automatically") { state.useICloud() }.focusRing(nav.isFocused(.cloudAuto), tint, radius: 8)
                    }
                    if state.on {
                        Button("Turn Off", role: .destructive) { state.turnOff() }.focusRing(nav.isFocused(.cloudOff), tint, radius: 8)
                    }
                }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(checking)
                .padding(.leading, 30)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(LauncherFocus.cloud.scrollID)
    }
}

/// The app's dm folder (a game of several programs, main.m: the running program's dm/p<N>): its launcher.json, and main's rewriter table with the build ID
func appDMFolder() -> URL? {
    getenv("DM_APP_DM").map { URL(fileURLWithPath: String(cString: $0)) } ?? Bundle.main.resourceURL?.appendingPathComponent("dm")
}

/// The main module's build ID, which names its cheat file (GameExtras.buildID)
private let mainBuildID: String? = appDMFolder().flatMap { GameExtras.buildID(fixups: $0.appendingPathComponent("main.fixups.tsv").path) }

/// Mods and cheats: the game's folder beside the cloud save (GameExtras.swift), as Play will use it. Read off the main thread when the launcher shows, when
/// the cloud folder changes and when the app comes back to the front (the player may have changed them in AetherNX Companion meanwhile)
@MainActor private final class GameExtrasState: ObservableObject {
    @Published var folder: GameExtras.Folder?
    @Published var cloud: String?
    private var reads = 0
    func refresh(cloud: String?) {
        self.cloud = cloud
        reads += 1
        let mine = reads, tid = String(cString: dm_save_title()), build = mainBuildID
        guard let cloud else { folder = nil; return }
        DispatchQueue.global(qos: .utility).async {
            let f = GameExtras.read(cloud: cloud, titleID: tid, buildID: build, fetch: true)   // asks iCloud for what it listed only, so Play finds it
            DispatchQueue.main.async { if self.reads == mine { self.folder = f } }
        }
    }
}

/// What Play uses from the game's folder: each mod, highest priority first, and the cheats. Shown, not changed here: AetherNX on the Mac and AetherNX
/// Companion turn them on and off (Mods/mods.json, Cheats/<build ID>.enabled), and the change applies at the next Play
private struct GameExtrasBox: View {
    @ObservedObject var state: GameExtrasState
    let titleID: String

    var body: some View {
        if let f = state.folder, let cloud = state.cloud {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    BoxTitle(text: String(localized: "Mods and Cheats")).fixedSize()
                    InfoButton(title: String(localized: "Mods and Cheats"), text: String(localized: "Turn them on and off in AetherNX on the Mac or in AetherNX Companion: they apply at the next Play."))
                    Spacer(minLength: 0)
                }
                Box {
                    if f.mods.isEmpty { line(icon: "shippingbox", String(localized: "Mods"), f.hasMods ? String(localized: "None") : String(localized: "No Mods folder"), on: false) }
                    ForEach(f.mods, id: \.name) { m in line(icon: "shippingbox", m.name, status(m, f), on: m.used && !f.stateWaiting) }
                    line(icon: "wand.and.stars", String(localized: "Cheats"), cheats(f), on: f.cheatFile != nil && !f.cheatsOff && !f.cheatWaiting)
                }
                Text(footer(f, cloud: cloud)).font(.footnote).foregroundStyle(.dim).padding(.horizontal, 10).fixedSize(horizontal: false, vertical: true)
            }
            .id("extras")
        }
    }

    private func line(icon: String, _ name: String, _ value: String, on: Bool) -> some View {
        HStack(spacing: 12) {
            RowLabel(icon: icon) { Text(name).lineLimit(1).truncationMode(.middle) }
            Spacer(minLength: 8)
            Text(value).foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.dim)).multilineTextAlignment(.trailing)
        }
    }

    private func status(_ m: GameExtras.Mod, _ f: GameExtras.Folder) -> String {
        if m.romfs == nil { return m.hasCode ? String(localized: "Code patches: added by the Mac") : String(localized: "No romfs folder") }
        if f.stateWaiting { return String(localized: "Waiting for iCloud") }
        if m.off { return String(localized: "Off") }
        if m.waiting > 0 { return String(localized: "Downloading (\(m.waiting) files)") }
        if m.hasColon { return String(localized: "Not used: “:” in its path") }
        return m.hasCode && !GameOnline.hasCodePatches() ? String(localized: "On (files only)") : String(localized: "On")
    }

    private func cheats(_ f: GameExtras.Folder) -> String {
        guard f.cheats != nil else { return String(localized: "No Cheats folder") }
        if f.cheatsOff { return String(localized: "Off") }
        guard f.cheatFile != nil else { return mainBuildID == nil ? String(localized: "Build unknown") : String(localized: "None for this version") }
        if f.cheatWaiting { return String(localized: "Downloading") }
        return f.cheatsOn == 1 ? String(localized: "1 on") : String(localized: "\(f.cheatsOn) on")
    }

    private func footer(_ f: GameExtras.Folder, cloud: String) -> String {
        var t = [String(localized: "From \(GameExtras.displayName(f.base)).")]   // one sentence each, so each has its translation
        if let up = GameExtras.gameFolderAbove(cloud, titleID: titleID) {
            t.append(String(localized: "This is the save's own folder inside \(GameExtras.displayName(up)): choose that one in Cloud Saves to bring the game's mods and cheats too."))
        }
        if f.stateWaiting { t.append(String(localized: "mods.json is not on this iPhone yet: no mod is used until iCloud brings it.")) }
        if f.stateUnread { t.append(String(localized: "mods.json cannot be read, so every mod is on.")) }
        if !f.mods.isEmpty { t.append(String(localized: "Mods higher in the list win when two change the same file.")) }
        if f.cheatFile != nil, let b = mainBuildID { t.append(String(localized: "Cheats: \(b).txt; they change data only on the iPhone.")) }
        return t.joined(separator: " ")
    }
}

/// UIDocumentPickerViewController for a folder, in the two callbacks a SwiftUI sheet wants.
private struct DocumentPicker: UIViewControllerRepresentable {
    var types: [UTType] = [.folder]
    /// Where it opens; nil: where it was last
    var directory: URL?
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // .open (not .import): the folder stays where it is and the bookmark keeps pointing at it.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.directoryURL = directory
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onCancel: onCancel) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        let onCancel: () -> Void
        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick; self.onCancel = onCancel
        }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { onPick(url) } else { onCancel() }
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onCancel() }
    }
}

private struct LauncherView: View {
    @ObservedObject var m: LauncherModel
    /// Why the settings list could not be read (dm/launcher.json damaged): the screen says so and Play starts the game with its tested defaults
    let problem: String?
    let play: () -> Void
    /// Back to AetherNX Companion, which holds the game; nil in the game's own app
    var leave: (() -> Void)?

    @StateObject private var nav = LauncherNav()
    @StateObject private var controllers = ControllerListModel()
    @StateObject private var cloud = CloudSavesState()
    @StateObject private var extras = GameExtrasState()
    @ObservedObject private var online = GameOnline.shared
    @State private var memory = os_proc_available_memory()
    @State private var page: String?   // the group of settings that is open (a section of the list, or `filesPage`); nil: the main page
    @State private var checking = false
    @State private var connecting = false   // Play asks Nextendo for what the game needs online (GameOnline.prepare)
    @State private var offlineReason: String?   // why the game would start offline: the player picks
    @State private var check = 0   // which Play the running check is for: one the player went on from without it is dropped
    @State private var report: SaveSyncReport?
    @State private var asking: SaveSyncReport.Step?
    // a controller's step on the user row, its A on the peers field and on the prewarm list's Update
    @State private var userNudge = 0
    @State private var editPeers = 0
    @State private var prewarmRun = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    private static let publisher: String? = LauncherPublisher.read()
    private let icon = appIcon()
    private let look = GameLook.current
    private var tint: GameTint { look.tint }
    private let name = (info("CFBundleDisplayName") as? String) ?? (info("CFBundleName") as? String) ?? String(localized: "Game")
    private let version = (info("CFBundleShortVersionString") as? String) ?? ""

    private var basicRows: [Setting] { m.settings.filter { $0.basic && m.visible($0) } }

    /// The page of the env files, which only a game that has some shows
    private static let filesPage = "Env files"
    /// The groups with a page: the list's sections with a setting that is not on the main page, and those with something else on theirs
    private var groups: [String] {
        let others = m.sections(basic: false)
        var g = settingsSections.filter { others.contains($0) || $0 == "Controls" || $0 == "Performance" }
        if !EnvFiles.read.isEmpty { g.append(Self.filesPage) }
        return g
    }
    private var settingsSections: [String] {
        var g = m.sections
        for own in ["Controls", "Performance"] where !g.contains(own) { g.append(own) }
        return g
    }
    private func groupTitle(_ g: String) -> String { g == Self.filesPage ? String(localized: "Env files") : Setting.text(g) }
    /// The first settings of a group, under its name
    private func groupDetail(_ g: String) -> String {
        g == Self.filesPage ? "env.txt" : m.rows(in: g, basic: false).prefix(4).map(\.label).joined(separator: ", ")
    }

    /// A page's stops for a controller, in screen order
    private func pageOrder(_ g: String) -> [LauncherFocus] {
        var o: [LauncherFocus] = [.back]
        for row in m.rows(in: g, basic: false) where !m.fixed.contains(row.env) {
            o.append(.row(row.env))
            if row.env == "DM_LDN", m.values["DM_LDN"] == "lan", !m.fixed.contains("DM_LAN_PEERS") { o.append(.lanPeers) }
        }
        if g == "Controls", !controllers.merge { o += controllers.rows.filter { $0.player >= 0 }.map { .controller($0.id) } }
        if g == "Performance" {
            if PrewarmManifestUpdate.available { o.append(.prewarmUpdate) }
            if PrewarmUpload.available { o.append(.prewarmUpload) }
        }
        return o
    }

    private var mainOrder: [LauncherFocus] {
        var o: [LauncherFocus] = leave == nil ? [.play] : [.play, .leave]
        for row in basicRows where !m.fixed.contains(row.env) {
            o.append(.row(row.env))
            if row.env == "DM_LDN", m.values["DM_LDN"] == "lan", !m.fixed.contains("DM_LAN_PEERS") { o.append(.lanPeers) }
        }
        o += groups.map { .group($0) }
        if m.changed { o.append(.reset) }
        if AccountUsers.fixedEnvValue() == nil { o.append(.user) }
        if cloudOverride == nil {
            o.append(.cloud)
            if cloud.offersICloud { o.append(.cloudAuto) }
            if cloud.on { o.append(.cloudOff) }
        }
        o.append(.online)
        if online.isOn { o.append(.onlineAccount) }
        o += SupportLink.allCases.map { .support($0.rawValue) }
        return o
    }

    private func openPage(_ g: String) {
        if reduceMotion { page = g } else { withAnimation(.snappy(duration: 0.24, extraBounce: 0)) { page = g } }
        if nav.active { nav.focus = .back }
    }

    private func closePage() {
        let was = page
        if reduceMotion { page = nil } else { withAnimation(.snappy(duration: 0.24, extraBounce: 0)) { page = nil } }
        if nav.active, let was { nav.focus = .group(was) }
    }

    /// The game starts with these settings and controller choices; with online play on, once Nextendo has answered (GameOnline.prepare), or offline when the player says so
    private func launch() {
        controllers.merge = m.values["DM_PAD_MERGE"] == "1"; controllers.apply()
        guard online.isOn else { play(); return }
        connecting = true
        Task { @MainActor in
            let start = await online.prepare()
            connecting = false
            if case .offline(let why) = start { offlineReason = why } else { play() }
        }
    }

    /// Nextendo's sign-in page in the system's sheet, sharing the browser's sign-in to nextendo.network; its answer comes back to aethernx://oauth/callback
    private func signInOnline() {
        Task { @MainActor in
            await online.signIn { url in
                try await webAuthenticationSession.authenticate(using: url, callback: .customScheme(Nextendo.callbackScheme), preferredBrowserSession: .shared, additionalHeaderFields: [:])
            }
        }
    }

    private func isAsking(_ step: SaveSyncReport.Step) -> Binding<Bool> {
        Binding(get: { asking == step }, set: { if !$0 && asking == step { asking = nil } })
    }

    /// Play, once the cloud's save is compared with this iPhone's (save_sync_report_user, SaveSyncReport): a save that changed on both sides is the player's pick, not the
    /// newer file's, and a cloud save that did not come is said so before the game starts without it.
    private func start() {
        guard !checking, !connecting else { return }
        dm_cloud_saves_env()   // DM_SAVE_SYNC from the picked folder, as the game's mount will read it (front_ios.m calls it again at the start)
        let folder = getenv("DM_SAVE_SYNC").map { String(cString: $0) }
        guard let folder, SaveSyncReport.syncEnabled(folder) else { go(nil); return }   // cloud saves off: nothing to compare
        check += 1; checking = true; asking = nil
        let mine = check
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Self.compare(folder: folder)
            DispatchQueue.main.async {
                guard checking, check == mine else { return }   // the player played without it
                checking = false
                switch SaveSyncReport.step(r) {
                case .play(let choice): go(choice)
                case let step: report = r; asking = step
                }
            }
        }
    }

    /// Blocks while the cloud's file downloads (SaveSyncReport.waitMs at most): the chosen user's save (AccountUsers) against its own file in the cloud folder.
    /// nil: no report (the host then decides as it always did)
    private static func compare(folder: String) -> SaveSyncReport? {
        // getenv, not ProcessInfo.environment: main.m sets DM_SAVE and applies env.txt after that snapshot
        let slot = AccountUsers.effectiveSlot()
        guard let save = AccountUsers.saveDir(slot: slot) else { fputs("launcher: save sync: no DM_SAVE\n", stderr); return nil }
        var buf = [CChar](repeating: 0, count: 1024)
        let r = save.withCString { savePtr in
            folder.withCString { save_sync_report_user(savePtr, dm_save_title(), $0, Int32(slot), SaveSyncReport.waitMs, &buf, buf.count) }   // the folder start read, not one changed since
        }
        guard r == 0 else {
            fputs("launcher: save sync: no report on \(save)\n", stderr)
            return nil
        }
        let line = String(cString: buf)
        fputs("launcher: save sync: \(line)\n", stderr)
        return SaveSyncReport(line: line)
    }

    private func go(_ choice: String?) {
        asking = nil
        AccountUsers.applyToEnv()
        if let choice { setenv("DM_SAVE_SYNC_CHOICE", choice, 1); fputs("launcher: DM_SAVE_SYNC_CHOICE=\(choice)\n", stderr) }
        launch()
    }

    var body: some View {
        GeometryReader { geometry in
            // Landscape: the game's tile, name and Play on the left third, the settings beside them; upright (Rotation, an iPad turned), the game above the settings
            if geometry.size.width >= geometry.size.height {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        leaveButton
                        GeometryReader { room in
                            ScrollView { header(icon: 96).padding(.horizontal, 16).padding(.bottom, 16).frame(minHeight: room.size.height) }.scrollBounceBehavior(.basedOnSize)
                        }
                    }
                    .frame(width: geometry.size.width / 3)
                    settingsPane.frame(width: geometry.size.width * 2 / 3)
                }
            } else {
                VStack(spacing: 0) {
                    leaveButton
                    header(icon: 72).padding(.horizontal, 16).padding(.vertical, 12)
                    settingsPane
                }
            }
        }
        .background { LookBackdrop(art: icon) }
        .wearing(look)
        .onAppear {
            cloud.refresh()   // resolves the picked folder, holding its scope (CloudSaves.m), before its game folder is read
            extras.refresh(cloud: cloud.inUse)
            nav.order = { page.map(pageOrder) ?? mainOrder }
            nav.play = start
            nav.back = { if page != nil { closePage(); return true }; return false }
            nav.adjust = { f, d in
                switch f {
                case .controller(let id): controllers.step(id, d)
                case .row(let e): if let s = m.settings.first(where: { $0.env == e }) { m.step(s, by: d) }
                case .user: if AccountUsers.step(by: d) { userNudge += 1 }
                default: break
                }
            }
            nav.activate = activate
            if let v = m.values["DM_ROTATION"] { dm_rotation_set(v) }   // Rotation turns the screen as soon as it is picked, before Play (front_ios.m dm_rotation_set)
            LanPlay.follow(m)   // LAN play's discovery, which asks for local network access, as soon as the saved choice shows
            if dm_take_play_link() { start() }   // the app was opened by aethernx-<title ID>://play (front_ios.m front_ios_open_url)
        }
        .onChange(of: m.values["DM_ROTATION"]) { _, v in if let v { dm_rotation_set(v) } }
        .onChange(of: asking != nil || offlineReason != nil) { _, asks in if asks { dm_rotation_choosing() } }   // a Play by link stopped at a question
        .onChange(of: m.values["DM_LDN"] ?? "") { _, _ in LanPlay.follow(m) }
        .task { await nav.run() }
        .onChange(of: m.values["DM_PAD_MERGE"]) { _, v in controllers.merge = v == "1"; controllers.refresh() }
        .task {
            controllers.merge = m.values["DM_PAD_MERGE"] == "1"
            while !Task.isCancelled { controllers.refresh(); try? await Task.sleep(for: .seconds(1)) }
        }
        .task {
            while !Task.isCancelled {
                memory = os_proc_available_memory()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("DMCloudContainerResolved"))) { _ in cloud.refresh() }   // automatic iCloud became known
        .onChange(of: cloud.inUse) { _, folder in extras.refresh(cloud: folder) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in extras.refresh(cloud: cloud.inUse) }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("DMPlayLink"))) { _ in if dm_take_play_link() { start() } }   // aethernx-<title ID>://play while the launcher shows
        .alert("Play Offline?", isPresented: Binding(get: { offlineReason != nil }, set: { if !$0 { offlineReason = nil } }), presenting: offlineReason) { _ in
            Button("Play Offline") { offlineReason = nil; play() }   // the settings and controllers are in place already (launch)
            Button("Cancel", role: .cancel) {}
        } message: { Text($0) }
        .confirmationDialog(SaveSyncReport.chooseTitle, isPresented: isAsking(.choose), titleVisibility: .visible, presenting: report) { r in
            Button(r.localLabel(here: "iPhone")) { go(r.localChoice) }
            Button(r.cloudLabel) { go(r.cloudChoice) }
            Button("Cancel", role: .cancel) {}
        } message: { r in Text(r.chooseMessage(here: "iPhone")) }
        .confirmationDialog(SaveSyncReport.unreadableTitle, isPresented: isAsking(.unreadable), titleVisibility: .visible, presenting: report) { r in
            Button("Play This iPhone's Save") { go("offline") }   // the mount does not wait for the cloud again
            Button("Try Again") { DispatchQueue.main.async { start() } }
            Button("Cancel", role: .cancel) {}
        } message: { r in Text(r.unreadableMessage(here: "iPhone")) }
        .confirmationDialog(SaveSyncReport.missingTitle, isPresented: isAsking(.missing), titleVisibility: .visible, presenting: report) { r in
            Button("Try Again") { DispatchQueue.main.async { start() } }
            Button("Play Without Sending") { go("offline") }   // this iPhone's save, not sent: the next start compares again
            Button(r.sendLabel(here: "iPhone"), role: .destructive) { go(r.localChoice) }   // local:none
            Button("Cancel", role: .cancel) {}
        } message: { r in Text(r.missingMessage(here: "iPhone")) }
    }

    private func activate(_ f: LauncherFocus) {
        switch f {
        case .controller(let id): controllers.step(id, 1)
        case .row(let e):
            guard let s = m.settings.first(where: { $0.env == e }), s.kind != "range" else { return }
            m.step(s, by: s.kind == "toggle" ? (m.value(s) == s.onValue ? -1 : 1) : 1)
        case .user: if AccountUsers.step(by: 1) { userNudge += 1 }
        case .group(let g): openPage(g)
        case .back: closePage()
        case .leave: if !checking, !connecting { leave?() }
        case .reset: m.reset()
        case .cloud: if !checking { cloud.picking = true }
        case .cloudOff: if !checking { cloud.turnOff(); nav.focus = .cloud }
        case .cloudAuto: if !checking { cloud.useICloud(); nav.focus = .cloud }
        case .lanPeers: editPeers += 1
        case .prewarmUpdate: prewarmRun += 1
        case .prewarmUpload: PrewarmUpload.setEnabled(!PrewarmUpload.enabled)
        case .support(let e): if let l = SupportLink(rawValue: e) { openURL(l.url) }
        case .online: online.setOn(!online.isOn)
        case .onlineAccount:
            guard !online.busy else { return }
            if online.session != nil { Task { await online.signOut() } } else { signInOnline() }
        default: break
        }
    }

    /// The way back, at the top of the screen as in the Companion's own pages. The choices made here are kept, as Play keeps them
    @ViewBuilder private var leaveButton: some View {
        if let leave {
            HStack {
                Button(action: leave) { Label("Library", systemImage: "chevron.left").frame(minHeight: 44).contentShape(.rect) }
                    .buttonStyle(.plain).foregroundStyle(look.link)
                    .focusRing(nav.isFocused(.leave), tint, radius: 8)
                    .disabled(checking || connecting)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
        }
    }

    private func header(icon size: CGFloat) -> some View {
        let edge: HorizontalAlignment = look.name == .neoJapanese ? .leading : .center   // the magazine sets its titles at the margin
        return VStack(alignment: edge, spacing: size > 72 ? 14 : 8) {
            LookTile(art: icon, side: size).padding(.vertical, 6).padding(.leading, edge == .leading ? 8 : 0)
            Text(name).font(look.title(size > 72 ? 27 : 24)).multilineTextAlignment(edge == .leading ? .leading : .center).lineLimit(3).accessibilityAddTraits(.isHeader)
            Text(launcherByline(publisher: Self.publisher, version: version)).font(.callout).foregroundStyle(.dim).lineLimit(1)
            playButton
            PadHint(nav: nav)
        }
        .frame(maxWidth: .infinity, alignment: edge == .leading ? .leading : .center)
        .id(LauncherFocus.play.scrollID)
    }

    @ViewBuilder private var playButton: some View {
        Button(action: start) {
            Label("Play", systemImage: "play.fill").frame(maxWidth: 200)
        }
        .buttonStyle(LookPlayStyle())
        .keyboardShortcut(.defaultAction)   // Return on an iPad keyboard, as in the Mac window
        .focusCapsule(nav.isFocused(.play), tint)
        .accessibilityHint("Starts the game with these settings")
        .disabled(checking || connecting)
        if checking {   // the cloud save is being compared (start)
            VStack(spacing: 6) {
                HStack(spacing: 6) { ProgressView(); Text("Checking the cloud save…").font(.callout).foregroundStyle(.dim) }
                Button("Play Without It") { check += 1; checking = false; go("offline") }.font(.callout)   // the check still reads the folder: the cloud buttons stay off until the game starts
            }
        }
        if connecting { HStack(spacing: 6) { ProgressView(); Text("Connecting to Nextendo…").font(.callout).foregroundStyle(.dim) } }
    }

    private var settingsPane: some View {
        ZStack {
            if let page {
                groupPage(page)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing)))
            } else {
                mainPage
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .leading)))
            }
        }
        .mask { Rectangle().ignoresSafeArea() }   // the pages slide past the edge of their pane, and scroll under the home indicator
    }

    /// Scrolls to what a controller focuses
    private func following<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        ScrollViewReader { proxy in
            ScrollView { content() }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: nav.focus) { _, f in
                    guard let f else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(f.scrollID, anchor: .center) }
                }
        }
    }

    private var mainPage: some View {
        following {
            VStack(spacing: 12) {
                if let problem {
                    Box {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("This app's settings list cannot be read.")
                                Text("Play starts the game with its tested defaults. Packing the game again restores the list. (\(problem))").font(.footnote).foregroundStyle(.dim)
                            }
                        } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(look.warning) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    BoxTitle(text: String(localized: "Main settings"), first: true)
                    Box { rows(basicRows) }
                    BoxTitle(text: String(localized: "More settings"))
                    Box(inset: false) {
                        ForEach(groups, id: \.self) { g in
                            GroupRow(icon: GroupSymbols.all[g] ?? "doc.text", title: groupTitle(g), detail: groupDetail(g), changed: AdvancedSettingsContent.changedCount(m, in: g),
                                     focused: nav.isFocused(.group(g))) { openPage(g) }
                                .id(LauncherFocus.group(g).scrollID)
                        }
                    }
                    if m.changed { ResetSettings(m: m, nav: nav, tint: tint) }
                    BoxTitle(text: String(localized: "Player and saves"))
                    Box {
                        AccountUserRow(checking: checking, focused: nav.isFocused(.user), tint: tint, nudge: userNudge)
                        CloudSavesRow(state: cloud, name: name, tint: tint, nav: nav, checking: checking)
                    }
                }
                GameExtrasBox(state: extras, titleID: String(cString: dm_save_title()))
                OnlineBox(online: online, tint: tint, focused: nav.isFocused(.online), accountFocused: nav.isFocused(.onlineAccount), signIn: signInOnline)
                SupportBox(tint: tint) { nav.isFocused(.support($0.rawValue)) }
            }
            .padding(.horizontal, 16).padding(.vertical, 16)
        }
    }

    @ViewBuilder private func rows(_ settings: [Setting]) -> some View {
        ForEach(settings) { row in
            SettingLine(row, m, focused: nav.isFocused(.row(row.env)), tint: tint).equatable()
            if row.env == "DM_LDN", m.values["DM_LDN"] == "lan" { LanPeersRow(m: m, focused: nav.isFocused(.lanPeers), tint: tint, edit: editPeers) }
        }
    }

    /// One group of settings, with what belongs to it besides: the connected controllers under Controls; the prewarm list and the memory under Performance
    private func groupPage(_ g: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: closePage) {
                    Label("Back", systemImage: "chevron.left").frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).foregroundStyle(look.link)
                .focusRing(nav.isFocused(.back), tint, radius: 8)
                .accessibilityLabel("Back to game settings")
                Text(groupTitle(g)).font(look.title(20)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .overlay(alignment: .bottom) { Rectangle().fill(look.boxLine).frame(height: 1) }
            following {
                VStack(alignment: .leading, spacing: 8) {
                    if g == Self.filesPage { EnvFilesBoxes(m: m) }
                    let settings = m.rows(in: g, basic: false)
                    if !settings.isEmpty { Box { rows(settings) } }
                    if g == "Controls" {
                        HStack(spacing: 6) {
                            BoxTitle(text: String(localized: "Connected controllers")).fixedSize()
                            InfoButton(title: String(localized: "Connected controllers"), text: String(localized: "The controllers this device sees. Choose which player each one is."))
                            Spacer(minLength: 0)
                        }
                        ConnectedControllers(controllers: controllers, tint: tint) { nav.isFocused(.controller($0)) }
                    }
                    if g == "Performance" { performanceExtras }
                }
                .padding(16)
            }
        }
    }

    @ViewBuilder private var performanceExtras: some View {
        if PrewarmManifestUpdate.available || PrewarmUpload.available {
            Box {
                if PrewarmManifestUpdate.available { PrewarmManifestRow(focused: nav.isFocused(.prewarmUpdate), tint: tint, run: prewarmRun) }   // this game's prewarm list from AetherNX's repository
                if PrewarmUpload.available { PrewarmUploadRow(focused: nav.isFocused(.prewarmUpload), tint: tint) }   // a build packed with a prewarm inbox (dm/services/prewarm-inbox): none by default
            }
        }
        if memory > 0 {   // what the system leaves this app now: a large game needs the Increased Memory Limit entitlement
            Box {
                HStack(spacing: 12) {
                    RowLabel(icon: "memorychip") {
                        HStack(spacing: 6) {
                            Text("Memory available")
                            InfoButton(title: String(localized: "Memory available"), text: String(localized: "How much memory the system leaves to this game now. Closing other apps can free some."))
                        }
                    }
                    Spacer(minLength: 8)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(memory), countStyle: .memory)).monospacedDigit().foregroundStyle(.dim)
                }
            }
        }
    }
}

// DM_ROMFS_OVERLAY and DM_CHEATS from the game's folder beside the cloud save that DM_SAVE_SYNC names (GameExtras.swift): front_ios.m startGame calls it after
// dm_cloud_saves_env, with or without the launcher, before the host's cheats and RomFS mount read them. The picked folder's security scope covers the game's
// folder, which is it or inside it, and CloudSaves.m holds it for the session
@_cdecl("dm_game_extras_env")
public func dmGameExtrasEnv() {
    GameExtras.apply(cloud: getenv("DM_SAVE_SYNC").map { String(cString: $0) }, titleID: String(cString: dm_save_title()), buildID: mainBuildID)
}

// aethernx-<title ID>://play (front_ios.m front_ios_open_url): whether the link asks to press Play
@_cdecl("dm_link_plays")
public func dmLinkPlays(_ link: UnsafePointer<CChar>) -> Bool { GameExtras.linkPlays(String(cString: link)) }

// Shows the launcher over the root view controller and calls done once the settings are in the environment; false (done is not called) when there is no launcher
@_cdecl("dm_show_launcher")
public func dmShowLauncher(_ viewController: UnsafeMutableRawPointer, _ done: @convention(c) () -> Void) -> Bool {
    // a game of several programs (main.m): the running program's settings, in its dm/p<N>
    guard let url = appDMFolder()?.appendingPathComponent("launcher.json"), let data = try? Data(contentsOf: url) else { return false }   // packed without settings: nothing to choose
    let env = ProcessInfo.processInfo.environment
    var settings: [Setting] = [], problem: String?
    do { settings = try JSONDecoder().decode(SettingsFile.self, from: data).settings }
    catch { problem = "dm/launcher.json: \(error.localizedDescription)"; fputs("[RED] launcher: \(problem!)\n", stderr) }
    if problem == nil && settings.isEmpty { return false }
    if env["DM_LAUNCHER"] == "0" {
        fputs("launcher: off (DM_LAUNCHER=0)\n", stderr)
        if problem == nil { LauncherModel(settings).apply(persist: false) }   // the saved choices, else the tested defaults, without storing anything
        AccountUsers.applyToEnv()   // the user chosen before, as Play would
        return false
    }
    let parent = Unmanaged<UIViewController>.fromOpaque(viewController).takeUnretainedValue()
    let model = LauncherModel(settings)
    var host: UIViewController?
    let leave: () -> Void = {
        guard host != nil else { return }
        host = nil
        model.apply()   // the choices are kept, as at Play
        LanPlay.stop()
        dm_leave()
    }
    let view = LauncherView(m: model, problem: problem, play: {
        guard let h = host else { return }
        model.apply()
        LanPlay.finish()
        host = nil
        h.dismiss(animated: false) { done() }
    }, leave: dm_can_leave() ? leave : nil)
    let h = DmHostingController(rootView: view)
    h.modalPresentationStyle = .fullScreen
    h.overrideUserInterfaceStyle = GameLook.current.isDark ? .dark : .light
    host = h
    parent.present(h, animated: false)
    fputs("launcher: \(settings.count) settings shown\(problem == nil ? "" : " (the settings list cannot be read)")\n", stderr)
    return true
}
