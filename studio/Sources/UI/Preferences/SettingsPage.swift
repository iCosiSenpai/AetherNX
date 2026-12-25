import SwiftUI

// Settings (⌘,) is a page of the main window. Each theme draws it in its own frame (Apple Premium beside its sidebar, Next-Gen Console
// under its nav with the controller's legend, Luxury Gaming with the panes in the list's place, Neo Japanese as an index under its rule)
// from these shared pieces: the list of panes and the open pane, both in the theme's palette.

/// The list of panes: each pane's symbol, its name and a count when it needs a look. `numbered` writes Neo Japanese's index ("01").
/// `focused` draws the theme's focus on the open pane while a controller's or the keyboard's focus is in the list.
struct SettingsPaneList: View {
    var numbered = false
    var focused = false
    var rowHeight: CGFloat = 34
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(\.studioPalette) private var palette
    @Environment(\.themeMotion) private var motion
    @Namespace private var groundSpace
    /// The pane whose row has the selection's ground: it follows the open pane with the theme's standard timing and slides between rows.
    @State private var grounded: PreferencesPane?

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(PreferencesPane.allCases.enumerated()), id: \.element) { index, pane in
                    SettingsPaneRow(pane: pane, number: numbered ? index + 1 : nil, badge: pane.badge(model),
                                    isCurrent: selection.settingsPane == pane, grounded: (grounded ?? selection.settingsPane) == pane,
                                    groundSpace: groundSpace, focused: focused && selection.settingsPane == pane, height: rowHeight) {
                        selection.settingsPane = pane
                    }
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 5)   // the focus ring goes around a row: the scroll view would cut its sides
            SettingsSignature()
                .padding(.horizontal, 15)
                .padding(.vertical, 12)
        }
        .scrollIndicators(.never)
        .padding(.horizontal, -5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Settings"))
        .onChange(of: selection.settingsPane) { _, pane in withAnimation(motion.standard) { grounded = pane } }
    }
}

