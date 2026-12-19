// Launcher settings, validation and persistence. Shared by the iOS UI, the Mac app's settings window (dm/mac/Launcher.swift) and the native storage regression test.
import Foundation
import Combine

struct Setting: Decodable, Identifiable {
    let env, kind: String
    private let rawLabel, rawNote: String
    /// The setting's name and the line under it, in the player's language (Setting.text)
    var label: String { Setting.text(rawLabel) }
    var note: String { Setting.text(rawNote) }
    /// A text of the settings list (a section, a label, a note, an option's label) in the player's language. dm/games/settings.tsv writes them in English, and the app's
    /// Settings.strings (dm/ios/Sources/<language>.lproj) has each one's translation under that English; dm/tools/tests/test_launcher_strings.py checks that none is missing.
    /// A text the table does not have (a list from another build, a front end's own section) is shown as written
    static func text(_ english: String) -> String {
        english.isEmpty ? english : Bundle.main.localizedString(forKey: english, value: english, table: "Settings")
    }
    /// An option's label ([value, label]) as the player reads it
    static func label(of option: [String]) -> String { option.count > 1 ? text(option[1]) : option.first ?? "" }
    private let rawDefault: String
    /// The default, with a device-dependent one resolved: mem>=<GB>?<a>:<b> (dm/games/settings.py MEMORY_DEFAULTS) is <a> on a device with at least that much memory, else <b>
    var def: String { Setting.resolve(rawDefault) }
    static func resolve(_ d: String, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> String {
        guard d.hasPrefix("mem>="), let q = d.firstIndex(of: "?"), let c = d[q...].firstIndex(of: ":"),
              let gb = UInt64(d[d.index(d.startIndex, offsetBy: 5)..<q]) else { return d }
        return memory >= gb << 30 ? String(d[d.index(after: q)..<c]) : String(d[d.index(after: c)...])
    }
    let section: String?   // heading on the settings screen; absent in older bundles
    let needs: String?     // "<VAR>=<value>": a sub-setting, drawn only while that setting has that value
    let level: String?     // "basic": shown first (the Mac window's Basic settings); any other or none: Advanced settings. The iPhone keeps one list
    let base: Base?        // render scale: the 3D views' size at 1.0, docked and handheld, for the size in pixels (the Mac window)
    struct Base: Decodable { let docked, handheld: [Int] }
    let options: [[String]]?   // choice: [value, label]
    let min, max, step: Double?   // range
    let on, off: String?   // toggle: the values the variable takes (1 / 0 when not given)
    var id: String { env }
    var sectionTitle: String { section ?? "Game" }
    var basic: Bool { level == "basic" }
    var onValue: String { on ?? "1" }
    var offValue: String { off ?? "0" }
    func isDefault(_ v: String) -> Bool {   // a range compares as numbers (a slider writes 1.00 for 1.0)
        kind == "range" ? abs((Double(v) ?? .nan) - (Double(def) ?? .nan)) < 1e-6 : v == def
    }
    var rangeSpec: (bounds: ClosedRange<Double>, step: Double)? {
        guard kind == "range",
              let lo = min, let hi = max, lo.isFinite, hi.isFinite, lo <= hi else { return nil }
        let st = step ?? 0.05
        guard st.isFinite, st > 0 else { return nil }
        return (lo...hi, st)
    }
    func validRangeValue(_ v: String) -> Double? {
        guard let spec = rangeSpec, !v.contains(where: { $0 == "x" || $0 == "X" }),
              let n = Double(v), n.isFinite, spec.bounds.contains(n) else { return nil }
        return n
    }
    func accepts(_ v: String) -> Bool {   // a saved choice the game still offers
        switch kind {
        case "choice": return options?.contains { $0[0] == v } ?? false
        case "range": return validRangeValue(v) != nil
        case "toggle": return v == onValue || v == offValue
        default: return true
        }
    }
    enum CodingKeys: String, CodingKey { case env, kind, rawLabel = "label", rawNote = "note", rawDefault = "default", section, needs, level, base, options, min, max, step, on, off }
}
struct SettingsFile: Decodable { let settings: [Setting] }

// The Frame rate row offers 40 and 120 only where the screen shows 120 Hz: on an iPhone or iPad the host's reading of the game's screen (front_ios.m front_screen_max_fps:
// 60 on a screen below 120 Hz and in Low Power Mode, where the host holds 30 or 60 anyway, hle_nvn.c fps40_refused / high_cap_tick). The value in use stays listed, so a
// choice made on another screen is not dropped. The Mac app's window keeps every option: its display can change under the window
func offeredOptions(_ s: Setting, current: String?) -> [[String]] {
    let options = s.options ?? []
    #if canImport(UIKit)
    guard s.env == "DM_FPS_TARGET", front_screen_max_fps() < 120 else { return options }
    return options.filter { ($0[0] != "120" && $0[0] != "40") || $0[0] == current }
    #else
    return options
    #endif
}

final class LauncherModel: ObservableObject {
    let settings: [Setting]
    let fixed: Set<String>      // set by an env file or by the launch environment: shown, not changed
    let fromLaunch: Set<String>   // of those, the ones the launch environment set (a front end's launch overrides, Xcode; DM_ENV_LAUNCH_KEYS from launcher.c or main.m)
    let ignoreSaved: Bool   // DM_SAVED_CHOICES=0: start from the defaults, and leave the saved choices as they are
    @Published var values: [String: String] = [:]
    #if os(macOS)
    let micDeviceFixed: Bool
    @Published var micDevice: String = "default"
    #endif

