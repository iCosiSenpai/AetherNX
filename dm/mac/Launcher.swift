// Mac app launcher: the settings window shown before the game starts, in the launcher's own process (launcher.c calls dm_mac_launcher before it starts the host). Its settings come from the
// app's Resources/dm/launcher.json (dm/games/settings.py with SETTINGS_PLATFORM=mac); the model and the shared parts are the iOS launcher's (dm/ios/Sources/LauncherSettings.swift,
// LauncherRow.swift), and so is the store: launcher.<VAR> in the app's preferences, which LauncherModel reads on both windowed and no-window launches (docs/frontends.md, Saved choices).
// The Mac window presents settings by category. Play sets the environment the host inherits. Closing the window ends the app before the game starts.
// "Show this window at launch" off: no window unless Option is held at launch, and LauncherModel applies the saved choices and launcher.json defaults without saving. A background launch
// leaves the window behind the active app.
import AppKit
import AVFAudio
import CoreAudio
import QuartzCore
import SwiftUI

private func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

/// The host's comparison of the two saves (dm/host/save_sync.c). This launcher links save_sync.o but imports no C header (pack_app.py builds it with swiftc and no bridging
/// header), so the symbol is declared here.
@_silgen_name("save_sync_report")
private func save_sync_report(_ save: UnsafePointer<CChar>, _ title: UnsafePointer<CChar>, _ folder: UnsafePointer<CChar>?, _ waitMs: Int32,
                              _ out: UnsafeMutablePointer<CChar>, _ n: Int) -> Int32

/// Cloud saves before Play: this Mac's save against the cloud's (SaveSyncReport, shared with the iPhone launcher), and the question it needs, as alerts.
/// It runs with the window's Play and, with the window off, before dmMacLauncher returns; DM_LAUNCHER=0 asks nothing (the host takes the newer save).
enum SaveCheck {
    enum Outcome { case play(String?), retry, cancel }

    /// The folder as launcher.c will pass it (cloud_saves_folder, dm_mac_resolve_cloud_folder): DM_SAVE_SYNC from the launch environment or an env file, else the window's route; "" or "0" = off.
    static func effectiveFolder(defaults: UserDefaults = .standard) -> String {
        getenv("DM_SAVE_SYNC").map { String(cString: $0) } ?? MacCloudRoute.current(defaults: defaults).active
    }

