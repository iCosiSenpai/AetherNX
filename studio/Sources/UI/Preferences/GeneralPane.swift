import AppKit
import SwiftUI
import UserNotifications

/// General: the artwork AetherNX downloads (and what it sends for it), notifications, the menu bar item, the languages (the app's,
/// which follows macOS, and the one the games are built in), and the setup to run again. The update check at launch is in Updates.
struct PreferencesGeneralPane: View {
    @Environment(AppModel.self) private var model
    @Environment(MotionGate.self) private var gate
    @AppStorage(Pref.downloadArtwork) private var downloadArtwork = true
    @AppStorage(Pref.notifyBuilds) private var notifyBuilds = true
    @AppStorage(Pref.showsMenuBarItem) private var showsMenuBarItem = true
    @AppStorage(Pref.language) private var language = ""
    @State private var stored: StoredArtwork?
    @State private var confirmsArtwork = false
    @State private var notifications: UNAuthorizationStatus?

    /// The pictures kept on this Mac: where, and how much they take (read off the main thread).
    private struct StoredArtwork: Equatable {
        var path: String
        var exists: Bool
        var size: Int64
    }

    var body: some View {
        let artwork = model.artwork
        let withArt = artwork.art.values.filter { $0.source != nil }.count
        Form {
            Section {
                Toggle("Download game artwork", isOn: $downloadArtwork)
                LabeledContent("Stored on this Mac") {
                    HStack(spacing: 10) {
                        if let stored, stored.exists {
                            Text("Games with artwork: \(withArt), \(stored.size.fileSize)")
                        } else {
                            Text("None")
                        }
                        Button(downloadArtwork ? "Download Artwork Again…" : "Delete Stored Artwork…", role: .destructive) { confirmsArtwork = true }
                            .controlSize(.small)
                            .disabled(stored?.exists != true)
                    }
                }
            } header: {
                Text("Artwork")
            } footer: {
                Text("Switch games get their icon and banner from nlib.cc, which is sent only the game's title ID. Other games, Switch 2 ones among them, get box art from Wikipedia, which is sent only the game's name. Neither is asked anything while this is off. Without a picture online, the icon in the game's own files is used.")
            }

            Section {
                Toggle("Notify me when a build finishes", isOn: $notifyBuilds)
                    .onChange(of: notifyBuilds) { _, on in
                        if on { Task { await askForNotifications() } }
                    }
                if notifyBuilds, notifications == .denied {
                    PreferenceNote(.warning, "macOS does not let AetherNX show notifications. Allow them in System Settings › Notifications › AetherNX.")
                    Button("Open Notification Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
                    }
                }
            } header: {
                Text("Notifications")
            } footer: {
                Text("When a build or an install ends while AetherNX is in the background, and when AetherNX Companion asks for an install. macOS asks once whether to allow them when you turn this on.")
            }

            Section {
                Toggle("Show AetherNX in the menu bar", isOn: $showsMenuBarItem)
                LabeledContent("App language") {
                    HStack(spacing: 10) {
                        Text("Follows macOS")
                        Button("Language & Region…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") { NSWorkspace.shared.open(url) }
                        }
                        .controlSize(.small)
                    }
                }
            } header: {
                Text("App")
            } footer: {
                Text("AetherNX speaks the language macOS gives it: change it for AetherNX alone in System Settings › General › Language & Region › Applications. Updates checks for a new version at launch.")
            }

            Section {
                LabeledContent("Game language") {
                    Picker("Game language", selection: $language) {
                        Text("Game default").tag("")
                        Divider()
                        ForEach(GameLanguage.all, id: \.code) { item in
                            Text(verbatim: item.name).tag(item.code)
                        }
                        if !language.isEmpty, !GameLanguage.all.contains(where: { $0.code == language }) {
                            Text(verbatim: language).tag(language)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            } header: {
                Text("Games")
            } footer: {
                Text("The language a build sets in the game, when the game has it. A game keeps the language it was built with until it is built again.")
            }

            Section {
                LabeledContent("First-run setup") {
                    Button("Run Setup Again…") {
                        withAnimation(gate.animation(.easeInOut(duration: 0.3))) { model.runSetupAgain() }   // as Help › Setup Assistant…
                    }
                    .disabled(model.setup != nil)
                }
            } header: {
                Text("Setup")
            } footer: {
                Text("Shows the setup of the first launch again, each step from what is set now: nothing is erased. Help › Setup Assistant… does the same.")
            }

            Section {
                LabeledContent("Donate") {
                    HStack(spacing: 10) {
                        Button { NSWorkspace.shared.open(Links.coffee) } label: { Text(verbatim: "Buy Me a Coffee") }
                        Button { NSWorkspace.shared.open(Links.payPal) } label: { Text(verbatim: "PayPal") }
                    }
                }
                LabeledContent("Without spending") {
                    HStack(spacing: 10) {
                        Button("Star on GitHub") { NSWorkspace.shared.open(Links.repository) }
                        Button("Report a Problem") { NSWorkspace.shared.open(Links.issues) }
                    }
                }
            } header: {
                Text("Support AetherNX")
            } footer: {
                Text("AetherNX is free, made by iCosiSenpai, and every function stays free. A donation keeps it going; each button opens its page in your browser.")
            }
        }
        .task(id: artwork.art.count) { await measureArtwork() }
        .task { await readNotifications() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await readNotifications() }
        }
        .confirmationDialog(downloadArtwork ? "Delete the stored artwork and download it again?" : "Delete the stored artwork?",
                            isPresented: $confirmsArtwork, titleVisibility: .visible) {
            Button(downloadArtwork ? "Delete and Download Again" : "Delete Artwork", role: .destructive) {
                model.artwork.clear()
                Task { await measureArtwork() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let stored {
                Text(downloadArtwork
                     ? "\(stored.size.fileSize) of pictures in \(Redaction.redact(stored.path)) are deleted, not moved to the Trash. Each game is looked up again when it shows."
                     : "\(stored.size.fileSize) of pictures in \(Redaction.redact(stored.path)) are deleted, not moved to the Trash. Nothing is downloaded while Download game artwork is off.")
            }
        }
    }

    private func measureArtwork() async {
        let folder = model.artwork.directory.path(percentEncoded: false)
        stored = await Task.detached(priority: .utility) {
            StoredArtwork(path: folder, exists: FileManager.default.fileExists(atPath: folder), size: Storage.size(of: folder))
        }.value
    }

    /// Whether macOS lets the app post notifications. A program without a bundle (a check, a tool) has no notification center.
    private func readNotifications() async {
        guard Bundle.main.bundleIdentifier != nil else { return }
        notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func askForNotifications() async {
        guard Bundle.main.bundleIdentifier != nil else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await readNotifications()
    }
}
