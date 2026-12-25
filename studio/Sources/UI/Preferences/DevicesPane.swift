import AppKit
import SwiftUI

/// iPhone & iPad: the devices this Mac installs on and the one installs go to, the games installed from this Mac, the team that
/// signs, how an install sends the game files, the App Store Connect key and the iCloud container.
struct PreferencesDevicesPane: View {
    @Environment(AppModel.self) private var model
    @Environment(StudioSelection.self) private var selection
    @Environment(StudioPresentation.self) private var presentation
    @AppStorage(Pref.installDevice) private var installDevice = ""
    @AppStorage(Pref.signingTeam) private var signingTeam = ""
    // installSeparateFiles is the setting's older form, read when the new one was never written
    @AppStorage(Pref.installFiles) private var files = UserDefaults.standard.bool(forKey: Pref.installSeparateFiles) ? "separate" : "auto"
    @AppStorage(Pref.installLaunch) private var launch = false
    @AppStorage(Pref.showFPS) private var showFPS = false
    @AppStorage(Pref.ascKeyPath) private var keyPath = ""
    @AppStorage(Pref.ascKeyID) private var keyID = ""
    @AppStorage(Pref.ascIssuer) private var issuer = ""
    @AppStorage(Pref.iCloudContainer) private var iCloudContainer = ""
    @State private var keyFileExists = true

    var body: some View {
        Form {
            devicesSection
            installedSection
            signingSection
            installSection
            keySection
            iCloudSection
        }
        .task { if !model.devices.hasLoaded { model.devices.refresh(engine: model.engine) } }
        .task(id: keyPath) {
            let path = keyPath
            keyFileExists = await Task.detached { path.isEmpty || FileManager.default.fileExists(atPath: path) }.value
        }
    }

    // MARK: Devices

    private var devicesSection: some View {
        let center = model.devices
        return Section {
            if model.engine == nil {
                PreferenceNote(.warning, "The engine lists the devices: choose or download it in Library.")
            } else if let error = center.error {
                PreferenceNote(.warning, verbatim: Redaction.redact(error))
            } else if !center.hasLoaded {
                PreferenceNote(.working, "Looking for devices…")
            } else if center.devices.isEmpty {
                PreferenceNote(.warning, "No paired iPhone or iPad.")
            }
            ForEach(center.devices) { device in
                PreferencesDeviceRow(device: device, isChosen: isChosen(device)) { installDevice = device.udid }
            }
            choiceRow(center)
            HStack {
                Spacer()
                if center.isLoading { ProgressView().controlSize(.small) }
                Button("Refresh") { center.refresh(engine: model.engine) }
                    .disabled(center.isLoading || model.engine == nil)
            }
        } header: {
            Text("Devices")
        } footer: {
            Text("Connect the iPhone or iPad with a cable, unlock it and choose Trust; later it can also be on the same network. Turn on Developer Mode on the device in Settings › Privacy & Security.")
        }
    }

    private func isChosen(_ device: AppleDevice) -> Bool {
        installDevice == device.udid || (installDevice.isEmpty && model.devices.selectedDevice?.udid == device.udid)
    }

    /// Which device an install goes to when none is named: the one chosen here, or the only one connected.
    @ViewBuilder
    private func choiceRow(_ center: DeviceCenter) -> some View {
        if !installDevice.isEmpty {
            if let device = center.devices.first(where: { $0.udid == installDevice }) {
                HStack {
                    PreferenceNote(.info, text: Text("Installs go to \(device.name), even when another device is connected."))
                    Button("Choose Automatically") { installDevice = "" }
                }
            } else if center.hasLoaded {
                HStack {
                    PreferenceNote(.warning, "The device chosen for installs is not listed now: connect it, or choose another.")
                    Button("Choose Automatically") { installDevice = "" }
                }
            }
        } else if center.hasLoaded, !center.devices.isEmpty, center.selectedDevice == nil {
            PreferenceNote(.info, "More than one device, or none connected: choose Install Here on the one installs go to.")
        }
    }

    // MARK: Games on devices

