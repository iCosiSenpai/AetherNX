// In-game menu: opened over the paused game by the touch controls' menu button, a controller's Home button, or − and + held together (DmGamepad.m, front_ios.m dm_ingame_menu_request).
// A panel at the trailing edge with the game's last picture dimmed beside it, in the look AetherNX Companion shows (GameLook.swift). Its first page has the screenshot, Mute sound
// and a button for each group of settings, which opens the group's own page; every row has an info button that says what it is. The picture settings and the touch controls change at once; a setting the host reads only when the
// game starts (anisotropic filtering, Metal 4 pipelines) is marked for the next start. Choices the launcher also offers are saved the way the launcher saves them ("launcher.<VAR>"
// in UserDefaults, only while they differ from the game's default; LauncherModel.apply), so the next start and the launcher show them; a value an env file or the launch environment
// fixed is shown, not changed. A controller moves through it by polling (the game's own controller handlers stay in place, as for the launcher): up and down move, left and right
// change the value, A chooses, B goes back a page or resumes, + or Home resume.
import SwiftUI
import UIKit
import GameController

/// The launcher's list for this game (dm/launcher.json): which rows it has, their defaults, and which values are fixed
@MainActor final class LauncherChoices {
    private var byEnv: [String: Setting] = [:]
    private let fixed: Set<String>
    init() {
        let env = ProcessInfo.processInfo.environment
        fixed = Set(((env["DM_ENV_FILE_KEYS"] ?? "") + " " + (env["DM_ENV_LAUNCH_KEYS"] ?? "")).split(separator: " ").map(String.init))
        let dir = getenv("DM_APP_DM").map { URL(fileURLWithPath: String(cString: $0)) } ?? Bundle.main.resourceURL?.appendingPathComponent("dm")   // a game of several programs: the running one's (main.m)
        if let url = dir?.appendingPathComponent("launcher.json"), let data = try? Data(contentsOf: url),
           let file = try? JSONDecoder().decode(SettingsFile.self, from: data) {
            for s in file.settings { byEnv[s.env] = s }
        }
    }
    func offers(_ env: String) -> Bool { byEnv[env] != nil }
    func isFixed(_ env: String) -> Bool { fixed.contains(env) }
    func setting(_ env: String) -> Setting? { byEnv[env] }
    /// What the settings list says the setting is, in the player's language: the info button's words, the same before the game and in it
    func about(_ env: String) -> String { byEnv[env]?.note ?? "" }
    /// The value the game started with: what the launcher (or an env file) put in the environment, else the game's default
    func current(_ env: String) -> String? { getenv(env).map { String(cString: $0) } ?? byEnv[env]?.def }
    func isOn(_ env: String) -> Bool { guard let v = current(env) else { return false }; return v == (byEnv[env]?.onValue ?? "1") }
    /// Keeps a choice as the launcher's Play does, and puts it in the environment (what the host reads at its next start)
    func save(_ env: String, _ value: String) {
        guard !fixed.contains(env) else { return }
        setenv(env, value, 1)
        guard let s = byEnv[env], getenv("DM_SAVED_CHOICES").map({ String(cString: $0) }) != "0" else { return }
        if s.isDefault(value) { UserDefaults.standard.removeObject(forKey: "launcher." + env) } else { UserDefaults.standard.set(value, forKey: "launcher." + env) }
        fputs("in-game menu: \(env)=\(value)\n", stderr)
    }
    func save(_ env: String, on: Bool) { save(env, on ? (byEnv[env]?.onValue ?? "1") : (byEnv[env]?.offValue ?? "0")) }
}

/// The groups of the menu, each a page of its own
enum MenuPage: String, CaseIterable {
    case picture, controllers, touch, performance
    var title: String {
        switch self {
        case .picture: String(localized: "Picture")
        case .controllers: String(localized: "Controllers")
        case .touch: String(localized: "Touch controls")
        case .performance: String(localized: "Performance")
        }
    }
    var symbol: String {
        switch self {
        case .picture: "photo"
        case .controllers: "gamecontroller"
        case .touch: "hand.tap"
        case .performance: "gauge.with.dots.needle.67percent"
        }
    }
}

enum MenuItem: Hashable { case back, page(MenuPage), controller(ObjectIdentifier), buttons, deadzone, resume, screenshot, upscale, sharpen, pixels, fit, fps, hud, aniso, metal4, mute, layout, opacity, size, edit, swapFace, leftStick, dpad, rightStick, haptics, shown, reset, quit }

/// The menu's values. Each change goes to the host or the touch controls at once (ingame.h) and is kept
@MainActor @Observable final class InGameMenuModel {
    let choices = LauncherChoices()
    let upscaleSupported = dm_present_upscale_supported() != 0
    let tapAllowed = dm_pad_tap_allowed() != 0

