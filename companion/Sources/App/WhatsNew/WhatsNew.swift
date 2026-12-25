import SwiftUI

// What's New in AetherNX Companion: the catalogue of each release (its highlights and the settings it touched), the launch that shows what an
// update brings, and the sheet. The rule is in AGENTS.md: every release has an entry, an update never shows the first-run introduction, and a
// setting that an update touched is reviewed here with the same control Settings uses (LookControls.swift).

extension ReleaseVersion {
    /// The version this build was made as, from the bundle's short version.
    static var current: ReleaseVersion? {
        ReleaseVersion(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
    }
}

/// A setting of the Companion that a release touched. The raw value is the id the settings ledger (studio/settings_ledger.tsv, app companion)
/// uses, so it never changes once shipped.
enum CompanionReviewSetting: String, CaseIterable, Sendable {
    case theme, followMac, motion
}

struct CompanionHighlight {
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey
}

struct CompanionSettingReview {
    let setting: CompanionReviewSetting
    let title: LocalizedStringKey
    let changed: LocalizedStringKey
    var before: LocalizedStringKey?

    init(_ setting: CompanionReviewSetting, title: LocalizedStringKey, changed: LocalizedStringKey, before: LocalizedStringKey? = nil) {
        self.setting = setting
        self.title = title
        self.changed = changed
        self.before = before
    }
}

struct CompanionWhatsNewRelease {
    let version: ReleaseVersion
    let highlights: [CompanionHighlight]
    let settings: [CompanionSettingReview]

    init(version: String, highlights: [CompanionHighlight], settings: [CompanionSettingReview]) {
        self.version = ReleaseVersion(version)!
        self.highlights = highlights
        self.settings = settings
    }
}

/// Every release of the Companion. A release without a setting it touched has an empty `settings`; it still has its entry.
enum CompanionWhatsNewCatalog {
    static let releases: [CompanionWhatsNewRelease] = [
        CompanionWhatsNewRelease(version: "2.6.0", highlights: [
            CompanionHighlight(symbol: "chevron.backward.circle", title: "Back to your library",
                               text: "A game's settings now have a button back to here, and your choices stay. Install the game again from the Mac to have it."),
            CompanionHighlight(symbol: "slider.horizontal.3", title: "A game's options, in order",
                               text: "They wear this app's theme, in groups, and an info button says what each one does."),
            CompanionHighlight(symbol: "paintpalette", title: "The theme you tap is the one you see",
                               text: "Choosing a theme while this followed the Mac changed nothing on screen. It now shows at once."),
        ], settings: [
            CompanionSettingReview(.followMac, title: "Follow the Mac's Theme",
                                   changed: "Choosing a theme here now turns this off. Turn it on again to follow the Mac."),
        ]),
        CompanionWhatsNewRelease(version: "2.5.0", highlights: [
            CompanionHighlight(symbol: "play.circle", title: "Your games play here",
                               text: "A game the Mac installs goes inside this app, and Play starts it here. To play another, close the game and open AetherNX again."),
            CompanionHighlight(symbol: "paintpalette", title: "Four themes, four pages",
                               text: "Banners to swipe, a game that fills the screen, a showroom, a magazine: each with its own light, as on the Mac."),
            CompanionHighlight(symbol: "gearshape", title: "Settings, page by page",
                               text: "Appearance, library, Mac, help and support each have a button and a page of their own."),
        ], settings: [
            CompanionSettingReview(.theme, title: "Theme",
                                   changed: "Each theme is now a page of its own kind. Try them here: the choice is on screen at once."),
            CompanionSettingReview(.motion, title: "Motion",
                                   changed: "Full now plays the theme's light too. It rests by itself while you play, when nobody touches the screen and in Low Power Mode."),
        ]),
        CompanionWhatsNewRelease(version: "2.4.1", highlights: [
            CompanionHighlight(symbol: "gyroscope", title: "Aim by turning the device",
                               text: "In TV mode, turning your iPhone or iPad left and right now turns the aim, as when you frame a photo. Install the game again from the Mac."),
        ], settings: []),
        CompanionWhatsNewRelease(version: "2.4.0", highlights: [
            CompanionHighlight(symbol: "rectangle.portrait.and.arrow.right", title: "Quit Game, in the game's menu",
                               text: "A game installed again from the Mac has Quit Game in its menu: it writes its save, then closes."),
            CompanionHighlight(symbol: "square.stack.3d.down.right", title: "Games stay open in the background",
                               text: "iOS no longer closes a game for a file it kept locked while you used another app. Install the game again from the Mac."),
        ], settings: []),
        CompanionWhatsNewRelease(version: "2.3.0", highlights: [
            CompanionHighlight(symbol: "puzzlepiece.extension", title: "Code mods, from the Mac",
                               text: "A mod's code patches go into the game when AetherNX on the Mac installs it. Turn them on or off here, then install the game again."),
            CompanionHighlight(symbol: "accessibility", title: "Clearer with VoiceOver",
                               text: "Each game's mods and cheats are read once in the library, not twice."),
        ], settings: []),
        CompanionWhatsNewRelease(version: "2.2.0", highlights: [
            CompanionHighlight(symbol: "sparkles", title: "A first run in a few pages",
                               text: "Choose the folder, pair with the Mac by its QR code and pick a theme. Every page after the first can be skipped."),
            CompanionHighlight(symbol: "arrow.clockwise", title: "What's New after each update",
                               text: "Shown once after an update, with the settings it touched, so you can review them where you read about them."),
            CompanionHighlight(symbol: "book", title: "The introduction again",
                               text: "Settings › Help › Introduction shows the pages again. It changes neither the library nor the pairing."),
        ], settings: []),
        CompanionWhatsNewRelease(version: "2.1.0", highlights: [
            CompanionHighlight(symbol: "paintbrush", title: "Four themes, as in AetherNX",
                               text: "Apple Premium, Next-Gen Console, Luxury Gaming and Neo Japanese, each with its motion."),
            CompanionHighlight(symbol: "qrcode.viewfinder", title: "Pairs with a QR code",
                               text: "Scan the code the Mac shows, instead of typing it."),
            CompanionHighlight(symbol: "macbook.and.iphone", title: "Follows the Mac's theme",
                               text: "Once paired, it can take the theme the Mac shows, and takes it again at each connection."),
            CompanionHighlight(symbol: "rectangle.badge.checkmark", title: "A build's progress",
                               text: "Shown on the Lock Screen and in the Dynamic Island, where the device has them."),
        ], settings: [
            CompanionSettingReview(.theme, title: "Theme",
                                   changed: "The Companion's theme, chosen here. It is used when the phone does not follow the Mac."),
            CompanionSettingReview(.followMac, title: "Follow the Mac's Theme",
                                   changed: "Off until you turn it on. When on, the phone takes the theme the Mac shows."),
            CompanionSettingReview(.motion, title: "Motion",
                                   changed: "Full plays the theme's motion, Reduced only fades, Off plays none of the app's own animations."),
        ]),
    ]

