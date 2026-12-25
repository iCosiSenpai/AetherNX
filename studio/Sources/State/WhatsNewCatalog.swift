import SwiftUI

/// One highlight of a release: a card on the What's New page. `opens` is the Settings page where the feature is, when there is one.
struct WhatsNewHighlight {
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    var opens: PreferencesPane? = nil
}

/// What a release says for What's New: its highlights, and the settings it touched, each with its own control (WhatsNewControl).
/// One entry per version, written with the release (AGENTS.md, What's New). The ledger test (studio/tests/test_settings_ledger.py)
/// reads this file: keep each entry as the literal forms below, `WhatsNewRelease(version: "x.y.z"` and `SettingReview(.id,`.
struct WhatsNewRelease {
    let version: ReleaseVersion
    let highlights: [WhatsNewHighlight]
    let settings: [SettingReview]

    init(version: String, highlights: [WhatsNewHighlight], settings: [SettingReview]) {
        self.version = ReleaseVersion(version)!
        self.highlights = highlights
        self.settings = settings
    }
}

enum WhatsNewCatalog {
    static let releases: [WhatsNewRelease] = [
        WhatsNewRelease(version: "2.1.0", highlights: [
            WhatsNewHighlight(symbol: "checklist", title: "Prepare asks first",
                              text: "Prepare shows what it will make, with which engine and options, before it starts. Turn off “Ask every time” to skip this.",
                              opens: .building),
            WhatsNewHighlight(symbol: "arrow.triangle.2.circlepath", title: "Engines update themselves",
                              text: "Once a day, while nothing runs, engines from publishers AetherNX trusts update by themselves. Any other update waits for your click.",
                              opens: .engines),
            WhatsNewHighlight(symbol: "icloud", title: "One cloud folder per game",
                              text: "Saves, mods and cheats sit in AetherNX/<game> on iCloud Drive or Google Drive. Older layouts are copied, checked and set aside in Backups.",
                              opens: .saves),
            WhatsNewHighlight(symbol: "qrcode", title: "The Companion pairs with a QR code",
                              text: "AetherNX Companion pairs with this Mac by scanning a code, and has the four themes of Studio.",
                              opens: .companion),
            WhatsNewHighlight(symbol: "chart.bar.xaxis", title: "Play statistics",
                              text: "Each day's play time, the streaks and the last four weeks, for one game or the whole library.")
        ], settings: [
            SettingReview(.engineAutoUpdate, title: "Update engines automatically",
                          changed: "New in 2.1.0. Once a day, while nothing runs, AetherNX installs a verified engine update by itself. Turn it off to approve every update."),
            SettingReview(.asksBeforeBuild, title: "Ask before preparing a game",
                          changed: "New in 2.1.0, and on by default: Prepare shows what it will make, and with which options, before it starts."),
            SettingReview(.keepsAwake, title: "Keep the Mac awake while a job runs",
                          changed: "New in 2.1.0 and on by default: the Mac does not sleep while a build or an install runs. The display can still turn off."),
            SettingReview(.spotlightGames, title: "Show games ready to play in Spotlight",
                          changed: "New in 2.1.0 and on by default: games that are ready to play are found in Spotlight. Turn it off to remove them."),
            SettingReview(.cloudSavesFolder, title: "Sync saves through",
                          changed: "Each game has one folder on the chosen cloud, in AetherNX/<game>. Choose the folder here, or Google Drive.",
                          before: "Before 2.1.0, each saves layout had its own folder. Those saves were copied and checked, then set aside in Backups."),
            SettingReview(.companionLink, title: "Live link with AetherNX Companion",
                          changed: "Pairs by QR code in 2.1.0. Off until you turn it on.")
        ]),
        WhatsNewRelease(version: "2.2.0", highlights: [
            WhatsNewHighlight(symbol: "sparkles", title: "Light on the banner, in every theme",
                              text: "The featured game is lit in its own colors, and the light moves: beams, gold dust, sun through the leaves. It follows the pointer too.",
                              opens: .appearance),
            WhatsNewHighlight(symbol: "iphone.and.arrow.forward", title: "Install the Companion step by step",
                              text: "A guide puts AetherNX Companion on your iPhone or iPad with a free Apple Account: it checks each step and tells you when to renew.",
                              opens: .companion),
            WhatsNewHighlight(symbol: "list.bullet.rectangle", title: "Engines name their games",
                              text: "Each engine says which game it is for, or opens the list of its games. An engine you rolled back stays where you put it.",
                              opens: .engines),
            WhatsNewHighlight(symbol: "checkmark.seal", title: "A compatibility card for each game",
                              text: "Who tried this version of the game, on which device and how far it got. A game nobody tried says so, and you can add your own note."),
            WhatsNewHighlight(symbol: "text.bubble", title: "Failures explained in plain words",
                              text: "When a build or a game stops, AetherNX says what happened, the likely cause and what to do, all on this Mac."),
            WhatsNewHighlight(symbol: "person.crop.circle", title: "A profile button with progress",
                              text: "Your picture in the bar shows the running job's progress and whether a paired device is connected."),
        ], settings: [
            SettingReview(.ambientLight, title: "Ambient light and motion",
                          changed: "The light now works in every theme, and it is on. Choose how strong it is, or turn it off.",
                          before: "Before 2.2.0: two switches, Banner light and Gold dust."),
            SettingReview(.engineAutoUpdate, title: "Engine automatic updates",
                          changed: "A rolled-back engine stays where it is until you update it.")
        ]),
        WhatsNewRelease(version: "2.3.0", highlights: [
            WhatsNewHighlight(symbol: "puzzlepiece.extension", title: "Code mods go into your games",
                              text: "Code patches (.ips, .pchtxt) of the mods that are on become part of the app when you prepare a game. Each mod says whether its patches are in."),
            WhatsNewHighlight(symbol: "timer", title: "How long a build takes",
                              text: "Prepare says about how long it takes, going by the builds this Mac has made. The first estimates come after a few builds.",
                              opens: .building),
            WhatsNewHighlight(symbol: "square.and.arrow.up", title: "Tell others how a game runs",
                              text: "In a game's Details, Compatibility, Share opens a filled-in report on GitHub. You read it and send it yourself."),
            WhatsNewHighlight(symbol: "checkmark.shield", title: "Checked from top to bottom",
                              text: "Saves, builds, engines, menus and translations were audited again, and what was wrong is fixed. The release notes list it all."),
        ], settings: []),
        WhatsNewRelease(version: "2.4.0", highlights: [
            WhatsNewHighlight(symbol: "rectangle.portrait.and.arrow.right", title: "Quit Game on iPhone and iPad",
                              text: "The in-game menu closes a game once it has written its save. To have it, prepare the game and install it again."),
            WhatsNewHighlight(symbol: "gamecontroller", title: "49 more games have a profile",
                              text: "The built-in engine takes nxnative's work up to December 23. Each game's note says who tested it and how far it got."),
            WhatsNewHighlight(symbol: "paintpalette", title: "Better pictures, new shaders",
                              text: "Hair, leaves and changing textures are drawn right in more games. Each game makes its shaders again the next time you prepare it."),
            WhatsNewHighlight(symbol: "pause.circle", title: "A failed engine update waits",
                              text: "An engine version that does not pass its check is not tried again every day. AetherNX waits for the next one, and you can still try it yourself.",
                              opens: .engines),
        ], settings: [
            SettingReview(.engineAutoUpdate, title: "Engine automatic updates",
                          changed: "A version that does not pass its check waits for the next one, instead of being tried again every day.")
        ]),
        WhatsNewRelease(version: "2.4.1", highlights: [
            WhatsNewHighlight(symbol: "gyroscope", title: "Aim by turning your iPhone or iPad",
                              text: "In TV mode, turning the device left and right now turns the aim, as when you frame a photo. To have it, prepare the game and install it again."),
        ], settings: []),
        WhatsNewRelease(version: "2.5.0", highlights: [
            WhatsNewHighlight(symbol: "iphone.gen3", title: "Games inside the Companion",
                              text: "With AetherNX Companion on your iPhone or iPad, Install puts a game inside it, and it plays there: one app for all of them, each with its own saves.",
                              opens: .devices),
            WhatsNewHighlight(symbol: "paintpalette", title: "The Companion has a new look",
                              text: "Its four themes are now four different pages, with the light and motion they have on the Mac. Install it again to have them.",
                              opens: .companion),
            WhatsNewHighlight(symbol: "arrow.triangle.2.circlepath", title: "The Mac and the Companion in step",
                              text: "Settings › Companion lists the games on each paired iPhone and iPad. Remove one here, and it goes at once, or when the Companion next opens.",
                              opens: .companion),
            WhatsNewHighlight(symbol: "shippingbox", title: "One app to sideload",
                              text: "For SideStore, AltStore, Feather and Sideloadly, one command makes a single IPA of the Companion with your games inside. The guide on GitHub shows it."),
        ], settings: [
            SettingReview(.installPlace, title: "Where games go",
                          changed: "New in 2.5.0. An install goes inside the Companion when this Mac put it on the device. Choose “Each as its own app” to keep games as before.")
        ]),
        WhatsNewRelease(version: "2.6.0", highlights: [
            WhatsNewHighlight(symbol: "textformat", title: "One name: AetherNX",
                              text: "The engine's old name is gone. The folders with your games' saves take the new name by themselves, and the games you made keep working."),
            WhatsNewHighlight(symbol: "slider.horizontal.3", title: "Game options, in order",
                              text: "On iPhone and iPad, a game's options wear the Companion's theme, in groups, with an info button on each. Install the game again to have them.",
                              opens: .devices),
            WhatsNewHighlight(symbol: "trash", title: "What deletes is red",
                              text: "Remove, delete, forget and reset are red everywhere, on the Mac, in the Companion and in the games' menu."),
            WhatsNewHighlight(symbol: "shippingbox", title: "AetherNX is on Homebrew",
                              text: "One command in Terminal installs it on a Mac. The guide on GitHub shows it.")
        ], settings: [])
    ]

    static var versions: [ReleaseVersion] { releases.map(\.version) }

    /// The releases that a list of versions names, newest first, each once.
    static func releases(for versions: [ReleaseVersion]) -> [WhatsNewRelease] {
        versions.sorted(by: >).compactMap { version in releases.first { $0.version == version } }
    }
}