    private var installedSection: some View {
        let installed = model.games.filter { $0.deviceInstall != nil }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Section {
            if installed.isEmpty {
                Text("No game installed from this Mac yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(installed) { game in
                PreferencesInstalledGameRow(game: game, devices: model.devices.devices,
                                 open: {
                                     selection.selectedID = game.id
                                     presentation.open(.details(game.id))
                                 },
                                 installAgain: { udid in
                                     presentation.startJob(for: game) { model.build(game, target: .device, onDevice: udid, engine: model.deviceEngine?(game)) }
                                 })
            }
        } header: {
            Text("Games on Devices")
        } footer: {
            Text("Install Again puts the game back on the same device with the settings of this pane: after an engine update, or when a free team's 7 days are over.")
        }
    }

    // MARK: Signing

    private var signingSection: some View {
        let center = model.devices
        let typed = signingTeam.trimmingCharacters(in: .whitespaces).uppercased()
        let typedIsID = typed.count == 10 && typed.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let resolved = DeviceCenter.team(chosen: signingTeam, among: center.teams)
        return Section {
            LabeledContent("Team") {
                Picker("Team", selection: $signingTeam) {
                    Text(center.teams.count == 1 ? "The only team on this Mac" : "Choose a team").tag("")
                    if !center.teams.isEmpty { Divider() }
                    ForEach(center.teams) { team in
                        Text(verbatim: "\(team.name) (\(team.id))").tag(team.id)
                    }
                    if !signingTeam.isEmpty, !center.teams.contains(where: { $0.id == signingTeam }) {
                        Text(verbatim: signingTeam).tag(signingTeam)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            LabeledContent("Team ID") {
                TextField("Team ID", text: $signingTeam, prompt: Text(verbatim: "A1B2C3D4E5"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .frame(maxWidth: 200)
            }
            if !signingTeam.isEmpty, !typedIsID {
                PreferenceNote(.problem, "A team ID is 10 letters and digits, as Xcode › Settings › Apple Accounts shows it.")
            }
            if let resolved {
                if let team = center.teams.first(where: { $0.id == resolved }) {
                    PreferenceNote(.ok, text: Text("Apps are signed by \(team.name) (\(team.id))."))
                } else {
                    PreferenceNote(.ok, text: Text("Apps are signed by team \(resolved)."))
                }
            } else if signingTeam.isEmpty, center.hasLoaded {
                PreferenceNote(.warning, center.teams.isEmpty
                               ? "No Apple team on this Mac: sign in with your Apple ID in Xcode › Settings › Apple Accounts, or type your team ID."
                               : "Choose the team that signs the apps.")
            }
        } header: {
            Text("Signing")
        } footer: {
            Text("The app is signed with your own Apple team, free or paid. The teams listed have a development certificate on this Mac: sign in with your Apple ID in Xcode › Settings › Apple Accounts to get one. A free account's apps stop opening after 7 days: install again to renew them.")
        }
    }

    // MARK: Install

    private var installSection: some View {
        Section {
            InstallPlacePicker()
            LabeledContent("Game files") {
                Picker("Game files", selection: $files) {
                    Text("Automatic").tag("auto")
                    Text("Inside the app").tag("bundle")
                    Text("On the device, copied once").tag("separate")
                }
                .labelsHidden()
                .fixedSize()
            }
            Toggle("Open the game when it is installed", isOn: $launch)
            Toggle(isOn: $showFPS) {
                Text("Show the frame rate")
                Text("In iPhone and iPad builds and installs.")
            }
        } header: {
            Text("Installs")
        } footer: {
            Text("On the device, the game files are copied once and stay there: installing again (after an engine update, say) copies only the app, minutes less for a large game. Automatic does that with afcclient installed (brew install libimobiledevice) when the device is on a cable, or on Wi-Fi once it already holds the files; otherwise the files go inside the app. A first copy over Wi-Fi is slow (about an hour for 27 GB): choose On the device to make it anyway.")
        }
    }

    // MARK: App Store Connect key

    private var keySection: some View {
        Section {
            LabeledContent("Key file") {
                if keyPath.isEmpty {
                    Text("No key")
                } else {
                    PreferencePath(keyPath)
                }
            }
            if !keyFileExists {
                PreferenceNote(.warning, "The key file is not there any more.")
            }
            HStack {
                Button("Choose…", action: chooseKey)
                if !keyPath.isEmpty {
                    Button("Show in Finder") { Finder.reveal(keyPath) }
                    Button("Remove", role: .destructive) { keyPath = ""; keyID = "" }
                }
            }
            if !keyPath.isEmpty {
                LabeledContent("Key ID") {
                    TextField("Key ID", text: $keyID, prompt: Text("From the file's name"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .frame(maxWidth: 280)
                }
                LabeledContent("Issuer ID") {
                    SecureField("Issuer ID", text: $issuer, prompt: Text(verbatim: "00000000-0000-0000-0000-000000000000"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .frame(maxWidth: 320)
                }
            }
        } header: {
            Text("App Store Connect API Key")
        } footer: {
            Text("An App Store Connect API key (AuthKey_….p8, with its issuer ID) signs without an Apple ID in Xcode. The install gets the key file's location and the issuer ID in its environment only, so neither is written to the activity log. AetherNX never shows the key itself.")
        }
    }

    private func chooseKey() {
        let panel = StudioPanel.open(message: String(localized: "Choose your App Store Connect API key (AuthKey_….p8)."))
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".appstoreconnect/private_keys")
        StudioPanel.present(panel) { urls in if let url = urls.first { keyPath = url.path(percentEncoded: false) } }
    }

    // MARK: iCloud

    private var iCloudSection: some View {
        Section {
            LabeledContent("iCloud container") {
                TextField("iCloud container", text: $iCloudContainer, prompt: Text(verbatim: "iCloud.com.example.saves"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .frame(maxWidth: 320)
            }
            if !iCloudContainer.isEmpty, !iCloudContainer.hasPrefix("iCloud.") {
                PreferenceNote(.warning, "An iCloud container's name starts with “iCloud.”, as in the Apple Developer site's list of identifiers.")
            }
        } header: {
            Text("iCloud")
        } footer: {
            Text("An iCloud container your team owns gives the installed games automatic iCloud saves. Without one, choose a folder in each game's Cloud saves on the device.")
        }
    }
}

/// One device: what it is, how it is connected, whether it can take an install, and whether installs go to it.
private struct PreferencesDeviceRow: View {
    let device: AppleDevice
    let isChosen: Bool
    let choose: () -> Void
    @Environment(\.studioPalette) private var palette

    private var details: String {
        var parts = [device.model.isEmpty || device.model == device.name ? device.kind : device.model]
        if !device.os.isEmpty { parts.append(device.os) }
        switch device.connection {
        case "cable": parts.append(String(localized: "by cable"))
        case "network": parts.append(String(localized: "on the network"))
        default: parts.append(String(localized: "not connected"))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: device.systemImage)
                    .font(.title2)
                    .foregroundStyle(device.isReachable ? .primary : .secondary)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: device.name)
                    Text(verbatim: details)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if device.developerMode == false {
                        PreferenceNote(.warning, "Turn on Developer Mode on the device: Settings › Privacy & Security › Developer Mode (it restarts).")
                    }
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if isChosen {
                Label { Text("Installs go here") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.ok) }
                    .font(.callout)
            } else {
                Button("Install Here", action: choose)
                    .help("Make this the device that Install puts games on")
            }
        }
        .padding(.vertical, 2)
    }
}

/// A game installed on a device from this Mac, with where and when, and Install Again on the same device.
private struct PreferencesInstalledGameRow: View {
    let game: Game
    let devices: [AppleDevice]
    let open: () -> Void
    let installAgain: (String?) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let install = game.deviceInstall
        let udid = install?.device
        let device = udid.flatMap { id in devices.first { $0.udid == id } }
        let name = install?.deviceName ?? device?.name
        // An install that named its device goes back to that one only, and only while it is connected
        let reachable = udid == nil || device?.isReachable == true
        let canInstall = model.canQueueBuild && game.isBuildable && (!game.isSwitch2 || model.deviceEngine?(game) != nil) && reachable
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                GameArtwork(game: game, kind: .square)
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: game.name)
                        .lineLimit(1)
                    Group {
                        if let name, let date = install?.date {
                            Text("On \(name), installed \(date.formatted(date: .abbreviated, time: .shortened))")
                        } else if let name {
                            Text("On \(name)")
                        } else if let date = install?.date {
                            Text("Installed \(date.formatted(date: .abbreviated, time: .shortened))")
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    if install?.inCompanion == true {
                        Text("Inside AetherNX Companion")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    if !reachable, model.devices.hasLoaded {
                        PreferenceNote(.info, text: Text("Connect \(name ?? String(localized: "the device")) to install it again."))
                    }
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button("Open", action: open)
                .help("Show the game's details in the main window")
                .accessibilityLabel(Text("Details of \(game.name)"))   // which game, when the rows are read one control at a time (G29)
            Button("Install Again") { installAgain(device?.udid) }
                .accessibilityLabel(Text("Install \(game.name) Again"))
                .disabled(!canInstall)
                .help(reachable ? Text("Build and install the game again on this device") : Text("Connect \(name ?? String(localized: "the device")) to install it again."))
        }
    }
}
