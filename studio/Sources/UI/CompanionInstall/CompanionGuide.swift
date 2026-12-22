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
        case .connect: ["device"]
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
        let finished = CompanionStep.allCases.filter { $0 != .done }
        let isDone = Dictionary(uniqueKeysWithValues: finished.map { ($0, done($0, checks: checks, pairedPhone: pairedPhone, trustConfirmed: trustConfirmed)) })
        let shown = finished.filter { isDone[$0] != true }
        let skipped = finished.filter { isDone[$0] == true }
        let current = shown.first ?? .done
        let blockers = current == .done ? [] : checks.filter { !$0.ok && current.checkKeys.contains($0.key) }
        return CompanionGuidePlan(steps: shown + [.done], skipped: skipped, current: current, blockers: blockers)
    }

    /// Studio's one gentle notice: from two days before the end (scripts/companion_install.py EXPIRY_WARNING).
    static func shouldWarn(_ report: CompanionStatusReport?) -> Bool { report?.companion?.warn == true }
}

/// How an install ended without a Companion on the device: the failure kinds of scripts/device_install.py FAILURES, and the App Group one of
/// scripts/companion_install.py. Each has a reason and the action that fixes it, both in Localizable.strings under `companion.failure.<kind>`.
enum CompanionFailure: String, CaseIterable, Sendable {
    case appGroup = "app_group"
    case bundle
    case appIds = "app_ids"
    case freeLimit = "free_limit"
    case account
    case agreement
    case destination
    case space
    case apiKey = "api_key"
    case memory
    case icloud
    case other

    init(kind: String) { self = CompanionFailure(rawValue: kind) ?? .other }

    /// The key of its explanation: `companion.failure.<kind>.why` and `.fix`.
    var whyKey: String { "companion.failure.\(rawValue).why" }
    var fixKey: String { "companion.failure.\(rawValue).fix" }
}
