import Foundation
import SwiftUI

/// What `./aethernx scan --json` prints (version 1). An entry this app cannot read (a kind a newer engine added, a field of the wrong type) becomes
/// an error of its folder; the rest of the library still shows. A newer version of the whole result is read as far as it is version 1.
struct ScanResult: Decodable {
    var version: Int?
    var games: [Game]
    var errors: [ScanError]

    private enum CodingKeys: String, CodingKey { case version, games, errors }

    /// Decodes anything, so one bad entry does not stop the array.
    private struct Entry: Decodable {
        let game: Result<Game, Error>
        let folder: String?
        init(from decoder: Decoder) throws {
            game = Result { try Game(from: decoder) }
            folder = try? decoder.container(keyedBy: AnyKey.self).decode(String.self, forKey: AnyKey("folder"))
        }
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version)
        errors = try c.decodeIfPresent([ScanError].self, forKey: .errors) ?? []
        games = []
        for entry in try c.decodeIfPresent([Entry].self, forKey: .games) ?? [] {
            switch entry.game {
            case .success(let game): games.append(game)
            case .failure(let error):
                errors.append(ScanError(folder: entry.folder ?? "?", message: String(localized: "This version of AetherNX cannot read this entry of the scan: \(error.localizedDescription)")))
            }
        }
    }
}

/// A folder the scan could not read as a game: its message in the app's language when the scan gave its code (`message_i18n`), else the scan's English.
struct ScanError: Decodable, Hashable {
    var folder: String
    var message: String
}

extension ScanError {
    private enum CodingKeys: String, CodingKey { case folder, message, messageI18N }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folder = try c.decode(String.self, forKey: .folder)
        message = try c.toolText(.message, message: .messageI18N)
    }
}

struct PackageFile: Decodable, Hashable, Identifiable {
    var name: String
    var path: String
    var size: Int64
    var id: String { path }
}

struct UpdatePackage: Decodable, Hashable, Identifiable {
    var name: String
    var path: String
    var size: Int64
    var version: Int
    var id: String { "\(path)#\(version)" }
}

struct DLCPackage: Decodable, Hashable, Identifiable {
    var name: String
    var path: String
    var size: Int64
    var titleId: String
    var index: Int
    var id: String { path + "#" + titleId }
}

/// The last install on a device from this Mac (`<build folder>/xcode/install.json` or `xcode-module/install.json`, written by `./aethernx install`).
struct DeviceInstall: Decodable, Hashable {
    var team: String?
    var bundleId: String?
    var device: String?
    var deviceName: String?
    /// ISO 8601, UTC.
    var installed: String?
    /// The game went inside AetherNX Companion, which runs it: no app of its own on that device.
    var inCompanion: Bool?

    var date: Date? { installed.flatMap { ISO8601DateFormatter().date(from: $0) } }
}

/// What each engine can make of a game (`scan --json`, `capabilities`, docs/engines.md): the generation, and per engine whether it makes a
/// Mac app or an iPhone/iPad app, why not, and the apps of its own already built. Declared support, not tested gameplay.
struct GameCapabilities: Decodable, Hashable {
    struct Support: Decodable, Hashable {
        var mac: Bool
        var ios: Bool
        /// Why not, in the app's language when the scan gave its code (`reason_i18n`).
        var reason: String?
        var apps: [String]?

