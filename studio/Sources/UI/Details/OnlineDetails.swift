import SwiftUI

/// Online play for this game (docs/online.md): whether Nextendo Network takes it at the version this Mac has, whether the account can
/// play, and the game's local wireless. Nothing here contacts the network while online play is off: the catalog is read only while it
/// is on (NextendoAccount.loadCatalog does nothing otherwise).
struct OnlineDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    let game: Game

    @State private var options: PlayOptionsData?

    private var nextendo: NextendoAccount { model.nextendo }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            DetailsGroup(title: "Online play") {
                if nextendo.isOn { onlineState } else { offState }
                HStack {
                    Spacer()
                    Button("Online Preferences…") {
                        PreferencesPane.show(.online)
                        openSettings()
                    }
                }
            }
            DetailsGroup(title: "Local wireless") { localWireless }
        }
        .task(id: nextendo.isOn) { await nextendo.loadCatalog() }
        .task(id: game) { options = await PlayOptionsData.load(for: game) }
    }

    // MARK: Nextendo

    private var offState: some View {
        DetailsItemRow(systemImage: "network.slash", title: Text("Online play is off"),
                       detail: Text("Turn it on in Preferences → Online to see whether Nextendo Network takes this game. While it is off, AetherNX does not contact Nextendo.")) {}
    }

    @ViewBuilder
    private var onlineState: some View {
        availabilityRow
        Divider()
        accountRow
        Divider()
        Text("Online play starts from Play on this Mac: the game goes online when Nextendo takes it and the account can play; otherwise it starts offline and AetherNX says why. Mods and cheats stay off while a game plays online.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("On iPhone and iPad, the game's app signs in to Nextendo by itself, in the Online section of its settings screen.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var availabilityRow: some View {
        if game.titleId == nil {
            DetailsItemRow(systemImage: "questionmark.circle", title: Text("Not known yet"),
                           detail: Text("Nextendo's list is matched by the game's title ID, which AetherNX reads at the first build.")) {}
        } else if let availability = nextendo.availability(of: game) {
            DetailsItemRow(systemImage: symbol(availability), title: Text(verbatim: availability.summary), detail: Text(verbatim: explanation(availability))) {}
        } else if let problem = nextendo.catalogProblem {
            DetailsItemRow(systemImage: "exclamationmark.triangle", title: Text("Nextendo's list of games could not be read"),
                           detail: Text("\(problem.message) AetherNX tries again in a few minutes.")) {}
        } else {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Reading Nextendo's list of games…").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var accountRow: some View {
        if nextendo.clientID == nil {
            DetailsItemRow(systemImage: "person.crop.circle.badge.xmark", title: Text("Cannot sign in"),
                           detail: Text(verbatim: NextendoError.notConfigured.message)) {}
        } else if let profile = nextendo.profile {
            DetailsItemRow(systemImage: "person.crop.circle.badge.checkmark",
                           title: Text("Signed in as \(profile.displayName ?? profile.username ?? String(localized: "your Nextendo account"))"),
                           detail: accountDetail) {}
        } else {
            DetailsItemRow(systemImage: "person.crop.circle", title: Text("Not signed in"),
                           detail: Text("Sign in to Nextendo in Preferences → Online: until then, every game starts offline.")) {}
        }
    }

    private var accountDetail: Text? {
        if let problem = nextendo.problem { return Text(verbatim: problem.message) }
        if let status = nextendo.status { return Text(verbatim: status.message) }
        return Text("Preferences → Online checks whether the account can play now.")
    }

    private func symbol(_ availability: NextendoAvailability) -> String {
        switch availability {
        case .ready: "checkmark.circle"
        case .needsVersion: "arrow.up.circle"
        case .paused: "pause.circle"
        case .unsupported: "exclamationmark.circle"
        case .notListed: "minus.circle"
        }
    }

    private func explanation(_ availability: NextendoAvailability) -> String {
        switch availability {
        case .ready:
            return String(localized: "Nextendo's servers speak the version of the game on this Mac.")
        case .needsVersion(let version):
            if let have = game.displayVersion {
                return String(localized: "Nextendo's servers speak version \(version) of this game; this Mac has \(have). Add that update and build again, or the game starts offline.")
            }
            return String(localized: "Nextendo's servers speak version \(version) of this game; AetherNX reads this Mac's version at the next build. Until it matches, the game starts offline.")
        case .paused:
            return String(localized: "Nextendo lists this game, but its online play is paused right now: the game starts offline.")
        case .unsupported:
            return String(localized: "Nextendo takes this game with something this version of AetherNX cannot do yet: the game starts offline until AetherNX is updated.")
        case .notListed:
            return String(localized: "Nextendo Network does not list this game, so it starts offline, as always.")
        }
    }

    // MARK: Local wireless

    @ViewBuilder
    private var localWireless: some View {
        if let options {
            if case .noMacApp = options.status {
                Text("The Mac build tells whether the game plays local wireless: its Play Options then have a Local wireless switch.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if let row = options.setting("DM_LDN") {
                let on = row.value == row.setting.onValue
                DetailsItemRow(systemImage: on ? "wifi" : "wifi.slash", title: on ? Text("On for this game") : Text("Off for this game"),
                               detail: Text("Change it in Play Options. The Mac app reads it at its next start.")) {}
                Text("Local wireless plays with Macs, iPhones and iPads on the same network. It needs no account and no internet, and it is never on together with online play: a start with both plays online. Its traffic is not encrypted, so another device on the same Wi-Fi can read it. No game has been played over local wireless yet.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This game does not use local wireless.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }
}
