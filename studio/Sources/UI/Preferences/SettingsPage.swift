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

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(PreferencesPane.allCases.enumerated()), id: \.element) { index, pane in
                    SettingsPaneRow(pane: pane, number: numbered ? index + 1 : nil, badge: pane.badge(model),
                                    isCurrent: selection.settingsPane == pane, focused: focused && selection.settingsPane == pane,
                                    height: rowHeight) {
                        selection.settingsPane = pane
                    }
                }
            }
            .padding(.vertical, 6)
        }
        .scrollIndicators(.never)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Settings"))
    }
}

private struct SettingsPaneRow: View {
    let pane: PreferencesPane
    let number: Int?
    let badge: Int
    let isCurrent: Bool
    let focused: Bool
    let height: CGFloat
    let choose: () -> Void
    @Environment(\.studioPalette) private var palette

    var body: some View {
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
                    .lineLimit(1)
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
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRowButtonStyle(isCurrent: isCurrent, focused: focused))
        .accessibilityLabel(Text(pane.title))
        .accessibilityValue(badge > 0 ? Text("Needs a look") : Text(verbatim: ""))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .help(Text(pane.title))
    }
}

/// A row of a list of places in the theme's palette: the selection's ground when it is the current one, a light wash on hover, the
/// theme's focus ring while a controller or the keyboard is on it.
struct SettingsRowButtonStyle: ButtonStyle {
    var isCurrent: Bool
    var focused = false

    func makeBody(configuration: Configuration) -> some View {
        SettingsRowBody(configuration: configuration, isCurrent: isCurrent, focused: focused)
    }
}

private struct SettingsRowBody: View {
    let configuration: ButtonStyleConfiguration
    let isCurrent: Bool
    let focused: Bool
    @Environment(\.studioPalette) private var palette
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(palette.radius, 10), style: .continuous)
        configuration.label
            .background {
                if isCurrent {
                    shape.fill(palette.selection)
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
        var titled = layout
        titled.title = pane.title
        return content
            .studioForm(titled, palette: palette)
            .id(pane)   // a pane's scroll position and state are its own
    }

    @ViewBuilder
    private var content: some View {
        switch pane {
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
