// Mac app launcher: the settings window shown before the game starts, in the launcher's own process (launcher.c calls dm_mac_launcher before it starts the host). Its settings come from the
// app's Resources/dm/launcher.json (dm/games/settings.py with SETTINGS_PLATFORM=mac); the model and the Switch-style card/row components are shared with the iOS launcher
// (dm/ios/Sources/LauncherSettings.swift, LauncherRow.swift), and so is the store: launcher.<VAR> in the app's preferences, which LauncherModel reads on both windowed and no-window launches
// (docs/frontends.md, Saved choices). Basic settings (level basic), the user, Cloud saves, the prewarm list and the support links sit on the main page under a Switch-style game header, and
// infrequent settings, the connected controllers and the env files in use sit in a secondary Advanced settings page. Play puts the settings into this process's environment, which the host
// inherits; Quit, closing the window or ⌘Q ends the app without the game. "Show this window at launch" off: no window unless Option is held at launch, and LauncherModel applies the saved
// choices and launcher.json defaults without saving. The window never takes focus by itself: an app opened in the background (open -g) keeps its window behind until the player switches to it.
// A game controller moves through the window as through the iPhone's screen (LauncherNav).
import AppKit
import AVFAudio
import CoreAudio
import QuartzCore
import SwiftUI

private func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

/// The host's comparison of the two saves (dm/host/save_sync.c). This launcher links save_sync.o but imports no C header (pack_app.py builds it with swiftc and no bridging
/// header), so the symbol is declared here.
@_silgen_name("save_sync_report_user")
private func save_sync_report_user(_ save: UnsafePointer<CChar>, _ title: UnsafePointer<CChar>, _ folder: UnsafePointer<CChar>?, _ user: Int32, _ waitMs: Int32,
                                   _ out: UnsafeMutablePointer<CChar>, _ n: Int) -> Int32

/// Cloud saves before Play: this Mac's save against the cloud's (SaveSyncReport, shared with the iPhone launcher), and the question it needs, as alerts.
/// It runs with the window's Play and, with the window off, before dmMacLauncher returns; DM_LAUNCHER=0 asks nothing (the host takes the newer save).
enum SaveCheck {
    enum Outcome { case play(String?), retry, cancel }

    /// The folder as launcher.c will pass it (cloud_saves_folder, dm_mac_resolve_cloud_folder): DM_SAVE_SYNC from the launch environment or an env file, else the window's route; "" or "0" = off.
    static func effectiveFolder(defaults: UserDefaults = .standard) -> String {
        getenv("DM_SAVE_SYNC").map { String(cString: $0) } ?? MacCloudRoute.current(defaults: defaults).active
    }

    /// Blocks while the cloud's file comes (SaveSyncReport.waitMs at most): call it off the main thread. The chosen user's save (AccountUsers) against its own file in the cloud folder.
    /// nil: no report (sync is then left to the host as before)
    static func report(folder: String? = nil, defaults: UserDefaults = .standard) -> SaveSyncReport? {
        // getenv, not ProcessInfo.environment: launcher.c sets DM_SAVE and applies the env files in this process before the window
        let slot = AccountUsers.effectiveSlot(defaults: defaults)
        guard let save = AccountUsers.saveDir(slot: slot) else { fputs("launcher: save sync: no DM_SAVE\n", stderr); return nil }
        guard let id = info("DMTitleID"), !id.isEmpty else { fputs("launcher: save sync: no DMTitleID\n", stderr); return nil }
        let folder = folder ?? effectiveFolder(defaults: defaults)
        var buf = [CChar](repeating: 0, count: 1024)
        let r = save.withCString { savePtr in
            (folder.isEmpty ? "0" : folder).withCString { save_sync_report_user(savePtr, id, $0, Int32(slot), SaveSyncReport.waitMs, &buf, buf.count) }
        }
        let line = String(cString: buf)
        guard r == 0 else { fputs("launcher: save sync: no report on \(save)\n", stderr); return nil }
        fputs("launcher: save sync: \(line)\n", stderr)
        return SaveSyncReport(line: line)
    }

    /// The question the report needs, as a modal alert; `cancel` names the way back ("Cancel" to the window, "Quit" without one)
    static func ask(_ r: SaveSyncReport?, cancel: String) -> Outcome {
        switch SaveSyncReport.step(r) {
        case .play(let choice): return .play(choice)
        case .choose:
            guard let r else { return .play(nil) }
            let a = NSAlert()
            a.messageText = SaveSyncReport.chooseTitle
            a.informativeText = r.chooseMessage(here: "Mac")
            a.alertStyle = .warning
            a.addButton(withTitle: r.localLabel(here: "Mac"))
            a.addButton(withTitle: r.cloudLabel)
            a.addButton(withTitle: cancel)
            a.buttons[0].keyEquivalent = ""   // no default: Return must not pick a save (the newer is not always the one to keep)
            a.buttons[2].keyEquivalent = "\u{1b}"
            switch a.runModal() {
            case .alertFirstButtonReturn: return .play(r.localChoice)
            case .alertSecondButtonReturn: return .play(r.cloudChoice)
            default: return .cancel
            }
        case .missing:
            guard let r else { return .play(nil) }
            let a = NSAlert()
            a.messageText = SaveSyncReport.missingTitle
            a.informativeText = r.missingMessage(here: "Mac")
            a.alertStyle = .warning
            a.addButton(withTitle: String(localized: "Try Again"))
            a.addButton(withTitle: String(localized: "Play Without Sending"))
            a.addButton(withTitle: r.sendLabel(here: "Mac"))
            a.addButton(withTitle: cancel)
            a.buttons[2].hasDestructiveAction = true
            a.buttons[3].keyEquivalent = "\u{1b}"
            switch a.runModal() {
            case .alertFirstButtonReturn: return .retry
            case .alertSecondButtonReturn: return .play("offline")   // this Mac's save, not sent: the next start compares again
            case .alertThirdButtonReturn: return .play(r.localChoice)   // local:none
            default: return .cancel
            }
        case .unreadable:
            let a = NSAlert()
            a.messageText = SaveSyncReport.unreadableTitle
            a.informativeText = r?.unreadableMessage(here: "Mac") ?? ""
            a.addButton(withTitle: String(localized: "Play This Mac's Save"))
            a.addButton(withTitle: String(localized: "Try Again"))
            a.addButton(withTitle: cancel)
            a.buttons[2].keyEquivalent = "\u{1b}"
            switch a.runModal() {
            case .alertFirstButtonReturn: return .play("offline")   // the mount does not wait for the cloud again
            case .alertSecondButtonReturn: return .retry
            default: return .cancel
            }
        }
    }

