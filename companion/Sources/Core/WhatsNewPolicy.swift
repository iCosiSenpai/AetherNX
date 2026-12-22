import Foundation

// What's New, shared by AetherNX Studio and AetherNX Companion (both compile this file): which releases a launch shows, and the
// version of a release. Pure: the defaults, the window and the gates are the app's own (docs/release-tools.md, What's New).

/// A release's version as its numbers: "2.10.0" is newer than "2.9.0". Missing trailing numbers count as zero, so "2.2" is "2.2.0".
struct ReleaseVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    let parts: [Int]

    init?(_ text: String) {
        let numbers = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !numbers.isEmpty, numbers.allSatisfy({ $0 != nil }) else { return nil }
        var padded = numbers.compactMap { $0 }
        while padded.count < 3 { padded.append(0) }   // "2.2" is "2.2.0": the same release, so equal
        parts = padded
    }

    static func < (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        for index in 0..<max(lhs.parts.count, rhs.parts.count) {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0
            let right = index < rhs.parts.count ? rhs.parts[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    var description: String { parts.map(String.init).joined(separator: ".") }
}

/// What a launch does about What's New. Pure: the window, the gates and the defaults are the caller's.
struct WhatsNewPlan: Equatable, Sendable {
    /// The releases to show, newest first. Empty: nothing shows.
    let show: [ReleaseVersion]
    /// The version to record as seen (`Pref.whatsNewSeen`) once the plan is done, or nil to leave the record as it is.
    let record: ReleaseVersion?
}

enum WhatsNewPolicy {
    /// The last version seen when an install has completed its setup and has no record of one: it came from 2.1.0 or earlier, the
    /// version before What's New existed. Its update to a later version shows everything after this one.
    static let unrecordedBaseline = ReleaseVersion("2.1.0")!

    /// First run (no completed setup): nothing shows, and the version is recorded as seen. An update: every release the catalogue
    /// describes after the last one seen, up to this one, newest first (so an install that skipped versions sees each of them). The
    /// same version or a downgrade: nothing, and the record stays where it is.
    static func plan(current: ReleaseVersion, lastSeen: ReleaseVersion?, setupCompleted: Bool, catalogue: [ReleaseVersion]) -> WhatsNewPlan {
        guard setupCompleted else { return WhatsNewPlan(show: [], record: current) }
        let from = lastSeen ?? unrecordedBaseline
        guard current > from else { return WhatsNewPlan(show: [], record: lastSeen == nil ? current : nil) }
        let shown = catalogue.filter { $0 > from && $0 <= current }.sorted(by: >)
        return WhatsNewPlan(show: shown, record: current)
    }

    /// Help › What's New and Settings › Updates: the release of this build, or the newest one before it when it has no entry.
    static func reopen(current: ReleaseVersion, catalogue: [ReleaseVersion]) -> [ReleaseVersion] {
        guard let newest = catalogue.filter({ $0 <= current }).max() else { return [] }
        return [newest]
    }
}