        private enum CodingKeys: String, CodingKey { case mac, ios, reason, reasonI18N, apps }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            mac = try c.decode(Bool.self, forKey: .mac)
            ios = try c.decode(Bool.self, forKey: .ios)
            reason = try c.toolTextIfPresent(.reason, message: .reasonI18N)
            apps = try c.decodeIfPresent([String].self, forKey: .apps)
        }
    }

    /// The engine with the best recorded verification of the folder's newest version on one platform (`capabilities.recommended`,
    /// docs/engines.md, Recommending an engine): HorizonNative on a tie, and HorizonNative from its profile, untested, when no engine
    /// AetherNX drives has a record of it. Every field but the engine may be missing (a scan older than it); a field this app cannot read is nil.
    struct Recommendation: Decodable, Hashable {
        /// One engine's best record of that version and platform, ranked best first.
        struct Candidate: Decodable, Hashable {
            var engine: String
            var name: String?
            /// It can make this game here (its outputs, inputs, allowlist, the macOS it needs); else `reason` says why not, in the app's language when
            /// the command gave its code (`reason_i18n`).
            var offered: Bool
            var reason: String?
            var installed: Bool
            /// "main build", "version" or "title": how its record matched this folder.
            var match: String?
            var version: String?
            var level: String?
            var fps: String?
            var date: String?
            var by: String?
            var inheritedFrom: String?

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                engine = try c.decode(String.self, forKey: .engine)
                name = c.lossyString(.name)
                offered = (try? c.decodeIfPresent(Bool.self, forKey: .offered)) ?? false
                reason = c.lossyString(.reason).map { ToolText.render($0, (try? c.decodeIfPresent(ToolMessage.self, forKey: .reasonI18N)) ?? nil) }
                installed = (try? c.decodeIfPresent(Bool.self, forKey: .installed)) ?? false
                match = c.lossyString(.match)
                version = c.lossyString(.version)
                level = c.lossyString(.level)
                fps = c.lossyString(.fps)
                date = c.lossyString(.date)
                by = c.lossyString(.by)
                inheritedFrom = c.lossyString(.inheritedFrom)
            }

            private enum CodingKeys: String, CodingKey { case engine, name, offered, reason, reasonI18N, installed, match, version, level, fps, date, by, inheritedFrom }
        }

        var engine: String
        var name: String?
        var installed: Bool
        /// The command's own sentence, with the record's words in it: in the app's language when the command gave its code (`why_i18n`), else English.
        var why: String?
        /// The winning record's evidence level and date; nil when no engine has a record of this version (HorizonNative, untested).
        var level: String?
        var date: String?
        var source: String?
        /// The `aethernx` arguments that install it; nil when it is installed or built in.
        var install: [String]?
        /// "nxnative" when HorizonNative is recommended on a record of nxnative's that its profile covers: verified by nxnative, not here.
        var inheritedFrom: String?
        var version: String?
        var fps: String?
        var by: String?
        var match: String?
        var candidates: [Candidate]

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            engine = try c.decode(String.self, forKey: .engine)
            name = c.lossyString(.name)
            installed = (try? c.decodeIfPresent(Bool.self, forKey: .installed)) ?? false
            why = c.lossyString(.why).map { ToolText.render($0, (try? c.decodeIfPresent(ToolMessage.self, forKey: .whyI18N)) ?? nil) }
            level = c.lossyString(.level)
            date = c.lossyString(.date)
            source = c.lossyString(.source)
            install = try? c.decodeIfPresent([String].self, forKey: .install)
            inheritedFrom = c.lossyString(.inheritedFrom)
            version = c.lossyString(.version)
            fps = c.lossyString(.fps)
            by = c.lossyString(.by)
            match = c.lossyString(.match)
            // One candidate this app cannot read leaves out that one only
            candidates = ((try? c.decodeIfPresent([LossyCandidate].self, forKey: .candidates)) ?? nil)?.compactMap(\.candidate) ?? []
        }

        private struct LossyCandidate: Decodable {
            let candidate: Candidate?
            init(from decoder: Decoder) throws { candidate = try? Candidate(from: decoder) }
        }

        private enum CodingKeys: String, CodingKey { case engine, name, installed, why, whyI18N, level, date, source, install, inheritedFrom, version, fps, by, match, candidates }

        /// The other engines' best records, one per engine, the recommended engine left out.
        var others: [Candidate] { candidates.filter { $0.engine != engine } }
        /// Verified by nxnative, with the profile HorizonNative shares with it: the record is nxnative's, never AetherNX's own.
        var isInherited: Bool { !(inheritedFrom ?? "").isEmpty }
    }

    struct Recommended: Decodable, Hashable {
        var mac: Recommendation?
        var ios: Recommendation?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            mac = try? c.decodeIfPresent(Recommendation.self, forKey: .mac)
            ios = try? c.decodeIfPresent(Recommendation.self, forKey: .ios)
        }

        init(mac: Recommendation?, ios: Recommendation?) {
            self.mac = mac
            self.ios = ios
        }

        private enum CodingKeys: String, CodingKey { case mac, ios }
    }

    var generation: Int?
    var generationSource: String?
    var engines: [String: Support]
    /// Nil from a scan older than the recommendation: the engines are then chosen as before it (EngineResolver).
    var recommended: Recommended?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        generation = try? c.decodeIfPresent(Int.self, forKey: .generation)
        generationSource = try? c.decodeIfPresent(String.self, forKey: .generationSource)
        engines = try c.decodeIfPresent([String: Support].self, forKey: .engines) ?? [:]
        // A recommendation this app cannot read is left out, never the engines' support with it
        recommended = try? c.decodeIfPresent(Recommended.self, forKey: .recommended)
    }

    private enum CodingKeys: String, CodingKey { case generation, generationSource, engines, recommended }

    /// The recommendation for a destination: the Mac's, or the iPhone and iPad's (one IPA for both).
    func recommendation(for destination: Destination) -> Recommendation? {
        destination == .mac ? recommended?.mac : recommended?.ios
    }
}