    static func apply(_ choice: String?) {
        guard let choice else { return }
        setenv("DM_SAVE_SYNC_CHOICE", choice, 1)
        fputs("launcher: DM_SAVE_SYNC_CHOICE=\(choice)\n", stderr)
    }

    /// With the window off: the check and its question before the game, the app in front only while it asks. false: the player quit
    static func withoutWindow(defaults: UserDefaults = .standard) -> Bool {
        let folder = effectiveFolder(defaults: defaults)
        guard SaveSyncReport.syncEnabled(folder) else { return true }
        final class Box: @unchecked Sendable { let lock = NSLock(); var report: SaveSyncReport?; var waiting = false }
        let app = NSApplication.shared
        defer { app.setActivationPolicy(.prohibited) }
        while true {
            let box = Box(), sem = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async {
                let r = report(folder: folder, defaults: defaults)
                box.lock.lock(); box.report = r; box.lock.unlock()
                sem.signal()
                DispatchQueue.main.async { if box.waiting { app.abortModal() } }   // runs inside the waiting alert's modal loop, if there is one
            }
            if sem.wait(timeout: .now() + 0.5) == .timedOut {   // a cloud file to download: say so, and let the player go on without it
                app.setActivationPolicy(.regular); app.activate(ignoringOtherApps: true)
                let a = NSAlert()
                a.messageText = String(localized: "Checking the cloud save…")
                a.informativeText = String(localized: "Waiting for iCloud to deliver this game's save.")
                a.addButton(withTitle: String(localized: "Play Without It"))
                a.addButton(withTitle: String(localized: "Quit"))
                box.waiting = true
                let answer = a.runModal()
                box.waiting = false
                if answer == .alertFirstButtonReturn { apply("offline"); return true }
                if answer == .alertSecondButtonReturn { return false }
                sem.wait()   // aborted: the report is in
            }
            box.lock.lock(); let r = box.report; box.lock.unlock()
            if case .play(let choice) = SaveSyncReport.step(r) { apply(choice); return true }
            app.setActivationPolicy(.regular); app.activate(ignoringOtherApps: true)
            switch ask(r, cancel: String(localized: "Quit")) {
            case .play(let choice): apply(choice); return true
            case .retry: continue
            case .cancel: return false
            }
        }
    }
}

/// The window's content: the Switch-style components of dm/ios/Sources/LauncherRow.swift, a main page and a secondary Advanced settings page
struct LauncherView: View {
    @ObservedObject var m: LauncherModel
    var problem: String? = nil   // why the settings list could not be read (dm/launcher.json damaged): the window says so and Play starts the game with its tested defaults
    var bar: CGFloat = 52   // the title bar's height (52 pt with the unified iconOnly toolbar)
    let done: (Bool) -> Void
    let fit: (CGFloat) -> Void   // the main page's height (below the title bar): the window takes max(height + bar, minHeight) capped to its display
    @AppStorage("window.show") private var show = true
    @AppStorage("cloudSaves.folder") private var cloudFolder = ""
    @StateObject private var nav = LauncherNav()
    @StateObject private var controllers = ControllerListModel()
    @State private var inAdvanced: Bool
    @State private var checking = false
    @State private var checkingShown = false
    @State private var check = 0   // which Play the running check is for: one the player went on from without it is dropped
    @State private var mainHeight: CGFloat = 0
    @State private var mainPosition = ScrollPosition(edge: .top)
    // a controller's A on Choose Folder…, its step on the user, A on the peers field and on Update
    @State private var choosingCloud = 0
    @State private var userNudge = 0
    @State private var editPeers = 0
    @State private var prewarmRun = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    init(m: LauncherModel, problem: String? = nil, bar: CGFloat = 52, initialAdvanced: Bool = false, done: @escaping (Bool) -> Void, fit: @escaping (CGFloat) -> Void) {
        self.m = m
        self.problem = problem
        self.bar = bar
        self.done = done
        self.fit = fit
        _inAdvanced = State(initialValue: initialAdvanced)
    }

    static let publisher: String? = LauncherPublisher.read()
    static let art: Image? = info("CFBundleIconFile").flatMap { Bundle.main.image(forResource: $0) }.map { Image(nsImage: $0) }
    static let icon: CGFloat = 112
    private let tint = GameTint.from(NSApp.applicationIconImage?.cgImage(forProposedRect: nil, context: nil, hints: nil))

    private var basicRows: [Setting] { m.settings.filter { $0.basic && m.visible($0) } }

    private var mainOrder: [LauncherFocus] {
        var o: [LauncherFocus] = [.play]
        if problem == nil {
            for row in basicRows where !m.fixed.contains(row.env) {
                o.append(.row(row.env))
                if row.env == "DM_LDN", m.values["DM_LDN"] == "lan", !m.fixed.contains("DM_LAN_PEERS") { o.append(.lanPeers) }
            }
            if AccountUsers.fixedEnvValue() == nil { o.append(.user) }
            if CloudSavesRow.fixed == nil {
                o.append(.cloud)
                if !cloudFolder.isEmpty { o.append(.cloudOff) }
            }
            if PrewarmManifestUpdate.available { o.append(.prewarmUpdate) }
            if PrewarmUpload.available { o.append(.prewarmUpload) }
            o.append(.advanced)
        }
        o += SupportLink.allCases.map { .support($0.rawValue) }
        return o + [.showAtLaunch, .quit]
    }

    private func openAdvanced() {
        if reduceMotion { inAdvanced = true } else { withAnimation(.snappy(duration: 0.24, extraBounce: 0)) { inAdvanced = true } }
        if nav.active { nav.focus = .back }
    }

    private func closeAdvanced() {
        if reduceMotion { inAdvanced = false } else { withAnimation(.snappy(duration: 0.24, extraBounce: 0)) { inAdvanced = false } }
        if nav.active { nav.focus = .advanced }
    }

