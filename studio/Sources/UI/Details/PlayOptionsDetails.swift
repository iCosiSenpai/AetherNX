import AppKit
import SwiftUI

/// The game's own options, as its Mac app offers them: the settings list the build packed into it (`Contents/Resources/dm/launcher.json`,
/// docs/frontends.md, The settings list), with the person's choices kept where the app reads them at every start, from here, the Finder or
/// the Dock (docs/frontends.md, Saved choices). Only a choice that differs from the tested default is kept, so a later build's defaults
/// still reach the person; Reset to Tested Defaults removes the kept choices. A row an env.txt sets is shown as fixed, since the file wins.
struct PlayOptionsDetails: View {
    @Environment(AppModel.self) private var model
    let game: Game

    @State private var data: PlayOptionsData?
    /// The value of each row the person can change: the saved choice, else the tested default.
    @State private var values: [String: String] = [:]
    @State private var showsMore = false
    @State private var reloads = 0
    /// The last write to the app's preferences: each write waits for the one before, so two quick changes land in order.
    @State private var writes: Task<Void, Never>?

    private var isRunning: Bool { model.playLog.isRunning(game) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let data {
                switch data.status {
                case .noMacApp:
                    DetailsGroup(title: "Play Options") {
                        Text("Options appear after the first Mac build: they come from the Mac app the build makes.")
                            .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        if !game.ipas.isEmpty || game.deviceInstall != nil {
                            Text("The iPhone and iPad app shows its own options on its settings screen, before the game starts.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                case .noList:
                    DetailsGroup(title: "Play Options") {
                        Text("This build of the Mac app has no options to offer: it starts as it is. A new Mac build adds them.")
                            .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    }
                case .unreadable(let why):
                    DetailsGroup(title: "Play Options") {
                        Label("The app's list of options could not be read: \(why)", systemImage: "exclamationmark.triangle")
                            .font(.system(size: 13)).foregroundStyle(.paletteWarning).fixedSize(horizontal: false, vertical: true)
                        Text("The game starts with its tested defaults. A new Mac build writes the list again.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                case .ready:
                    if let list = data.list { options(list, data: data) }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: ReloadKey(game: game, reloads: reloads, running: isRunning)) {
            await writes?.value
            let loaded = await PlayOptionsData.load(for: game)
            values = loaded.initialValues
            data = loaded
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reloads += 1 }
    }

    private struct ReloadKey: Equatable {
        let game: Game
        let reloads: Int
        let running: Bool
    }

    // MARK: The list

    @ViewBuilder
    private func options(_ list: LauncherList, data: PlayOptionsData) -> some View {
        DetailsGroup(title: "How these options apply") {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("The game's Mac app uses them at every start, from AetherNX, the Finder or the Dock, and its own settings window shows the same choices. Only the ones that differ from the tested defaults are kept, so a later build's defaults still reach you.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button("Reset to Tested Defaults", role: .destructive) { reset(list, data: data) }
                    .disabled(!hasSavedChoices(list, data: data) || isRunning || data.domain == nil)
                    .help("Forgets the choices kept for this game, so it starts with its tested defaults.")
            }
            if isRunning {
                Label("\(game.name) is open. Quit it to change its options: it reads them when it starts, and its own menus change the same choices.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.paletteWarning).fixedSize(horizontal: false, vertical: true)
            }
            if data.domain == nil {
                Label("AetherNX cannot tell which app keeps these choices: the game's title ID is not known yet.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.paletteWarning).fixedSize(horizontal: false, vertical: true)
            }
            if data.savedChoicesOff {
                Label("An env.txt of this game sets DM_SAVED_CHOICES=0: the game starts with its tested defaults and leaves these choices unused.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.paletteWarning).fixedSize(horizontal: false, vertical: true)
            }
            if list.skipped > 0 {
                Text("\(list.skipped) options of the list could not be read and are not shown.").font(.caption).foregroundStyle(.secondary)
            }
            if list.schema > 1 || list.settings.contains(where: { !$0.isKnownKind }) {
                Text("This list is newer than this version of AetherNX: an option of a kind it does not know is shown, not changed.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        let basic = list.settings.filter(\.isBasic)
        if basic.isEmpty {
            sections(list.settings, data: data)
        } else {
            sections(basic, data: data)
            let more = list.settings.filter { !$0.isBasic }
            if !more.isEmpty {
                DisclosureGroup(isExpanded: $showsMore) {
                    VStack(alignment: .leading, spacing: 18) { sections(more, data: data) }
                        .padding(.top, 10)
                } label: {
                    Text("More settings").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                }
            }
        }
    }

    /// The rows under their sections, sections in the order of their first rows, rows in the list's order.
    @ViewBuilder
    private func sections(_ settings: [LauncherList.Setting], data: PlayOptionsData) -> some View {
        let titles = settings.reduce(into: [String]()) { if !$0.contains($1.section) { $0.append($1.section) } }
        ForEach(titles, id: \.self) { section in
            let rows = settings.filter { $0.section == section && isVisible($0, data: data) }
            if !rows.isEmpty {
                OptionsGroup(title: data.text(section)) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, setting in
                        if index > 0 { Divider() }
                        row(setting, data: data)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ setting: LauncherList.Setting, data: PlayOptionsData) -> some View {
        let fixed = data.fixed[setting.env]
        let current = value(of: setting, data: data)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: data.text(setting.label)).font(.system(size: 13, weight: .medium))
                    if !setting.note.isEmpty {
                        Text(verbatim: data.text(setting.note)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                if fixed != nil || !setting.isChangeable {
                    Text(verbatim: valueLabel(setting, value: current, data: data)).font(.system(size: 13)).foregroundStyle(.secondary)
                } else {
                    control(setting, value: current, data: data).disabled(isRunning || data.domain == nil)
                }
            }
            if let fixed {
                Group {
                    if fixed.fromPlayer {
                        Text("Set by this game's env.txt, which wins over a choice made here.")
                    } else {
                        Text("Set by the app's own env.txt, which wins over a choice made here.")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            } else if !setting.isKnownKind {
                Text("AetherNX cannot change this kind of option yet.").font(.caption).foregroundStyle(.secondary)
            } else if !setting.isDefault(current) {
                Text("Tested default: \(valueLabel(setting, value: setting.defaultValue, data: data))").font(.caption).foregroundStyle(.secondary)
            }
            if data.stale.contains(setting.env), fixed == nil {
                Text("A choice kept for an earlier build is not offered by this one: the game uses the value shown.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func control(_ setting: LauncherList.Setting, value: String, data: PlayOptionsData) -> some View {
        let label = data.text(setting.label)
        switch setting.kind {
        case "choice":
            Picker(selection: Binding(get: { value }, set: { change(setting, to: $0, data: data) })) {
                ForEach(setting.options, id: \.self) { option in
                    Text(verbatim: data.text(option.count > 1 ? option[1] : option[0])).tag(option[0])
                }
                if !setting.options.contains(where: { $0[0] == value }) {
                    Text(verbatim: value).tag(value)
                }
            } label: {
                Text(verbatim: label)
            }
            .labelsHidden()
            .fixedSize()
        case "range":
            let low = setting.min ?? 0, high = setting.max ?? 1
            let number = Double(value).flatMap { $0.isFinite ? Swift.min(high, Swift.max(low, $0)) : nil } ?? low
            HStack(spacing: 10) {
                Slider(value: Binding(get: { number }, set: { change(setting, to: setting.rangeString($0), data: data) }),
                       in: low...high, step: setting.step ?? 0.05) {
                    Text(verbatim: label)
                }
                .labelsHidden()
                .frame(width: 180)
                .accessibilityValue(Text(verbatim: valueLabel(setting, value: value, data: data)))
                Text(verbatim: valueLabel(setting, value: value, data: data))
                    .font(.system(size: 13)).monospacedDigit().foregroundStyle(.secondary)
                    .frame(minWidth: 70, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        default:
            Toggle(isOn: Binding(get: { value == setting.onValue }, set: { change(setting, to: $0 ? setting.onValue : setting.offValue, data: data) })) {
                Text(verbatim: label)
            }
            .labelsHidden()
            .toggleStyle(.switch)
        }
    }

    // MARK: Values

    private func value(of setting: LauncherList.Setting, data: PlayOptionsData) -> String {
        data.fixed[setting.env]?.value ?? values[setting.env] ?? setting.defaultValue
    }

    /// A sub-setting shows only while the row it names has the value it needs; one naming a variable the list does not have stays.
    private func isVisible(_ setting: LauncherList.Setting, data: PlayOptionsData) -> Bool {
        guard let needs = setting.needs, let parent = data.list?.settings.first(where: { $0.env == needs.env }) else { return true }
        return value(of: parent, data: data) == needs.value
    }

    /// A value as the person reads it: a choice's label, a range's percentage (and size in pixels for the render scale), On or Off.
    private func valueLabel(_ setting: LauncherList.Setting, value: String, data: PlayOptionsData) -> String {
        switch setting.kind {
        case "choice":
            return setting.options.first { $0.count > 1 && $0[0] == value }.map { data.text($0[1]) } ?? value
        case "range":
            guard let number = Double(value), number.isFinite, abs(number) < 1e6 else { return value.isEmpty ? "–" : value }
            let percent = number.formatted(.percent.precision(.fractionLength(0)))
            guard let base = setting.base else { return percent }
            let opmode = data.list?.settings.first { $0.env == "DM_OPMODE" }.map { self.value(of: $0, data: data) } ?? "1"
            let size = opmode == "0" ? base.handheld : base.docked
            guard size.count == 2 else { return percent }
            return "\(Int((Double(size[0]) * number).rounded())) × \(Int((Double(size[1]) * number).rounded())) (\(percent))"
        case "toggle":
            return value == setting.onValue ? String(localized: "On") : value == setting.offValue ? String(localized: "Off") : value
        default:
            return value
        }
    }

    private func hasSavedChoices(_ list: LauncherList, data: PlayOptionsData) -> Bool {
        list.settings.contains { data.fixed[$0.env] == nil && (data.saved[$0.env] != nil || data.stale.contains($0.env)) }
    }

    // MARK: Writing the choices

    private func change(_ setting: LauncherList.Setting, to value: String, data: PlayOptionsData) {
        guard !isRunning, data.fixed[setting.env] == nil, let domain = data.domain, values[setting.env] != value else { return }
        values[setting.env] = value
        let kept: String? = setting.isDefault(value) ? nil : value
        self.data?.saved[setting.env] = kept
        self.data?.stale.remove(setting.env)
        persist([(setting.key, kept)], domain: domain)
    }

    private func reset(_ list: LauncherList, data: PlayOptionsData) {
        guard !isRunning, let domain = data.domain else { return }
        let changeable = list.settings.filter { data.fixed[$0.env] == nil }
        for setting in changeable {
            values[setting.env] = setting.defaultValue
            self.data?.saved[setting.env] = nil
            self.data?.stale.remove(setting.env)
        }
        persist(changeable.map { ($0.key, nil) }, domain: domain)
    }

    /// Writes into the game app's preferences off the main thread, after the write before it. A read-only library writes nothing.
    private func persist(_ changes: [(key: String, value: String?)], domain: String) {
        guard !Library.isReadOnly, !changes.isEmpty else { return }
        let previous = writes
        writes = Task.detached(priority: .userInitiated) {
            await previous?.value
            let app = domain as CFString
            for change in changes {
                CFPreferencesSetAppValue(change.key as CFString, change.value.map { $0 as CFString }, app)
            }
            CFPreferencesAppSynchronize(app)
        }
    }
}

/// A section of the list under its own name (translated by the app's table, so not one of Studio's keys), drawn as a Details group.
private struct OptionsGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.paletteSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

// MARK: - The settings list

/// A built app's settings list (docs/launcher.schema.json). Schema 1 grows by optional fields only: a field this reader does not know is
/// ignored, a section it does not know is drawn under its name, and a row of a kind it does not know is shown as text. A row that cannot
/// be read at all is left out and counted, instead of losing the whole list.
struct LauncherList: Sendable {
    struct Setting: Decodable, Identifiable, Sendable {
        struct Base: Decodable, Sendable {
            var docked: [Int]
            var handheld: [Int]
        }

        var env: String
        var kind: String
        var section: String
        var label: String
        var note: String
        /// The tested default for this app's platform.
        var defaultValue: String
        /// choice: [value, label] pairs.
        var options: [[String]]
        var min: Double?
        var max: Double?
        var step: Double?
        var on: String?
        var off: String?
        var base: Base?
        var level: String?
        /// `<VAR>=<value>`: drawn only while the row that sets VAR has that value.
        var needs: (env: String, value: String)?

        var id: String { env }
        /// The saved choice's key in the app's preferences domain.
        var key: String { "launcher." + env }
        var isBasic: Bool { level == "basic" }
        var onValue: String { on ?? "1" }
        var offValue: String { off ?? "0" }
        var isKnownKind: Bool { ["choice", "range", "toggle"].contains(kind) }
        var isChangeable: Bool {
            switch kind {
            case "choice": !options.isEmpty
            case "range": (min ?? 0) < (max ?? 1) && (step ?? 0.05) > 0
            case "toggle": true
            default: false
            }
        }

        private enum CodingKeys: String, CodingKey {
            case env, kind, section, label, note, defaultValue = "default", options, min, max, step, on, off, base, level, needs
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            env = try c.decode(String.self, forKey: .env)
            kind = try c.decode(String.self, forKey: .kind)
            section = (try? c.decodeIfPresent(String.self, forKey: .section)) ?? "Game"
            label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? env
            note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? ""
            let rawDefault: String
            if let text = try? c.decode(String.self, forKey: .defaultValue) {
                rawDefault = text
            } else if let number = try? c.decode(Double.self, forKey: .defaultValue) {
                rawDefault = String(number)
            } else if let flag = try? c.decode(Bool.self, forKey: .defaultValue) {
                rawDefault = flag ? "1" : "0"
            } else {
                rawDefault = ""
            }
            defaultValue = Self.resolve(rawDefault)
            options = ((try? c.decodeIfPresent([[String]].self, forKey: .options)) ?? []).filter { !$0.isEmpty }
            min = try? c.decodeIfPresent(Double.self, forKey: .min)
            max = try? c.decodeIfPresent(Double.self, forKey: .max)
            step = try? c.decodeIfPresent(Double.self, forKey: .step)
            on = try? c.decodeIfPresent(String.self, forKey: .on)
            off = try? c.decodeIfPresent(String.self, forKey: .off)
            base = try? c.decodeIfPresent(Base.self, forKey: .base)
            level = try? c.decodeIfPresent(String.self, forKey: .level)
            if let text = try? c.decodeIfPresent(String.self, forKey: .needs), let equals = text.firstIndex(of: "=") {
                needs = (String(text[..<equals]), String(text[text.index(after: equals)...]))
            }
        }

        /// A default that depends on the machine, `mem>=<GB>?<a>:<b>` (dm/games/settings.py), as the engine resolves it.
        static func resolve(_ value: String, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> String {
            guard value.hasPrefix("mem>="), let question = value.firstIndex(of: "?"), let colon = value[question...].firstIndex(of: ":"),
                  let gb = UInt64(value[value.index(value.startIndex, offsetBy: 5)..<question]) else { return value }
            return memory >= gb << 30 ? String(value[value.index(after: question)..<colon]) : String(value[value.index(after: colon)...])
        }

        /// A range compares as numbers (1.00 is 1.0).
        func isDefault(_ value: String) -> Bool {
            kind == "range" ? abs((Double(value) ?? .nan) - (Double(defaultValue) ?? .nan)) < 1e-6 : value == defaultValue
        }

        /// A saved value the app still takes (docs/frontends.md, Checked when read).
        func accepts(_ value: String) -> Bool {
            switch kind {
            case "choice": return options.contains { $0[0] == value }
            case "range":
                guard !value.contains(where: { $0 == "x" || $0 == "X" }), let number = Double(value), number.isFinite else { return false }
                return number >= (min ?? -.infinity) && number <= (max ?? .infinity)
            case "toggle": return value == onValue || value == offValue
            default: return true
            }
        }

        /// A range's value as it is kept: on its step, with as many decimals as the step has (two at least, as the app's own window writes).
        func rangeString(_ number: Double) -> String {
            let low = min ?? 0, high = max ?? 1, step = step ?? 0.05
            let snapped = Swift.min(high, Swift.max(low, low + ((number - low) / step).rounded() * step))
            let decimals = Swift.max(2, Int((-log10(step)).rounded(.up)))
            return String(format: "%.\(decimals)f", snapped)
        }
    }

    var schema: Int
    var settings: [Setting]
    /// Rows that could not be read.
    var skipped: Int

    init(data: Data) throws {
        struct Lenient: Decodable {
            var setting: Setting?
            init(from decoder: Decoder) throws { setting = try? Setting(from: decoder) }
        }
        struct File: Decodable {
            var schema: Int?
            var settings: [Lenient]
        }
        let file = try JSONDecoder().decode(File.self, from: data)
        schema = file.schema ?? 1
        settings = file.settings.compactMap(\.setting)
        skipped = file.settings.count - settings.count
    }
}

/// What the Play Options section shows, read off the main thread: the Mac app's list, its translations in Studio's language, the choices
/// kept in its preferences domain, and the values its env.txt files fix.
struct PlayOptionsData: Sendable {
    enum Status: Sendable {
        case noMacApp, noList, unreadable(String), ready
    }

    struct Fixed: Sendable {
        var value: String
        /// The player's env.txt (Application Support), else the one packed in the app.
        var fromPlayer: Bool
    }

    var status: Status
    var app: String?
    var domain: String?
    var list: LauncherList?
    /// The app's Settings.strings in the language Studio shows, English as the key.
    var texts: [String: String] = [:]
    /// Each row's kept choice, when the app still takes it.
    var saved: [String: String] = [:]
    /// Rows whose kept value the app ignores (a value this build does not offer, or not a string).
    var stale: Set<String> = []
    var fixed: [String: Fixed] = [:]
    /// DM_SAVED_CHOICES=0 in an env.txt: the app starts with its tested defaults.
    var savedChoicesOff = false

    /// A text of the list in Studio's language, or as written when the app's table has none.
    func text(_ english: String) -> String { english.isEmpty ? english : texts[english] ?? english }

    var initialValues: [String: String] {
        var values: [String: String] = [:]
        for setting in list?.settings ?? [] { values[setting.env] = saved[setting.env] ?? setting.defaultValue }
        return values
    }

    /// The row, with the value the game gets, for a variable (Online uses it for local wireless).
    func setting(_ env: String) -> (setting: LauncherList.Setting, value: String)? {
        guard let setting = list?.settings.first(where: { $0.env == env }) else { return nil }
        return (setting, fixed[env]?.value ?? saved[env] ?? setting.defaultValue)
    }

    static func load(for game: Game) async -> PlayOptionsData {
        await Task.detached(priority: .userInitiated) { read(game) }.value
    }

    private static func read(_ game: Game) -> PlayOptionsData {
        guard !game.macApps.isEmpty else { return PlayOptionsData(status: .noMacApp) }
        // The app whose Info.plist names this game, the one CloudSaves.domain takes its domain from
        let app = game.macApps.first { path in
            let info = NSDictionary(contentsOf: URL(filePath: path).appending(path: "Contents/Info.plist"))
            return (info?["DMTitleID"] as? String)?.uppercased() == game.titleId?.uppercased()
        } ?? game.macApps[0]
        var result = PlayOptionsData(status: .ready, app: app, domain: CloudSaves.domain(for: game))
        let resources = URL(filePath: app).appending(path: "Contents/Resources")
        guard let data = try? Data(contentsOf: resources.appending(path: "dm/launcher.json")) else {
            result.status = .noList
            return result
        }
        do {
            result.list = try LauncherList(data: data)
        } catch {
            result.status = .unreadable(error.localizedDescription)
            return result
        }
        result.texts = texts(in: resources)
        readEnvFiles(game: game, resources: resources, into: &result)
        if let domain = result.domain, let list = result.list {
            let app = domain as CFString
            CFPreferencesAppSynchronize(app)
            for setting in list.settings {
                guard let raw = CFPreferencesCopyAppValue(setting.key as CFString, app) else { continue }
                if let value = raw as? String, setting.accepts(value) { result.saved[setting.env] = value } else { result.stale.insert(setting.env) }
            }
        }
        return result
    }

    /// The app's own table for Studio's language: `<language>.lproj/Settings.strings` in its Resources.
    private static func texts(in resources: URL) -> [String: String] {
        let fm = FileManager.default
        for language in Bundle.main.preferredLocalizations {
            let code = Locale(identifier: language).language.languageCode?.identifier ?? language
            if code == "en" { return [:] }
            for name in [language, code] {
                let file = resources.appending(path: "\(name).lproj/Settings.strings")
                guard fm.fileExists(atPath: file.path), let data = try? Data(contentsOf: file),
                      let table = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: String] else { continue }
                return table
            }
        }
        return [:]
    }

    /// The env.txt files the app's launcher reads before its saved choices (dm/mac/launcher.c): the player's, then the app's own; in each,
    /// the first line for a variable wins, and a variable one file sets the next does not change. The player's sets only DM_ and MTL_
    /// switches without a path.
    private static func readEnvFiles(game: Game, resources: URL, into result: inout PlayOptionsData) {
        var files: [(path: String, player: Bool)] = []
        if let dir = game.saveDir ?? game.titleId.map({ NSHomeDirectory() + "/Library/Application Support/AetherNX/\($0)" }) {
            files.append(((dir as NSString).appendingPathComponent("env.txt"), true))
        }
        files.append((resources.appending(path: "dm/env.txt").path, false))
        var seen: [String: Fixed] = [:]
        for file in files {
            guard let text = try? String(contentsOfFile: file.path, encoding: .utf8) else { continue }
            for raw in text.split(whereSeparator: \.isNewline) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "="), equals != line.startIndex else { continue }
                let key = line[..<equals].trimmingCharacters(in: .whitespaces)
                let value = String(line[line.index(after: equals)...])
                if file.player, !(key.hasPrefix("DM_") || key.hasPrefix("MTL_")) || value.contains("/") { continue }
                if seen[key] == nil { seen[key] = Fixed(value: value, fromPlayer: file.player) }
            }
        }
        result.savedChoicesOff = seen["DM_SAVED_CHOICES"]?.value == "0"
        for setting in result.list?.settings ?? [] {
            if let fixed = seen[setting.env] { result.fixed[setting.env] = fixed }
        }
    }
}
