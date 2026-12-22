import SwiftUI

/// Appearance: the four structures of the main window, from the owner's boards. The choice applies at once, without a restart, and keeps
/// a running build, the selection, the search and an open sheet. View › Theme (⌃⌘1–4) does the same from the menu.
struct PreferencesAppearancePane: View {
    @AppStorage(StudioTheme.key) private var storedTheme: String?
    /// How much the themes and the setup move (MotionGate's setting): the least of it, Reduce Motion, Low Power Mode and a hot Mac is what runs.
    @AppStorage(MotionGate.preferenceKey) private var motion = MotionGate.Level.full.stored
    @Environment(StudioPresentation.self) private var presentation

    var body: some View {
        Form {
            Section {
                ThemeChooser(columns: 2)
                    .padding(.vertical, 6)
            } header: {
                Text("Theme")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Each theme is a whole way of moving through the same library: its own navigation, Home and pages. Your games, builds, saves and settings are the same in all four.")
                    if case .unknown(let raw) = StudioTheme.stored() {
                        Text("A theme from another version of AetherNX is saved (\(raw)); \(StudioTheme.proposed.displayName) shows until you choose one here.")
                    } else if storedTheme == nil {
                        Text("No theme chosen yet: \(StudioTheme.proposed.displayName) is shown.")
                    }
                }
            }
            Section {
                LabeledContent("Motion") {
                    Picker("Motion", selection: $motion) {
                        Text("Full").tag(MotionGate.Level.full.stored)
                        Text("Reduced").tag(MotionGate.Level.reduced.stored)
                        Text("Off").tag(MotionGate.Level.off.stored)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            } footer: {
                Text("How much the themes and the setup move: as designed, only short cross-fades, or nothing. macOS's accessibility and energy settings can lower it too.")
            }
            Section {
                AmbientLightControl()
            } header: {
                Text("Ambient Light")
            } footer: {
                Text("Each theme lights the featured game in its own way: the game's colours and beams in Next-Gen Console, a clean band of light in Apple Premium, a spotlight with gold dust in Luxury Gaming, sun through the leaves in Neo Japanese. It rests while a game runs, in Low Power Mode and with Motion below Full.")
            }
            Section {
                @Bindable var presentation = presentation
                LabeledContent("Name on the profile") {
                    TextField(text: $presentation.profileName, prompt: Text("Your Mac account's name")) { Text("Name on the profile") }
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 280)
                }
            } footer: {
                Text("The themes that show a profile show this name and its initials. Empty: your Mac account's name. It stays on this Mac.")
            }
        }
    }
}
