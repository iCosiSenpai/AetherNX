// The launchers' shared parts, used by the iOS screen (Launcher.swift) and the Mac app's settings window (dm/mac/Launcher.swift): the Switch-style card layout (a game tile,
// boxes of rows on a grey ground, a secondary Advanced settings page), one setting as an Equatable row (a switch, two or three short options side by side, a longer
// choice as a menu, a slider with its value), the row symbols, the LAN play and prewarm rows, the env files in use, the connected controllers, the game's tint taken from its
// icon, and the navigation by game controller. A row whose setting is fixed by an env file or by the launch environment is shown, locked, with where its value came from.
// Every text the player reads is in the app's string tables (dm/ios/Sources/<language>.lproj, dm/tools/tests/test_launcher_strings.py); the settings list's own texts arrive
// translated through Setting.text (LauncherSettings.swift).
import Compression
import SwiftUI
import GameController
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// MARK: - Connected controllers

struct ControllerInfo: Identifiable, Equatable {
    let id: ObjectIdentifier
    let name, kind, battery: String
    let player: Int   // zero based; -1 means the extended gamepad profile is unavailable or all players are taken
    let supported: Bool
    var detail: String { [kind, battery].filter { !$0.isEmpty }.joined(separator: " · ") }
}

/// A launcher owns session assignments until Play; the iOS in-game list reads the input view's actual slots instead.
/// GameController has no stable device identity or transport field: reconnects match names, and rows never guess Bluetooth versus USB.
@MainActor final class ControllerListModel: ObservableObject {
    @Published private(set) var rows: [ControllerInfo] = []
    let live: Bool
    @Published var merge = false
    private var slots = [GCController?](repeating: nil, count: 8)
    private var last = [String](repeating: "", count: 8)
    private var lit: [ObjectIdentifier: Int] = [:]
    init(live: Bool = false) { self.live = live }
    var firstPlayer: Int {
        #if os(macOS)
        return !merge && ProcessInfo.processInfo.environment["DM_KBD_PLAYER"] == "own" ? 1 : 0
        #else
        return 0
        #endif
    }
    private func player(_ c: GCController) -> Int {
        guard c.extendedGamepad != nil else { return -1 }
        if merge { return 0 }
        #if os(iOS)
        if live { return Int(dm_pad_controller_player(Unmanaged.passUnretained(c).toOpaque())) }
        #endif
        return slots.firstIndex { $0 === c } ?? -1
    }
    func refresh() {
        let now = GCController.controllers()
        if !live {
            if firstPlayer == 1 { slots[0] = nil; last[0] = "" }   // switching out of merge restores the keyboard's own player
            for p in slots.indices where slots[p].map({ c in !now.contains { $0 === c } }) ?? false { slots[p] = nil }
            for c in now where c.extendedGamepad != nil && !slots.contains(where: { $0 === c }) {
                let name = c.vendorName ?? "Controller", free = (firstPlayer..<8).filter { slots[$0] == nil }
                if let p = free.first(where: { last[$0] == name }) ?? free.first(where: { $0 == firstPlayer }) ?? free.first(where: { last[$0].isEmpty }) ?? free.first {
                    slots[p] = c; last[p] = name
                }
            }
            lit = lit.filter { id, _ in now.contains { ObjectIdentifier($0) == id } }
            for c in now where c.extendedGamepad != nil {
                let p = player(c), id = ObjectIdentifier(c)
                if p >= 0 && lit[id] != p { Self.lights(c, p); lit[id] = p }
            }
        }
        let updated = now.map { c in ControllerInfo(id: ObjectIdentifier(c), name: c.vendorName ?? String(localized: "Controller"), kind: Self.kind(c), battery: Self.battery(c), player: player(c), supported: c.extendedGamepad != nil) }
        if updated != rows { rows = updated }
    }
    func move(_ id: ObjectIdentifier, to p: Int) {
        guard !merge, (firstPlayer..<8).contains(p), let c = GCController.controllers().first(where: { ObjectIdentifier($0) == id }), c.extendedGamepad != nil else { return }
        #if os(iOS)
        if live { _ = dm_pad_controller_move(Unmanaged.passUnretained(c).toOpaque(), Int32(p)); refresh(); return }
        #endif
        guard let from = slots.firstIndex(where: { $0 === c }) else { return }
        slots.swapAt(from, p); last.swapAt(from, p)
        refresh()
    }
    func step(_ id: ObjectIdentifier, _ d: Int) {
        guard let row = rows.first(where: { $0.id == id }), row.player >= 0 else { return }
        let count = 8 - firstPlayer
        move(id, to: firstPlayer + (row.player - firstPlayer + d % count + count) % count)
    }
    func apply() {
        refresh()
        let now = GCController.controllers()
        let players: [[String: Any]] = slots.map { c in
            guard let c, let i = now.firstIndex(where: { $0 === c }) else { return [:] }
            return ["name": c.vendorName ?? "Controller", "category": c.productCategory, "index": i]
        }
        if let data = try? JSONSerialization.data(withJSONObject: players), let text = String(data: data, encoding: .utf8) { setenv("DM_PAD_PLAYERS", text, 1) }
    }
    private static func lights(_ c: GCController, _ p: Int) {
        c.playerIndex = GCControllerPlayerIndex(rawValue: p) ?? .indexUnset
        let rgb: [(Float, Float, Float)] = [(0,0.3,1), (1,0.1,0.1), (0.1,1,0.2), (1,0.4,0), (0.7,0.1,1), (0,1,1), (1,0.2,0.6), (1,1,1)]
        let v = rgb[p]; c.light?.color = GCColor(red: v.0, green: v.1, blue: v.2)
    }
    private static func kind(_ c: GCController) -> String {
        let k = c.productCategory, name = c.vendorName ?? ""
        if k == GCProductCategoryXboxOne { return "Xbox" }
        if k == GCProductCategoryDualSense { return "DualSense" }
        if k == GCProductCategoryDualShock4 { return "DualShock 4" }
        if k.contains("Joy-Con") || k.contains("JoyCon") { return "Joy-Con" }
        if k.contains("Switch Pro Controller") { return "Switch Pro Controller" }
        // Apple's category constants have no Nintendo entries; older drivers can expose only a vendor name.
        if name.contains("Joy-Con") || name.contains("JoyCon") { return "Joy-Con" }
        if (name.contains("Nintendo") && name.contains("Pro Controller")) || name == "Pro Controller" { return "Switch Pro Controller" }
        return String(localized: "Other")
    }
    private static func battery(_ c: GCController) -> String {
        guard let b = c.battery else { return "" }
        var parts: [String] = []
        if b.batteryLevel.isFinite && (0...1).contains(b.batteryLevel) { parts.append("\(Int((b.batteryLevel * 100).rounded())) %") }
        if b.batteryState == .charging { parts.append(String(localized: "Charging")) }
        if b.batteryState == .full { parts.append(String(localized: "Full")) }
        return parts.joined(separator: " · ")
    }
}

/// One connected controller: its name and kind, and the player it is (the in-game menu's list too, InGameMenu.swift)
struct ControllerSettingRow: View {
    let row: ControllerInfo
    @ObservedObject var controllers: ControllerListModel
    let tint: GameTint
    var focused = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.name)
            Text(row.detail).font(.footnote).foregroundStyle(.dim)
            if row.player >= 0 {
                Picker("Player", selection: Binding(get: { row.player }, set: { controllers.move(row.id, to: $0) })) {
                    ForEach(controllers.firstPlayer..<8, id: \.self) { Text("Player \($0 + 1)").tag($0) }
                }
                .disabled(controllers.merge)
            } else { Text(row.supported ? "All players are taken." : "No extended gamepad profile: not used.").font(.footnote).foregroundStyle(.dim) }
        }
        .focusRing(focused, tint)
        .id(LauncherFocus.controller(row.id).scrollID)
    }
}