    var upscale = dm_present_upscale() != 0 { didSet { dm_present_set_upscale(upscale ? 1 : 0); choices.save("DM_PRESENT_UPSCALE", upscale ? "metalfx" : "off") } }
    var sharpen = Double(dm_present_sharpen()) { didSet { dm_present_set_sharpen(Float(sharpen)); choices.save("DM_PRESENT_SHARPEN", String(format: "%.2f", sharpen)) } }
    var sharpPixels = dm_present_nearest() != 0 { didSet { dm_present_set_nearest(sharpPixels ? 1 : 0); choices.save("DM_PRESENT_FILTER", sharpPixels ? "nearest" : "linear") } }
    var stretch = dm_present_stretch() != 0 { didSet { front_set_stretch(stretch ? 1 : 0); choices.save("DM_PRESENT_FIT", stretch ? "stretch" : "aspect") } }
    var fpsCounter = front_fps_counter() != 0 { didSet { front_set_fps_counter(fpsCounter ? 1 : 0); choices.save("DM_SHOW_FPS", on: fpsCounter) } }
    var metalHUD = front_metal_hud() != 0 { didSet { front_set_metal_hud(metalHUD ? 1 : 0); choices.save("DM_METAL_HUD", on: metalHUD) } }
    var aniso: String { didSet { choices.save("DM_ANISO", aniso) } }   // next start
    var metal4: Bool { didSet { choices.save("DM_PSO_MTL4", on: metal4) } }   // next start
    var muted: Bool { didSet { guard !choices.isFixed("DM_AUDIO_MUTE") else { return }; choices.save("DM_AUDIO_MUTE", on: muted); _ = dm_setting_live("DM_AUDIO_MUTE", muted ? "1" : "0") } }   // at once (front_ios.m)

    var buttonsByLabel = dm_pad_buttons() != 0 { didSet { guard !choices.isFixed("DM_PAD_BUTTONS") else { return }; dm_pad_set_buttons(buttonsByLabel ? 1 : 0); choices.save("DM_PAD_BUTTONS", buttonsByLabel ? "label" : "position") } }
    var deadzone = Double(dm_pad_deadzone()) { didSet { guard !choices.isFixed("DM_PAD_DEADZONE") else { return }; dm_pad_set_deadzone(Float(deadzone)); choices.save("DM_PAD_DEADZONE", String(format: "%.2f", deadzone)) } }

    var layout = Int(dm_pad_layout()) { didSet { if layout != oldValue { dm_pad_set_layout(Int32(layout)); readShown() } } }
    var swapFace = dm_pad_swap_face() != 0 { didSet { dm_pad_set_swap_face(swapFace ? 1 : 0) } }
    // Which of the left stick, D-pad and right stick the current layout draws (DmGamepad.m keeps a choice per layout)
    var leftStick = dm_pad_control_shown(0) != 0 { didSet { dm_pad_set_control_shown(0, leftStick ? 1 : 0) } }
    var dpad = dm_pad_control_shown(1) != 0 { didSet { dm_pad_set_control_shown(1, dpad ? 1 : 0) } }
    var rightStick = dm_pad_control_shown(2) != 0 { didSet { dm_pad_set_control_shown(2, rightStick ? 1 : 0) } }
    func readShown() { leftStick = dm_pad_control_shown(0) != 0; dpad = dm_pad_control_shown(1) != 0; rightStick = dm_pad_control_shown(2) != 0 }
    var opacity = Double(dm_pad_opacity()) { didSet { dm_pad_set_opacity(Float(opacity)) } }
    var size = Double(dm_pad_scale()) { didSet { dm_pad_set_scale(Float(size)) } }
    var haptics = dm_pad_haptics() != 0 { didSet { guard !choices.isFixed("DM_TOUCH_HAPTICS") else { return }; dm_pad_set_haptics(haptics ? 1 : 0); choices.save("DM_TOUCH_HAPTICS", on: haptics) } }
    var controlsShown = dm_pad_visible() != 0 { didSet { dm_pad_set_visible(controlsShown ? 1 : 0) } }

    init() {
        let c = choices
        aniso = c.current("DM_ANISO") ?? "0"
        metal4 = c.isOn("DM_PSO_MTL4")
        muted = c.isOn("DM_AUDIO_MUTE")
    }

    /// Differs from the game's tested default: the launcher's 7 pt tint dot, for the rows both screens have
    func changed(_ env: String, _ value: String) -> Bool { choices.setting(env).map { !$0.isDefault(value) } ?? false }
    func changed(_ env: String, on: Bool) -> Bool { choices.setting(env).map { !$0.isDefault(on ? $0.onValue : $0.offValue) } ?? false }

    var anisoOptions: [[String]] { choices.setting("DM_ANISO")?.options?.filter { $0.count == 2 } ?? [] }
    var layoutOptions: [(Int, String)] { [(0, "2D"), (1, "3D")] + (tapAllowed ? [(2, String(localized: "Tap"))] : []) }

    /// The rows a controller moves through on a page (nil: the first one), in screen order
    func order(on page: MenuPage?) -> [MenuItem] {
        switch page {
        case nil:
            return [.resume, .screenshot] + (choices.offers("DM_AUDIO_MUTE") ? [.mute] : []) + MenuPage.allCases.map { .page($0) } + [.quit]
        case .picture:
            return [.back, .upscale, .sharpen, .pixels, .fit] + (anisoOptions.isEmpty ? [] : [.aniso])
        case .controllers:
            return [.back, .buttons, .deadzone]
        case .touch:   // Tap draws no controls
            return [.back, .shown, .layout, .opacity, .size, .edit] + (layout != 2 ? [.leftStick, .dpad, .rightStick, .swapFace] : []) + [.haptics, .reset]
        case .performance:
            return [.back, .fps] + (choices.offers("DM_METAL_HUD") ? [.hud] : []) + (choices.offers("DM_PSO_MTL4") ? [.metal4] : [])
        }
    }

    func resetControls() {
        dm_pad_reset_layout()
        opacity = Double(dm_pad_opacity()); size = Double(dm_pad_scale()); controlsShown = dm_pad_visible() != 0
        swapFace = dm_pad_swap_face() != 0; readShown()
    }