extension KeyedDecodingContainer {
    /// A string field read whatever JSON gives (a number such as a frame rate written as one, kept as JSON writes it), nil when it is
    /// missing, null or empty.
    func lossyString(_ key: Key) -> String? {
        if let text = try? decodeIfPresent(String.self, forKey: key) { return text.isEmpty ? nil : text }
        if let number = try? decodeIfPresent(Int.self, forKey: key) { return String(number) }
        if let number = try? decodeIfPresent(Double.self, forKey: key) { return String(number) }
        return nil
    }
}

struct Game: Decodable, Hashable, Identifiable {
    enum Kind: String, Decodable {
        case packages, dump, archives
    }

    var id: String
    var kind: Kind
    var titleId: String?
    var name: String
    var folder: String
    var profile: Bool
    var base: PackageFile?
    var container: PackageFile?
    var buildInputSize: Int64?
    var updates: [UpdatePackage]
    var dlc: [DLCPackage]
    var compressed: [String]
    var archives: [PackageFile]
    var workDir: String?
    /// The disk that holds the build folder is there (a drive or a share holding the builds may be unplugged).
    var workReachable: Bool
    /// Where `aethernx move-build` would put the build: the builds folder of Settings › Library, or back beside the game; nil when it is there already.
    var workMovesTo: String?
    var extractedVersions: [String]
    var displayVersion: String?
    /// The one version Nextendo's integration guide opens this game at, for a game its catalog does not list (the profile's nextendo_version, docs/online.md)
    var nextendoVersion: String?
    var icon: String?
    var macApps: [String]
    var ipas: [String]
    var deviceInstall: DeviceInstall?
    var saveDir: String?
    var logFile: String?
    var decompDir: String?
    var liftedFiles: Int
    var notes: [String]
    var capabilities: GameCapabilities?
    /// What is known of this version (GameCompatibility.swift); nil from an engine folder older than it.
    var compatibility: GameCompatibility?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        titleId = try c.decodeIfPresent(String.self, forKey: .titleId)
        // The title ID names folders and files (the artwork cache, a game's cloud folder, its save folder): an entry whose ID is anything but
        // 16 hex digits, as `aethernx scan` always writes it, is not read, whichever engine's scan it came from
        if let id = titleId, !Self.isTitleID(id) {
            throw DecodingError.dataCorruptedError(forKey: .titleId, in: c, debugDescription: "the title ID is not 16 hex digits")
        }
        name = try c.decode(String.self, forKey: .name)
        folder = try c.decode(String.self, forKey: .folder)
        profile = try c.decodeIfPresent(Bool.self, forKey: .profile) ?? false
        base = try c.decodeIfPresent(PackageFile.self, forKey: .base)
        container = try c.decodeIfPresent(PackageFile.self, forKey: .container)
        buildInputSize = try c.decodeIfPresent(Int64.self, forKey: .buildInputSize)
        updates = try c.decodeIfPresent([UpdatePackage].self, forKey: .updates) ?? []
        dlc = try c.decodeIfPresent([DLCPackage].self, forKey: .dlc) ?? []
        compressed = try c.decodeIfPresent([String].self, forKey: .compressed) ?? []
        archives = try c.decodeIfPresent([PackageFile].self, forKey: .archives) ?? []
        workDir = try c.decodeIfPresent(String.self, forKey: .workDir)
        workReachable = try c.decodeIfPresent(Bool.self, forKey: .workReachable) ?? true
        workMovesTo = try c.decodeIfPresent(String.self, forKey: .workMovesTo)
        extractedVersions = try c.decodeIfPresent([String].self, forKey: .extractedVersions) ?? []
        displayVersion = try c.decodeIfPresent(String.self, forKey: .displayVersion)
        nextendoVersion = try c.decodeIfPresent(String.self, forKey: .nextendoVersion)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        macApps = try c.decodeIfPresent([String].self, forKey: .macApps) ?? []
        ipas = try c.decodeIfPresent([String].self, forKey: .ipas) ?? []
        deviceInstall = try c.decodeIfPresent(DeviceInstall.self, forKey: .deviceInstall)
        saveDir = try c.decodeIfPresent(String.self, forKey: .saveDir)
        logFile = try c.decodeIfPresent(String.self, forKey: .logFile)
        decompDir = try c.decodeIfPresent(String.self, forKey: .decompDir)
        liftedFiles = try c.decodeIfPresent(Int.self, forKey: .liftedFiles) ?? 0
        // The notes in the app's language where the scan gave their codes (`notes_i18n`, as long as `notes`, null for a note without one)
        let coded = ((try? c.decodeIfPresent([ToolMessage?].self, forKey: .notesI18N)) ?? nil) ?? []
        notes = (try c.decodeIfPresent([String].self, forKey: .notes) ?? []).enumerated().map { i, note in ToolText.render(note, i < coded.count ? coded[i] : nil) }
        capabilities = try? c.decodeIfPresent(GameCapabilities.self, forKey: .capabilities)   // an engine folder older than it has none
        compatibility = try? c.decodeIfPresent(GameCompatibility.self, forKey: .compatibility)
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, titleId, name, folder, profile, base, container, buildInputSize, updates, dlc, compressed, archives, workDir, workReachable, workMovesTo, extractedVersions
        case displayVersion, nextendoVersion, icon, macApps, ipas, deviceInstall, saveDir, logFile, decompDir, liftedFiles, notes, notesI18N, capabilities, compatibility
    }

    /// 16 hex digits, the way a scan writes a title ID: nothing that could leave the folder it names a file or a folder in.
    static func isTitleID(_ id: String) -> Bool {
        id.utf8.count == 16 && id.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
    }

    var isBuildable: Bool { kind != .archives }
    var requiresKeys: Bool { kind == .packages }
    var macApp: String? { macApps.first }
    var ipa: String? { ipas.first }
    var latestUpdate: UpdatePackage? { updates.max { $0.version < $1.version } }
    var isExtracted: Bool { !extractedVersions.isEmpty }
    /// The generation the scan reports (from the profile when it has one), else by the title ID: Switch 2 IDs start with 04 (Switch: 01).
    var isSwitch2: Bool {
        if let generation = capabilities?.generation { return generation == 2 }
        return titleId?.hasPrefix("04") == true
    }

    func matchesSearch(_ query: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query) || titleId?.localizedCaseInsensitiveContains(query) == true
    }

    /// About what a first build needs free, as the build script measures it: the game's image (the base game with its
    /// newest update, or a dump's newest version) and 6 GB for the shaders.
    var firstBuildSpace: Int64 {
        let image = buildInputSize ?? (kind == .dump ? (latestUpdate?.size ?? base?.size ?? 0) : (base?.size ?? 0) + (latestUpdate?.size ?? 0))
        return image + 6 * 1_073_741_824
    }

    var totalSize: Int64 {
        let gameFiles = container?.size ?? ((base?.size ?? 0) + updates.reduce(0) { $0 + $1.size } + dlc.reduce(0) { $0 + $1.size })
        return gameFiles + archives.reduce(0) { $0 + $1.size }
    }

    /// One short line for the sidebar.
    var summary: String {
        if kind == .archives { return String(localized: "Archive, not unpacked") }
        var parts: [String] = []
        if let displayVersion { parts.append(displayVersion) } else if let update = latestUpdate { parts.append("v\(update.version)") } else { parts.append(String(localized: "Base game")) }
        if !dlc.isEmpty { parts.append(String(localized: "\(dlc.count) DLC")) }
        return parts.joined(separator: " · ")
    }
}