/// The launchers' box of connected controllers: one row each, or how to connect one
struct ConnectedControllers: View {
    @ObservedObject var controllers: ControllerListModel
    let tint: GameTint
    let focused: (ObjectIdentifier) -> Bool
    var body: some View {
        Box {
            if controllers.rows.isEmpty {
                RowLabel(icon: "gamecontroller") {
                    Text("Pair a controller in the system's Bluetooth settings, or connect a USB cable where supported.").font(.footnote).foregroundStyle(.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(controllers.rows) { row in
                ControllerSettingRow(row: row, controllers: controllers, tint: tint, focused: focused(row.id)).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - Tint

/// The one colour the launcher uses for what the player acts on: the game icon's dominant hue. `fill` sits behind white text (Play) with at least 4.5:1;
/// `mark` (the focus ring, nothing else: the rows' changed symbols, sliders, switches and menus keep the system's accent) is that dark tone on a light surface and a
/// lightened one on a dark surface, at least 3:1 against either.
/// A grey or unreadable icon gives the system accent.
struct GameTint {
    let fill: Color
    let mark: Color
    static let system = GameTint(fill: .accentColor, mark: .accentColor)

    static func from(_ image: CGImage?) -> GameTint {
        guard let image, let c = dominant(image) else { return .system }
        let dark = toLuminance(c, atMost: 0.17), light = toLuminance(c, atLeast: 0.32)
        return GameTint(fill: color(dark), mark: adaptive(light: dark, dark: light))
    }

    private typealias RGB = (r: Double, g: Double, b: Double)
    private static func color(_ c: RGB) -> Color { Color(.sRGB, red: c.r, green: c.g, blue: c.b) }
    private static func adaptive(light: RGB, dark: RGB) -> Color {
#if os(macOS)
        Color(nsColor: NSColor(name: nil) { ap in
            let c = ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
        })
#else
        Color(uiColor: UIColor { t in
            let c = t.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
        })
#endif
    }
    private static func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    static func luminance(_ c: (r: Double, g: Double, b: Double)) -> Double { 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b) }
    // Darkened (scaled towards black) or lightened (mixed with white), keeping the hue, until the WCAG luminance meets the bound
    private static func toLuminance(_ c: RGB, atMost: Double) -> RGB {
        if luminance(c) <= atMost { return c }
        var lo = 0.0, hi = 1.0
        for _ in 0..<24 { let f = (lo + hi) / 2; if luminance((c.r * f, c.g * f, c.b * f)) > atMost { hi = f } else { lo = f } }
        return (c.r * lo, c.g * lo, c.b * lo)
    }
    private static func toLuminance(_ c: RGB, atLeast: Double) -> RGB {
        if luminance(c) >= atLeast { return c }
        var lo = 0.0, hi = 1.0
        func mix(_ t: Double) -> RGB { (c.r + (1 - c.r) * t, c.g + (1 - c.g) * t, c.b + (1 - c.b) * t) }
        for _ in 0..<24 { let t = (lo + hi) / 2; if luminance(mix(t)) < atLeast { lo = t } else { hi = t } }
        return mix(hi)
    }
    // The icon drawn at 24 × 24: saturated, not too dark pixels vote for one of 18 hues by saturation × brightness; the winning hue's average colour, when it carries enough of the icon
    static func dominant(_ image: CGImage) -> (r: Double, g: Double, b: Double)? {
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let drawn: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return nil }
        var weight = [Double](repeating: 0, count: 18), sum = [RGB](repeating: (0, 0, 0), count: 18)
        for i in stride(from: 0, to: px.count, by: 4) {
            let a = Double(px[i + 3]) / 255; guard a > 0.5 else { continue }
            let r = Double(px[i]) / 255 / a, g = Double(px[i + 1]) / 255 / a, b = Double(px[i + 2]) / 255 / a
            let mx = max(r, g, b), mn = min(r, g, b), sat = mx > 0 ? (mx - mn) / mx : 0
            guard mx > 0.15, sat > 0.25 else { continue }
            var h: Double = mx == r ? (g - b) / (mx - mn) : mx == g ? 2 + (b - r) / (mx - mn) : 4 + (r - g) / (mx - mn)
            h = (h < 0 ? h + 6 : h) / 6
            let k = min(17, Int(h * 18)), w = sat * mx
            weight[k] += w; sum[k] = (sum[k].r + r * w, sum[k].g + g * w, sum[k].b + b * w)
        }
        guard let k = weight.indices.max(by: { weight[$0] < weight[$1] }), weight[k] > Double(n * n) * 0.03 else { return nil }
        return (min(1, sum[k].r / weight[k]), min(1, sum[k].g / weight[k]), min(1, sum[k].b / weight[k]))
    }
    static func darkened(_ c: (r: Double, g: Double, b: Double), atMost: Double) -> (r: Double, g: Double, b: Double) { toLuminance(c, atMost: atMost) }
    static func lightened(_ c: (r: Double, g: Double, b: Double), atLeast: Double) -> (r: Double, g: Double, b: Double) { toLuminance(c, atLeast: atLeast) }
}

// MARK: - Focus by game controller

/// What a game controller can focus, in screen order: Play, the rows, then the page's own controls. The Advanced page has its Back first.
enum LauncherFocus: Hashable {
    case controller(ObjectIdentifier)
    case play, back, leave, row(String), group(String), user, advanced, cloud, cloudOff, cloudAuto, lanPeers, prewarmUpdate, prewarmUpload, reset, showAtLaunch, quit, support(String), online, onlineAccount
    /// The id the page's vertical scroll brings into view
    var scrollID: String {
        switch self {
        case .row(let e): return "row." + e
        case .controller(let id): return "controller." + String(describing: id)
        case .play, .back, .leave: return "top"
        case .user: return "user"
        case .cloud, .cloudOff, .cloudAuto: return "cloud"
        case .lanPeers: return "lanPeers"
        case .prewarmUpdate, .prewarmUpload: return "prewarm"
        case .reset: return "reset"
        case .advanced: return "advanced"
        case .group(let name): return "group." + name
        case .showAtLaunch, .quit: return "footer"
        case .support(let e): return "support." + e
        case .online, .onlineAccount: return "online"
        }
    }
}

/// Navigation by game controller, read by polling: the game installs its own controller handlers when it starts (DmGamepad.m, front_mac.m), and a launcher that set them
/// would leave them pointing here. Up and down move the focus; left and right step the focused value; A activates; B goes back (to Play on the main page, out of the
/// Advanced page); Menu (+) plays from anywhere. A held direction repeats after 0.4 s. The focus is drawn only once a controller has been used, and the controller's own
/// button symbols are kept for the screen's hint.
@MainActor final class LauncherNav: ObservableObject {
    @Published var focus: LauncherFocus?
    @Published private(set) var active = false
    @Published private(set) var glyphs: (a: String, b: String, menu: String) = ("a.circle", "b.circle", "line.3.horizontal.circle")
    var order: () -> [LauncherFocus] = { [] }
    var adjust: (LauncherFocus, Int) -> Void = { _, _ in }
    var activate: (LauncherFocus) -> Void = { _ in }
    var play: () -> Void = {}
    var back: (() -> Bool)?   // true: it went back (out of the Advanced page); else B goes to Play

    private var held: [String: Date] = [:], lastFire: [String: Date] = [:]

#if DEBUG
    /// Debug builds only, for screenshots of the focus without a controller: DM_LAUNCHER_FOCUS=play, row:<VAR>, user, advanced, cloud, cloudOff, reset,
    /// showAtLaunch or quit starts with that item focused and the focus drawn. Release builds (the IPA, the Mac app) have no such switch
    init() {
        guard let f = ProcessInfo.processInfo.environment["DM_LAUNCHER_FOCUS"] else { return }
        let parts = f.split(separator: ":", maxSplits: 1).map(String.init)
        switch (parts[0], parts.count > 1 ? parts[1] : "") {
        case ("play", _): focus = .play
        case ("row", let e): focus = .row(e)
        case ("user", _): focus = .user
        case ("advanced", _): focus = .advanced
        case ("cloud", _): focus = .cloud
        case ("cloudOff", _): focus = .cloudOff
        case ("reset", _): focus = .reset
        case ("showAtLaunch", _): focus = .showAtLaunch
        case ("quit", _): focus = .quit
        default: return
        }
        active = true
    }
#endif

    func isFocused(_ f: LauncherFocus) -> Bool { active && focus == f }

    func move(_ d: Int) {
        let o = order(); guard !o.isEmpty else { return }
        active = true
        guard let f = focus, let i = o.firstIndex(of: f) else { focus = o.first; return }
        focus = o[max(0, min(o.count - 1, i + d))]
    }
    func side(_ d: Int) {
        active = true
        guard let f = focus, order().contains(f) else { focus = order().first; return }
        adjust(f, d)
    }
    func press() {
        active = true
        guard let f = focus, order().contains(f) else { focus = order().first; return }
        if f == .play { play() } else { activate(f) }
    }

    /// Runs while the view is on screen (`.task { await nav.run() }`)
    func run() async {
        while !Task.isCancelled {
            poll()
            try? await Task.sleep(nanoseconds: 16_000_000)
        }
    }

    private func poll() {
        var up = false, down = false, left = false, right = false, a = false, b = false, menu = false
        for c in GCController.controllers() {
            if let g = c.extendedGamepad {
                up = up || g.dpad.up.isPressed || g.leftThumbstick.yAxis.value > 0.5
                down = down || g.dpad.down.isPressed || g.leftThumbstick.yAxis.value < -0.5
                left = left || g.dpad.left.isPressed || g.leftThumbstick.xAxis.value < -0.5
                right = right || g.dpad.right.isPressed || g.leftThumbstick.xAxis.value > 0.5
                a = a || g.buttonA.isPressed; b = b || g.buttonB.isPressed; menu = menu || g.buttonMenu.isPressed
                if a || b || menu || up || down || left || right {   // the symbols of the controller in use (a Switch pad's A is where an Xbox pad's B is)
                    let now = (a: g.buttonA.sfSymbolsName ?? "a.circle", b: g.buttonB.sfSymbolsName ?? "b.circle", menu: g.buttonMenu.sfSymbolsName ?? "line.3.horizontal.circle")
                    if now != glyphs { glyphs = now }
                }
            } else if let g = c.microGamepad {
                up = up || g.dpad.up.isPressed; down = down || g.dpad.down.isPressed
                left = left || g.dpad.left.isPressed; right = right || g.dpad.right.isPressed
                a = a || g.buttonA.isPressed; menu = menu || g.buttonMenu.isPressed
            }
        }
        if fires("up", up, repeats: true) { move(-1) }
        if fires("down", down, repeats: true) { move(1) }
        if fires("left", left, repeats: true) { side(-1) }
        if fires("right", right, repeats: true) { side(1) }
        if fires("a", a, repeats: false) { press() }
        if fires("b", b, repeats: false) { active = true; if !(back?() ?? false) { focus = .play } }
        if fires("menu", menu, repeats: false) { play() }
    }
    private func fires(_ k: String, _ down: Bool, repeats: Bool) -> Bool {
        let now = Date()
        guard down else { held[k] = nil; return false }
        guard let t0 = held[k] else { held[k] = now; lastFire[k] = now; return true }
        guard repeats, now.timeIntervalSince(t0) > 0.4, now.timeIntervalSince(lastFire[k] ?? t0) > 0.09 else { return false }
        lastFire[k] = now; return true
    }
}

/// What the controller's buttons do, in its own symbols: shown once a controller has been used
struct PadHint: View {
    @ObservedObject var nav: LauncherNav
    var body: some View {
        if nav.active {
            HStack(spacing: 14) {
                Label("Choose", systemImage: nav.glyphs.a)
                Label("Back", systemImage: nav.glyphs.b)
                Label("Play", systemImage: nav.glyphs.menu)
            }
            .font(.footnote).foregroundStyle(.dim).labelStyle(.titleAndIcon)
            .accessibilityElement(children: .combine)
        }
    }
}

/// The focus a controller moved here: a ring in the game's tint, drawn outside the content so nothing shifts, following a capsule's shape around a capsule
struct FocusRing: ViewModifier {
    let on: Bool
    let tint: GameTint
    var radius: CGFloat = 12
    var capsule = false
    func body(content: Content) -> some View {
        content.overlay {
            if on {
                Group {
                    if capsule { Capsule(style: .continuous).strokeBorder(tint.mark, lineWidth: 3) }
                    else { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(tint.mark, lineWidth: 3) }
                }
                .padding(-6).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}
extension View {
    func focusRing(_ on: Bool, _ tint: GameTint, radius: CGFloat = 12) -> some View { modifier(FocusRing(on: on, tint: tint, radius: radius)) }
    func focusCapsule(_ on: Bool, _ tint: GameTint) -> some View { modifier(FocusRing(on: on, tint: tint, capsule: true)) }
}

// MARK: - The game

extension LauncherModel {
    func binding(_ s: Setting) -> Binding<String> { Binding(get: { self.values[s.env] ?? s.def }, set: { self.values[s.env] = $0 }) }
}

/// Raw deflate (RFC 1951) to exactly `size` bytes, or nil: a newer SDK's compressed title area in control.nacp (LauncherPublisher)
private func inflateRawDeflate(_ data: Data, to size: Int) -> Data? {
    var out = [UInt8](repeating: 0, count: size + 1)
    let n = data.withUnsafeBytes { src -> Int in
        guard let base = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
        return compression_decode_buffer(&out, out.count, base, data.count, nil, COMPRESSION_ZLIB)
    }
    return n == size ? Data(out.prefix(size)) : nil
}

/// Reads the game's publisher from control.nacp (as dm/tools/nacp.py reads its name): the publisher beside the first language's name.
/// Checks $DM_APP_DM/control.nacp (iOS multi-program), Resources/dm/control.nacp (iOS), and Resources/control.nacp (Mac).
enum LauncherPublisher {
    static func read() -> String? {
        var candidates: [URL] = []
        if let dm = getenv("DM_APP_DM") {
            candidates.append(URL(fileURLWithPath: String(cString: dm)).appendingPathComponent("control.nacp"))
        }
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("dm/control.nacp"))
            candidates.append(res.appendingPathComponent("control.nacp"))
        }
        for url in candidates {
            if let s = read(from: url) { return s }
        }
        return nil
    }

    static func read(from url: URL) -> String? {
        guard let whole = try? Data(contentsOf: url), !whole.isEmpty else { return nil }
        var area = whole.prefix(0x3000)
        if area.count >= 2 {   // newer SDKs deflate the title area: a u16 size, then raw deflate to 32 languages of 0x300 bytes
            let size = Int(area[area.startIndex]) | Int(area[area.startIndex + 1]) << 8
            if size > 0, size <= whole.count - 2, let z = inflateRawDeflate(whole.subdata(in: 2..<2 + size), to: 0x6000) { area = z }
        }
        let t = [UInt8](area)
        for i in 0..<(t.count / 0x300) where t[i * 0x300] != 0 {
            let p = t[(i * 0x300 + 0x200)..<(i * 0x300 + 0x300)].prefix { $0 != 0 }
            guard let s = String(bytes: p, encoding: .utf8), !s.isEmpty,
                  !s.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
            return s
        }
        return nil
    }
}

/// The game's own line under its name: who made it, and its version
func launcherByline(publisher: String?, version: String) -> String {
    ([publisher] + [version.isEmpty ? nil : String(localized: "Version \(version)")]).compactMap { $0 }.joined(separator: " · ")
}

// MARK: - Cards

/// The window/screen surfaces, as the Switch's home menu has them: boxes raised in white on a light grey ground,
/// or dark grey cards on near-black in dark mode.
enum Surface {
    #if os(macOS)
    static let groundColor = NSColor(name: "launcher.ground") { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.155, alpha: 1) : NSColor(white: 0.93, alpha: 1) }
    static let ground = Color(nsColor: groundColor)
    static let box = Color(nsColor: NSColor(name: "launcher.box") { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.215, alpha: 1) : .white })
    #elseif canImport(UIKit)
    static let ground = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.11, alpha: 1) : UIColor(white: 0.93, alpha: 1) })
    static let box = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.18, alpha: 1) : .white })
    #endif
}