    /// A controller's left or right on a row
    func step(_ item: MenuItem, _ d: Int) {
        func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, v)) }
        switch item {
        case .buttons: if !choices.isFixed("DM_PAD_BUTTONS") { buttonsByLabel = d > 0 }
        case .deadzone: if !choices.isFixed("DM_PAD_DEADZONE") { deadzone = clamp(((deadzone + Double(d) * 0.01) * 100).rounded() / 100, 0, 0.3) }
        case .controller: break   // the view routes this to the connected-controller list
        case .upscale: if upscaleSupported && !choices.isFixed("DM_PRESENT_UPSCALE") { upscale = d > 0 }
        case .sharpen: if !choices.isFixed("DM_PRESENT_SHARPEN") { sharpen = clamp(((sharpen + Double(d) * 0.05) * 20).rounded() / 20, 0, 1) }
        case .pixels: if !choices.isFixed("DM_PRESENT_FILTER") { sharpPixels = d > 0 }
        case .fit: if !choices.isFixed("DM_PRESENT_FIT") { stretch = d > 0 }
        case .fps: if !choices.isFixed("DM_SHOW_FPS") { fpsCounter = d > 0 }
        case .hud: if !choices.isFixed("DM_METAL_HUD") { metalHUD = d > 0 }
        case .metal4: if !choices.isFixed("DM_PSO_MTL4") { metal4 = d > 0 }
        case .mute: if !choices.isFixed("DM_AUDIO_MUTE") { muted = d > 0 }
        case .haptics: if !choices.isFixed("DM_TOUCH_HAPTICS") { haptics = d > 0 }
        case .shown: controlsShown = d > 0
        case .swapFace: swapFace = d > 0
        case .leftStick: leftStick = d > 0
        case .dpad: dpad = d > 0
        case .rightStick: rightStick = d > 0
        case .aniso:
            guard !choices.isFixed("DM_ANISO"), let i = anisoOptions.firstIndex(where: { $0[0] == aniso }) ?? anisoOptions.indices.first else { return }
            aniso = anisoOptions[max(0, min(anisoOptions.count - 1, i + d))][0]
        case .layout:
            let o = layoutOptions.map(\.0); let i = o.firstIndex(of: layout) ?? 0
            layout = o[max(0, min(o.count - 1, i + d))]
        case .opacity: opacity = clamp(((opacity + Double(d) * 0.1) * 10).rounded() / 10, 0.2, 1)
        case .size: size = clamp(((size + Double(d) * 0.05) * 20).rounded() / 20, 0.7, 1.3)
        case .resume, .screenshot, .edit, .reset, .quit, .back, .page: break
        }
    }
}

/// Controller and keyboard navigation by polling. The button that opened the menu (Home, − and + together, or a keyboard's Escape) is still down when it appears: buttons held
/// at the first look count only once released and pressed again. A keyboard moves with the arrow keys (or W A S D), chooses with Return, Space or J and resumes with Escape or K
/// (the game's own keys for A and B, DmGamepad.m), while the menu is up the game gets none of them
@MainActor @Observable final class InGameNav {
    var focus: MenuItem?
    private(set) var active = false
    private(set) var glyphs: (a: String, b: String) = ("a.circle", "b.circle")
    @ObservationIgnored var order: () -> [MenuItem] = { [] }
    @ObservationIgnored var adjust: (MenuItem, Int) -> Void = { _, _ in }
    @ObservationIgnored var activate: (MenuItem) -> Void = { _ in }
    @ObservationIgnored var resume: () -> Void = {}
    /// B: back to the first page; false when it is the one shown, and B resumes
    @ObservationIgnored var back: () -> Bool = { false }
    @ObservationIgnored private var held: [String: Date] = [:]
    @ObservationIgnored private var lastFire: [String: Date] = [:]
    @ObservationIgnored private var primed = false

    func isFocused(_ f: MenuItem) -> Bool { active && focus == f }