/// Under the list of panes, in every theme: the maintainer's donation pages (Settings › General has them with what costs nothing), and who makes AetherNX, which
/// opens its page on GitHub.
private struct SettingsSignature: View {
    @Environment(\.studioPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(palette.ink.opacity(0.12)).frame(height: 1).padding(.bottom, 4)
            Link(destination: Links.coffee) { Label { Text(verbatim: "Buy Me a Coffee") } icon: { Image(systemName: "cup.and.saucer") } }
            Link(destination: Links.payPal) { Label { Text(verbatim: "PayPal") } icon: { Image(systemName: "creditcard") } }
            Link(destination: Links.repository) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "heart.fill").foregroundStyle(palette.problem).accessibilityHidden(true)
                    Text("Made with love by iCosiSenpai").multilineTextAlignment(.leading)
                }
            }
            .help(Text("Opens AetherNX on GitHub"))
            .accessibilityHint(Text("Opens AetherNX on GitHub"))
        }
        .font(.callout)
        .foregroundStyle(palette.ink.opacity(0.75))
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SettingsPaneRow: View {
    let pane: PreferencesPane
    let number: Int?
    let badge: Int
    /// The open pane (for VoiceOver, at once).
    let isCurrent: Bool
    /// The selection's ground is under this row now: the row's colours follow it, so the words are never white on nothing.
    let grounded: Bool
    let groundSpace: Namespace.ID
    let focused: Bool
    let height: CGFloat
    let choose: () -> Void
    @Environment(\.studioPalette) private var palette

    var body: some View {
        let isCurrent = grounded
        Button(action: choose) {
            HStack(spacing: 10) {
                if let number {
                    Text(verbatim: String(format: "%02d", number))
                        .font(.system(.caption, design: .monospaced, weight: .bold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 22, alignment: .leading)
                } else {
                    Image(systemName: pane.systemImage)
                        .font(.system(size: 14, weight: .regular))
                        .frame(width: 22)
                        .foregroundStyle(isCurrent ? palette.selectionInk : palette.accent)
                }
                Text(pane.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? palette.selectionInk : palette.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                if badge > 0 {
                    Text(badge, format: .number)
                        .font(.caption.weight(.bold)).monospacedDigit()
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 20, minHeight: 18)
                        .background(Capsule().fill(palette.problem))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: height)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if grounded {
                    RoundedRectangle(cornerRadius: min(palette.radius, 10), style: .continuous)
                        .fill(palette.selection)
                        .matchedGeometryEffect(id: "settingsGround", in: groundSpace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRowButtonStyle(isCurrent: isCurrent, focused: focused, drawsGround: false))
        .accessibilityLabel(Text(pane.title))
        .accessibilityValue(badge > 0 ? Text("Needs a look") : Text(verbatim: ""))
        .accessibilityAddTraits(self.isCurrent ? .isSelected : [])
        .help(Text(pane.title))
    }
}

/// A row of a list of places in the theme's palette: the selection's ground when it is the current one, a light wash on hover, the
/// theme's focus ring while a controller or the keyboard is on it.
struct SettingsRowButtonStyle: ButtonStyle {
    var isCurrent: Bool
    var focused = false
    /// False where the row draws its own sliding ground (the Settings list).
    var drawsGround = true

    func makeBody(configuration: Configuration) -> some View {
        SettingsRowBody(configuration: configuration, isCurrent: isCurrent, focused: focused, drawsGround: drawsGround)
    }
}

private struct SettingsRowBody: View {
    let configuration: ButtonStyleConfiguration
    let isCurrent: Bool
    let focused: Bool
    let drawsGround: Bool
    @Environment(\.studioPalette) private var palette
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(palette.radius, 10), style: .continuous)
        configuration.label
            .background {
                if isCurrent {
                    if drawsGround { shape.fill(palette.selection) }
                } else if hovering || configuration.isPressed {
                    shape.fill(palette.ink.opacity(configuration.isPressed ? 0.1 : 0.05))
                }
            }
            .overlay {
                if focused {
                    shape.inset(by: -3).strokeBorder(palette.focus, lineWidth: 2.5).allowsHitTesting(false)
                }
            }
            .onHover { hovering = $0 }
    }
}

/// The open pane, in a scroll view that fills the space it is given; its name heads it, in the theme's title type.
struct SettingsPaneContent: View {
    let pane: PreferencesPane
    var layout = StudioFormLayout()
    @Environment(\.studioPalette) private var palette

    var body: some View {
        // A pane's scroll position and state are its own; the next one comes in with the theme's page move as this one leaves
        MotionStack(key: pane) { pane in
            pane.titledForm(layout, palette: palette)
        }
    }
}

extension PreferencesPane {
    /// The pane's content in the theme's form, its name heading it.
    @MainActor fileprivate func titledForm(_ layout: StudioFormLayout, palette: StudioPalette) -> some View {
        var titled = layout
        titled.title = title
        return content.studioForm(titled, palette: palette)
    }

    @MainActor @ViewBuilder
    fileprivate var content: some View {
        switch self {
        case .general: PreferencesGeneralPane()
        case .appearance: PreferencesAppearancePane()
        case .library: PreferencesLibraryPane()
        case .building: PreferencesBuildingPane()
        case .engines: PreferencesEnginesPane()
        case .devices: PreferencesDevicesPane()
        case .saves: PreferencesSavesPane()
        case .online: PreferencesOnlinePane()
        case .companion: PreferencesCompanionPane()
        case .updates: PreferencesUpdatesPane()
        case .requirements: PreferencesRequirementsPane()
        case .space: PreferencesSpacePane()
        }
    }
}

/// The arrows and a controller's directions on the Settings page: up and down change the pane, one at a time, stopping at the ends.
enum SettingsNavigation {
    /// False when the move leaves the list (up from the first pane), for a theme whose navigation is above it.
    @MainActor static func move(_ direction: LibraryQuery.MoveDirection, selection: StudioSelection) -> Bool {
        let all = PreferencesPane.allCases
        let index = all.firstIndex(of: selection.settingsPane) ?? 0
        switch direction {
        case .up:
            guard index > 0 else { return false }
            selection.settingsPane = all[index - 1]
        case .down:
            if index < all.count - 1 { selection.settingsPane = all[index + 1] }
        case .left, .right:
            break
        }
        return true
    }
}

/// Opens Settings (⌘,), at a pane or where it was left; the theme draws the button. The current place when Settings is on screen.
struct SettingsButton<Label: View>: View {
    var pane: PreferencesPane? = nil
    @ViewBuilder var label: (_ isCurrent: Bool) -> Label
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        let isCurrent = selection.route == .settings
        Button { presentation.openSettings(pane) } label: { label(isCurrent) }
            .accessibilityLabel(Text("Settings"))
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            .help(Text("Settings (⌘,)"))
    }
}
