import SwiftUI

extension View {
    /// The first-run disclosure: until `Pref.setupCompleted` is set, a sheet says what AetherNX sends over the network and asks
    /// whether to download artwork. It covers the window without replacing what is under it, so the welcome screen keeps its
    /// requirement check running and its state while the sheet is open.
    func studioFirstRun() -> some View {
        modifier(FirstRunModifier())
    }
}

private struct FirstRunModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @AppStorage(Pref.setupCompleted) private var setupCompleted = false

    func body(content: Content) -> some View {
        // Only Continue closes it: the binding ignores a dismissal, and the sheet refuses Esc
        let shows = !setupCompleted
        content.sheet(isPresented: Binding(get: { shows }, set: { _ in })) {
            FirstRunSheet()
                .studioCompanionRequests()
                .environment(model)
        }
    }
}

/// What goes over the network, each with its own place in Preferences, and the one choice to make now: artwork. Artwork is
/// off until the person turns it on here (D-6): `ArtworkStore` asks nothing before `setupCompleted`, and `downloadArtwork`
/// is written with the choice made here, whatever its registered default.
private struct FirstRunSheet: View {
    @Environment(AppModel.self) private var model
    @State private var downloadsArtwork = false
    /// The disclosure first; then, for a person new to AetherNX, the look of the window (one glance, nothing to answer).
    @State private var choosingTheme = false

    var body: some View {
        if choosingTheme { themeStep } else { disclosure }
    }

    /// The four themes, as in Preferences → Appearance: a tap changes the window behind the sheet at once; Done keeps what shows.
    private var themeStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Choose a look")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Four ways to move through the same library. You can change it any time in Preferences → Appearance or View → Theme.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 30)
            .padding(.top, 26)
            ThemeChooser(columns: 2)
                .padding(.horizontal, 30)
                .padding(.vertical, 20)
            HStack {
                Button("Back") { choosingTheme = false }
                Spacer()
                Button("Done") { finish() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .frame(width: 560)
        .interactiveDismissDisabled()
    }

    private var disclosure: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Inset as the grouped form's section headers are, so the three blocks line up
            VStack(alignment: .leading, spacing: 6) {
                Text("Welcome to AetherNX")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Your games and their builds stay on this Mac. Apart from what you start yourself, such as downloading the engine or installing a tool, this is what AetherNX sends over the network.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 30)
            .padding(.top, 26)
            Form {
                Section {
                    Toggle(isOn: $downloadsArtwork) {
                        Text("Download artwork")
                        Text("Box art and publisher details for your games. Each game's title ID goes to nlib.cc; for a game nlib.cc does not list, the game's name goes to Wikipedia. The pictures are kept on this Mac.")
                    }
                } header: {
                    Text("Artwork")
                } footer: {
                    Text("Off unless you turn it on. You can change it later in Preferences → General.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    LabeledContent {
                        EmptyView()
                    } label: {
                        Text("Update check")
                        Text("At launch, AetherNX asks GitHub for its latest release, and the engine folder asks its Git remote on GitHub for new changes. You can turn this off in Preferences → Updates.")
                    }
                    LabeledContent {
                        EmptyView()
                    } label: {
                        Text("Online play")
                        Text("Off until you turn it on in Preferences → Online. Then AetherNX signs you in to Nextendo, and the games you play online connect to it.")
                    }
                    LabeledContent {
                        EmptyView()
                    } label: {
                        Text("AetherNX Companion")
                        Text("Off until you turn it on in Preferences → Companion. Then this Mac can be found on your local network by the iPhone or iPad you pair.")
                    }
                } header: {
                    Text("Also on the network")
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Continue") { choosingTheme = true }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .frame(width: 560)
        .interactiveDismissDisabled()
    }

    private func finish() {
        let defaults = UserDefaults.standard
        defaults.set(downloadsArtwork, forKey: Pref.downloadArtwork)
        defaults.set(true, forKey: Pref.setupCompleted)
        if downloadsArtwork {
            // The views ask for a game's artwork when they appear: those already on screen are asked for here
            for game in model.games { model.artwork.request(game) }
        }
        // The check at launch belongs after this disclosure: when the start left it for later, it runs now; when it already
        // ran, it is not repeated
        let updates = model.updates
        if defaults.bool(forKey: Pref.checkUpdatesAtLaunch), updates.lastChecked == nil, !updates.isChecking {
            model.checkForUpdates(userInitiated: false)
        }
    }
}