    func run() async {
        while !Task.isCancelled {
            poll()
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
    private func move(_ d: Int) {
        let o = order(); guard !o.isEmpty else { return }
        active = true
        guard let f = focus, let i = o.firstIndex(of: f) else { focus = o.first; return }
        focus = o[max(0, min(o.count - 1, i + d))]
    }
    private func poll() {
        var up = false, down = false, left = false, right = false, a = false, b = false, back = false
        for c in GCController.controllers() {
            guard let g = c.extendedGamepad else { continue }
            up = up || g.dpad.up.isPressed || g.leftThumbstick.yAxis.value > 0.5
            down = down || g.dpad.down.isPressed || g.leftThumbstick.yAxis.value < -0.5
            left = left || g.dpad.left.isPressed || g.leftThumbstick.xAxis.value < -0.5
            right = right || g.dpad.right.isPressed || g.leftThumbstick.xAxis.value > 0.5
            a = a || g.buttonA.isPressed; b = b || g.buttonB.isPressed
            back = back || g.buttonMenu.isPressed || (g.buttonHome?.isPressed ?? false)
            if a || b || up || down || left || right {
                let now = (a: g.buttonA.sfSymbolsName ?? "a.circle", b: g.buttonB.sfSymbolsName ?? "b.circle")
                if now != glyphs { glyphs = now }
            }
        }
        if let k = GCKeyboard.coalesced?.keyboardInput {
            func key(_ c: GCKeyCode) -> Bool { k.button(forKeyCode: c)?.isPressed ?? false }
            let ku = key(.upArrow) || key(.keyW), kd = key(.downArrow) || key(.keyS), kl = key(.leftArrow) || key(.keyA), kr = key(.rightArrow) || key(.keyD)
            let ka = key(.returnOrEnter) || key(.spacebar) || key(.keyJ), kb = key(.keyK), kesc = key(.escape)
            up = up || ku; down = down || kd; left = left || kl; right = right || kr; a = a || ka; b = b || kb; back = back || kesc
            if ku || kd || kl || kr || ka || kb, glyphs != ("return", "escape") { glyphs = ("return", "escape") }
        }
        if !primed {   // what is held now opened the menu: it counts once released
            primed = true
            for (k, v) in [("up", up), ("down", down), ("left", left), ("right", right), ("a", a), ("b", b), ("back", back)] where v { held[k] = .distantFuture }
            return
        }
        if fires("up", up, repeats: true) { move(-1) }
        if fires("down", down, repeats: true) { move(1) }
        if fires("left", left, repeats: true) { if let f = focus { active = true; adjust(f, -1) } else { move(0) } }
        if fires("right", right, repeats: true) { if let f = focus { active = true; adjust(f, 1) } else { move(0) } }
        if fires("a", a, repeats: false) { if let f = focus { active = true; activate(f) } else { move(0) } }
        if fires("b", b, repeats: false), !self.back() { resume() }
        if fires("back", back, repeats: false) { resume() }
    }
    private func fires(_ k: String, _ down: Bool, repeats: Bool) -> Bool {
        let now = Date()
        guard down else { held[k] = nil; return false }
        guard let t0 = held[k] else { held[k] = now; lastFire[k] = now; return true }
        guard repeats, t0 != .distantFuture, now.timeIntervalSince(t0) > 0.4, now.timeIntervalSince(lastFire[k] ?? t0) > 0.09 else { return false }
        lastFire[k] = now; return true
    }
}

/// The launcher's changed-value mark: a 7 pt dot in the game's tint before the name
private struct ChangedDot: View {
    let on: Bool
    let tint: GameTint
    var body: some View { if on { Circle().fill(tint.mark).frame(width: 7, height: 7).accessibilityHidden(true) } }
}

/// A row's name, after the changed dot, with its info button beside it
private struct MenuName: View {
    let title: String
    let about: String
    let changed: Bool
    let tint: GameTint
    var body: some View {
        HStack(spacing: 6) {
            ChangedDot(on: changed, tint: tint)
            Text(title).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)   // VoiceOver reads the control, which carries the name
            if !about.isEmpty { InfoButton(title: title, text: about) }
        }
    }
}

/// One setting on the panel: its name, an optional value, the control, and a note for what holds now (the next start, a value fixed by an env file). A compact
/// control (a segmented choice) sits beside the name when both fit and under it when they do not, so a row reflows rather than clips (the launcher's Whole Row Rule);
/// a slider always goes under
private struct MenuRow<Control: View>: View {
    let title: String
    let about: String
    var value: String? = nil
    var note: String? = nil
    var changed = false
    var inline = false
    let focused: Bool
    let tint: GameTint
    @ViewBuilder let control: Control
    @Environment(\.look) private var look
    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            MenuName(title: title, about: about, changed: changed, tint: tint)
            Spacer(minLength: 8)
            if let value { Text(value).monospacedDigit().contentTransition(.numericText()).foregroundStyle(.dim).accessibilityHidden(true) }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if inline {
                NameAndControl(stretches: true) {
                    MenuName(title: title, about: about, changed: changed, tint: tint)
                    control.accented(look)
                }
            } else {
                name
                control.accented(look)
            }
            if let note { Text(note).font(.footnote).foregroundStyle(.dim) }
        }
        .padding(12)
        .modifier(LookSurface())
        .focusRing(focused, tint, radius: look.radius)
    }
}

/// A choice: segmented while its labels fit at the reader's text size, a menu at the accessibility sizes, where a segmented control would truncate them
private struct ChoicePicker<Value: Hashable, Content: View>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        if typeSize.isAccessibilitySize { Picker(title, selection: $selection) { content }.pickerStyle(.menu) }
        else { Picker(title, selection: $selection) { content }.pickerStyle(.segmented).labelsHidden() }
    }
}

/// A switch on the panel: the name beside the switch, the note under it
private struct MenuToggle: View {
    let title: String
    let about: String
    var symbol: String? = nil
    @Binding var isOn: Bool
    var note: String? = nil
    var disabled = false
    var changed = false
    let focused: Bool
    let tint: GameTint
    @Environment(\.look) private var look
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: symbol == nil ? 8 : 12) {
                if let symbol { Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 26).foregroundStyle(look.link).accessibilityHidden(true) }
                MenuName(title: title, about: about, changed: changed, tint: tint).fontWeight(symbol == nil ? .regular : .semibold)
                Spacer(minLength: 0)
                Toggle(title, isOn: $isOn).labelsHidden().accented(look).disabled(disabled)
            }
            if let note { Text(note).font(.footnote).foregroundStyle(.dim) }
        }
        .padding(12)
        .modifier(LookSurface())
        .focusRing(focused, tint, radius: look.radius)
    }
}

/// Something the panel does at once: its symbol and name, and an info button with what happens
private struct MenuAction: View {
    let title: String
    let about: String
    let symbol: String
    var role: ButtonRole? = nil
    let focused: Bool
    let tint: GameTint
    let action: () -> Void
    @Environment(\.look) private var look
    var body: some View {
        HStack(spacing: 0) {
            Button(role: role, action: action) {
                HStack(spacing: 12) {
                    Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 26).foregroundStyle(role == .destructive ? look.danger : look.link)
                    Text(title).fontWeight(.semibold).foregroundStyle(role == .destructive ? look.danger : look.ink)
                    Spacer(minLength: 0)
                }
                .padding(12).frame(minHeight: 52).contentShape(.rect)
            }
            .buttonStyle(PressRow())
            .accessibilityHint(about)
            InfoButton(title: title, text: about).padding(.trailing, 14)
        }
        .modifier(LookSurface())
        .focusRing(focused, tint, radius: look.radius)
    }
}