    var body: some View {
        ZStack {
            if inAdvanced {
                advancedPage
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing)))
            } else {
                mainPage
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .leading)))
            }
        }
        .clipped()
        .frame(minWidth: LauncherWindowLayout.minWidth, idealWidth: LauncherWindowLayout.width, minHeight: LauncherWindowLayout.least)
        .background(Surface.ground)
        .ignoresSafeArea(edges: .top)
        .onChange(of: mainHeight, initial: true) {
            if mainHeight > 0 { fit(mainHeight) }
        }
        .onChange(of: show) { _, on in
            guard !on, !inAdvanced else { return }
            withAnimation(.easeOut(duration: 0.2)) { mainPosition.scrollTo(edge: .bottom) }
        }
        .onAppear {
            nav.order = { inAdvanced ? AdvancedSettingsContent.order(m, controllers) : mainOrder }
            nav.play = start
            nav.back = { if inAdvanced { closeAdvanced(); return true }; return false }
            nav.adjust = { f, d in
                switch f {
                case .controller(let id): controllers.step(id, d)
                case .row(let e): if let s = m.settings.first(where: { $0.env == e }) { m.step(s, by: d) }
                case .user: if AccountUsers.step(by: d) { userNudge += 1 }
                default: break
                }
            }
            nav.activate = activate
            LanPlay.follow(m)   // LAN play: the permission prompt only; the game process advertises (LauncherRow.swift)
        }
        .onChange(of: m.values["DM_LDN"] ?? "") { _, _ in LanPlay.follow(m) }
        .task { await nav.run() }
        .onChange(of: m.values["DM_PAD_MERGE"]) { _, value in controllers.merge = value == "1"; controllers.refresh() }
        .task {
            controllers.merge = m.values["DM_PAD_MERGE"] == "1"
            while !Task.isCancelled { controllers.refresh(); try? await Task.sleep(for: .seconds(1)) }
        }
    }

    private func activate(_ f: LauncherFocus) {
        switch f {
        case .controller(let id): controllers.step(id, 1)
        case .row(let e):
            guard let s = m.settings.first(where: { $0.env == e }), s.kind != "range" else { return }
            m.step(s, by: s.kind == "toggle" ? (m.value(s) == s.onValue ? -1 : 1) : 1)
        case .user: if AccountUsers.step(by: 1) { userNudge += 1 }
        case .advanced: openAdvanced()
        case .back: closeAdvanced()
        case .reset: m.reset()
        case .cloud: choosingCloud += 1
        case .cloudOff: CloudSavesRow.turnOff(); cloudFolder = ""; nav.focus = .cloud
        case .lanPeers: editPeers += 1
        case .prewarmUpdate: prewarmRun += 1
        case .prewarmUpload: PrewarmUpload.setEnabled(!PrewarmUpload.enabled)
        case .showAtLaunch: show.toggle()
        case .quit: done(false)
        case .support(let e): if let l = SupportLink(rawValue: e) { openURL(l.url) }
        default: break
        }
    }

    /// Scrolls to what a controller focuses
    private func following<Content: View>(_ position: Binding<ScrollPosition>? = nil, @ViewBuilder _ content: @escaping () -> Content) -> some View {
        ScrollViewReader { proxy in
            Group {
                if let position { ScrollView { content() }.scrollPosition(position) } else { ScrollView { content() } }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: nav.focus) { _, f in
                guard let f else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { proxy.scrollTo(f.scrollID, anchor: .center) }
            }
        }
    }

    private var mainPage: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: bar)
            following($mainPosition) {
                VStack(spacing: 0) {
                    header
                    mainSettings
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { mainHeight = $0 }
            }
        }
    }

    private var advancedPage: some View {
        following {
            AdvancedSettingsContent(m: m, nav: nav, controllers: controllers, tint: tint, editPeers: editPeers)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            advancedBar
        }
    }

    /// Top navigation bar on the secondary Advanced page, aligned with the 52 pt title bar and traffic lights
    private var advancedBar: some View {
        HStack(spacing: 10) {
            Button(action: closeAdvanced) {
                Label("Back", systemImage: "chevron.left")
            }
            .keyboardShortcut(.cancelAction)
            .focusRing(nav.isFocused(.back), tint, radius: 8)
            .accessibilityLabel("Back to game settings")
            Button("") { closeAdvanced() }
                .keyboardShortcut("[", modifiers: .command)
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            Text("Advanced settings").font(.headline).lineLimit(1)
            Spacer(minLength: 12)
            Button(action: start) {
                Label("Play", systemImage: "play.fill").font(.system(.body, design: .rounded).weight(.semibold)).padding(.horizontal, 8)
            }
            .buttonStyle(.glassProminent).buttonBorderShape(.capsule).controlSize(.regular)
            .tint(tint.fill)
            .keyboardShortcut(.defaultAction)
            .disabled(checking)
            .fixedSize()
        }
        .padding(.leading, 86).padding(.trailing, 16)
        .frame(maxWidth: .infinity, minHeight: bar, maxHeight: bar)
        .background(WindowDrag())
        .background(Surface.ground)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// The game as the Switch's page for a game shows it: its tile on the left, and beside it its name, who made it and its version, and Play
    private var header: some View {
        HStack(alignment: .center, spacing: 20) {
            GameIcon(art: Self.art, side: Self.icon)
            VStack(alignment: .leading, spacing: 0) {
                Text(info("CFBundleName") ?? String(localized: "Game")).font(.system(.title, design: .rounded).weight(.bold)).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(info("CFBundleName") ?? "")
                    .accessibilityAddTraits(.isHeader)
                Group {
                    if checkingShown {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Checking the cloud save…").foregroundStyle(.secondary)
                            Button("Play Without It") { checking = false; checkingShown = false; SaveCheck.apply("offline"); play() }
                                .buttonStyle(.link)
                        }
                        .lineLimit(1)
                        .transition(.opacity)
                    } else {
                        Text(launcherByline(publisher: Self.publisher, version: info("CFBundleShortVersionString") ?? "")).foregroundStyle(.secondary)
                            .lineLimit(1)
                            .transition(.opacity)
                    }
                }
                .font(.callout)
                .padding(.top, 3)
                Button { start() } label: {
                    Label("Play", systemImage: "play.fill").font(.system(.title3, design: .rounded).weight(.semibold)).padding(.horizontal, 30)
                }
                .buttonStyle(.glassProminent)
                .tint(tint.fill)
                .controlSize(.extraLarge)
                .keyboardShortcut(.defaultAction)
                .disabled(checking)
                .focusCapsule(nav.isFocused(.play), tint)
                .accessibilityHint("Starts the game with these settings")
                .padding(.top, 12)
                PadHint(nav: nav).padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.15), value: checkingShown)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 18)
        .id(LauncherFocus.play.scrollID)
    }

    private var mainSettings: some View {
        VStack(spacing: 12) {
            if let problem {
                Box {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("This app's settings list cannot be read.")
                            Text("Play starts the game with its own defaults. Pack the game again to restore its settings. (\(problem))").font(.footnote).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Box {
                    ForEach(basicRows) { row in
                        SettingLine(row, m, focused: nav.isFocused(.row(row.env)), tint: tint).equatable()
                        if row.env == "DM_LDN", m.values["DM_LDN"] == "lan" { LanPeersRow(m: m, focused: nav.isFocused(.lanPeers), tint: tint, edit: editPeers) }
                    }
                    if m.values["DM_MIC"] == "1" { MicrophoneDeviceRow(m: m) }
                    AccountUserRow(checking: checking, focused: nav.isFocused(.user), tint: tint, nudge: userNudge)
                    CloudSavesRow(folder: $cloudFolder, tint: tint, nav: nav, choose: choosingCloud)
                }
                if PrewarmManifestUpdate.available || PrewarmUpload.available {
                    Box {
                        if PrewarmManifestUpdate.available { PrewarmManifestRow(focused: nav.isFocused(.prewarmUpdate), tint: tint, run: prewarmRun) }   // this game's prewarm list from AetherNX's repository
                        if PrewarmUpload.available { PrewarmUploadRow(focused: nav.isFocused(.prewarmUpload), tint: tint) }   // a build packed with a prewarm inbox (dm/services/prewarm-inbox): none by default
                    }
                }
                Box(inset: false) {
                    AdvancedNavRow(changed: AdvancedSettingsContent.changedCount(m), focused: nav.isFocused(.advanced), tint: tint, open: openAdvanced)
                }
            }
            SupportBox(tint: tint) { nav.isFocused(.support($0.rawValue)) }
            lastLine.padding(.top, 4)
        }
        .padding(.horizontal, 20).padding(.bottom, 18)
    }

    /// Whether this window shows at all, as a welcome window asks it: a checkbox on its last line, not a row among the game's settings, with Quit beside it
    private var lastLine: some View {
        VStack(spacing: 5) {
            HStack(spacing: 16) {
                Toggle("Show this window at launch", isOn: $show).toggleStyle(.checkbox)
                    .focusRing(nav.isFocused(.showAtLaunch), tint, radius: 6)
                Button("Quit") { done(false) }
                    .buttonStyle(.link)
                    .keyboardShortcut(.cancelAction)   // Escape, as before the window took this layout (on the Advanced page Escape is its Back)
                    .focusRing(nav.isFocused(.quit), tint, radius: 6)
            }
            if !show { Text("Hold Option (⌥) while opening the app to see it again.").font(.footnote) }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .id(LauncherFocus.showAtLaunch.scrollID)
    }

    private func play() {
        controllers.merge = m.values["DM_PAD_MERGE"] == "1"
        controllers.apply()
        AccountUsers.applyToEnv()
        done(true)
    }

    /// Play, once the cloud's save is compared with this Mac's: a save that changed on both sides is the player's pick, not the newer file's (SaveCheck)
    private func start() {
        guard !checking else { return }
        // A save still in the cloud: say so before playing, and let the person wait (its download is asked for already)
        if getenv("DM_SAVE_SYNC") == nil, MacCloudRoute.current().awaiting {
            let a = NSAlert()
            a.messageText = String(localized: "The save of this game is not on this Mac yet")
            a.informativeText = String(localized: "It is still in the cloud and its download is asked for. Starting now begins without it, and the new save would sit beside the old one. Start anyway, or wait and start again.")
            a.addButton(withTitle: String(localized: "Wait"))
            a.addButton(withTitle: String(localized: "Start Anyway"))
            a.buttons[0].keyEquivalent = "\u{1b}"
            guard a.runModal() == .alertSecondButtonReturn else { return }
        }
        let folder = SaveCheck.effectiveFolder()
        guard SaveSyncReport.syncEnabled(folder) else { play(); return }
        check += 1; checking = true
        let mine = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard checking, check == mine else { return }
            checkingShown = true
            if inAdvanced { closeAdvanced() }
            withAnimation(.easeOut(duration: 0.2)) { mainPosition.scrollTo(edge: .top) }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = SaveCheck.report(folder: folder)
            DispatchQueue.main.async {
                guard checking, check == mine else { return }   // the player played without it
                checking = false; checkingShown = false
                switch SaveCheck.ask(r, cancel: String(localized: "Cancel")) {
                case .play(let choice): SaveCheck.apply(choice); play()
                case .retry: start()
                case .cancel: break   // back to the window, nothing chosen
                }
            }
        }
    }
}