    private let defaults: UserDefaults

    init(_ settings: [Setting], defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.settings = settings
        let env = ProcessInfo.processInfo.environment
        fromLaunch = Set((env["DM_ENV_LAUNCH_KEYS"] ?? "").split(separator: " ").map(String.init))
        fixed = fromLaunch.union((env["DM_ENV_FILE_KEYS"] ?? "").split(separator: " ").map(String.init))
        ignoreSaved = env["DM_SAVED_CHOICES"] == "0"
        #if os(macOS)
        let fixedMic = fixed.contains("DM_MIC_DEVICE") || env["DM_MIC_DEVICE"] != nil
        micDeviceFixed = fixedMic
        if fixedMic, let v = env["DM_MIC_DEVICE"] {
            micDevice = v
        } else if !ignoreSaved, let saved = defaults.object(forKey: "launcher.DM_MIC_DEVICE") as? String, !saved.isEmpty {
            micDevice = saved
        } else {
            micDevice = "default"
        }
        #endif
        if ignoreSaved { fputs("launcher: saved choices ignored (DM_SAVED_CHOICES=0)\n", stderr) }
        for s in settings {
            if fixed.contains(s.env), let v = env[s.env] {
                values[s.env] = v
                if !ignoreSaved, let saved = defaults.object(forKey: "launcher." + s.env) as? String {
                    fputs("launcher: saved choice \(s.env)=\(saved) not used: \(s.env)=\(v) is set (\(fromLaunch.contains(s.env) ? "launch environment" : "env file"))\n", stderr)
                }
                continue
            }
            if !ignoreSaved, let raw = defaults.object(forKey: "launcher." + s.env) {
                if let saved = raw as? String {   // a string: not string(forKey:), which turns a number into one
                    if s.accepts(saved) {
                        values[s.env] = saved
                    } else {
                        fputs("launcher: saved choice \(s.env)=\(saved) ignored: this build does not offer it\n", stderr)
                        values[s.env] = s.def
                    }
                } else {
                    fputs("launcher: saved choice for \(s.env) ignored: not a string\n", stderr)
                    values[s.env] = s.def
                }
            } else {
                values[s.env] = s.def
            }
        }
    }

    var sections: [String] {
        settings.reduce(into: []) { if !$0.contains($1.sectionTitle) { $0.append($1.sectionTitle) } }
    }
    // A row with "needs" is a sub-setting of the row it names: drawn only while that setting has that value, so a
    // setting that cannot do anything is not offered (an upscaler's detail with the upscaler off, rumble strength
    // with rumble off). A row naming a setting this game does not have stays drawn, as it has nothing to hide behind
    func visible(_ s: Setting) -> Bool {
        guard let n = s.needs, let eq = n.firstIndex(of: "=") else { return true }
        let key = String(n[n.startIndex..<eq]), want = String(n[n.index(after: eq)...])
        guard let v = values[key] else { return true }
        return v == want
    }
    func rows(in section: String) -> [Setting] { settings.filter { $0.sectionTitle == section && visible($0) } }
    // The Mac window: Basic settings first, then Advanced settings, each in the list's sections and order
    func sections(basic: Bool) -> [String] {
        settings.filter { $0.basic == basic }.reduce(into: []) { if !$0.contains($1.sectionTitle) { $0.append($1.sectionTitle) } }
    }
    func rows(in section: String, basic: Bool) -> [Setting] { rows(in: section).filter { $0.basic == basic } }
    enum RangeDisplay: Equatable {
        case slider(value: Double, bounds: ClosedRange<Double>, step: Double, label: String)
        case raw(String)
    }