enum BuildTarget: String, CaseIterable, Identifiable {
    case mac
    case device
    case ios
    case iosSlim = "ios-slim"
    case xcode

    var id: String { rawValue }
    static let menuOrder: [BuildTarget] = [.mac, .device, .ios, .iosSlim, .xcode]

    var title: LocalizedStringKey {
        switch self {
        case .mac: "Mac app"
        case .device: "iPhone or iPad, Installed"
        case .ios: "iPhone & iPad"
        case .iosSlim: "iPhone & iPad, Game Files Separate"
        case .xcode: "Xcode Project"
        }
    }

    /// What the queue says the build makes, in a sentence ("Fire Emblem, for iPhone and iPad").
    var queueTitle: String.LocalizationValue {
        switch self {
        case .mac: "the Mac app"
        case .device: "install on iPhone or iPad"
        case .ios: "for iPhone and iPad"
        case .iosSlim: "for iPhone and iPad, game files separate"
        case .xcode: "an Xcode project"
        }
    }

    var commandTitle: LocalizedStringKey {
        switch self {
        case .mac: "Build Mac App"
        case .device: "Install on iPhone or iPad"
        case .ios: "Build for iPhone & iPad"
        case .iosSlim: "Build for iPhone & iPad (Game Files Separate)"
        case .xcode: "Prepare Xcode Project"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .mac: "A Mac app you open from Finder, next to the game files."
        case .device: "Builds the game, signs it with your Apple team and installs it on the device chosen in Settings › iPhone & iPad."
        case .ios: "An unsigned IPA with the game inside, to install with a sideloading tool."
        case .iosSlim: "A small IPA without the game files: copy them to the app afterwards. For games too big to install."
        case .xcode: "An Xcode project, to sign and install with your developer account."
        }
    }