struct InGameMenuView: View {
    @Bindable var model: InGameMenuModel
    let name: String
    let icon: UIImage?
    let tint: GameTint
    let resume: () -> Void
    let edit: () -> Void
    let screenshot: () -> Void   // resumes, then front_screenshot_take: the game's next picture, without the menu or the touch controls (front_ios.m)
    let quit: () -> Void         // resumes, then front_ios_quit: a game that asked to save before it ends does so first
    @State private var nav = InGameNav()
    @State private var page: MenuPage?
    @StateObject private var controllers = ControllerListModel(live: true)
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func open(_ p: MenuPage?) {
        let was = page
        if reduceMotion { page = p } else { withAnimation(.snappy(duration: 0.22, extraBounce: 0)) { page = p } }
        if nav.active { nav.focus = p == nil ? was.map { .page($0) } : .back }
    }

    private static let nextStart = String(localized: "Applies at the next start.")
    private func fixedNote(_ env: String) -> String? { model.choices.isFixed(env) ? String(localized: "Set by env.txt or at launch.") : nil }
    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                Color.clear.contentShape(Rectangle()).onTapGesture(perform: resume).accessibilityHidden(true)   // beside the panel: resume
                panel.frame(width: panelWidth(geo.size.width))
            }
        }
        .background(Color.black.opacity(0.45).ignoresSafeArea())
        .task {
            nav.order = {
                model.order(on: page) + (page == .controllers ? controllers.rows.map { .controller($0.id) } : [])
            }
            nav.adjust = { item, d in if case .controller(let id) = item { controllers.step(id, d) } else { model.step(item, d) } }
            nav.activate = { item in
                switch item {
                case .controller(let id): controllers.step(id, 1)
                case .buttons: model.step(.buttons, model.buttonsByLabel ? -1 : 1)
                case .deadzone: model.step(.deadzone, 1)
                case .back: open(nil)
                case .page(let p): open(p)
                case .resume: resume()
                case .screenshot: screenshot()
                case .edit: edit()
                case .reset: model.resetControls()
                case .quit: quit()
                case .upscale: model.step(.upscale, model.upscale ? -1 : 1)
                case .pixels: model.step(.pixels, model.sharpPixels ? -1 : 1)
                case .fit: model.step(.fit, model.stretch ? -1 : 1)
                case .fps: model.step(.fps, model.fpsCounter ? -1 : 1)
                case .hud: model.step(.hud, model.metalHUD ? -1 : 1)
                case .metal4: model.step(.metal4, model.metal4 ? -1 : 1)
                case .mute: model.step(.mute, model.muted ? -1 : 1)
                case .haptics: model.step(.haptics, model.haptics ? -1 : 1)
                case .shown: model.controlsShown.toggle()
                case .swapFace: model.swapFace.toggle()
                case .leftStick: model.leftStick.toggle()
                case .dpad: model.dpad.toggle()
                case .rightStick: model.rightStick.toggle()
                case .layout: model.step(.layout, 1)
                case .aniso: model.step(.aniso, 1)
                case .sharpen, .opacity, .size: model.step(item, 1)
                }
            }
            nav.resume = resume
            nav.back = { if page == nil { return false }; open(nil); return true }
            await nav.run()
        }
        .task {
            controllers.merge = getenv("DM_PAD_MERGE").map { String(cString: $0) != "0" } ?? false
            while !Task.isCancelled { controllers.refresh(); try? await Task.sleep(for: .seconds(1)) }
        }
    }

    private func panelWidth(_ w: CGFloat) -> CGFloat {
        typeSize.isAccessibilitySize ? min(w - 24, max(420, w * 0.8)) : min(460, max(340, w * 0.5))
    }

    private var panel: some View {
        let shape = RoundedRectangle(cornerRadius: max(look.radius, 6) + 8, style: .continuous)
        return VStack(spacing: 0) {
            header
            Rectangle().fill(look.boxLine).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        switch page {
                        case nil: firstPage
                        case .picture: pictureRows
                        case .controllers: controllerRows
                        case .touch: controlRows
                        case .performance: performanceRows
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                }
                .id(page)   // each page from its top
                .transition(reduceMotion || page == nil ? .opacity : .opacity.combined(with: .offset(x: 24)))
                .onChange(of: nav.focus) { _, f in if let f { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(f, anchor: .center) } } }
            }
            if nav.active {
                HStack(spacing: 14) {
                    Label("Choose", systemImage: nav.glyphs.a)
                    Label(page == nil ? "Resume" : "Back", systemImage: nav.glyphs.b)
                }
                .font(.footnote).foregroundStyle(.dim).labelStyle(.titleAndIcon)
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
        }
        .background { ZStack { LookBackdrop(art: icon); if look.isDark { Color.black.opacity(0.12) } }.clipShape(shape) }
        .clipShape(shape)
        .overlay { shape.strokeBorder(look.boxLine, lineWidth: 1).allowsHitTesting(false) }
        .padding(.vertical, 10).padding(.trailing, 10)
        .accessibilityAction(.escape, resume)
    }

    /// The first settings of a page, under its name
    private func detail(_ p: MenuPage) -> String {
        let names: [String] = switch p {
        case .picture: [String(localized: "Upscaling"), String(localized: "Sharpness"), String(localized: "Pixels")]
        case .controllers: [String(localized: "Button layout"), String(localized: "Stick dead zone")]
        case .touch: [String(localized: "Layout"), String(localized: "Opacity"), String(localized: "Size")]
        case .performance: [String(localized: "Frame-rate counter")] + (model.choices.offers("DM_PSO_MTL4") ? [String(localized: "Metal 4 pipelines")] : [])
        }
        return names.joined(separator: ", ")
    }

    @ViewBuilder private var firstPage: some View {
        MenuAction(title: String(localized: "Take Screenshot"), about: String(localized: "Resumes the game and saves its next picture to Photos"), symbol: "camera",
                   focused: nav.isFocused(.screenshot), tint: tint, action: screenshot).id(MenuItem.screenshot)
        if model.choices.offers("DM_AUDIO_MUTE") {
            MenuToggle(title: String(localized: "Mute sound"), about: model.choices.about("DM_AUDIO_MUTE"), symbol: "speaker.slash", isOn: $model.muted, note: fixedNote("DM_AUDIO_MUTE"),
                       disabled: model.choices.isFixed("DM_AUDIO_MUTE"), changed: model.changed("DM_AUDIO_MUTE", on: model.muted), focused: nav.isFocused(.mute), tint: tint).id(MenuItem.mute)
        }
        LookHeading(text: String(localized: "Options")).padding(.top, 8).padding(.leading, 4).accessibilityAddTraits(.isHeader)
        VStack(spacing: 0) {
            ForEach(MenuPage.allCases, id: \.self) { p in
                if p != MenuPage.allCases.first { Rectangle().fill(look.boxLine).frame(height: 1).padding(.leading, 50) }
                GroupRow(icon: p.symbol, title: p.title, detail: detail(p), focused: nav.isFocused(.page(p))) { open(p) }.id(MenuItem.page(p))
            }
        }
        .modifier(LookSurface())
        MenuAction(title: String(localized: "Quit Game"), about: String(localized: "Closes the game after it has written what it still has to save"), symbol: "rectangle.portrait.and.arrow.right",
                   role: .destructive, focused: nav.isFocused(.quit), tint: tint, action: quit).padding(.top, 8).id(MenuItem.quit)
    }

    @ViewBuilder private var performanceRows: some View {
        MenuToggle(title: String(localized: "Frame-rate counter"), about: model.choices.about("DM_SHOW_FPS"), isOn: $model.fpsCounter, note: fixedNote("DM_SHOW_FPS"), disabled: model.choices.isFixed("DM_SHOW_FPS"),
                   changed: model.changed("DM_SHOW_FPS", on: model.fpsCounter), focused: nav.isFocused(.fps), tint: tint).id(MenuItem.fps)
        if model.choices.offers("DM_METAL_HUD") {
            MenuToggle(title: String(localized: "Performance HUD"), about: model.choices.about("DM_METAL_HUD"), isOn: $model.metalHUD, note: fixedNote("DM_METAL_HUD"), disabled: model.choices.isFixed("DM_METAL_HUD"),
                       changed: model.changed("DM_METAL_HUD", on: model.metalHUD), focused: nav.isFocused(.hud), tint: tint).id(MenuItem.hud)
        }
        if model.choices.offers("DM_PSO_MTL4") {
            MenuToggle(title: String(localized: "Metal 4 pipelines"), about: model.choices.about("DM_PSO_MTL4"), isOn: $model.metal4, note: fixedNote("DM_PSO_MTL4") ?? Self.nextStart,
                       disabled: model.choices.isFixed("DM_PSO_MTL4"), changed: model.changed("DM_PSO_MTL4", on: model.metal4), focused: nav.isFocused(.metal4), tint: tint).id(MenuItem.metal4)
        }
    }

    @ViewBuilder private var header: some View {
        HStack(spacing: 12) {
            if let page {
                Button { open(nil) } label: { Label("Back", systemImage: "chevron.left").labelStyle(.iconOnly).font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(.rect) }
                    .buttonStyle(.plain).foregroundStyle(look.link)
                    .focusRing(nav.isFocused(.back), tint, radius: 10).id(MenuItem.back)
                Text(page.title).font(look.title(20)).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
            } else {
                if let icon {
                    Image(uiImage: icon).resizable().frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: min(look.radius, 10), style: .continuous))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(look.title(17)).lineLimit(2)
                    Text("Paused").font(.subheadline).foregroundStyle(.dim)
                }
            }
            Spacer(minLength: 8)
            Button(action: resume) { Label("Resume", systemImage: "play.fill") }
                .buttonStyle(LookPlayStyle(compact: true)).fixedSize()
                .focusCapsule(nav.isFocused(.resume), tint)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .id(MenuItem.resume)
    }

    @ViewBuilder private var pictureRows: some View {
        MenuRow(title: String(localized: "Upscaling"), about: model.choices.about("DM_PRESENT_UPSCALE"), note: model.upscaleSupported ? fixedNote("DM_PRESENT_UPSCALE") : String(localized: "This GPU has no MetalFX spatial scaler."),
                changed: model.changed("DM_PRESENT_UPSCALE", model.upscale ? "metalfx" : "off"), inline: true, focused: nav.isFocused(.upscale), tint: tint) {
            ChoicePicker(title: "Upscaling", selection: $model.upscale) { Text("Standard").tag(false); Text("MetalFX").tag(true) }
                .disabled(!model.upscaleSupported || model.choices.isFixed("DM_PRESENT_UPSCALE"))
        }.id(MenuItem.upscale)
        MenuRow(title: String(localized: "Sharpness"), about: model.choices.about("DM_PRESENT_SHARPEN"), value: model.sharpen > 0 ? percent(model.sharpen) : String(localized: "Off"), note: fixedNote("DM_PRESENT_SHARPEN"),
                changed: model.changed("DM_PRESENT_SHARPEN", String(format: "%.2f", model.sharpen)), focused: nav.isFocused(.sharpen), tint: tint) {
            Slider(value: $model.sharpen, in: 0...1, step: 0.05) { Text("Sharpness") }
                .disabled(model.choices.isFixed("DM_PRESENT_SHARPEN"))
                .accessibilityValue(model.sharpen > 0 ? percent(model.sharpen) : String(localized: "Off"))
        }.id(MenuItem.sharpen)
        MenuRow(title: String(localized: "Pixels"), about: model.choices.about("DM_PRESENT_FILTER"), note: fixedNote("DM_PRESENT_FILTER"),
                changed: model.changed("DM_PRESENT_FILTER", model.sharpPixels ? "nearest" : "linear"), inline: true, focused: nav.isFocused(.pixels), tint: tint) {
            ChoicePicker(title: "Pixels", selection: $model.sharpPixels) { Text("Smooth").tag(false); Text("Sharp").tag(true) }
                .disabled(model.choices.isFixed("DM_PRESENT_FILTER"))
        }.id(MenuItem.pixels)
        MenuRow(title: String(localized: "Picture shape"), about: model.choices.about("DM_PRESENT_FIT"), note: fixedNote("DM_PRESENT_FIT"), changed: model.changed("DM_PRESENT_FIT", model.stretch ? "stretch" : "aspect"), inline: true,
                focused: nav.isFocused(.fit), tint: tint) {
            ChoicePicker(title: "Picture shape", selection: $model.stretch) { Text("Game's shape").tag(false); Text("Fill screen").tag(true) }
                .disabled(model.choices.isFixed("DM_PRESENT_FIT"))
        }.id(MenuItem.fit)
        if !model.anisoOptions.isEmpty {
            MenuRow(title: String(localized: "Texture filtering"), about: model.choices.about("DM_ANISO"), note: fixedNote("DM_ANISO") ?? Self.nextStart,
                    changed: model.changed("DM_ANISO", model.aniso), focused: nav.isFocused(.aniso), tint: tint) {
                ChoicePicker(title: "Texture filtering", selection: $model.aniso) { ForEach(model.anisoOptions, id: \.[0]) { o in Text(Setting.label(of: o)).tag(o[0]) } }
                    .disabled(model.choices.isFixed("DM_ANISO"))
            }.id(MenuItem.aniso)
        }
    }

    @ViewBuilder private var controllerRows: some View {
        MenuRow(title: String(localized: "Button layout"), about: model.choices.about("DM_PAD_BUTTONS"), note: fixedNote("DM_PAD_BUTTONS"),
                changed: model.changed("DM_PAD_BUTTONS", model.buttonsByLabel ? "label" : "position"), focused: nav.isFocused(.buttons), tint: tint) {
            Picker("Button layout", selection: $model.buttonsByLabel) { Text("Switch: A on the right").tag(false); Text("Xbox / PlayStation: A at the bottom").tag(true) }
                .pickerStyle(.menu).labelsHidden().tint(look.link)   // names too long for two halves of the panel
                .disabled(model.choices.isFixed("DM_PAD_BUTTONS"))
        }.id(MenuItem.buttons)
        MenuRow(title: String(localized: "Stick dead zone"), about: model.choices.about("DM_PAD_DEADZONE"), value: percent(model.deadzone), note: fixedNote("DM_PAD_DEADZONE"),
                changed: model.changed("DM_PAD_DEADZONE", String(format: "%.2f", model.deadzone)), focused: nav.isFocused(.deadzone), tint: tint) {
            Slider(value: $model.deadzone, in: 0...0.3, step: 0.01) { Text("Stick dead zone") }
                .disabled(model.choices.isFixed("DM_PAD_DEADZONE")).accessibilityValue(percent(model.deadzone))
        }.id(MenuItem.deadzone)
        HStack(spacing: 6) {
            LookHeading(text: String(localized: "Connected controllers")).fixedSize().accessibilityAddTraits(.isHeader)
            InfoButton(title: String(localized: "Connected controllers"), text: String(localized: "The controllers this device sees. Choose which player each one is."))
        }
        .padding(.top, 8).padding(.leading, 4)
        if controllers.rows.isEmpty { Text("Pair a controller in the system's Bluetooth settings, or connect a USB cable where supported.").font(.footnote).foregroundStyle(.dim) }
        ForEach(controllers.rows) { row in
            ControllerSettingRow(row: row, controllers: controllers, tint: tint, focused: nav.isFocused(.controller(row.id)))
                .frame(maxWidth: .infinity, alignment: .leading).padding(12).modifier(LookSurface())
                .id(MenuItem.controller(row.id))
        }
    }

    @ViewBuilder private var controlRows: some View {
        if controllers.rows.contains(where: { $0.player >= 0 }) { Text("Hidden while a controller is connected.").font(.footnote).foregroundStyle(.dim) }
        MenuToggle(title: String(localized: "Show touch controls"), about: String(localized: "Turned off, only the menu button stays and every other touch goes to the game."), isOn: $model.controlsShown,
                   focused: nav.isFocused(.shown), tint: tint).id(MenuItem.shown)
        MenuRow(title: String(localized: "Layout"), about: model.tapAllowed
                    ? String(localized: "2D has the buttons most games need. 3D adds a D-pad, a right stick, L3 and R3. Tap leaves only the menu button: you touch the game itself.")
                    : String(localized: "2D has the buttons most games need. 3D adds a D-pad, a right stick, L3 and R3."),
                inline: true, focused: nav.isFocused(.layout), tint: tint) {
            ChoicePicker(title: "Layout", selection: $model.layout) { ForEach(model.layoutOptions, id: \.0) { o in Text(o.1).tag(o.0) } }
        }.id(MenuItem.layout)
        MenuRow(title: String(localized: "Opacity"), about: String(localized: "How clearly the touch controls show over the game."), value: percent(model.opacity), focused: nav.isFocused(.opacity), tint: tint) {
            Slider(value: $model.opacity, in: 0.2...1, step: 0.1) { Text("Opacity") }.accessibilityValue(percent(model.opacity))
        }.id(MenuItem.opacity)
        MenuRow(title: String(localized: "Size"), about: String(localized: "How large the touch controls are."), value: percent(model.size), focused: nav.isFocused(.size), tint: tint) {
            Slider(value: $model.size, in: 0.7...1.3, step: 0.05) { Text("Size") }.accessibilityValue(percent(model.size))
        }.id(MenuItem.size)
        MenuAction(title: String(localized: "Move the controls…"), about: String(localized: "Closes the menu; drag the controls, then Done resumes the game"), symbol: "hand.draw",
                   focused: nav.isFocused(.edit), tint: tint, action: edit).id(MenuItem.edit)
        if model.layout != 2 {   // Tap draws no controls
            MenuToggle(title: String(localized: "Left stick"), about: String(localized: "Shows the left stick. Without it, the D-pad takes its place."), isOn: $model.leftStick, focused: nav.isFocused(.leftStick), tint: tint).id(MenuItem.leftStick)
            MenuToggle(title: String(localized: "D-pad"), about: String(localized: "Shows the D-pad among the touch controls."), isOn: $model.dpad, focused: nav.isFocused(.dpad), tint: tint).id(MenuItem.dpad)
            MenuToggle(title: String(localized: "Right stick"), about: String(localized: "Shows the right stick among the touch controls."), isOn: $model.rightStick, focused: nav.isFocused(.rightStick), tint: tint).id(MenuItem.rightStick)
            MenuToggle(title: String(localized: "Swap A/B and X/Y"), about: String(localized: "Exchanges A with B, and X with Y, on the touch controls."), isOn: $model.swapFace, focused: nav.isFocused(.swapFace), tint: tint).id(MenuItem.swapFace)
        }
        MenuToggle(title: String(localized: "Touch feedback"), about: model.choices.about("DM_TOUCH_HAPTICS"), isOn: $model.haptics, note: fixedNote("DM_TOUCH_HAPTICS"), disabled: model.choices.isFixed("DM_TOUCH_HAPTICS"),
                   changed: model.changed("DM_TOUCH_HAPTICS", on: model.haptics), focused: nav.isFocused(.haptics), tint: tint).id(MenuItem.haptics)
        MenuAction(title: String(localized: "Reset touch controls"), about: String(localized: "Positions, size, opacity, visibility and the buttons shown back to the defaults"), symbol: "arrow.counterclockwise",
                   role: .destructive, focused: nav.isFocused(.reset), tint: tint, action: model.resetControls).id(MenuItem.reset)
    }
}

