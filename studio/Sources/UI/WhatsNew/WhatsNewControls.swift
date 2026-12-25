import SwiftUI

// The controls of the settings an update touched, as Settings draws them. What's New shows the same views, so a switch there is the
// switch in Settings: the same key, the same binding and the same side effect. A control is never copied into What's New.

/// Settings › Engines: Update engines automatically (EngineAutoUpdate's daily check, which installs only verified updates).
struct AutoEngineUpdateSwitch: View {
    @AppStorage(EngineAutoUpdate.settingKey) private var autoUpdate = true

    var body: some View {
        Toggle("Update engines automatically", isOn: $autoUpdate)
    }
}

/// Settings › Building: Ask before preparing a game (Prepare shows what it will make before it starts).
struct AskBeforeBuildSwitch: View {
    @AppStorage(Pref.asksBeforeBuild) private var asksBeforeBuild = true

    var body: some View {
        Toggle(isOn: $asksBeforeBuild) {
            Text("Ask before preparing a game")
            Text("Shows the engine, the options and the space it needs first. Off: the button prepares at once.")
        }
    }
}

/// Settings › Companion: the live link with AetherNX Companion. Its switch starts and stops the listener (`CompanionHost.setOn`).
struct CompanionLinkSwitch: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Pref.companionLink) private var isOn = false

    var body: some View {
        let host = model.companion
        Toggle("Live link with AetherNX Companion", isOn: Binding(get: { isOn }, set: { on in
            isOn = on
            host.setOn(on)
        }))
    }
}

/// Settings › Building: Keep the Mac awake while a job runs (the job's power assertion reads it when it starts).
struct KeepsAwakeSwitch: View {
    @AppStorage(Pref.keepsAwake) private var keepsAwake = true

    var body: some View {
        Toggle(isOn: $keepsAwake) {
            Text("Keep the Mac awake while a job runs")
            Text("The display can still turn off. Closing a MacBook's lid still puts it to sleep.")
        }
    }
}

/// Settings › Library: Show games ready to play in Spotlight. A change re-syncs the Spotlight index at once (AppModel.syncSpotlight).
struct SpotlightSwitch: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Pref.spotlightGames) private var spotlightGames = true

    var body: some View {
        Toggle(isOn: $spotlightGames) {
            Text("Show games ready to play in Spotlight")
            Text("Their names and icons are kept in Spotlight, and removed when a game stops being ready or leaves the library.")
        }
        .onChange(of: spotlightGames) { _, _ in model.syncSpotlight() }
    }
}

/// Settings › iPhone & iPad: whether an install puts the game inside AetherNX Companion (`./aethernx install --place`).
struct InstallPlacePicker: View {
    @AppStorage(Pref.installPlace) private var place = "auto"

    var body: some View {
        LabeledContent {
            Picker("Where games go", selection: $place) {
                Text("Inside AetherNX Companion").tag("auto")
                Text("Each as its own app").tag("app")
            }
            .labelsHidden()
            .fixedSize()
        } label: {
            Text("Where games go")
            Text("Inside the Companion when this Mac installed it on the device. Without it, or for a game it cannot run, as its own app.")
        }
    }
}

/// The control of one setting a What's New page shows. A setting with no control yet is nil, and its row is not drawn.
enum WhatsNewControl {
    @MainActor @ViewBuilder static func view(for setting: ReviewSetting) -> some View {
        switch setting {
        case .engineAutoUpdate: Form { AutoEngineUpdateSwitch() }
        case .asksBeforeBuild: Form { AskBeforeBuildSwitch() }
        case .companionLink: Form { CompanionLinkSwitch() }
        case .keepsAwake: Form { KeepsAwakeSwitch() }
        case .spotlightGames: Form { SpotlightSwitch() }
        case .cloudSavesFolder: PreferencesSavesPane(cloudOnly: true)
        case .ambientLight: Form { AmbientLightControl() }
        case .installPlace: Form { InstallPlacePicker() }
        }
    }

    /// Whether a setting has a control What's New can show (the slot above has none yet).
    static func hasControl(_ setting: ReviewSetting) -> Bool { true }
}