/// An AppKit view behind the Advanced navigation bar's controls so dragging its empty area moves the window
private struct WindowDrag: NSViewRepresentable {
    final class Strip: NSView { override var mouseDownCanMoveWindow: Bool { true } }
    func makeNSView(context: Context) -> Strip { Strip() }
    func updateNSView(_ strip: Strip, context: Context) {}
}

/// The microphone's input device, a row of the basic box while Microphone is on. Held in LauncherModel so DM_SAVED_CHOICES=0 and Quit leave launcher.DM_MIC_DEVICE
/// intact while Play exports DM_MIC_DEVICE for the run; a DM_MIC_DEVICE set at launch or by an env file wins, and is shown here.
private struct MicrophoneDeviceRow: View {
    @ObservedObject var m: LauncherModel
    @State private var devices = MicrophoneInputDevices.list()

    private var locked: Bool { m.micDeviceFixed }
    private var fixedBy: String? {
        locked ? (m.fromLaunch.contains("DM_MIC_DEVICE") ? String(localized: "Set at launch") : String(localized: "Set by an env file")) : nil
    }

    private var options: [[String]] {
        let value = m.micDevice
        return [["default", String(localized: "System Default")]]
            + (value != "default" && !devices.contains { $0.uid == value } ? [[value, String(localized: "Selected device unavailable")]] : [])
            + devices.map { [$0.uid, $0.name] }
    }