    var handheld: Bool { (values["DM_OPMODE"] ?? "1") == "0" }   // the chosen console mode

    private static func formattedRangeLabel(_ s: Setting, _ v: Double, handheld: Bool) -> String? {
        guard v.isFinite, let pct = Int(exactly: (v * 100).rounded()) else { return nil }
        let p = "\(pct) %"
        guard let b = s.base else { return p }
        let size = handheld ? b.handheld : b.docked
        guard size.count == 2 else { return p }
        guard let w = Int(exactly: (Double(size[0]) * v).rounded()),
              let h = Int(exactly: (Double(size[1]) * v).rounded()) else { return nil }
        return "\(w) × \(h) (\(p))"
    }

    // A range's label: its percentage, with the size in pixels for the chosen console mode when the list has the base size (the render scale).
    // A value that is no number (DM_RENDER_SCALE=nan in an env file, shown fixed) or too large for one is named "–": converting it to Int would stop the app
    static func rangeLabel(_ s: Setting, _ v: Double, handheld: Bool) -> String {
        guard v.isFinite, abs(v) < 1e6 else { return "–" }
        return formattedRangeLabel(s, v, handheld: handheld) ?? "–"
    }
    func rangeLabel(_ s: Setting, _ v: Double) -> String {
        Self.rangeLabel(s, v, handheld: handheld)
    }

    // Safe display state for a range row: only finite in-range values with valid bounds construct a Slider and formatted label;
    // out-of-range, nonfinite or unparseable locked overrides render verbatim without a Slider.
    static func rangeDisplay(_ s: Setting, raw: String, handheld: Bool) -> RangeDisplay {
        guard let spec = s.rangeSpec,
              let n = s.validRangeValue(raw),
              let label = formattedRangeLabel(s, n, handheld: handheld) else { return .raw(raw) }
        return .slider(value: n, bounds: spec.bounds, step: spec.step, label: label)
    }
    func rangeDisplay(_ s: Setting) -> RangeDisplay {
        Self.rangeDisplay(s, raw: values[s.env] ?? s.def, handheld: handheld)
    }
    private var micDeviceChanged: Bool {
        #if os(macOS)
        return settings.contains { $0.env == "DM_MIC" } && !micDeviceFixed && micDevice != "default"
        #else
        return false
        #endif
    }
    var changed: Bool {
        settings.contains { !fixed.contains($0.env) && !$0.isDefault(values[$0.env] ?? $0.def) } || micDeviceChanged
    }

    func value(_ s: Setting) -> String { values[s.env] ?? s.def }
    // Differs from the tested default (fixed ones too: the screen shows what the game gets)
    func isChanged(_ s: Setting) -> Bool { !s.isDefault(value(s)) }
    // A fixed value this build does not offer (an env file's DM_RENDER_SCALE=nan, an option that was removed): the game still gets it, so the screen names it instead of drawing a control
    func isInvalid(_ s: Setting) -> Bool { fixed.contains(s.env) && !s.accepts(value(s)) }
    // The value as the player reads it: a choice's label, a range's percentage (or size in pixels), On or Off
    func valueLabel(_ s: Setting) -> String {
        let v = value(s)
        if isInvalid(s) { return v.isEmpty ? String(localized: "(empty)") : v }
        switch s.kind {
        case "choice": return s.options?.first { $0.count > 1 && $0[0] == v }.map(Setting.label(of:)) ?? v
        case "range": return rangeLabel(s, Double(v) ?? .nan)
        default: return v == s.onValue ? String(localized: "On") : String(localized: "Off")
        }
    }
    // The tested default as the player reads it ("Use tested default (60 fps)")
    func defaultLabel(_ s: Setting) -> String {
        switch s.kind {
        case "choice": return s.options?.first { $0.count > 1 && $0[0] == s.def }.map(Setting.label(of:)) ?? s.def
        case "range": return rangeLabel(s, Double(s.def) ?? .nan)
        default: return s.def == s.onValue ? String(localized: "On") : String(localized: "Off")
        }
    }
    func useDefault(_ s: Setting) { if !fixed.contains(s.env) { values[s.env] = s.def } }
    // A controller or an arrow key moves a value one step: a choice to its neighbour (wrapping), a range by its step (clamped), a toggle on (+1) or off (-1)
    func step(_ s: Setting, by d: Int) {
        guard !fixed.contains(s.env) else { return }
        switch s.kind {
        case "choice":
            guard let o = s.options, !o.isEmpty else { return }
            let i = o.firstIndex { $0[0] == value(s) } ?? 0
            values[s.env] = o[((i + d) % o.count + o.count) % o.count][0]
        case "range":
            let lo = s.min ?? 0, hi = s.max ?? 1, st = s.step ?? 0.05
            let cur = Double(value(s)).flatMap { $0.isFinite ? $0 : nil } ?? lo
            values[s.env] = String(format: "%.2f", Swift.min(hi, Swift.max(lo, lo + (((cur - lo) / st).rounded() + Double(d)) * st)))
        default: values[s.env] = d > 0 ? s.onValue : s.offValue
        }
    }