/// Rows in a rounded box with hairlines between them, on the launcher's ground (Surface), the rows and hairlines inset 10 pt.
/// `inset: false` for a row that fills the box itself (a single navigation button).
struct Box<Rows: View>: View {
    var inset = true
    @ViewBuilder let rows: Rows
    @Environment(\.look) private var look

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: rows) { subviews in
                ForEach(Array(subviews.enumerated()), id: \.element.id) { i, row in
                    if i > 0 { Divider().overlay(look.name == nil ? .clear : look.boxLine).padding(.horizontal, 10) }
                    row.padding(.horizontal, inset ? 10 : 0).padding(.vertical, inset ? 8 : 0).frame(minHeight: inset ? 40 : 0)
                }
            }
        }
        .modifier(LookSurface())
    }
}

/// A box's heading, above it on the ground
struct BoxTitle: View {
    let text: String
    var first = false
    var body: some View {
        LookHeading(text: text).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10).padding(.top, first ? 4 : 12).padding(.bottom, 0)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A row's label: its symbol in the first line, the lines beside it. The symbol takes the accent colour while the row's setting differs from its tested default.
struct RowLabel<Lines: View>: View {
    let icon: String
    var changed = false
    var changedHelp = ""
    @ViewBuilder let lines: Lines

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            RowSymbol(name: icon).foregroundStyle(changed ? AnyShapeStyle(.tint) : AnyShapeStyle(.dim)).frame(width: 20)
                #if os(macOS)
                .help(changed ? changedHelp : "")
                #endif
                .accessibilityLabel(changed ? changedHelp : "").accessibilityHidden(!changed)
            VStack(alignment: .leading, spacing: 4) { lines }
        }
    }
}