    var systemImage: String {
        switch self {
        case .mac: "macbook"
        case .device: "arrow.down.app"
        case .ios: "iphone"
        case .iosSlim: "iphone.and.arrow.forward"
        case .xcode: "hammer"
        }
    }

    var shortcut: (key: KeyEquivalent, modifiers: EventModifiers) {
        switch self {
        case .mac: ("b", .command)
        case .device: ("i", [.command, .shift])
        case .ios: ("b", [.command, .shift])
        case .iosSlim: ("b", [.command, .shift, .option])
        case .xcode: ("b", [.command, .option])
        }
    }

    var jobTitle: String {
        switch self {
        case .mac: String(localized: "Building Mac app")
        case .device: String(localized: "Installing on iPhone or iPad")
        case .ios, .iosSlim: String(localized: "Building for iPhone & iPad")
        case .xcode: String(localized: "Preparing Xcode project")
        }
    }
}

/// Languages the packing script accepts for `--language`.
enum GameLanguage {
    static let all: [(code: String, name: String)] = [
        ("en-US", "English (US)"), ("en-GB", "English (UK)"), ("it", "Italiano"), ("fr", "Français"), ("fr-CA", "Français (Canada)"),
        ("de", "Deutsch"), ("es", "Español"), ("es-419", "Español (Latinoamérica)"), ("nl", "Nederlands"), ("pt", "Português"),
        ("pt-BR", "Português (Brasil)"), ("ru", "Русский"), ("ja", "日本語"), ("ko", "한국어"), ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"),
    ]
}