    // Reset every launcher choice to the game's defaults on the screen; values fixed by an env file or at launch stay. The saved choices are forgotten when Play applies
    // the defaults (apply() keeps no default), so Quit after Reset keeps them, and a choice a launch override hides is kept
    func reset() {
        for s in settings where !fixed.contains(s.env) { values[s.env] = s.def }
        #if os(macOS)
        if settings.contains(where: { $0.env == "DM_MIC" }) && !micDeviceFixed { micDevice = "default" }
        #endif
        fputs("launcher: settings reset to the game's defaults\n", stderr)
    }

    // Before the game starts: every setting not fixed by the launch environment or an env file goes into the environment (DM_LANG replaces the packed language main.m set as a default).
    // With persist=true (Play), only a choice that differs from the game's default is stored so a setting the player left at its default follows a later build's tested defaults.
    // With persist=false (no window: DM_LAUNCHER=0, --no-launcher, or "Show this window at launch" off), the same resolved values (saved choices, else launcher.json defaults) go into the
    // environment without writing UserDefaults.
    func apply(persist: Bool = true) {
        for s in settings {
            let v = values[s.env] ?? s.def
            if fixed.contains(s.env) { fputs("launcher: \(s.env) kept at \(v) (\(fromLaunch.contains(s.env) ? "launch environment" : "env file"))\n", stderr); continue }
            if persist { store(s, v) }
            setenv(s.env, v, 1)
            let tag = s.isDefault(v) ? "" : (persist ? " (changed)" : " (saved choice)")
            fputs("launcher: \(s.env)=\(v)\(tag)\n", stderr)
        }
        #if os(macOS)
        if settings.contains(where: { $0.env == "DM_MIC" }) {
            if micDeviceFixed {
                if let v = ProcessInfo.processInfo.environment["DM_MIC_DEVICE"] {
                    fputs("launcher: DM_MIC_DEVICE kept at \(v) (\(fromLaunch.contains("DM_MIC_DEVICE") ? "launch environment" : "env file"))\n", stderr)
                }
            } else {
                if persist && !ignoreSaved {
                    if micDevice == "default" { defaults.removeObject(forKey: "launcher.DM_MIC_DEVICE") }
                    else { defaults.set(micDevice, forKey: "launcher.DM_MIC_DEVICE") }
                }
                if values["DM_MIC"] == "1" {
                    setenv("DM_MIC_DEVICE", micDevice, 1)
                    let tag = micDevice == "default" ? "" : (persist ? " (changed)" : " (saved choice)")
                    fputs("launcher: DM_MIC_DEVICE=\(micDevice)\(tag)\n", stderr)
                }
            }
        }
        #endif
    }
    private func store(_ s: Setting, _ v: String) {
        if !ignoreSaved { if s.isDefault(v) { defaults.removeObject(forKey: "launcher." + s.env) } else { defaults.set(v, forKey: "launcher." + s.env) } }
    }

    // A choice made while the game runs (a front end, with front_ios.m dm_setting_live): saved as Play saves it, so the settings screen shows it at the next start, and put in the environment.
    // A value an env file or the launch fixed stays
    func choose(_ s: Setting, _ v: String) {
        guard !fixed.contains(s.env), s.accepts(v) else { return }
        values[s.env] = v; store(s, v); setenv(s.env, v, 1)
        fputs("launcher: \(s.env)=\(v) (in-game menu)\n", stderr)
    }
}