/// The game's icon as a Switch home-menu tile: a square with subtle corner rounding and shadow, or a controller glyph when the app has no icon.
struct GameIcon: View {
    let art: Image?
    let side: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.075, style: .continuous)
        Group {
            if let art {
                art.resizable().interpolation(.high).scaledToFill()
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "gamecontroller.fill").font(.system(size: side * 0.42)).foregroundStyle(.dim)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.13), radius: side / 26, y: side / 70)
        .accessibilityHidden(true)
    }
}

/// The symbol of each group of settings (settings.tsv's sections), and of the in-game menu's own
enum GroupSymbols {
    static let all = ["Game": "gamecontroller", "Picture": "photo", "Screen": "rectangle.inset.filled", "Sound": "speaker.wave.2", "Controls": "dpad", "Rumble": "water.waves",
                      "Performance": "gauge.with.dots.needle.67percent"]
}

/// The symbol before each setting's row (an SF Symbol's name, or one of `drawn`), by the variable the row sets.
/// Every row of dm/games/settings.tsv (Mac and iOS) has its symbol here, verified by test_launcher_storage.py.
enum Symbols {
    static let rows: [String: String] = [
        "DM_FPS_TARGET": "fps.bitmap",
        "DM_FRAMEGEN": "film.stack",
        "DM_DYNAMIC_RESOLUTION": "square.resize",
        "DM_RENDER_SCALE": "arrow.up.left.and.arrow.down.right",
        "DM_OPMODE": "console.handheld",
        "DM_DISPLAY_RES": "tv",
        "DM_PRESENT_UPSCALE": "square.arrowtriangle.4.outward",
        "DM_PRESENT_SHARPEN": "camera.filters",
        "DM_PRESENT_FILTER": "square.grid.4x3.fill",
        "DM_PRESENT_FIT": "rectangle.expand.vertical",
        "DM_ANISO": "square.grid.3x3",
        "DM_UPSCALER": "sparkles",
        "DM_HDR": "sun.max",
        "DM_LANG": "globe",
        "DM_LDN": "wifi",
        "DM_AUDIO_MUTE": "speaker.slash",
        "DM_FULLSCREEN": "macwindow",
        "DM_PAUSE_ON_FOCUS_LOSS": "pause.circle",
        "DM_WINDOW_TOP": "pin",
        "DM_VIEWPORT_CUSTOM": "rectangle.inset.filled",
        "DM_VIEWPORT_SCALE": "arrow.down.right.and.arrow.up.left",
        "DM_VIEWPORT_X": "arrow.left.and.right",
        "DM_VIEWPORT_Y": "arrow.up.and.down",
        "DM_ROTATION": "rotate.right",
        "DM_SHOW_FPS": "gauge.with.dots.needle.67percent",
        "DM_PAD_BUTTONS": "circle.grid.cross",
        "DM_PAD_DEADZONE": "smallcircle.filled.circle",
        "DM_PAD_MERGE": "person.2.circle",
        "DM_MOTION": "gyroscope",
        "DM_TOUCH_HAPTICS": "hand.tap",
        "DM_MENU_BUTTON": "gearshape",
        "DM_RUMBLE": "water.waves",
        "DM_RUMBLE_GAIN": "dial.medium",
        "DM_RUMBLE_MIN": "line.3.horizontal.decrease",
        "DM_PAD_PRESS_TO_JOIN": "person.badge.plus",
        "DM_KBD_PLAYER": "keyboard",
        "DM_PAD_BACKGROUND": "macwindow.on.rectangle",
        "DM_STICK_DEADZONE_L": "l.joystick",
        "DM_STICK_DEADZONE_R": "r.joystick",
        "DM_SW2": "gamecontroller",
        "DM_MIC": "mic",
        "DM_MIC_GAIN": "mic.and.signal.meter",
        "DM_PRESENT_SNAP": "square.3.layers.3d",
        "DM_PSO_MTL4": "bolt",
        "DM_PSO_PREBUILD": "hammer",
        "DM_PSO_WARM_MAX": "flame",
        "DM_NVN_ENC_THREAD": "cpu",
        "DM_FPS_HOLD": "timer",
        "DM_METAL_HUD": "chart.xyaxis.line",
    ]
    /// Symbols drawn here: the system has none for a frame rate, and its console symbols are a TV or a controller, not the console
    enum Drawn {
        case squares([String])   // rows of squares ("#")
        case console             // a handheld console: its body, its screen, a stick and a button
    }
    static let drawn: [String: Drawn] = [
        "fps.bitmap": .squares(["###.###.###",
                                "#...#.#.#..",
                                "##..###.###",
                                "#...#.....#",
                                "#...#...###"]),
        "console.handheld": .console,
    ]
}

/// A row's symbol: an SF Symbol, or one drawn here (Symbols.drawn), in the colour the row gives its symbol
struct RowSymbol: View {
    let name: String

    var body: some View {
        switch Symbols.drawn[name] {
        case .squares(let rows):
            let unit: CGFloat = 1.5
            Canvas { canvas, _ in
                for (y, row) in rows.enumerated() {
                    for (x, square) in row.enumerated() where square == "#" {
                        canvas.fill(Path(CGRect(x: CGFloat(x) * unit, y: CGFloat(y) * unit, width: unit, height: unit)), with: .foreground)
                    }
                }
            }
            .frame(width: CGFloat(rows.first?.count ?? 0) * unit, height: CGFloat(rows.count) * unit)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 0.75 }
        case .console:
            Canvas { canvas, _ in
                canvas.stroke(Path(roundedRect: CGRect(x: 0.7, y: 0.7, width: 18.6, height: 11.1), cornerRadius: 3.4), with: .foreground, style: StrokeStyle(lineWidth: 1.3))
                canvas.fill(Path(roundedRect: CGRect(x: 5.6, y: 3.2, width: 8.8, height: 6.1), cornerRadius: 1), with: .foreground)
                canvas.fill(Path(ellipseIn: CGRect(x: 2.3, y: 3.3, width: 2.2, height: 2.2)), with: .foreground)
                canvas.fill(Path(ellipseIn: CGRect(x: 15.5, y: 7, width: 2.2, height: 2.2)), with: .foreground)
            }
            .frame(width: 20, height: 12.5)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1.6 }
        case nil:
            Image(systemName: name)
        }
    }
}

// MARK: - A setting

/// One setting as a row: its symbol and name left, its control right (a switch; two or three short options side by side, a longer choice as a menu; a slider with its
/// value). What the setting does is behind an info button, not under every name. A setting that differs from its tested default is marked without moving anything: its
/// symbol takes the accent colour, and where the default is not plainly the other value (a slider, a choice of more than two) a Reset link stands after its name; touch and
/// hold (right-click on the Mac) offers Use tested default on any changed row. A row fixed by an env file or by the launch environment says so, and its control is disabled;
/// a fixed value the setting does not offer is shown as it is, with how to fix it. The row is drawn from its own value, not from the model: it is Equatable, so a change of
/// one setting redraws only that row.
struct SettingLine: View, Equatable {
    let s: Setting
    let value: String
    let options: [[String]]   // [value, label in the player's language], filtered through offeredOptions (iOS 60 Hz / Low Power Mode)
    let fixedBy: String?      // "Set at launch", "Set by an env file", or nil
    let invalid: String?      // a fixed value the setting does not offer: what to change
    let handheld: Bool        // the chosen console mode, for the render scale's size in pixels
    let focused: Bool
    let tint: GameTint
    let set: (String) -> Void
    @Environment(\.look) private var look
    @State private var held: Bool?   // kept from slider drag start until end so dragging across the default does not flash Reset