    /// Blocks while the cloud's file comes (SaveSyncReport.waitMs at most): call it off the main thread. nil: no report (sync is then left to the host as before)
    static func report(folder: String? = nil) -> SaveSyncReport? {
        // getenv, not ProcessInfo.environment: launcher.c sets DM_SAVE and applies the env files in this process before the window
        guard let save = getenv("DM_SAVE") else { fputs("launcher: save sync: no DM_SAVE\n", stderr); return nil }
        guard let id = info("DMTitleID"), !id.isEmpty else { fputs("launcher: save sync: no DMTitleID\n", stderr); return nil }
        let folder = folder ?? effectiveFolder()
        var buf = [CChar](repeating: 0, count: 1024)
        let r = (folder.isEmpty ? "0" : folder).withCString { save_sync_report(save, id, $0, SaveSyncReport.waitMs, &buf, buf.count) }
        let line = String(cString: buf)
        guard r == 0 else { fputs("launcher: save sync: no report on \(String(cString: save))\n", stderr); return nil }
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
                let r = report(folder: folder)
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

struct LauncherView: View {
    enum Page: Hashable, Identifiable {
        case settings(String), cloud, support

        var id: String {
            switch self {
            case .settings(let name): "settings." + name
            case .cloud: "cloud"
            case .support: "support"
            }
        }

        var title: String {
            switch self {
            case .settings(let name): Setting.text(name)   // the section's name is its identity (symbol, "Controls"); only what is shown is translated
            case .cloud: String(localized: "Cloud Saves")
            case .support: String(localized: "Support")
            }
        }

        var symbol: String {
            switch self {
            case .settings("Game"): "display"
            case .settings("Controls"): "gamecontroller"
            case .settings("Performance"): "gauge.with.dots.needle.50percent"
            case .settings: "slider.horizontal.3"
            case .cloud: "icloud"
            case .support: "questionmark.circle"
            }
        }

        var focus: LauncherFocus { .summary(id) }

        func rows(_ model: LauncherModel, advanced: Bool) -> [Setting] {
            guard case .settings(let section) = self else { return [] }
            let visible = model.rows(in: section)
            let basic = visible.filter(\.basic)
            return advanced || basic.isEmpty ? visible : basic
        }

        func offersAdvanced(_ model: LauncherModel) -> Bool {
            guard case .settings(let section) = self else { return false }
            let visible = model.rows(in: section)
            return visible.contains(where: \.basic) && visible.contains { !$0.basic }
        }
    }

    @ObservedObject var m: LauncherModel
    var problem: String? = nil
    var name = info("CFBundleName") ?? String(localized: "Game")
    var version = info("CFBundleShortVersionString") ?? ""
    let done: (Bool) -> Void
    @AppStorage("window.show") private var show = true
    @AppStorage("window.advanced") private var advanced = false
    @AppStorage("cloudSaves.folder") private var cloudFolder = ""
    @StateObject private var nav = LauncherNav()
    @StateObject private var controllers = ControllerListModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var page: Page?
    @State private var choosing = false
    @State private var checking = false
    @State private var check = 0

    private let icon = NSApp.applicationIconImage
    private let tint = GameTint.from(NSApp.applicationIconImage?.cgImage(forProposedRect: nil, context: nil, hints: nil))

    static func pages(for model: LauncherModel) -> [Page] { model.sections.map(Page.settings) + [.cloud, .support] }

    private var pages: [Page] { Self.pages(for: m) }
    private var selected: Page { page ?? pages[0] }

    private var focusOrder: [LauncherFocus] {
        var order: [LauncherFocus] = [.play]
        if problem == nil {
            order += pages.map(\.focus)
            if selected.offersAdvanced(m) { order.append(.advanced) }
            order += selected.rows(m, advanced: advanced).filter { !m.fixed.contains($0.env) }.map { .row($0.env) }
            if selected == .settings("Controls") && !controllers.merge {
                order += controllers.rows.filter { $0.player >= 0 }.map { .controller($0.id) }
            }
            if selected == .cloud && CloudSavesSection.fixed == nil {
                order.append(.cloud)
                if !cloudFolder.isEmpty { order.append(.cloudOff) }
            }
            if selected == .support { order += SupportLink.allCases.map { .support($0.rawValue) } }
            if m.changed { order.append(.reset) }
        }
        return order + [.showAtLaunch, .quit]
    }

    private func select(_ next: Page) {
        page = next
        if nav.active { nav.focus = next.focus }
    }

    private func play() {
        controllers.merge = m.values["DM_PAD_MERGE"] == "1"
        controllers.apply()
        done(true)
    }

    /// Play, once the cloud's save is compared with this Mac's: a save that changed on both sides is the player's pick, not the newer file's (SaveCheck)
    private func start() {
        guard !checking else { return }
        let folder = SaveCheck.effectiveFolder()
        guard SaveSyncReport.syncEnabled(folder) else { play(); return }
        check += 1
        checking = true
        let mine = check
        DispatchQueue.global(qos: .userInitiated).async {
            let report = SaveCheck.report(folder: folder)
            DispatchQueue.main.async {
                guard checking, check == mine else { return }
                checking = false
                switch SaveCheck.ask(report, cancel: String(localized: "Cancel")) {
                case .play(let choice): SaveCheck.apply(choice); play()
                case .retry: start()
                case .cancel: break
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            LauncherHero(icon: icon, name: name, version: version)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 14)

            if let problem {
                VStack(alignment: .leading, spacing: 8) {
                    Label("This app's settings list cannot be read.", systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text("Play starts the game with its own defaults. Pack the game again to restore its settings. (\(problem))")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(20)
            } else {
                navigation
                Divider()
                settings
            }

            footer
        }
        .frame(minWidth: 580, minHeight: 430)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            nav.order = { focusOrder }
            nav.play = start
            nav.adjust = { focus, direction in
                if case .controller(let id) = focus { controllers.step(id, direction) }
                if case .row(let env) = focus, let setting = m.settings.first(where: { $0.env == env }) {
                    m.step(setting, by: direction)
                }
            }
            nav.activate = activate
            LanPlay.follow(m)   // LAN play: the permission prompt only; the game process advertises (LauncherRow.swift)
        }
        .onChange(of: m.values["DM_LDN"] ?? "") { _, _ in LanPlay.follow(m) }
        .task { await nav.run() }
        .onChange(of: m.values["DM_PAD_MERGE"]) { _, value in
            controllers.merge = value == "1"
            controllers.refresh()
        }
        .task {
            controllers.merge = m.values["DM_PAD_MERGE"] == "1"
            while !Task.isCancelled {
                controllers.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var navigation: some View {
        HStack(spacing: 12) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(pages) { entry in
                            Button { select(entry) } label: {
                                Label(entry.title, systemImage: entry.symbol)
                                    .font(.system(.subheadline, weight: selected == entry ? .semibold : .medium))
                                    .labelStyle(.titleAndIcon)
                                    .foregroundStyle(selected == entry ? .primary : .secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(selected == entry ? tint.mark.opacity(0.1) : .clear, in: .rect(cornerRadius: 8))
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected == entry ? .isSelected : [])
                            .focusRing(nav.isFocused(entry.focus), tint, radius: 9)
                            .id(entry.id)
                        }
                    }
                    .padding(6)
                }
                .scrollIndicators(.hidden)
                .onChange(of: nav.focus) { _, focus in
                    if case .summary(let id) = focus { proxy.scrollTo(id, anchor: .center) }
                }
            }
            if selected.offersAdvanced(m) {
                Toggle("Advanced", isOn: $advanced)
                    .toggleStyle(.checkbox)
                    .focusRing(nav.isFocused(.advanced), tint, radius: 6)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 22)
        .padding(.bottom, 4)
    }

    private var settings: some View {
        ScrollViewReader { proxy in
            ScrollView {
                switch selected {
                case .settings:
                    VStack(alignment: .leading, spacing: 0) {
                        let rows = selected.rows(m, advanced: advanced)
                        ForEach(rows) { setting in
                            SettingRow(s: setting, m: m, tint: tint, focused: nav.isFocused(.row(setting.env)))
                                .padding(.vertical, 10)
                            if setting.env == "DM_LDN" && m.values["DM_LDN"] == "lan" { LanPeersField(m: m).padding(.bottom, 10) }   // LAN play's other players
                            if setting.id != rows.last?.id { Divider().opacity(0.65) }
                        }
                        if rows.contains(where: { $0.env == "DM_MIC" }) && m.values["DM_MIC"] == "1" {
                            Divider().opacity(0.65)
                            MicrophoneDevicePicker().padding(.vertical, 10)
                        }
                        if selected == .settings("Controls") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Connected Controllers").font(.headline).accessibilityAddTraits(.isHeader)
                                ConnectedControllers(controllers: controllers, tint: tint) { nav.isFocused(.controller($0)) }
                            }
                            .padding(.vertical, 12)
                        } else if rows.isEmpty {
                            Text("No settings are available in this category.").foregroundStyle(.secondary).padding(.vertical, 12)
                        }
                    }
                case .cloud:
                    CloudSavesSection(tint: tint, focused: nav.isFocused(.cloud), offFocused: nav.isFocused(.cloudOff), choose: $choosing)
                    if PrewarmManifestUpdate.available {   // this game's prewarm list from AetherNX's repository (PrewarmUpload.swift)
                        Divider().opacity(0.65)
                        PrewarmManifestSetting().padding(.vertical, 10)
                    }
                    if PrewarmUpload.available {   // a build packed with a prewarm inbox (dm/services/prewarm-inbox): none by default
                        Divider().opacity(0.65)
                        PrewarmUploadSetting().padding(.vertical, 10)
                    }
                case .support:
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(SupportLink.allCases) { link in
                            Link(destination: link.url) {
                                Label { Text(link.title) } icon: { SupportChip(link: link, size: 22) }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .help(link.subtitle)
                            .focusRing(nav.isFocused(.support(link.rawValue)), tint)
                            .id(LauncherFocus.support(link.rawValue).scrollID)
                        }
                    }
                    .padding(.vertical, 10)
                }
            }
            .defaultScrollAnchor(.top)
            .id(selected)
            .onChange(of: nav.focus) { _, focus in
                guard let focus else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    proxy.scrollTo(focus.scrollID, anchor: .center)
                }
            }
            .contentMargins(.horizontal, 26, for: .scrollContent)
            .contentMargins(.vertical, 8, for: .scrollContent)
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            if checking {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Checking the cloud save…").foregroundStyle(.secondary)
                    Spacer()
                    Button("Play Without It") { checking = false; SaveCheck.apply("offline"); play() }
                }
                .padding(.horizontal, 22)
                .padding(.top, 12)
            }
            HStack(spacing: 12) {
                Toggle("Show at launch", isOn: $show).toggleStyle(.checkbox)
                    .help("Show this window when opening the game")
                    .focusRing(nav.isFocused(.showAtLaunch), tint, radius: 6)
                Spacer()
                if problem == nil {
                    Button("Reset Defaults") { m.reset() }
                        .disabled(!m.changed)
                        .help("Restore this game's tested settings")
                        .focusRing(nav.isFocused(.reset), tint, radius: 8)
                }
                Button("Quit") { done(false) }.keyboardShortcut(.cancelAction)
                    .focusRing(nav.isFocused(.quit), tint, radius: 8)
                Button(action: start) {
                    Label("Play", systemImage: "play.fill")
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 9))
                .controlSize(.large)
                .tint(tint.fill)
                .keyboardShortcut(.defaultAction)
                .disabled(checking)
                .focusRing(nav.isFocused(.play), tint, radius: 9)
                .accessibilityHint("Starts the game with these settings")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            PadHint(nav: nav).padding(.bottom, nav.active ? 10 : 0)
        }
    }

    private func activate(_ focus: LauncherFocus) {
        switch focus {
        case .summary(let id):
            if let target = pages.first(where: { $0.id == id }) { select(target) }
        case .controller(let id): controllers.step(id, 1)
        case .row(let env):
            guard let setting = m.settings.first(where: { $0.env == env }), setting.kind != "range" else { return }
            m.step(setting, by: setting.kind == "toggle" && m.value(setting) == setting.onValue ? -1 : 1)
        case .advanced: advanced.toggle()
        case .reset: m.reset()
        case .cloud: if CloudSavesSection.fixed == nil { choosing = true }
        case .cloudOff:
            for key in ["cloudSaves.primaryRoot", "cloudSaves.fallbackRoot", "cloudSaves.fromLibrary"] { UserDefaults.standard.removeObject(forKey: key) }
            cloudFolder = ""; nav.focus = .cloud
        case .showAtLaunch: show.toggle()
        case .quit: done(false)
        case .support(let id): if let link = SupportLink(rawValue: id) { openURL(link.url) }
        default: break
        }
    }
}

private struct LauncherHero: View {
    let icon: NSImage?
    let name: String
    let version: String