    /// The releases of the given versions, newest first.
    static func releases(for versions: [ReleaseVersion]) -> [CompanionWhatsNewRelease] {
        let wanted = Set(versions)
        return releases.filter { wanted.contains($0.version) }.sorted { $0.version > $1.version }
    }

    static var versions: [ReleaseVersion] { releases.map(\.version) }
}

/// What the launch shows: the policy's plan, read from the Companion's own record of the version it last showed (never the Studio's).
/// The record is written when the sheet closes, so a sheet cut short by quitting comes back at the next launch.
@MainActor
@Observable
final class WhatsNewStore {
    static let seenKey = "companionWhatsNewSeen"

    /// The releases to show now, newest first, or nil.
    private(set) var due: [ReleaseVersion]?
    @ObservationIgnored private var recordOnClose: ReleaseVersion?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// This device has been through the first run: a version was recorded as seen.
    var isKnown: Bool { defaults.string(forKey: Self.seenKey) != nil }

    /// The first run is over (a library is chosen): this version is now the one seen, so the next launch shows nothing.
    func recordFirstRun() {
        guard let current = ReleaseVersion.current else { return }
        defaults.set(current.description, forKey: Self.seenKey)
    }

    /// Called at each launch once a library exists. An update shows its releases; a first run or the same version shows nothing.
    func consider(setupCompleted: Bool) {
        guard due == nil, let current = ReleaseVersion.current else { return }
        let lastSeen = defaults.string(forKey: Self.seenKey).flatMap(ReleaseVersion.init)
        let plan = WhatsNewPolicy.plan(current: current, lastSeen: lastSeen, setupCompleted: setupCompleted,
                                       catalogue: CompanionWhatsNewCatalog.versions)
        if plan.show.isEmpty {
            if let record = plan.record { defaults.set(record.description, forKey: Self.seenKey) }
        } else {
            due = plan.show
            recordOnClose = plan.record
        }
    }