    init(_ s: Setting, _ m: LauncherModel, focused: Bool = false, tint: GameTint = .system) {
        self.s = s
        let v = m.values[s.env] ?? s.def
        value = v
        options = offeredOptions(s, current: v).map { [$0.first ?? "", Setting.label(of: $0)] }
        fixedBy = m.fixed.contains(s.env) ? (m.fromLaunch.contains(s.env) ? String(localized: "Set at launch") : String(localized: "Set by an env file")) : nil
        invalid = m.isInvalid(s) ? Self.invalidHelp(s, launch: m.fromLaunch.contains(s.env)) : nil
        handheld = s.base != nil && m.handheld
        self.focused = focused
        self.tint = tint
        set = { [weak m] in m?.values[s.env] = $0 }
    }
    static func == (a: SettingLine, b: SettingLine) -> Bool {
        a.s.env == b.s.env && a.value == b.value && a.options == b.options && a.fixedBy == b.fixedBy && a.invalid == b.invalid && a.handheld == b.handheld && a.focused == b.focused
    }

    /// The problem and the way out: which line to change, and the values it may take
    private static func invalidHelp(_ s: Setting, launch: Bool) -> String {
        let where_ = launch ? String(localized: "the launch environment") : "env.txt"
        let takes: String
        switch s.kind {
        case "range":
            let low = s.min.map { String($0) } ?? "?", high = s.max.map { String($0) } ?? "?"
            takes = String(localized: "a number from \(low) to \(high)")
        case "choice": takes = (s.options ?? []).compactMap(\.first).joined(separator: ", ")
        default: takes = String(localized: "\(s.onValue) or \(s.offValue)")
        }
        return String(localized: "Not a value this setting offers; the game gets it as set. Remove \(s.env) from \(where_), or set it to \(takes).")
    }

    private var differs: Bool { fixedBy == nil && !s.isDefault(value) }
    private var changed: Bool { held ?? differs }
    private var resets: Bool { s.kind == "range" || (s.kind == "choice" && options.count > 2) }
    private var segmented: Bool {
        guard (2...3).contains(options.count) else { return false }
        let room = SlidingChoice.width / CGFloat(options.count) - 16
        #if os(macOS)
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        return options.allSatisfy { ($0[1] as NSString).size(withAttributes: [.font: font]).width <= room }
        #elseif canImport(UIKit)
        let font = UIFont.preferredFont(forTextStyle: .callout)
        return options.allSatisfy { ($0[1] as NSString).size(withAttributes: [.font: font]).width <= room }
        #else
        return false
        #endif
    }
    private var defaultLabel: String {
        switch s.kind {
        case "choice": return options.first { $0[0] == s.def }?[1] ?? s.options?.first { $0.first == s.def }.map(Setting.label(of:)) ?? s.def
        case "range": return LauncherModel.rangeLabel(s, Double(s.def) ?? 0, handheld: handheld)
        default: return s.def == s.onValue ? String(localized: "On") : String(localized: "Off")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            #if os(macOS)
            HStack(spacing: 12) { name; Spacer(minLength: 8); control.accented(look).disabled(fixedBy != nil) }
            #else
            // An iPhone held upright: a name and a wide control do not fit on one line, and the control goes under the name, at the margin of the words
            NameAndControl(indent: s.kind == "choice" && !segmented ? 18 : 30) {   // a menu has a margin of its own
                name
                control.accented(look).disabled(fixedBy != nil)
            }
            #endif
            if let invalid {
                Label(invalid, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(look.warning).fixedSize(horizontal: false, vertical: true).padding(.leading, 30)
            }
        }
        .animation(.easeOut(duration: 0.15), value: changed)
        .contentShape(.rect)
        .contextMenu {
            if differs {
                Button { set(s.def) } label: { Label("Use tested default (\(defaultLabel))", systemImage: "arrow.uturn.backward") }
            }
        }
        .focusRing(focused, tint, radius: 8)
        .id(LauncherFocus.row(s.env).scrollID)
    }

    private var name: some View {
        RowLabel(icon: Symbols.rows[s.env] ?? "gearshape", changed: changed, changedHelp: String(localized: "Changed. Tested default: \(defaultLabel)")) {
            HStack(spacing: 6) {
                Text(s.label).opacity(fixedBy == nil ? 1 : 0.5)
                if !s.note.isEmpty { InfoButton(title: s.label, text: s.note) }
                if changed, resets {
                    Button("Reset") { set(s.def) }
                        #if os(macOS)
                        .buttonStyle(.link)
                        .help("Tested default: \(defaultLabel)")
                        #else
                        .buttonStyle(.plain).foregroundStyle(.tint)
                        #endif
                        .font(.callout)
                        .accessibilityLabel("Reset \(s.label) to its tested default, \(defaultLabel)")
                        .transition(.opacity)
                }
            }
            if let fixedBy { Text(fixedBy).font(.footnote).foregroundStyle(.dim) }
        }
    }

    @ViewBuilder private var control: some View {
        switch s.kind {
        case "choice":
            if fixedBy != nil, !options.contains(where: { $0[0] == value }) {
                Text(value.isEmpty ? String(localized: "(empty)") : value).foregroundStyle(.dim).lineLimit(1)
            } else if segmented {
                SlidingChoice(title: s.label, options: options, value: value, set: set)
            } else {
                #if os(macOS)
                MenuChoice(title: s.label, options: options, value: value, set: set)
                #else
                Picker(s.label, selection: Binding(get: { value }, set: set)) {
                    ForEach(options, id: \.[0]) { Text($0[1]).tag($0[0]) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(look.dim)
                #endif
            }
        case "range":
            switch LauncherModel.rangeDisplay(s, raw: value, handheld: handheld) {
            case .slider(let current, let bounds, let step, let label):
                let binding = Binding<Double>(
                    get: { current },
                    set: { set(String(format: "%.2f", bounds.lowerBound + (($0 - bounds.lowerBound) / step).rounded() * step)) }
                )
                HStack(spacing: 10) {
                    Slider(value: binding, in: bounds) { held = $0 ? differs : nil }
                        .frame(width: s.base == nil ? 140 : 115)
                        .accessibilityLabel(s.label)
                        .accessibilityValue(label)
                    Text(label).monospacedDigit().foregroundStyle(.dim).lineLimit(1).frame(minWidth: 44, alignment: .trailing).fixedSize()
                }
            case .raw(let text):
                Text(text.isEmpty ? String(localized: "(empty)") : text).monospacedDigit().foregroundStyle(.dim).lineLimit(1)
            }
        default:
            Toggle(s.label, isOn: Binding(get: { value == s.onValue }, set: { set($0 ? s.onValue : s.offValue) }))
                .labelsHidden().toggleStyle(.switch)
                #if os(macOS)
                .controlSize(.mini)
                #endif
        }
    }
}

/// What a setting does, on demand: a small info button after its name, and its words in a popover. Every row of the settings screen and of the in-game menu has one.
struct InfoButton: View {
    let title, text: String
    @State private var shown = false
    @State private var over = false
    @Environment(\.look) private var look

    #if os(macOS)
    static let reach: CGFloat = 4
    #else
    static let reach: CGFloat = 12   // a finger's: the symbol stays small, what answers a touch is 44 points
    #endif

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle").symbolVariant(shown ? .fill : .none)
                .foregroundStyle(shown || over ? AnyShapeStyle(.primary) : AnyShapeStyle(.dim))
                .padding(Self.reach).contentShape(.rect)
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .background(InfoPopover(text: text, shown: $shown))
        .padding(-Self.reach)
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.1), value: over)
        .help(text)
        #else
        .padding(-Self.reach)
        .popover(isPresented: $shown) {
            // The popover takes its content's ideal size, so the text must report its wrapped height; the scroll view keeps the largest text sizes readable.
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    FittedWidth(cap: 280) { Text(title).font(.headline) }
                    FittedWidth(cap: 280) { Text(text).font(.callout) }
                }
                .padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
            // The popover has a minimum height; a one-line note is centred in it rather than pinned to the top.
            .defaultScrollAnchor(.center, for: .alignment)
            .presentationCompactAdaptation(.popover)
            .wearing(look)
            .presentationBackground(look.ground)
        }
        #endif
        .accessibilityLabel("About \(title)")
    }
}