    var body: some View {
        HStack(spacing: 17) {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                    .frame(width: 76, height: 76)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(name)
                    .font(.system(size: 25, weight: .semibold))
                    .tracking(-0.45)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if !version.isEmpty {
                    Text("Version \(version)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.72))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(17)
        .background {
            ZStack(alignment: .trailing) {
                Color(red: 0.045, green: 0.068, blue: 0.12)
                if let icon {
                    Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: 265, height: 265)
                        .blur(radius: 52)
                        .opacity(0.35)
                }
                LinearGradient(
                    colors: [Color(red: 0.045, green: 0.068, blue: 0.12), .clear],
                    startPoint: .leading, endPoint: .trailing
                )
            }
        }
        .clipShape(.rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.09))
                .allowsHitTesting(false)
        }
    }
}

/// The microphone the game hears (DM_MIC_DEVICE, a CoreAudio device UID; launcher.c microphone_at_launch passes the saved one). A DM_MIC_DEVICE set at launch is shown, not changed
private struct MicrophoneDevicePicker: View {
    @AppStorage("launcher.DM_MIC_DEVICE") private var savedDevice = "default"
    @State private var devices = MicrophoneInputDevices.list()

    var body: some View {
        Group {
            if let uid = getenv("DM_MIC_DEVICE") {
                let value = String(cString: uid)
                LabeledContent("Microphone input", value: devices.first { $0.uid == value }?.name ?? String(localized: "System Default"))
            } else {
                Picker("Microphone input", selection: $savedDevice) {
                    Text("System Default").tag("default")
                    if savedDevice != "default", !devices.contains(where: { $0.uid == savedDevice }) {
                        Text("Selected device unavailable").tag(savedDevice)
                    }
                    ForEach(devices) { Text($0.name).tag($0.uid) }
                }
            }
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

    /// A DualSense or DualSense Edge on USB: CoreAudio exposes its USB VID:PID at the end of ModelUID ("<name>:054C:0CE6" / ":0DF2").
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

/// Cloud saves: a folder the save is synced through (dm/host/save_sync.h), the one the iPhone app picks in its launcher's Cloud Saves section. It is kept in this app's
/// preferences as cloudSaves.folder, which launcher.c puts into DM_SAVE_SYNC before the host starts; a DM_SAVE_SYNC an env file or the launch environment set wins, and is shown here.
struct CloudSavesSection: View {
    let tint: GameTint
    let focused: Bool
    var offFocused = false
    @Binding var choose: Bool
    @AppStorage("cloudSaves.folder") private var folder = ""
    static let fixed: String? = {
        let env = ProcessInfo.processInfo.environment
        let keys = ((env["DM_ENV_FILE_KEYS"] ?? "") + " " + (env["DM_ENV_LAUNCH_KEYS"] ?? "")).split(separator: " ")
        return keys.contains("DM_SAVE_SYNC") || env["DM_SAVE_SYNC"] != nil ? env["DM_SAVE_SYNC"] : nil
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Folder") {
                Text(Self.fixed.map { $0 == "0" || $0.isEmpty ? String(localized: "Off") : Self.shown($0) } ?? (folder.isEmpty ? String(localized: "Off") : Self.shown(folder)))
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            if Self.fixed != nil {
                Label("DM_SAVE_SYNC is set by an env file or at launch, so this start uses it.", systemImage: "lock.fill").font(.callout).foregroundStyle(.secondary)
            } else {
                HStack {
                    Button(folder.isEmpty ? "Choose a Folder…" : "Choose a Different Folder…", action: pick)
                        .focusRing(focused, tint, radius: 8)
                    if !folder.isEmpty { Button("Turn Off") { clearRouting(); folder = "" }.focusRing(offFocused, tint, radius: 8) }
                }
            }
            Text("Choose the same iCloud Drive folder on each device to share saves. A replaced save is kept in save-backups.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 10)
        .id("cloud")
        .onChange(of: choose) { _, now in if now { choose = false; pick() } }
    }

    private func clearRouting() {
        for key in ["cloudSaves.primaryRoot", "cloudSaves.fallbackRoot", "cloudSaves.fromLibrary"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false; panel.canCreateDirectories = true
        panel.prompt = String(localized: "Use for Cloud Saves")
        panel.message = String(localized: "The folder the iPhone app chose in its launcher's Cloud Saves")
        panel.directoryURL = URL(fileURLWithPath: folder.isEmpty ? Self.drive : folder)
        if panel.runModal() == .OK, let url = panel.url { clearRouting(); folder = url.path }
    }

    static let drive = NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs"   // iCloud Drive, as the Finder shows it

    /// A path under iCloud Drive as the Finder and the Files app name it: iCloud Drive › Documents › dev › Zelda; any other path as it is
    static func shown(_ path: String) -> String {
        let native = CloudFolders.native().path
        if path == native || path.hasPrefix(native + "/") {
            return (["iCloud Drive", "AetherNX"] + path.dropFirst(native.count).split(separator: "/").map(String.init)).joined(separator: " › ")
        }
        guard path == drive || path.hasPrefix(drive + "/") else { return path }
        return (["iCloud Drive"] + path.dropFirst(drive.count).split(separator: "/").map(String.init)).joined(separator: " › ")
    }
}

private final class Launcher: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: LauncherModel
    let problem: String?
    var window: NSWindow?
    var play = false

    init(_ model: LauncherModel, problem: String?) { self.model = model; self.problem = problem }

    func applicationDidFinishLaunching(_ n: Notification) {
        let name = info("CFBundleName") ?? String(localized: "Game")
        let menu = NSMenu(), item = NSMenuItem(), app = NSMenu()
        app.addItem(withTitle: String(localized: "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: String(localized: "Quit \(name)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = app; menu.addItem(item); NSApp.mainMenu = menu
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 510), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "AetherNX"; w.isReleasedWhenClosed = false; w.delegate = self
        w.contentMinSize = NSSize(width: 580, height: 430)
        window = w
        if let screen = w.screen ?? NSScreen.main {
            w.setFrame(LauncherWindowLayout.initial(w.frame.size, visible: screen.visibleFrame), display: false)
        }
        let host = NSHostingView(rootView: LauncherView(m: model, problem: problem, done: { [weak self] in self?.finish($0) }))
        host.sizingOptions = []
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        // no activation and no ordering in front of another app's windows: LaunchServices activates an app opened from Finder or the Dock (applicationDidBecomeActive), open -g does not
        if NSApp.isActive { w.makeKeyAndOrderFront(nil) } else { w.orderBack(nil) }
    }
    func applicationDidBecomeActive(_ n: Notification) { window?.makeKeyAndOrderFront(nil) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {   // ⌘Q, or a logout or restart: the app ends without the game (exit 0, as Quit)
        fputs("launcher: quit without starting the game\n", stderr)
        return .terminateNow   // not terminateCancel, which a logout or restart takes as a refusal and stops
    }
    func windowWillClose(_ n: Notification) { finish(false) }

    func finish(_ play: Bool) {
        guard let w = window else { return }
        window = nil; self.play = play
        // The main thread blocks in launcher.c's waitpid once run() returns, so the window must leave the screen now: no fade-out (it runs on later run-loop passes),
        // and dmMacLauncher flushes the order-out (AppKit commits it at the end of a pass). Without both, the window stayed on screen, not responding, until the game ended
        w.animationBehavior = .none
        w.delegate = nil; w.orderOut(nil)
        NSApp.stop(nil)
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)   // run returns at the next event
    }
}

enum LauncherWindowLayout {
    static func initial(_ preferred: NSSize, visible: NSRect) -> NSRect {
        let width = min(preferred.width, visible.width)
        let height = min(preferred.height, visible.height)
        return NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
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
// DM_LAN_PEERS is not a row. A value set at launch is still fixed, or the peers field replaces it with the saved text.
@_cdecl("dm_mac_record_launch_keys")
public func dmMacRecordLaunchKeys() {
    var keys = (launcherSettings().settings ?? []).map(\.env).filter { getenv($0) != nil }
    if getenv("DM_LAN_PEERS") != nil && !keys.contains("DM_LAN_PEERS") { keys.append("DM_LAN_PEERS") }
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
        return 1
    }
    if (UserDefaults.standard.object(forKey: "window.show") as? Bool) == false && !NSEvent.modifierFlags.contains(.option) {
        fputs("launcher: settings window off (hold Option at launch to show it)\n", stderr)
        guard SaveCheck.withoutWindow() else { return 0 }
        LauncherModel(settings).apply(persist: false)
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

private struct MacCloudRoute {
    let active: String
    var standby: String? = nil
    var usesStandby = false
    var hasFallback = false

    static func current(defaults: UserDefaults = .standard) -> Self {
        let configured = defaults.string(forKey: "cloudSaves.folder") ?? ""
        guard !configured.isEmpty else { return Self(active: "") }
        let primary = defaults.string(forKey: "cloudSaves.primaryRoot")
        guard let primary, !primary.isEmpty, let id = info("DMTitleID") else { return Self(active: configured) }

        let fallback = defaults.string(forKey: "cloudSaves.fallbackRoot")
        let paths = CloudFolders.destinations(primary: primary, fallback: fallback, name: info("CFBundleName") ?? "Game", titleID: id)
        let main = paths.primary?.path
        let standby = paths.fallback?.path
        return Self(active: main ?? standby ?? "0", standby: main != nil && standby != main ? standby : nil,
                    usesStandby: main == nil && standby != nil, hasFallback: fallback != nil)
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
