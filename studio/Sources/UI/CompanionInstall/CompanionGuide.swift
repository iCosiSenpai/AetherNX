import Foundation

// The guide's logic, with no view in it: what `./aethernx companion status --json` says (scripts/companion_install.py), which steps a person still
// has to do, the one they are on, what is missing on it, and how each way an install can fail is explained. Pure, so studio/tests checks it.

/// One item of `./aethernx companion status --json`: the thing checked, its state (ok, missing, unknown, blocked), and why, with its fix.
struct CompanionCheck: Decodable, Hashable, Sendable {
    var key: String
    var state: String
    var ok: Bool
    var code: String
    var reason: String
    var reasonI18N: ToolMessage?
    var fix: String?
    var fixI18N: ToolMessage?

    var reasonLine: ToolLine { ToolLine(reason, reasonI18N) }
    var fixLine: ToolLine? { fix.map { ToolLine($0, fixI18N) } }
}

/// The whole of `./aethernx companion status --json`, version 1.
struct CompanionStatusReport: Decodable, Sendable {
    struct Device: Decodable, Hashable, Sendable {
        var udid: String
        var name: String
        var os: String
    }

    /// The Companion's record of its last install on this Mac (companion/…/install.json): when its signature ends.
    struct Installed: Decodable, Hashable, Sendable {
        var version: String
        var expires: String?
        var daysLeft: Double?
        var teamKind: String?
        var deviceName: String
        var warn: Bool

        /// The signature has ended: the app no longer opens (`warn` stays true then).
        var hasEnded: Bool { daysLeft.map { $0 <= 0 } ?? false }
    }

    var version: Int
    var ok: Bool
    var items: [CompanionCheck]
    var device: Device?
    var companion: Installed?

    func check(_ key: String) -> CompanionCheck? { items.first { $0.key == key } }
}

/// The steps of the guide, in the order a person does them. A step a person has already done is not shown, except `done`, which always is.
enum CompanionStep: Int, CaseIterable, Identifiable, Sendable {
    case xcode, account, connect, developerMode, install, trust, pair, done

    var id: Int { rawValue }

    /// The status items that say the step is done (none for trust: no command can see it, so the person confirms it).
    var checkKeys: [String] {
        switch self {
        case .xcode: ["xcode", "xcode_selected", "xcode_license", "ios_platform", "xcodegen"]
        case .account: ["account"]
        case .connect: ["device", "os"]   // a device too old for the Companion is told so here, not by Xcode at the install
        case .developerMode: ["developer_mode"]
        case .install: ["companion"]
        case .trust, .pair, .done: []
        }
    }
}

/// What the guide shows now: the steps to show, the one to do, what is missing on it, and which steps were skipped because they are done.
struct CompanionGuidePlan: Equatable, Sendable {
    var steps: [CompanionStep]
    var skipped: [CompanionStep]
    var current: CompanionStep
    /// The status items of the current step that are not ok: what exactly is missing, with its fix.
    var blockers: [CompanionCheck]
    var isFinished: Bool { current == .done }
}

enum CompanionGuide {
    /// Which steps are done. `pairedPhone`: this Mac has a device paired with the live link. `trustConfirmed`: the person said they trusted the
    /// developer on the device (no status item can read it).
    static func done(_ step: CompanionStep, checks: [CompanionCheck], pairedPhone: Bool, trustConfirmed: Bool) -> Bool {
        switch step {
        case .trust: return trustConfirmed
        case .pair: return pairedPhone
        case .done: return false
        default:
            let keys = step.checkKeys
            return !keys.isEmpty && keys.allSatisfy { key in checks.contains { $0.key == key && $0.ok } }
        }
    }

    static func plan(_ report: CompanionStatusReport?, pairedPhone: Bool, trustConfirmed: Bool) -> CompanionGuidePlan {
        let checks = report?.items ?? []
        // A device trusts a paid team's apps by itself; and a phone that paired has opened the app, so its developer is trusted
        let trustConfirmed = trustConfirmed || report?.companion?.teamKind == "paid" || pairedPhone
        let finished = CompanionStep.allCases.filter { $0 != .done }
        let isDone = Dictionary(uniqueKeysWithValues: finished.map { ($0, done($0, checks: checks, pairedPhone: pairedPhone, trustConfirmed: trustConfirmed)) })
        let shown = finished.filter { isDone[$0] != true }
        let skipped = finished.filter { isDone[$0] == true }
        let current = shown.first ?? .done
        // The system's version waits for the device itself: with none connected, only that is missing
        let blockers = current == .done ? [] : checks.filter { !$0.ok && current.checkKeys.contains($0.key) && !($0.key == "os" && $0.state == "blocked") }
        return CompanionGuidePlan(steps: shown + [.done], skipped: skipped, current: current, blockers: blockers)
    }