    var body: some View {
        HStack(spacing: 12) {
            RowLabel(icon: "waveform.badge.mic") {
                Text("Microphone input").opacity(locked ? 0.5 : 1)
                if let fixedBy { Text(fixedBy).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            MenuChoice(title: String(localized: "Microphone input"), options: options, value: m.micDevice, set: { m.micDevice = $0 })
                .disabled(locked)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            devices = MicrophoneInputDevices.list()
        }
    }
}

private struct MicrophoneInputDevice: Identifiable, Hashable {
    let uid: String
    let name: String
    var id: String { uid }
}

private enum MicrophoneInputDevices {
    static func list() -> [MicrophoneInputDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioDeviceID>.size) else { return [] }
        var ids = [AudioDeviceID](repeating: kAudioObjectUnknown, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
        let status = ids.withUnsafeMutableBytes { bytes in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, bytes.baseAddress!)
        }
        guard status == noErr else { return [] }
        return ids.compactMap { device in
            guard hasInput(device), let uid = string(device, selector: kAudioDevicePropertyDeviceUID),
                  let name = string(device, selector: kAudioObjectPropertyName), !uid.isEmpty else { return nil }
            return MicrophoneInputDevice(uid: uid, name: dualSenseOverUSB(device) ? "\(name) (USB)" : name)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func hasInput(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioBufferList>.size) else { return false }
        let data = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { data.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, data) == noErr else { return false }
        let buffers = UnsafeMutableAudioBufferListPointer(data.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.contains { $0.mNumberChannels > 0 }
    }

    // A DualSense or DualSense Edge on USB: CoreAudio exposes its USB VID:PID at the end of ModelUID ("<name>:054C:0CE6" / ":0DF2").
    private static func dualSenseOverUSB(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr,
              transport == kAudioDeviceTransportTypeUSB,
              let model = string(device, selector: kAudioDevicePropertyModelUID) else { return false }
        let parts = model.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3,
              let vid = UInt32(parts[parts.count - 2], radix: 16),
              let pid = UInt32(parts[parts.count - 1], radix: 16) else { return false }
        return vid == 0x054C && (pid == 0x0CE6 || pid == 0x0DF2)
    }

    private static func string(_ device: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, UnsafeMutableRawPointer(pointer))
        }
        guard status == noErr, let value else { return nil }
        return value as String
    }
}

/// Cloud saves: a folder the save is synced through (dm/host/save_sync.h), the one the iPhone app picks in its launcher's Cloud saves row. It is kept in this app's
/// preferences as cloudSaves.folder, which launcher.c puts into DM_SAVE_SYNC before the host starts (with AetherNX Studio's primary and fallback folders, MacCloudRoute);
/// a DM_SAVE_SYNC an env file or the launch environment set wins, and is shown here.
struct CloudSavesRow: View {
    @Binding var folder: String
    var tint: GameTint = .system
    var nav: LauncherNav? = nil
    var choose = 0   // a change opens the folder panel (the controller's A on Choose Folder…)
    static let fixed: String? = {
        let env = ProcessInfo.processInfo.environment
        let keys = ((env["DM_ENV_FILE_KEYS"] ?? "") + " " + (env["DM_ENV_LAUNCH_KEYS"] ?? "")).split(separator: " ")
        return keys.contains("DM_SAVE_SYNC") || env["DM_SAVE_SYNC"] != nil ? env["DM_SAVE_SYNC"] : nil
    }()

    /// The route as the window shows it, read when the folder changes and not with each redraw: reading it settles the older layouts' saves
    @State private var route = MacCloudRoute(active: "")
    private var managed: Bool { !(UserDefaults.standard.string(forKey: "cloudSaves.primaryRoot") ?? "").isEmpty }