/// Shows the menu over the paused game. closed: the game resumes (front_ios.m); Move the controls hands over to the layout editor instead, which resumes at its Done
@_cdecl("dm_show_ingame_menu")
public func dmShowIngameMenu(_ viewController: UnsafeMutableRawPointer, _ closed: @convention(c) () -> Void) -> Bool {
    MainActor.assumeIsolated { showIngameMenu(Unmanaged<UIViewController>.fromOpaque(viewController).takeUnretainedValue(), closed) }   // front_ios.m calls it on the main queue
}
@MainActor private func showIngameMenu(_ parent: UIViewController, _ closed: @convention(c) () -> Void) -> Bool {
    let icon = appIcon(), look = GameLook.current
    let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? String(localized: "Game")
    weak var host: UIViewController?
    var finished = false
    enum Then { case resume, edit, screenshot, quit }
    let finish: (Then) -> Void = { then in
        guard !finished, let h = host, h.presentedViewController == nil else { return }   // something over the menu (an alert) is answered first
        finished = true
        h.dismiss(animated: true) {
            switch then {
            case .edit: front_ingame_edit()
            case .resume: closed()
            case .screenshot: closed(); front_screenshot_take()   // the paused game presents no frame: the picture is the first one after it resumes
            case .quit: closed(); front_ios_quit()   // the paused game would never answer the exit request
            }
        }
    }
    let view = InGameMenuView(model: InGameMenuModel(), name: name, icon: icon, tint: look.tint, resume: { finish(.resume) }, edit: { finish(.edit) },
                              screenshot: { finish(.screenshot) }, quit: { finish(.quit) })
    let h = UIHostingController(rootView: view.wearing(look))
    h.modalPresentationStyle = .overFullScreen
    h.modalTransitionStyle = .crossDissolve
    h.view.backgroundColor = .clear
    h.overrideUserInterfaceStyle = look.isDark ? .dark : .light
    host = h
    parent.present(h, animated: true)
    return true
}