    /// The steps of one walk: those its first look found to do, in order, and any that came undone since (a device that was unplugged). A step
    /// that is done stays, ticked, so "Step 3 of 6" counts what the person did, and never goes back to "Step 1 of 4".
    static func walk(_ walk: [CompanionStep], plan: CompanionGuidePlan) -> [CompanionStep] {
        Array(Set(walk + plan.steps)).sorted { $0.rawValue < $1.rawValue }
    }

    /// Whether Install can start: everything before it is in place (the Companion itself is what is missing there, so it never blocks its own install).
    static func canInstall(_ plan: CompanionGuidePlan, hasReport: Bool) -> Bool { hasReport && plan.current == .install }

    /// Whether the open guide reads the status again by itself: while the step it is on is one the status sees (never for the trust and the
    /// pairing, which it does not read, nor once the guide is done), and no install runs.
    static func keepsChecking(_ plan: CompanionGuidePlan, installing: Bool) -> Bool { !installing && !plan.current.checkKeys.isEmpty }

    /// Studio's one gentle notice: from two days before the end (scripts/companion_install.py EXPIRY_WARNING).
    static func shouldWarn(_ report: CompanionStatusReport?) -> Bool { report?.companion?.warn == true }
}

/// How an install ended without a Companion on the device: the failure kinds of scripts/device_install.py FAILURES, and the App Group one of
/// scripts/companion_install.py. Each has a reason and the action that fixes it, written out here as Localizable.strings' keys.
enum CompanionFailure: String, CaseIterable, Sendable {
    case appGroup = "app_group"
    case bundle
    case appIds = "app_ids"
    case freeLimit = "free_limit"
    case account
    case agreement
    case platform
    case destination
    case space
    case apiKey = "api_key"
    case memory
    case icloud
    case other

    init(kind: String) { self = CompanionFailure(rawValue: kind) ?? .other }

    /// The explanation of this kind, in the person's language (Localizable.strings: the English text is the key).
    var why: String {
        switch self {
        case .appGroup: String(localized: "This team cannot give the widgets their shared App Group, so the Companion was signed without it.")
        case .bundle: String(localized: "The Companion's identifier belongs to another Apple team, and the retry with your team's own identifier was refused too.")
        case .appIds: String(localized: "Your free Apple Account has used its ten App IDs for this week.")
        case .freeLimit: String(localized: "Your free Apple Account already has three apps on this device, or the limit of devices is reached.")
        case .account: String(localized: "Xcode has no Apple Account for this team, or this Mac's screen is locked, so Xcode cannot read it.")
        case .agreement: String(localized: "Apple asks you to accept a new agreement before the team can sign.")
        case .platform: String(localized: "Xcode does not have the iOS platform yet, so it cannot build for a device.")
        case .destination: String(localized: "Xcode cannot reach the iPhone or iPad.")
        case .space: String(localized: "The disk the build uses is full.")
        case .apiKey: String(localized: "The App Store Connect key was refused.")
        case .memory: String(localized: "The team's profile cannot carry the Increased Memory Limit.")
        case .icloud: String(localized: "The team cannot use the iCloud container.")
        case .other: String(localized: "Xcode stopped with an error this guide does not recognize.")
        }
    }

    /// The explanation of this kind, in the person's language (Localizable.strings: the English text is the key).
    var fix: String {
        switch self {
        case .appGroup: String(localized: "Nothing to do: the widgets show their neutral state until the Companion is signed by a team that has the App Group.")
        case .bundle: String(localized: "Install again. If it keeps failing, use the IPA instead: open “No signing on this Mac? Use the IPA”.")
        case .appIds: String(localized: "Wait until the oldest one expires (seven days after it was made), then install again.")
        case .freeLimit: String(localized: "Remove an app you installed with the free account from the device, then install again.")
        case .account: String(localized: "Unlock this Mac, sign in to Xcode with your Apple Account (Xcode › Settings › Apple Accounts), then install again.")
        case .agreement: String(localized: "Sign in at developer.apple.com/account and accept it, then install again.")
        case .platform: String(localized: "In Xcode › Settings › Components, press Get next to iOS, then install again.")
        case .destination: String(localized: "Unlock it, keep it connected and trusted, with Developer Mode on, then install again.")
        case .space: String(localized: "Free some space on that disk, then install again.")
        case .apiKey: String(localized: "Use a team key with the Admin or App Manager role, or sign in with your Apple Account instead.")
        case .memory: String(localized: "Install again: the guide leaves it out.")
        case .icloud: String(localized: "Install again: the guide leaves it out.")
        case .other: String(localized: "Open the whole output (the log file the message names), or use the IPA instead: open “No signing on this Mac? Use the IPA”.")
        }
    }
}