#if !os(macOS)
/// Sizes its one subview to its single-line width up to `cap` (or a narrower proposed width), and to the height it takes when wrapped at that width:
/// a short note gets a small popover and a long one wraps at the cap instead of being clipped to one line's height.
private struct FittedWidth: Layout {
    let cap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let limit = proposal.width.flatMap { $0 > 0 ? min($0, cap) : nil } ?? cap
        let width = min(view.sizeThatFits(.unspecified).width, limit)
        return CGSize(width: width, height: view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
#endif

#if os(macOS)
/// The Mac info button's popover: an NSPopover of a wrapping label, with a short fade in and out (honouring Reduce Motion).
/// A click on the info button is left to the button; every other click, Escape, a scroll or the app resigning active closes the popover.
private struct InfoPopover: NSViewRepresentable {
    let text: String
    @Binding var shown: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ anchor: NSView, context: Context) {
        context.coordinator.didClose = { shown = false }
        if shown { context.coordinator.open(text, at: anchor) } else { context.coordinator.close() }
    }
    static func dismantleNSView(_ anchor: NSView, coordinator: Coordinator) { coordinator.close(fade: false) }

    final class Coordinator: NSObject {
        var didClose: () -> Void = {}
        private var popover: NSPopover?
        private var monitor: Any?
        private var observer: NSObjectProtocol?

        func open(_ text: String, at anchor: NSView) {
            guard popover == nil, anchor.window != nil else { return }
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .preferredFont(forTextStyle: .callout)
            label.isSelectable = false
            label.translatesAutoresizingMaskIntoConstraints = false
            let box = NSView()
            box.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
                label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
                label.topAnchor.constraint(equalTo: box.topAnchor, constant: 12),
                label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12),
                label.widthAnchor.constraint(equalToConstant: min(260, ceil(label.intrinsicContentSize.width))),
            ])
            let controller = NSViewController()
            controller.view = box
            let popover = NSPopover()
            popover.contentViewController = controller
            popover.behavior = .applicationDefined
            popover.animates = false
            self.popover = popover
            popover.show(relativeTo: anchor.bounds.insetBy(dx: InfoButton.reach, dy: InfoButton.reach), of: anchor, preferredEdge: anchor.isFlipped ? .maxY : .minY)
            if let bubble = box.window, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                bubble.alphaValue = 0
                NSAnimationContext.runAnimationGroup { $0.duration = 0.15; $0.timingFunction = CAMediaTimingFunction(name: .easeOut); bubble.animator().alphaValue = 1 }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { [weak self, weak anchor, weak box] event in
                guard let self, self.popover != nil else { return event }
                if event.type == .keyDown {
                    guard event.keyCode == 53 else { return event }   // Escape
                    self.close(); return nil
                }
                if let bubble = box?.window, event.window === bubble { return event }
                if event.type == .leftMouseDown, let anchor, event.window === anchor.window,
                   anchor.convert(anchor.bounds, to: nil).insetBy(dx: -3, dy: -3).contains(event.locationInWindow) { return event }
                self.close()
                return event
            }
            observer = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.close(fade: false) }
        }

        func close(fade: Bool = true) {
            guard let popover else { return }
            self.popover = nil
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let observer { NotificationCenter.default.removeObserver(observer) }
            monitor = nil; observer = nil
            if fade, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let bubble = popover.contentViewController?.view.window {
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.13; $0.timingFunction = CAMediaTimingFunction(name: .linear); bubble.animator().alphaValue = 0 }, completionHandler: { popover.close() })
            } else {
                popover.close()
            }
            didClose()
        }
    }
}

/// A longer choice as a menu on macOS, drawn as System Settings draws one: the chosen option, then the menu's chevrons in a small circle.
/// Under the pointer the circle grows into a rounded box around the option and chevrons, and clicking anywhere on the option or chevrons opens the menu.
/// The NSPopUpButton keeps normal AppKit hit-testing, keyboard focus and VoiceOver support; clicking the trailing chevron area or hover box forwards to it.
struct MenuChoice: View {
    let title: String
    let options: [[String]]   // [value, label]
    let value: String
    let set: (String) -> Void
    @State private var button = Weak()
    @State private var over = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let lit = over && enabled
        HStack(spacing: 6) {
            PopUp(title: title, options: options, value: value, set: set, button: button)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
                .foregroundStyle(.dim)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.primary.opacity(lit ? 0 : 0.07)))
                .opacity(enabled ? 1 : 0.5)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(.leading, 10).padding([.trailing, .vertical], 2)
        .background {
            ZStack {
                PointerOver { over = $0 }
                Button { button.view?.performClick(nil) } label: {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(lit ? 0.07 : 0)).contentShape(.rect)
                }
                .buttonStyle(.plain).focusable(false).accessibilityHidden(true)
            }
        }
        .padding(.leading, -10).padding([.trailing, .vertical], -2)
    }

    final class Weak { weak var view: NSPopUpButton? }

    private struct PopUp: NSViewRepresentable {
        let title: String
        let options: [[String]]
        let value: String
        let set: (String) -> Void
        let button: Weak

        func makeCoordinator() -> Coordinator { Coordinator() }
        func makeNSView(context: Context) -> NSPopUpButton {
            let b = NSPopUpButton(frame: .zero, pullsDown: false)
            b.isBordered = false
            (b.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
            b.target = context.coordinator
            b.action = #selector(Coordinator.chose(_:))
            b.setAccessibilityLabel(title)
            return b
        }
        func updateNSView(_ b: NSPopUpButton, context: Context) {
            context.coordinator.set = set
            button.view = b
            if b.itemArray.map(\.title) != options.map({ $0[1] }) {
                b.removeAllItems()
                for o in options {
                    let item = NSMenuItem(title: o[1], action: nil, keyEquivalent: "")
                    item.representedObject = o[0]
                    b.menu?.addItem(item)
                }
            }
            if let i = options.firstIndex(where: { $0[0] == value }), b.indexOfSelectedItem != i { b.selectItem(at: i) }
            b.isEnabled = context.environment.isEnabled
        }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView b: NSPopUpButton, context: Context) -> CGSize? { b.intrinsicContentSize }

        final class Coordinator: NSObject {
            var set: (String) -> Void = { _ in }
            @objc func chose(_ b: NSPopUpButton) { if let v = b.selectedItem?.representedObject as? String { set(v) } }
        }
    }
}

/// Whether the pointer is over a view's rectangle: an AppKit tracking area that lets clicks pass through to the controls above/below it.
private struct PointerOver: NSViewRepresentable {
    let changed: (Bool) -> Void
    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ area: Area, context: Context) { area.changed = changed }

    final class Area: NSView {
        var changed: (Bool) -> Void = { _ in }
        private var inside = false { didSet { if inside != oldValue { changed(inside) } } }
        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
            NotificationCenter.default.addObserver(self, selector: #selector(look), name: NSMenu.didEndTrackingNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(look), name: NSApplication.didResignActiveNotification, object: nil)
        }
        required init?(coder: NSCoder) { nil }
        deinit { NotificationCenter.default.removeObserver(self) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { inside = true }
        override func mouseExited(with event: NSEvent) { inside = false }
        @objc private func look() {
            guard let w = window, NSApp.isActive else { inside = false; return }
            inside = visibleRect.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil))
        }
    }
}
#endif

/// A choice of two or three short options as one control: equal-width segments in a track with an accent-coloured sliding thumb.
/// Dragging outside cancels before release; left/right arrows (macOS) and VoiceOver adjust it.
struct SlidingChoice: View {
    let title: String
    let options: [[String]]   // [value, label]
    let value: String
    let set: (String) -> Void
    @State private var held: Int?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.look) private var look
    #if os(macOS)
    @Environment(\.controlActiveState) private var active
    #endif
    @Environment(\.accessibilityReduceMotion) private var still

    #if os(macOS)
    static let width: CGFloat = 200, height: CGFloat = 24
    #else
    static let width: CGFloat = 204, height: CGFloat = 30
    #endif

    private var isKey: Bool {
        #if os(macOS)
        return active != .inactive && enabled
        #else
        return enabled
        #endif
    }

    var body: some View {
        let count = max(options.count, 1), cell = Self.width / CGFloat(count)
        let chosen = options.firstIndex { $0[0] == value } ?? 0, at = held ?? chosen
        let key = isKey
        let thumb = RoundedRectangle(cornerRadius: 6)
            .frame(width: cell - 4, height: Self.height - 4)
            .scaleEffect(held == nil ? 1 : 0.96)
            .offset(x: (CGFloat(at) - CGFloat(count - 1) / 2) * cell)
        let hitBounds = CGRect(x: -16, y: -24, width: Self.width + 32, height: Self.height + 48)
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08))
            if !options.isEmpty {
                thumb.foregroundStyle(key ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.18)))
                labels(cell).foregroundStyle(.primary)
                if key { labels(cell).foregroundStyle(look.onAccent).mask(thumb) }
            }
        }
        .frame(width: Self.width, height: Self.height)
        .animation(still ? nil : .spring(duration: 0.25, bounce: 0), value: at)
        .animation(.easeOut(duration: 0.1), value: held == nil)
        .opacity(enabled ? 1 : 0.5)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                guard !options.isEmpty, hitBounds.contains(drag.location) else { held = nil; return }
                held = min(max(Int(drag.location.x / cell), 0), count - 1)
            }
            .onEnded { _ in
                if let held, options.indices.contains(held), held != chosen { set(options[held][0]) }
                held = nil
            })
        #if os(macOS)
        .focusable(interactions: .activate)
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 8))
        .onMoveCommand { direction in
            let next = chosen + (direction == .right ? 1 : direction == .left ? -1 : 0)
            if next != chosen, options.indices.contains(next) { set(options[next][0]) }
        }
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(options.indices.contains(chosen) ? options[chosen][1] : "")
        .accessibilityAdjustableAction { direction in
            let next = chosen + (direction == .increment ? 1 : -1)
            if options.indices.contains(next) { set(options[next][0]) }
        }
    }

    private func labels(_ cell: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.[0]) { Text($0[1]).font(.callout).lineLimit(1).frame(width: cell) }
        }
    }
}