    var body: some View {
        HStack(spacing: 12) {
            RowLabel(icon: "icloud", changed: Self.fixed == nil && !folder.isEmpty, changedHelp: String(localized: "Cloud saves on")) {
                HStack(spacing: 6) {
                    Text("Cloud saves").opacity(Self.fixed == nil ? 1 : 0.5)
                    InfoButton(title: String(localized: "Cloud saves"), text: String(localized: "Choose the same iCloud Drive folder on each device to share saves. A replaced save is kept in save-backups."))
                }
                Group {
                    if let fixed = Self.fixed {
                        if fixed == "0" || fixed.isEmpty { Text("Off (env.txt)") } else { FolderPath(path: fixed, suffix: " (env.txt)") }
                    } else if !folder.isEmpty {
                        FolderPath(path: route.active.isEmpty || route.active == "0" ? folder : route.active)
                        if managed {
                            if route.usesStandby { Text("Chosen in AetherNX Studio: the fallback folder, as the primary one is unavailable") } else { Text("Chosen in AetherNX Studio") }
                        }
                    } else {
                        Text("Off")
                    }
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if Self.fixed == nil {
                Button(folder.isEmpty ? "Choose Folder…" : "Change…", action: pick)
                    .focusRing(nav?.isFocused(.cloud) ?? false, tint, radius: 8)
                if !folder.isEmpty {
                    Button("Turn Off") { Self.turnOff(); folder = "" }
                        .focusRing(nav?.isFocused(.cloudOff) ?? false, tint, radius: 8)
                }
            }
        }
        .contextMenu {
            if !folder.isEmpty { Button("Show in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder) } }
        }
        .id(LauncherFocus.cloud.scrollID)
        .onChange(of: choose) { _, _ in pick() }
        .task(id: folder) {
            guard Self.fixed == nil, !folder.isEmpty else { return }
            route = await Task.detached(priority: .userInitiated) { MacCloudRoute.current() }.value
        }
    }

    /// Off for this game, also when AetherNX Studio had routed it through the library's folders
    static func turnOff() {
        for key in ["cloudSaves.primaryRoot", "cloudSaves.fallbackRoot", "cloudSaves.fromLibrary"] { UserDefaults.standard.removeObject(forKey: key) }
    }

    private func pick() {
        guard Self.fixed == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false; panel.canCreateDirectories = true
        panel.prompt = String(localized: "Use for Cloud Saves")
        panel.message = String(localized: "The folder the iPhone app chose in its launcher's Cloud Saves")
        panel.directoryURL = URL(fileURLWithPath: folder.isEmpty ? Self.drive : folder)
        if panel.runModal() == .OK, let url = panel.url { Self.turnOff(); folder = url.path }
    }

    static let drive = NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs"   // iCloud Drive, as the Finder shows it

    /// The path as `shown` writes it, then with its leading folders left out, one more each time: what a row too narrow for the whole path shows
    static func fitting(_ path: String) -> [String] {
        let full = shown(path), mark = full.contains(" › ") ? " › " : "/"
        let parts = full.components(separatedBy: mark).filter { !$0.isEmpty }
        guard parts.count > 1 else { return [full] }
        return [full] + (1..<parts.count).map { "…" + mark + parts[$0...].joined(separator: mark) }
    }

    /// A path under iCloud Drive as the Finder and the Files app name it: iCloud Drive › Documents › dev › Zelda (AetherNX's own container: iCloud Drive › AetherNX); any other path as it is
    static func shown(_ path: String) -> String {
        let native = CloudFolders.native().path
        if path == native || path.hasPrefix(native + "/") {
            return (["iCloud Drive", "AetherNX"] + path.dropFirst(native.count).split(separator: "/").map(String.init)).joined(separator: " › ")
        }
        guard path == drive || path.hasPrefix(drive + "/") else { return path }
        return (["iCloud Drive"] + path.dropFirst(drive.count).split(separator: "/").map(String.init)).joined(separator: " › ")
    }
}

/// A folder's path in one line. A row too narrow for it leaves out leading folders, whole ones ("… › Switch Saves › Zelda") instead of cutting mid-name.
private struct FolderPath: View {
    let path: String
    var suffix = ""

    var body: some View {
        let fits = CloudSavesRow.fitting(path)
        ViewThatFits(in: .horizontal) {
            ForEach(fits, id: \.self) { Text($0 + suffix) }
            Text((fits.last ?? path) + suffix).truncationMode(.middle)
        }
        .lineLimit(1)
        .help(path)
    }
}

private final class Launcher: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: LauncherModel
    let problem: String?
    var window: NSWindow?
    var play = false
    var content: CGFloat = 0   // the main page's height below the title bar
    var placed = false   // the window has its measured height and its place on the screen; until then it is transparent (place)
    private var userResized = false   // true once the user or window manager resizes the window; fit() stops overriding height
    private var programmaticResize = false
    private var dragged = false
    private var screenWork: DispatchWorkItem?

    init(_ model: LauncherModel, problem: String?) { self.model = model; self.problem = problem }

    func applicationDidFinishLaunching(_ n: Notification) {
        let name = info("CFBundleName") ?? String(localized: "Game")
        let menu = NSMenu(), item = NSMenuItem(), app = NSMenu()
        app.addItem(withTitle: String(localized: "Hide \(name)"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        app.addItem(withTitle: String(localized: "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Quit \(name)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = app; menu.addItem(item); NSApp.mainMenu = menu
        let w = LauncherWindowLayout.makeWindow(title: name)
        w.delegate = self
        w.alphaValue = 0   // until place(): avoids showing at the placeholder height before the first layout pass
        window = w
        if let screen = w.screen ?? NSScreen.main {
            w.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.midX - w.frame.width / 2, y: screen.visibleFrame.maxY))
        }
        let barHeight = w.frame.height - w.contentLayoutRect.height
        let host = SettingsHost(rootView: LauncherView(m: model, problem: problem, bar: barHeight, done: { [weak self] in self?.finish($0) }, fit: { [weak self] in self?.fit($0) }))
        host.sizingOptions = [.minSize]
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        // no activation and no ordering in front of another app's windows: LaunchServices activates an app opened from Finder or the Dock (applicationDidBecomeActive), open -g does not
        if NSApp.isActive { w.makeKeyAndOrderFront(nil) } else { w.orderBack(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.place() }
    }
    func applicationDidBecomeActive(_ n: Notification) { window?.makeKeyAndOrderFront(nil) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {   // ⌘Q, or a logout or restart: the app ends without the game (exit 0, as Quit)
        fputs("launcher: quit without starting the game\n", stderr)
        return .terminateNow   // not terminateCancel, which a logout or restart takes as a refusal and stops
    }
    func windowWillClose(_ n: Notification) { finish(false) }
    func windowDidResize(_ n: Notification) {
        if placed && !programmaticResize { userResized = true }
    }

    private func setWindowFrame(_ w: NSWindow, _ frame: NSRect, animate: Bool) {
        programmaticResize = true
        defer { programmaticResize = false }
        w.setFrame(frame, display: true, animate: animate)
    }

    /// The window moved onto another display (a window manager moved it, or the player dragged it): clamp its height to that display's visible height minus margin.
    /// During a live mouse drag, wait via one cancellable work item until the button is released so setFrame never fights the window server or double-fires.
    func windowDidChangeScreen(_ n: Notification) {
        guard placed, content > 0 else { return }
        screenWork?.cancel(); screenWork = nil
        if NSEvent.pressedMouseButtons != 0 {
            dragged = true
            let work = DispatchWorkItem { [weak self] in self?.finishScreenChange() }
            screenWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
            return
        }
        finishScreenChange()
    }

    private func finishScreenChange() {
        screenWork = nil
        guard placed, content > 0, let w = window, let screen = w.screen else { return }
        if NSEvent.pressedMouseButtons != 0 {
            dragged = true
            let work = DispatchWorkItem { [weak self] in self?.finishScreenChange() }
            screenWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
            return
        }
        let wasDragged = dragged
        dragged = false
        let chrome = w.frame.height - w.contentLayoutRect.height
        let target = userResized ? w.frame.height : max(content + chrome, LauncherWindowLayout.minHeight)
        let visible = screen.visibleFrame
        let width = min(w.frame.width, max(LauncherWindowLayout.minWidth, visible.width))
        if wasDragged {
            var next = LauncherWindowLayout.fitted(w.frame, height: target, visible: visible)
            next.size.width = width
            if abs(next.height - w.frame.height) > 0.5 || abs(next.maxY - w.frame.maxY) > 0.5 || abs(next.width - w.frame.width) > 0.5 {
                setWindowFrame(w, next, animate: false)
            }
        } else {
            // Moved by a window manager: refit to the destination display's height and centre it there
            let probe = NSRect(x: w.frame.minX, y: visible.maxY - LauncherWindowLayout.margin(visible), width: width, height: 1)
            let h = LauncherWindowLayout.fitted(probe, height: target, visible: visible).height
            setWindowFrame(w, NSRect(x: w.frame.minX, y: w.frame.maxY - h, width: width, height: h), animate: false)
            w.center()
        }
    }

    /// Main page content height (LauncherView.fit): fit once before place(), and adjust while the window has not been manually resized
    /// if the main page itself grows/shrinks (e.g. toggling Microphone or Show at launch).
    func fit(_ height: CGFloat) {
        content = height
        guard let w = window, let screen = w.screen else { return }
        if placed && userResized { return }
        let chrome = w.frame.height - w.contentLayoutRect.height
        let target = max(height + chrome, LauncherWindowLayout.minHeight)
        let next = LauncherWindowLayout.fitted(w.frame, height: target, visible: screen.visibleFrame)
        if !placed {
            setWindowFrame(w, next, animate: false)
            place()
        } else if abs(next.height - w.frame.height) > 0.5 {
            setWindowFrame(w, next, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
    }

    func place() {
        guard !placed, let w = window else { return }
        placed = true
        w.center()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            w.alphaValue = 1
        } else {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.12; w.animator().alphaValue = 1 }
        }
    }

    func finish(_ play: Bool) {
        guard let w = window else { return }
        window = nil; self.play = play
        screenWork?.cancel(); screenWork = nil
        // The main thread blocks in launcher.c's waitpid once run() returns, so the window must leave the screen now: no fade-out (it runs on later run-loop passes),
        // and dmMacLauncher flushes the order-out (AppKit commits it at the end of a pass). Without both, the window stayed on screen, not responding, until the game ended
        w.animationBehavior = .none
        w.delegate = nil; w.orderOut(nil)
        NSApp.stop(nil)
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)   // run returns at the next event
    }
}

/// The settings' hosting view. A click on a window that is not the key window acts on what it lands on, including SlidingChoice's DragGesture.
final class SettingsHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

enum LauncherWindowLayout {
    static let minWidth: CGFloat = 520
    static let width: CGFloat = 560
    static let minHeight: CGFloat = 640   // initial comfortable height so the secondary Advanced list scrolls cleanly without resizing the window
    static let least: CGFloat = 320       // minimum window height, and a window dragged near the screen's bottom edge is never squashed below this

    /// Builds the launcher's NSWindow: resizable with .fullScreenNone so tiling window managers such as AeroSpace leave it floating (no AXFullScreenButton)
    /// while keeping manual resizing and the green zoom button working.
    static func makeWindow(title: String) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: minHeight),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.collectionBehavior.insert(.fullScreenNone)
        w.minSize = NSSize(width: minWidth, height: least)
        w.title = title; w.isReleasedWhenClosed = false
        w.backgroundColor = Surface.groundColor
        w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
        let bar = NSToolbar(identifier: "launcher")
        bar.displayMode = .iconOnly; bar.allowsUserCustomization = false; bar.allowsDisplayModeCustomization = false
        w.toolbar = bar; w.toolbarStyle = .unified; w.titlebarSeparatorStyle = .none
        return w
    }

    /// The room the window keeps to the screen's top and bottom edges: 64 pt on a 14-inch laptop's screen and larger, down to 20 pt on a 700 pt screen.
    static func margin(_ visible: NSRect) -> CGFloat { min(64, max(20, 20 + ((visible.height - 700) / 5.5).rounded())) }

    /// The window's frame at a target height. Preserves the top edge (clamped inside the top margin), caps to the visible screen minus top and bottom margins,
    /// and never collapses below `least` when dragged near the bottom edge.
    static func fitted(_ frame: NSRect, height: CGFloat, visible: NSRect) -> NSRect {
        let m = margin(visible)
        let top = min(frame.maxY, visible.maxY - m)
        let maxH = max(least, visible.height - 2 * m)
        let h = max(min(height, top - visible.minY - m, maxH), min(height, least))
        return NSRect(x: frame.minX, y: top - h, width: frame.width, height: h)
    }
}

// Called on the main thread after settings and cloud-save decisions (launcher.c microphone_at_launch). The OS can present its consent alert even when the settings window is suppressed.
@_cdecl("dm_mac_microphone_consent")
public func dmMacMicrophoneConsent() -> Int32 {
    switch AVAudioApplication.shared.recordPermission {
    case .granted: return 1
    case .undetermined:
        _ = NSApplication.shared
        var allowed: Bool?
        AVAudioApplication.requestRecordPermission { granted in
            DispatchQueue.main.async { allowed = granted }
        }
        while allowed == nil {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        if allowed == true {
            fputs("launcher: microphone permission allowed\n", stderr)
            return 1
        }
    default: break
    }
    fputs("launcher: microphone permission denied\n", stderr)
    return 0
}

/// dm/launcher.json, read once: settings nil when the app was packed without it; problem set when it is there but cannot be read
private struct LauncherSettingsFile { var settings: [Setting]?; var problem: String? }
private var cachedLauncherSettings: LauncherSettingsFile?

private func launcherSettings() -> LauncherSettingsFile {
    if let cachedLauncherSettings { return cachedLauncherSettings }
    var file = LauncherSettingsFile()
    if let url = Bundle.main.resourceURL?.appendingPathComponent("dm/launcher.json"), let data = try? Data(contentsOf: url) {   // packed without settings: nothing to choose
        do { file.settings = try JSONDecoder().decode(SettingsFile.self, from: data).settings }
        catch { file.problem = "dm/launcher.json: \(error.localizedDescription)"; fputs("[RED] launcher: \(file.problem!)\n", stderr) }
    }
    cachedLauncherSettings = file
    return file
}

// Record which settings in dm/launcher.json are already set in the launch environment, before launcher.c reads env.txt.
// DM_LAN_PEERS, DM_USER, DM_KEYMAP and DM_PAD_MAP are not rows. A value set at launch is still fixed, or the saved one replaces it.
@_cdecl("dm_mac_record_launch_keys")
public func dmMacRecordLaunchKeys() {
    var keys = (launcherSettings().settings ?? []).map(\.env).filter { getenv($0) != nil }
    for extra in ["DM_LAN_PEERS", "DM_USER", "DM_KEYMAP", "DM_PAD_MAP", "DM_MIC_DEVICE"] where getenv(extra) != nil && !keys.contains(extra) { keys.append(extra) }
    setenv("DM_ENV_LAUNCH_KEYS", keys.joined(separator: " "), 1)
}

// 1: start the game (the resolved settings of dm/launcher.json are in the environment), 0: the player quit.
// showWindow == 0 (DM_LAUNCHER=0 or --no-launcher): saved choices and launcher.json defaults are applied without AppKit or SaveCheck (the host takes the newer save).
// A launcher.json that cannot be read shows the window with the problem; its Play starts the game without these settings.
@_cdecl("dm_mac_launcher")
public func dmMacLauncher(_ showWindow: Int32) -> Int32 {
    let file = launcherSettings()
    let settings = file.settings ?? []
    if file.problem == nil && settings.isEmpty { return 1 }
    if showWindow == 0 {
        LauncherModel(settings).apply(persist: false)
        AccountUsers.applyToEnv()
        return 1
    }
    if (UserDefaults.standard.object(forKey: "window.show") as? Bool) == false && !NSEvent.modifierFlags.contains(.option) {
        fputs("launcher: settings window off (hold Option at launch to show it)\n", stderr)
        guard SaveCheck.withoutWindow() else { return 0 }
        LauncherModel(settings).apply(persist: false)
        AccountUsers.applyToEnv()
        return 1
    }
    let model = LauncherModel(settings)
    let app = NSApplication.shared, launcher = Launcher(model, problem: file.problem)
    app.setActivationPolicy(.regular)
    app.delegate = launcher
    fputs("launcher: \(settings.count) settings shown\(file.problem == nil ? "" : " (the settings list cannot be read)")\n", stderr)
    app.run()
    CATransaction.flush()   // finish's order-out
    app.setActivationPolicy(.prohibited)   // the host is the game's app from here on
    guard launcher.play else { fputs("launcher: quit without starting the game\n", stderr); return 0 }
    if file.problem == nil { model.apply(persist: true) }
    return 1
}

/// The route the save takes at this start: the folder chosen here, or AetherNX Studio's primary folder for the library (with its fallback as the standby when both are there)
struct MacCloudRoute {
    let active: String
    var standby: String? = nil
    var usesStandby = false
    var hasFallback = false
    /// The game's save is in the cloud and not on this Mac yet: a start would begin without it, so Play asks first
    var awaiting = false

    static func current(defaults: UserDefaults = .standard) -> Self {
        let configured = defaults.string(forKey: "cloudSaves.folder") ?? ""
        guard !configured.isEmpty else { return Self(active: "") }
        let primary = defaults.string(forKey: "cloudSaves.primaryRoot")
        guard let primary, !primary.isEmpty, let id = info("DMTitleID") else {
            // A game folder of a cloud root, from the library's setting: the saves of the layout before are moved into it, before the game reads it
            var awaiting = false
            if let id = info("DMTitleID") {
                awaiting = !CloudFolders.settleGameFolder(URL(fileURLWithPath: configured, isDirectory: true), titleID: id).waiting.isEmpty
            }
            return Self(active: configured, awaiting: awaiting)
        }

        let fallback = defaults.string(forKey: "cloudSaves.fallbackRoot")
        let paths = CloudFolders.destinations(primary: primary, fallback: fallback, name: info("CFBundleName") ?? "Game", titleID: id)
        let main = paths.primary?.path
        let standby = paths.fallback?.path
        let awaiting = (paths.primary ?? paths.fallback).map { !CloudFolders.settleGameFolder($0, titleID: id).waiting.isEmpty } ?? false
        return Self(active: main ?? standby ?? "0", standby: main != nil && standby != main ? standby : nil,
                    usesStandby: main == nil && standby != nil, hasFallback: fallback != nil, awaiting: awaiting)
    }
}

/// Freeze the host's route for this launch. An explicit DM_SAVE_SYNC keeps its original precedence.
@_cdecl("dm_mac_resolve_cloud_folder")
public func dmMacResolveCloudFolder() {
    guard getenv("DM_SAVE_SYNC") == nil else { return }
    let route = MacCloudRoute.current()
    guard !route.active.isEmpty else { return }
    setenv("DM_SAVE_SYNC", route.active, 1)
    if let standby = route.standby { setenv("DM_SAVE_SYNC_MIRROR", standby, 1) }
    if route.hasFallback {
        setenv("DM_SAVE_SYNC_CHOICE", "ask", 0)
        setenv("DM_SAVE_SYNC_PAIRED", "1", 1)
    }
    if route.usesStandby { fputs("launcher: using the secondary cloud provider\n", stderr) }
    if route.active == "0" { fputs("launcher: configured cloud folders are unavailable\n", stderr) }
    else { fputs("launcher: cloud saves through \(route.active)\n", stderr) }
}

// The mods of the game folder's Mods/mods.json (GameExtras.swift macOverlay), which AetherNX Studio and AetherNX Companion write: launcher.c mods_and_cheats takes them
// before Studio's mods.folders, so a change made on the iPhone applies at the next start without Studio opened. The game folder is the one beside the cloud save
// (DM_SAVE_SYNC, set before this from cloudSaves.folder), or the app's own in Application Support. Writes the RomFS folders, ':'-separated, into out: 1 (an empty string
// when every mod is off), 0 when the folder has no mods.json it can use (launcher.c then takes mods.folders), -1 when they do not fit
@_cdecl("dm_mac_game_mods")
public func dmMacGameMods(_ titleID: UnsafePointer<CChar>, _ out: UnsafeMutablePointer<CChar>, _ cap: Int) -> Int32 {
    guard let overlay = GameExtras.macOverlay(saveSync: getenv("DM_SAVE_SYNC").map { String(cString: $0) }, titleID: String(cString: titleID)) else { return 0 }
    let bytes = Array(overlay.joined(separator: ":").utf8CString)
    guard bytes.count <= cap else { return -1 }
    bytes.withUnsafeBufferPointer { out.update(from: $0.baseAddress!, count: bytes.count) }
    return 1
}

/// The Mac launcher's `--update-prewarm` (launcher.c; docs/frontends.md): PrewarmManifestUpdate.update without the window, for a front end.
/// One JSON line on stdout, {"result": "updated" | "up_to_date" | "not_found" | "failed" | "unavailable", "pipelines": N, "message": "..."}; exit 0 when the
/// list is settled (updated, up to date, or none online), 1 when the update failed, 2 when the app has no prewarm list to update (PrewarmManifestUpdate.available).
/// The update calls back on the main queue, so the main run loop turns until it has.
@_cdecl("dm_prewarm_manifest_update_cli")
public func dmPrewarmManifestUpdateCLI() -> Int32 {
    func emit(_ fields: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]), let line = String(data: data, encoding: .utf8) {
            print(line)
        }
        fflush(stdout)
    }
    guard PrewarmManifestUpdate.available else { emit(["result": "unavailable"]); return 2 }
    var outcome: PrewarmManifestUpdate.Result?
    PrewarmManifestUpdate.update { outcome = $0 }
    while outcome == nil { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1)) }
    switch outcome! {
    case .updated(let n): emit(["result": "updated", "pipelines": n]); return 0
    case .upToDate(let n): emit(["result": "up_to_date", "pipelines": n]); return 0
    case .notFound: emit(["result": "not_found"]); return 0
    case .failed(let message): emit(["result": "failed", "message": message]); return 1
    }
}
