import SwiftUI

/// Online: the switch that lets AetherNX contact Nextendo Network, the account, and which games of the library its servers take at
/// the version this Mac has. While the switch is off nothing here reads the Keychain or contacts the network.
struct PreferencesOnlinePane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.studioPalette) private var palette

    var body: some View {
        let account = model.nextendo
        Form {
            Section {
                Toggle("Play online with Nextendo Network", isOn: Binding(get: { account.isOn }, set: { account.setOn($0) }))
                if !account.isOn {
                    PreferenceNote(.info, "Off: AetherNX contacts no online service for its games, and every game starts offline.")
                }
            } footer: {
                Text("Nextendo Network is a free online service run by its community, not by Nintendo. While this is off, AetherNX contacts no online service for its games. While it is on, a game Nextendo takes at its version starts with your account, so it can go online, without its mods and cheats; the others start offline.")
            }
            if account.isOn {
                accountSection(account)
                gamesSection(account)
            }
        }
        .task(id: account.isOn) {
            await account.refresh()
            await account.loadCatalog()
        }
    }

    // MARK: Account

    private func accountSection(_ account: NextendoAccount) -> some View {
        Section {
            if account.isSignedIn {
                let name = account.profile?.name ?? ""
                LabeledContent("Account") {
                    if name.isEmpty { Text("Signed in") } else { Text(verbatim: name) }
                }
                if let code = account.profile?.friendCode, !code.isEmpty {
                    LabeledContent("Friend code") {
                        Text(verbatim: code)
                            .monospacedDigit()
                            .textSelection(.enabled)
                    }
                }
                if let status = account.status {
                    PreferenceNote(status.allow ? .ok : .warning, verbatim: status.message)
                } else if account.isBusy {
                    PreferenceNote(.working, "Checking the account…")
                }
                HStack {
                    Button("Check Again") { Task { await account.refresh(force: true) } }
                    Button("Sign Out") { Task { await account.signOut() } }
                    if account.isBusy { ProgressView().controlSize(.small) }
                }
                .disabled(account.isBusy)
            } else {
                PreferenceNote(.info, "Not signed in: the games start offline until you sign in.")
                HStack {
                    Button("Sign In with Nextendo…") { Task { await account.signIn() } }
                        .disabled(account.isBusy || account.clientID == nil)
                    if account.isBusy { ProgressView().controlSize(.small) }
                }
            }
            if let problem = account.problem ?? (account.clientID == nil ? NextendoError.notConfigured : nil) {
                PreferenceNote(.warning, verbatim: problem.message)
            }
        } header: {
            Text("Nextendo Account")
        } footer: {
            Text("You sign in on Nextendo's own page: your password goes to Nextendo, never to AetherNX, which keeps only the sign-in it gets back, in this Mac's Keychain. Online play needs a Nextendo account with a confirmed e-mail address and a linked Discord account, and is open on one device at a time.")
        }
    }

    // MARK: The library's games

    private struct Row: Identifiable {
        let game: Game
        let availability: NextendoAvailability
        var id: Game.ID { game.id }
    }

    private func gamesSection(_ account: NextendoAccount) -> some View {
        let rows = model.games
            .compactMap { game in account.availability(of: game).flatMap { $0 == .notListed ? nil : Row(game: game, availability: $0) } }
            .sorted { $0.game.name.localizedStandardCompare($1.game.name) == .orderedAscending }
        return Section {
            if account.catalog == nil, let problem = account.catalogProblem {
                PreferenceNote(.warning, verbatim: problem.message)
            } else if account.catalog == nil {
                PreferenceNote(.working, "Reading Nextendo's list of games…")
            } else if rows.isEmpty {
                Text("None of the games in your library is on Nextendo Network.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(rows) { row in
                    LabeledContent {
                        Label(row.availability.summary, systemImage: row.availability == .ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(row.availability == .ready ? palette.ok : palette.warning)
                    } label: {
                        Text(verbatim: row.game.name)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } header: {
            Text("Your Games")
        } footer: {
            Text("Nextendo's servers take each game at one version only, the one they speak. AetherNX reads the list of games Nextendo signs, checks its signature, and compares it with the version of each of your games, which its page shows too. The version of a game shows after its first build.")
        }
    }
}