/// The navigation row on the main page that pushes into the secondary Advanced settings list.
struct AdvancedNavRow: View {
    let changed: Int
    var focused = false
    var tint: GameTint = .system
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                RowSymbol(name: "slider.horizontal.3").foregroundStyle(changed > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.dim)).frame(width: 20)
                Text("Advanced settings")
                Spacer(minLength: 8)
                if changed > 0 {
                    Group { if changed == 1 { Text("1 changed") } else { Text("\(changed) changed") } }
                        .foregroundStyle(.dim)
                        .contentTransition(.numericText(value: Double(changed)))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10).padding(.vertical, 8).frame(minHeight: 40)
            .contentShape(.rect)
        }
        .buttonStyle(PressRow())
        .animation(.snappy(duration: 0.2), value: changed)
        .focusRing(focused, tint, radius: 14)
        .accessibilityHint("Opens advanced settings")
        .id(LauncherFocus.advanced.scrollID)
    }
}

/// A plain row that dims while pressed: feedback on the press, not only on the release
struct PressRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}

// MARK: - LAN play

@_silgen_name("dm_lan_discovery_start")
private func dm_lan_discovery_start()
@_silgen_name("dm_lan_request_access")
private func dm_lan_request_access()
@_silgen_name("dm_lan_discovery_stop")
private func dm_lan_discovery_stop()
@_silgen_name("dm_lan_apply_saved_peers")
private func dm_lan_apply_saved_peers()

// LAN play is off until the Local wireless row (DM_LDN, the switch AetherNX Studio writes) is lan, which puts DM_NETWORK=lan in the environment.
// Turning it on starts discovery, which is what asks for local network access.
// The system alert can reject that first attempt. Discovery keeps waiting, and the player's choice stays lan.
enum LanPlay {
    /// The player left the settings without playing: nobody is looked for any more
    static func stop() { dm_lan_discovery_stop() }

    static func applySavedPeers() { dm_lan_apply_saved_peers() }

    /// Saved peers, then discovery. The Mac launcher only asks for permission. The game process is the one that advertises, so the two do not look like two consoles.
    static func enable() {
        dm_lan_apply_saved_peers()
        #if os(macOS)
        dm_lan_request_access()
        #else
        dm_lan_discovery_start()
        #endif
    }

    static func follow(_ model: LauncherModel) {
        let on = model.values["DM_LDN"] == "lan"
        if on {
            if !model.fixed.contains("DM_NETWORK") { setenv("DM_NETWORK", "lan", 1) }
            enable()
        } else {
            // unset rather than off: online play (DM_ONLINE) is the network's online mode only while DM_NETWORK is unset (hle_net_backend.c)
            if !model.fixed.contains("DM_NETWORK") { unsetenv("DM_NETWORK") }
            dm_lan_discovery_stop()
        }
    }

    /// Play does not wait on the system prompt. The player's choice stays lan while access is still unavailable.
    static func finish() {
        let net = getenv("DM_NETWORK").map { String(cString: $0) } ?? "", ldn = getenv("DM_LDN").map { String(cString: $0) } ?? ""
        guard net == "lan" || (net.isEmpty && ldn == "lan") else { return }
        enable()
    }
}

/// The other players' addresses, under the Local wireless row while it is on. A controller focuses the field (A), and the system's keyboard takes the text.
struct LanPeersRow: View {
    @ObservedObject var m: LauncherModel
    var focused = false
    var tint: GameTint = .system
    var edit = 0   // a change starts editing the field (the controller's A on this row)
    @AppStorage("launcher.DM_LAN_PEERS") private var saved = ""
    @State private var text = ""
    @FocusState private var editing: Bool

    private var locked: Bool { m.fixed.contains("DM_LAN_PEERS") }
    private var fixedBy: String? { locked ? (m.fromLaunch.contains("DM_LAN_PEERS") ? String(localized: "Set at launch") : String(localized: "Set by an env file")) : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RowLabel(icon: "person.2", changed: !locked && !text.isEmpty, changedHelp: String(localized: "Other players' addresses set")) {
                HStack(spacing: 6) {
                    Text("Players on this network").opacity(locked ? 0.5 : 1)
                    InfoButton(title: String(localized: "Players on this network"),
                               text: String(localized: "Addresses of the other players, separated by commas, when they do not appear on their own. Each must be on this Wi-Fi or Ethernet."))
                }
                if let fixedBy { Text(fixedBy).font(.footnote).foregroundStyle(.dim) }
            }
            TextField("192.168.0.101, 192.168.0.102", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($editing)
                .disabled(locked)
                .padding(.leading, 30)
                .onChange(of: text) { _, new in
                    guard !locked else { return }   // a launch override or an env file stays
                    if !m.ignoreSaved { saved = new }   // DM_SAVED_CHOICES=0 applies to this launch and leaves the stored choice
                    if new.isEmpty { unsetenv("DM_LAN_PEERS") } else { setenv("DM_LAN_PEERS", new, 1) }
                    LanPlay.applySavedPeers()
                }
        }
        .focusRing(focused, tint, radius: 8)
        .id(LauncherFocus.lanPeers.scrollID)
        .onChange(of: edit) { _, _ in if !locked { editing = true } }
        .onAppear {
            if locked, let v = getenv("DM_LAN_PEERS") { text = String(cString: v) }
            else if m.ignoreSaved { if let v = getenv("DM_LAN_PEERS") { text = String(cString: v) } }
            else { text = saved }
        }
    }
}

// MARK: - Prewarm lists

/// This game's latest prewarm list from AetherNX's repository (PrewarmUpload.swift PrewarmManifestUpdate), a row on the main page. A controller's A runs Update
struct PrewarmManifestRow: View {
    var focused = false
    var tint: GameTint = .system
    var run = 0   // a change runs Update (the controller's A on this row)
    @State private var updating = false
    @State private var status = PrewarmManifestUpdate.installedSummary() ?? PrewarmManifestUpdate.defaultDetail

    var body: some View {
        HStack(spacing: 12) {
            RowLabel(icon: "arrow.down.circle") {
                HStack(spacing: 6) {
                    Text(PrewarmManifestUpdate.label)
                    InfoButton(title: PrewarmManifestUpdate.label, text: PrewarmManifestUpdate.explain)
                }
                Text(status).font(.footnote).foregroundStyle(.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if updating { ProgressView().controlSize(.small) }
            Button("Update", action: update).disabled(updating)
        }
        .focusRing(focused, tint, radius: 8)
        .id(LauncherFocus.prewarmUpdate.scrollID)
        .onChange(of: run) { _, _ in if !updating { update() } }
    }

    private func update() {
        updating = true
        status = String(localized: "Checking GitHub…")
        PrewarmManifestUpdate.update { result in
            updating = false
            switch result {
            case .updated(let n):
                status = String(localized: "Updated (\(n.formatted()) pipelines). New pipelines prepare on next launch.")
            case .upToDate(let n):
                status = n > 0 ? String(localized: "Already up to date (\(n.formatted()) pipelines).") : String(localized: "Already up to date.")
            case .notFound:
                status = String(localized: "No online prewarm list for this game yet.")
            case .failed(let message):
                status = String(localized: "Update failed: \(message)")
            }
        }
    }
}

/// Automatic prewarm list contributions (PrewarmUpload.swift PrewarmUpload): only in an app packed with a contribution inbox, which an app built here never is
struct PrewarmUploadRow: View {
    var focused = false
    var tint: GameTint = .system
    @AppStorage(PrewarmUpload.setting) private var enabled = true
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 12) {
            RowLabel(icon: "arrow.up.circle") {
                HStack(spacing: 6) {
                    Text(PrewarmUpload.label)
                    InfoButton(title: PrewarmUpload.label, text: PrewarmUpload.detail)
                }
            }
            Spacer(minLength: 8)
            Toggle(PrewarmUpload.label, isOn: Binding(get: { enabled }, set: { PrewarmUpload.setEnabled($0) }))
                .labelsHidden().accented(look).toggleStyle(.switch)
                #if os(macOS)
                .controlSize(.mini)
                #endif
        }
        .focusRing(focused, tint, radius: 8)
        .id(LauncherFocus.prewarmUpload.scrollID)
    }
}