/// Results of `./aethernx doctor --json`.
struct SetupReport: Decodable {
    struct Check: Decodable, Identifiable, Hashable {
        var group: String
        var name: String
        var ok: Bool
        var required: Bool
        var detail: String
        var fix: String
        /// A stable name for the check, what it is for (English) and how a front end installs it: "brew:…", "cask:…", "run:…", "open:…" or empty.
        var key: String?
        var why: String?
        var install: String?
        /// The group as the person reads it; `group` stays the doctor's English, which the app sorts and matches by.
        var groupTitle: String?
        var id: String { group + "/" + name }
    }

    var version: String
    var ok: Bool
    var checks: [Check]
}

extension SetupReport.Check {
    /// The name, the detail and the fix in the app's language where the doctor gave their codes (`name_i18n`, `detail_i18n`, `fix_i18n`,
    /// `group_i18n`); a product's name and a bare command have none, and show as the doctor wrote them.
    private enum CodingKeys: String, CodingKey { case group, name, ok, required, detail, fix, key, why, install, groupI18N, nameI18N, detailI18N, fixI18N }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        group = try c.decode(String.self, forKey: .group)
        groupTitle = try c.toolText(.group, message: .groupI18N)
        name = try c.toolText(.name, message: .nameI18N)
        ok = try c.decode(Bool.self, forKey: .ok)
        required = try c.decode(Bool.self, forKey: .required)
        detail = try c.toolText(.detail, message: .detailI18N)
        fix = try c.toolText(.fix, message: .fixI18N)
        key = try c.decodeIfPresent(String.self, forKey: .key)
        why = try c.decodeIfPresent(String.self, forKey: .why)
        install = try c.decodeIfPresent(String.self, forKey: .install)
    }

    /// The group's title as the person reads it.
    var groupText: String { groupTitle ?? group }
}

/// `./aethernx gather --dry-run --json`: how the parts of each game the person added come together, one folder per game in a library folder.
struct GatherPlan: Decodable, Equatable {
    struct Part: Decodable, Equatable, Identifiable {
        var path: String
        var name: String
        /// base, update or dlc
        var kind: String
        var version: Int
        var size: Int64
        /// move, copy, stays (in the game's folder already), drop (the same file is there: this second copy is removed), there (the same file is there, this one
        /// stays: another disk, or copying) or conflict (another file has its name there)
        var action: String
        var id: String { path }
    }

    struct Entry: Decodable, Equatable, Identifiable {
        var titleId: String
        var name: String
        var folder: String
        var newFolder: Bool
        var parts: [Part]
        var id: String { titleId }
    }

    struct Unknown: Decodable, Equatable, Identifiable {
        var path: String
        /// missing, not-a-package, nup, unreadable, no-title-id, two-games or other-game; `why` is the tool's, in the app's language when it gave
        /// its code (`why_i18n`)
        var reason: String?
        var why: String
        var id: String { path }

        private enum CodingKeys: String, CodingKey { case path, reason, why, whyI18N }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            path = try c.decode(String.self, forKey: .path)
            reason = try c.decodeIfPresent(String.self, forKey: .reason)
            why = try c.toolText(.why, message: .whyI18N)
        }
    }

    var library: String
    var games: [Entry]
    var unknown: [Unknown]

    /// Whether anything would move, be copied or be removed as a second copy: otherwise the folders join the library as they are.
    var hasWork: Bool { games.contains { $0.parts.contains { ["move", "copy", "drop"].contains($0.action) } } }
}

/// A gather waiting for the person's OK (GatherPlanSheet): its plan, and what they chose, which the gather itself is given again.
struct GatherRequest: Identifiable {
    let id = UUID()
    var plan: GatherPlan
    var paths: [String]
    var selectsGames: Bool
}

/// An install of the setup, checked again once it has ended (AppModel.startSetupJob): what it was for, and which of those the check still finds missing.
struct InstallCheck: Equatable {
    enum Outcome: Equatable { case finished, failed, stopped }
    var outcome: Outcome
    /// The checks it installed for, by name, and those of them still not in place after it.
    var names: [String]
    var stillMissing: [String]
}