    /// The sheet closed: the record of this version is kept.
    func closed() {
        if let record = recordOnClose { defaults.set(record.description, forKey: Self.seenKey) }
        recordOnClose = nil
        due = nil
    }
}

/// What's New: an opening with the mark and the version, each release's highlights, and the settings it touched with their real controls.
/// Presented once after an update (RootView) and reopened from Settings › What's New.
struct WhatsNewSheet: View {
    let releases: [CompanionWhatsNewRelease]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Environment(MacLink.self) private var link
    @State private var shown = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    opening
                    ForEach(releases, id: \.version) { release in
                        ReleaseSection(release: release, isNamed: releases.count > 1)
                    }
                    notes
                        .arrives(6)
                    Button("Done") { dismiss() }
                        .buttonStyle(ThemedButtonStyle(role: .primary))
                        .padding(.top, 4)
                        .arrives(7)
                }
                .environment(\.pageArrived, shown)
                .padding(24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(palette.window)
            .navigationTitle("What's New")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onAppear { withAnimation(motion.animation(.page)) { shown = true } }
    }

    private var opening: some View {
        VStack(spacing: 12) {
            AppMark()
                .frame(width: AppMark.drawn, height: AppMark.drawn)
                .scaleEffect(88 / AppMark.drawn)   // drawn at its own side, or its symbols would be too large for it
                .frame(width: 88, height: 88)
                .scaleEffect(shown ? 1 : 0.85)
            Text("AetherNX Companion")
                .font(palette.titleFont)
                .foregroundStyle(palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: versionLine)
                .font(.callout.weight(.medium))
                .foregroundStyle(palette.secondary)
        }
        .frame(maxWidth: .infinity)
        .opacity(shown ? 1 : 0)
    }

    private var versionLine: String {
        guard let newest = releases.first?.version else { return "" }
        return String(localized: "Version \(newest.description)")
    }

    /// The release notes: the GitHub page of the newest release, where its full text is.
    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let newest = releases.first?.version {
                Link(destination: URL(string: "https://github.com/iCosiSenpai/AetherNX/releases/tag/v\(newest.description)")!) {
                    Label("All release notes", systemImage: "arrow.up.right.square")
                        .font(.body.weight(.medium))
                        .frame(minHeight: 44)
                }
            }
        }
    }
}

/// One release: its highlights, then the settings it touched, each with its control.
private struct ReleaseSection: View {
    let release: CompanionWhatsNewRelease
    /// Several releases are shown (an update that skipped some): each says which it is.
    let isNamed: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if isNamed {
                Text("Version \(release.version.description)")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            ThemedHeading("Highlights")
                .arrives(1)
            VStack(spacing: 12) {
                ForEach(Array(release.highlights.enumerated()), id: \.offset) { index, highlight in
                    HighlightCard(highlight: highlight)
                        .arrives(index + 2)
                }
            }
            if !release.settings.isEmpty {
                ThemedHeading("Settings this update touched")
                ForEach(Array(release.settings.enumerated()), id: \.offset) { _, review in
                    SettingReviewCard(review: review)
                }
            }
        }
    }
}

private struct HighlightCard: View {
    let highlight: CompanionHighlight
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: highlight.symbol)
                .font(.title3)
                .foregroundStyle(palette.accent)
                .frame(minWidth: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(highlight.title)
                    .font(.headline)
                    .foregroundStyle(palette.ink)
                Text(highlight.text)
                    .font(.callout)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedSurface()
        .accessibilityElement(children: .combine)
    }
}

/// A setting an update touched: what changed, and its real control. The control is the Settings' own (LookControls.swift), so changing it here
/// changes the same value.
private struct SettingReviewCard: View {
    let review: CompanionSettingReview
    @Environment(\.palette) private var palette
    @Environment(LookStore.self) private var look
    @Environment(MacLink.self) private var link

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(review.title)
                    .font(.headline)
                    .foregroundStyle(palette.ink)
                Text(review.changed)
                    .font(.callout)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let before = review.before {
                    Text(before)
                        .font(.footnote)
                        .foregroundStyle(palette.secondary)
                }
            }
            control
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedSurface()
    }

    @ViewBuilder
    private var control: some View {
        switch review.setting {
        case .theme:
            VStack(spacing: 10) { LookChoices() }
        case .followMac:
            if link.pairings.isEmpty {
                Text("Pair with the Mac to follow its theme.")
                    .font(.callout)
                    .foregroundStyle(palette.secondary)
            } else {
                FollowMacToggle()
                Text(FollowMacToggle.footer(look))
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
            }
        case .motion:
            MotionPicker()
        }
    }
}