// MARK: - The Advanced page

/// The env files read before the launcher (Mac: ~/Library/Application Support/AetherNX/<title ID>/env.txt then Resources/dm/env.txt;
/// iOS: Documents/env.txt then Resources/dm/env.txt), each with the variables that took effect from it (DM_ENV_FILE_KEYS) and the value the game gets.
enum EnvFiles {
    struct File { let path: String; let lines: [(key: String, value: String)] }

    static var read: [File] {
        let keysRaw = getenv("DM_ENV_FILE_KEYS").map { String(cString: $0) } ?? ""
        let keys = Set(keysRaw.split(separator: " ").map(String.init))
        guard !keys.isEmpty else { return [] }
        var paths: [String] = []
        #if os(macOS)
        if let id = Bundle.main.object(forInfoDictionaryKey: "DMTitleID") as? String, !id.isEmpty {
            paths.append(NSHomeDirectory() + "/Library/Application Support/AetherNX/\(id)/env.txt")
        }
        #else
        paths.append(dm_documents() + "/env.txt")
        #endif
        if let res = Bundle.main.resourcePath { paths.append(res + "/dm/env.txt") }
        var taken = Set<String>()
        return paths.compactMap { path in
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
            let lines: [(key: String, value: String)] = text.split(whereSeparator: \.isNewline).compactMap { raw in
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard !line.hasPrefix("#"), let eq = line.firstIndex(of: "="), eq != line.startIndex else { return nil }
                let key = line[..<eq].trimmingCharacters(in: .whitespaces)
                guard keys.contains(key), taken.insert(key).inserted else { return nil }
                let live = key.withCString { getenv($0).map { String(cString: $0) } }
                return (key, live ?? String(line[line.index(after: eq)...]))
            }
            return lines.isEmpty ? nil : File(path: path, lines: lines)
        }
    }

    static func shown(_ path: String) -> String {
        #if os(macOS)
        if let res = Bundle.main.resourcePath, path.hasPrefix(res + "/") { return String(localized: "Packed into the app (Contents/Resources\(String(path.dropFirst(res.count))))") }
        return path.hasPrefix(NSHomeDirectory() + "/") ? "~" + path.dropFirst(NSHomeDirectory().count) : path
        #else
        if let res = Bundle.main.resourcePath, path.hasPrefix(res + "/") { return String(localized: "Packed into the app (dm/env.txt)") }
        return "Documents/env.txt"
        #endif
    }
}

/// The env files in use, one box each
struct EnvFilesBoxes: View {
    @ObservedObject var m: LauncherModel

    var body: some View {
        let files = EnvFiles.read
        if !files.isEmpty {
            BoxTitle(text: files.count == 1 ? String(localized: "Env file") : String(localized: "Env files"))
            ForEach(Array(files.enumerated()), id: \.offset) { i, file in
                Box {
                    ForEach(file.lines, id: \.key) { line in
                        HStack(spacing: 8) {
                            Text(line.key).font(.system(.body, design: .monospaced)).lineLimit(1).layoutPriority(1)
                            if let name = m.settings.first(where: { $0.env == line.key })?.label { Text(name).foregroundStyle(.dim).lineLimit(1) }
                            Spacer(minLength: 12)
                            Text(line.value).font(.system(.body, design: .monospaced)).foregroundStyle(.dim).lineLimit(1).truncationMode(.middle)
                                #if os(macOS)
                                .help(line.value)
                                #endif
                        }
                        .textSelection(.enabled)
                    }
                }
                HStack(spacing: 6) {
                    Text(EnvFiles.shown(file.path)).foregroundStyle(.dim).lineLimit(1).truncationMode(.middle)
                        #if os(macOS)
                        .help(file.path)
                        #endif
                    #if os(macOS)
                    Spacer(minLength: 8)
                    Button("Show in Finder") { NSWorkspace.shared.selectFile(file.path, inFileViewerRootedAtPath: "") }.buttonStyle(.link)
                    #endif
                }
                .font(.footnote)
                .padding(.horizontal, 10).padding(.bottom, i == files.count - 1 ? 0 : 4)
            }
        }
    }
}

/// Every setting back to what the game was tested with
struct ResetSettings: View {
    @ObservedObject var m: LauncherModel
    @ObservedObject var nav: LauncherNav
    let tint: GameTint
    @Environment(\.look) private var look

    var body: some View {
        Button(role: .destructive) { m.reset() } label: { Text("Reset to Tested Defaults").foregroundStyle(look.danger) }
            #if os(macOS)
            .controlSize(.small)
            .help("Every setting goes back to what this game was tested with. Your choices are forgotten when you press Play.")
            #else
            .buttonStyle(.bordered)
            #endif
            .disabled(!m.changed)
            .focusRing(nav.isFocused(.reset), tint, radius: 8)
            .frame(maxWidth: .infinity).padding(.top, 16)
            .id(LauncherFocus.reset.scrollID)
        Text("Values set by an env file stay.").font(.footnote).foregroundStyle(.dim).frame(maxWidth: .infinity)
    }
}

/// The secondary Advanced settings page's body (the Mac window's; the iPhone opens each group as a page, Launcher.swift): the settings that are not basic, by section (the other players' addresses under Local wireless while it is on),
/// the connected controllers, the env files in use, and Reset to Tested Defaults.
struct AdvancedSettingsContent: View {
    @ObservedObject var m: LauncherModel
    @ObservedObject var nav: LauncherNav
    @ObservedObject var controllers: ControllerListModel
    let tint: GameTint
    var editPeers = 0

    var body: some View {
        let sections = m.sections(basic: false).filter { !m.rows(in: $0, basic: false).isEmpty }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(sections.enumerated()), id: \.element) { i, section in
                BoxTitle(text: Setting.text(section), first: i == 0)   // the list's own name stays what the code compares ("Controls")
                Box {
                    ForEach(m.rows(in: section, basic: false)) { row in
                        SettingLine(row, m, focused: nav.isFocused(.row(row.env)), tint: tint).equatable()
                        if row.env == "DM_LDN", m.values["DM_LDN"] == "lan" { LanPeersRow(m: m, focused: nav.isFocused(.lanPeers), tint: tint, edit: editPeers) }
                    }
                }
            }
            BoxTitle(text: String(localized: "Connected controllers"), first: sections.isEmpty)
            ConnectedControllers(controllers: controllers, tint: tint) { nav.isFocused(.controller($0)) }
            EnvFilesBoxes(m: m)
            ResetSettings(m: m, nav: nav, tint: tint)
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 20)
    }

    /// The page's stops for a controller, in screen order
    static func order(_ m: LauncherModel, _ controllers: ControllerListModel) -> [LauncherFocus] {
        var o: [LauncherFocus] = [.back]
        for section in m.sections(basic: false) {
            for row in m.rows(in: section, basic: false) where !m.fixed.contains(row.env) {
                o.append(.row(row.env))
                if row.env == "DM_LDN", m.values["DM_LDN"] == "lan", !m.fixed.contains("DM_LAN_PEERS") { o.append(.lanPeers) }
            }
        }
        if !controllers.merge { o += controllers.rows.filter { $0.player >= 0 }.map { .controller($0.id) } }
        if m.changed { o.append(.reset) }
        return o
    }

    /// The number of settings of one group's page that differ from the tested defaults
    static func changedCount(_ m: LauncherModel, in section: String) -> Int {
        m.settings.filter { $0.sectionTitle == section && !$0.basic && !m.fixed.contains($0.env) && !$0.isDefault(m.values[$0.env] ?? $0.def) }.count
    }

    /// The number of settings on this page that differ from the tested defaults (the main page's Advanced row)
    static func changedCount(_ m: LauncherModel) -> Int {
        m.settings.filter { !$0.basic && !m.fixed.contains($0.env) && !$0.isDefault(m.values[$0.env] ?? $0.def) }.count
    }
}
