import Foundation
import SwiftUI

extension ReleaseVersion {
    /// The version this build was made as, from the bundle's short version (Info.plist's CFBundleShortVersionString).
    static var current: ReleaseVersion? { ReleaseVersion(UpdateCenter.currentVersion) }
}

/// A setting that an update touched, which What's New shows with its real control (`WhatsNewControl`). The raw value is the id the
/// catalogue and the settings ledger (`studio/settings_ledger.tsv`) use, so it never changes once shipped.
enum ReviewSetting: String, CaseIterable, Sendable {
    case engineAutoUpdate, asksBeforeBuild, keepsAwake, spotlightGames, cloudSavesFolder, companionLink
    /// SLOT (2.2.0): the one ambient light and motion switch of Settings › Appearance, which replaces Banner light and Gold dust.
    /// The motion work connects its control to `WhatsNewControl.view(for:)`; until then the row is not drawn.
    case ambientLight
    /// Where an install puts a game: inside AetherNX Companion or as an app of its own (2.5.0).
    case installPlace
}

/// The text a What's New page shows about one setting: what changed, and what it was before where that matters.
struct SettingReview {
    let setting: ReviewSetting
    let title: LocalizedStringKey
    let changed: LocalizedStringKey
    let before: LocalizedStringKey?

    init(_ setting: ReviewSetting, title: LocalizedStringKey, changed: LocalizedStringKey, before: LocalizedStringKey? = nil) {
        self.setting = setting
        self.title = title
        self.changed = changed
        self.before = before
    }
}

/// The release notes of a version as the app has them: its section of CHANGELOG.md, which build.sh copies into the app's resources.
enum ReleaseNotesText {
    /// The lines under `## <version>` up to the next `## ` heading, trimmed; nil when the changelog has no such section or it is empty.
    static func section(of version: ReleaseVersion, in changelog: String) -> String? {
        var collecting = false
        var lines: [Substring] = []
        for line in changelog.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("## ") {
                if collecting { break }
                collecting = ReleaseVersion(String(line.dropFirst(3))) == version
                continue
            }
            if collecting { lines.append(line) }
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The bundled CHANGELOG.md, read once a page asks for it; nil when the app has none (a build without it).
    static func bundled(in bundle: Bundle = .main) -> String? {
        bundle.url(forResource: "CHANGELOG", withExtension: "md").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}
