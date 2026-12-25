// Online play from the game app itself on the iPhone and iPad (docs/online.md, On the iPhone and iPad). The person turns it on in the launcher's Online section and
// signs in to Nextendo Network once in this game (Nextendo.swift: the sign-in, the routes, the signed catalog). Play then asks Nextendo for what the game needs to go
// online, just before it starts, and puts it in the environment the engine reads at its start (docs/frontends.md, Online play). Each game app signs in on its own,
// with a Keychain item of its own (the app's bundle ID), so the apps' signatures need no capability more. Nothing reads that item or contacts Nextendo before online
// play is on in this game.
import AuthenticationServices
import SwiftUI
import UIKit

@MainActor final class GameOnline: ObservableObject {
    static let shared = GameOnline()

    /// What Play does next: the game starts online (its environment is set), the person decides about an offline start (the reason), or the game starts as always
    /// (online play off, or a game Nextendo does not list)
    enum Start: Equatable { case online, offline(String), asAlways }

    @Published private(set) var isOn: Bool
    @Published private(set) var session: NextendoSession?
    @Published private(set) var status: NextendoOnlineStatus?
    @Published private(set) var availability: NextendoAvailability?
    @Published private(set) var problem: String?
    @Published private(set) var busy = false

    /// The base title ID, in lower case, and the game's display version, which is the app's (build_ipa.sh)
    let titleID: String
    let version: String?
    /// For a game Nextendo's catalog does not list, the version its integration guide opens it at (the profile's nextendo_version), else nil
    private let guideVersion: String?
    private let clientID: String?
    private let store: NextendoSessionStore
    private let defaults: UserDefaults
    private var gameToken: NextendoGameToken?   // in memory only: 24 hours, and a session cannot renew it
    private var catalog: NextendoCatalog?
    private var renewal: Task<NextendoTokens, Error>?
    private var presence: Task<Void, Never>?
    private static let preference = "online.nextendo"

    init(defaults: UserDefaults = .standard) {
        let info = Bundle.main.infoDictionary ?? [:]
        self.defaults = defaults
        store = KeychainNextendoSessionStore(bundleID: Bundle.main.bundleIdentifier ?? "io.github.icosisenpai.horizonnative")
        clientID = (info["AetherNXNextendoClientID"] as? String).flatMap { Nextendo.isClientID($0) ? $0 : nil }   // public by design (docs/online.md, Registering AetherNX)
        titleID = ((info["DMTitleID"] as? String) ?? "").lowercased()
        version = info["CFBundleShortVersionString"] as? String
        guideVersion = (info["DMNextendoVersion"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        isOn = defaults.bool(forKey: Self.preference)
        if isOn { session = store.load() }
    }

    private var client: NextendoClient? { clientID.map { NextendoClient(clientID: $0) } }
    var isSignedIn: Bool { session != nil }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        defaults.set(on, forKey: Self.preference)
        if on {
            session = store.load()
        } else {   // the sign-in stays in the Keychain for the next time; what this run learned goes
            presence?.cancel()
            presence = nil
            gameToken = nil
            status = nil
            availability = nil
            problem = nil
        }
    }

    /// For the Online section while it shows: whether Nextendo takes this game at this version, and whether the account can play online now
    func refresh() async {
        guard isOn, !busy else { return }
        guard let client else { problem = NextendoError.notConfigured.message; return }
        busy = true
        defer { busy = false }
        do {
            availability = try await currentCatalog(client).availability(titleID: titleID, version: version, guideVersion: guideVersion)
            guard session != nil else { problem = nil; return }
            let tokens = try await freshTokens(client)
            if let profile = try? await client.profile(access: tokens.access), var current = session, current.profile != profile {
                current.profile = profile
                save(current)
            }
            let token = try await currentGameToken(client, access: tokens.access)
            status = try await client.onlineStatus(gameToken: token.token)
            problem = nil
        } catch {
            problem = Self.message(error)
        }
    }

    /// Nextendo's own sign-in and consent page, in the system's sign-in sheet (`authenticate`: the launcher's web authentication session, which shares the
    /// browser's sign-in to nextendo.network). The tokens go to this app's Keychain item.
    func signIn(_ authenticate: (URL) async throws -> URL) async {
        guard isOn, !busy else { return }
        guard let client else { problem = NextendoError.notConfigured.message; return }
        busy = true
        problem = nil
        defer { busy = false }
        let request = NextendoAuthorization()
        do {
            let callback = try await authenticate(request.url(clientID: client.clientID, site: client.site))
            let code = try request.code(from: callback)
            let tokens = try await client.exchange(code: code, verifier: request.verifier)
            let profile = try? await client.profile(access: tokens.access)
            save(NextendoSession(tokens: tokens, profile: profile))
            gameToken = nil
            let token = try await currentGameToken(client, access: tokens.access)
            status = try await client.onlineStatus(gameToken: token.token)
        } catch {
            problem = Self.message(error)
        }
    }

    /// Forgets the sign-in in this game at once, then asks Nextendo to end it, so its tokens stop working everywhere
    func signOut() async {
        guard let tokens = session?.tokens else { return }
        presence?.cancel()
        presence = nil
        save(nil)
        gameToken = nil
        status = nil
        problem = nil
        if let client { await client.revoke(tokens) }
    }

    /// Play, with online play on: the game's version against the signed catalog, fresh tokens and a game token with four hours left at least, the account's status
    /// and where the game's connections go. When all are good the settings go into this process's environment (never a file, a log or a URL), Nextendo's roots
    /// to Application Support/nextendo-roots.pem, and the presence starts.
    func prepare() async -> Start {
        guard isOn else { return .asAlways }
        guard let client else { return .offline(NextendoError.notConfigured.message) }
        guard session != nil else { return .offline(String(localized: "Sign in with Nextendo in the Online section to play this game online.")) }
        do {
            let found = try await currentCatalog(client).availability(titleID: titleID, version: version, guideVersion: guideVersion)
            availability = found
            switch found {
            case .ready: break
            case .notListed: return .asAlways
            default: return .offline(found.summary)
            }
            // The host leaves mods and cheats out online (hle_online.c); code patches are in the rewritten modules and cannot be
            guard !Self.hasCodePatches() else {
                return .offline(String(localized: "This app has code patches of your mods in it, and Nextendo bans altered play. Turn those mods off in AetherNX on the Mac and install the game again to play online."))
            }
            let tokens = try await freshTokens(client)
            let token = try await currentGameToken(client, access: tokens.access, lasting: 4 * 3600)
            let account = try await client.onlineStatus(gameToken: token.token)
            status = account
            guard account.allow else { return .offline(account.message) }
            let network = try await client.networkConfig(access: tokens.access)
            let roots = try Self.writeRoots(network.caPEM)
            // turned off or signed out while Nextendo answered: setOn(false) and signOut forget the game token
            guard isOn, session != nil, gameToken?.token == token.token else { return .asAlways }
            for (key, value) in Nextendo.gameEnvironment(token: token, network: network, rootsFile: roots.path, version: version) { setenv(key, value, 1) }
            fputs("launcher: online play through Nextendo Network\n", stderr)   // never the token
            problem = nil
            follow(client)
            return .online
        } catch {
            let why = Self.message(error) ?? NextendoError.unavailable.message
            problem = why
            return .offline(why)
        }
    }

    /// The build baked code patches into a module: it leaves `<module>.exefs.tsv` beside it (patch_nso.py), in the app's dm folder or a program's in it.
    static func hasCodePatches(in folder: URL? = appDMFolder()) -> Bool {
        guard let folder else { return false }
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.contains { $0.hasSuffix(".exefs.tsv") } || names.filter { $0.hasPrefix("p") && $0.dropFirst().allSatisfy(\.isNumber) }.contains { program in
            ((try? fm.contentsOfDirectory(atPath: folder.appendingPathComponent(program).path)) ?? []).contains { $0.hasSuffix(".exefs.tsv") }
        }
    }

    /// While the game plays online: what friends see, once a minute (Nextendo shows a player offline 90 seconds after the last), and this device's session on the
    /// account page. Nothing in the background, where the system stops the game; nothing once online play is off or the person signed out.
    private func follow(_ client: NextendoClient) {
        presence?.cancel()
        let titleID = titleID
        presence = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isOn, self.session != nil else { return }
                if UIApplication.shared.applicationState != .background, let tokens = try? await self.freshTokens(client) {
                    try? await client.publishPresence(access: tokens.access, status: 2, titleID: titleID)
                    if let token = self.gameToken?.token { try? await client.markSession(gameToken: token) }
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// The saved tokens, renewed when their hour is over: one renewal at a time, since each one replaces the refresh token. A refused renewal signs this game out.
    private func freshTokens(_ client: NextendoClient) async throws -> NextendoTokens {
        guard let current = session?.tokens else { throw NextendoError.signedOut }
        if current.isFresh(at: Date()) { return current }
        if let renewal { return try await renewal.value }
        let task = Task { try await client.refreshed(current) }
        renewal = task
        defer { renewal = nil }
        do {
            let tokens = try await task.value
            if var current = session {
                current.tokens = tokens
                save(current)
            }
            return tokens
        } catch NextendoError.signedOut {
            save(nil)
            gameToken = nil
            status = nil
            throw NextendoError.signedOut
        }
    }

    private func currentGameToken(_ client: NextendoClient, access: String, lasting: TimeInterval = 300) async throws -> NextendoGameToken {
        if let gameToken, gameToken.expires.timeIntervalSinceNow > lasting { return gameToken }
        let token = try await client.gameToken(access: access)
        gameToken = token
        return token
    }

    /// The signed game catalog, read again once it expires
    private func currentCatalog(_ client: NextendoClient) async throws -> NextendoCatalog {
        if let catalog, catalog.expires > Date() { return catalog }
        let fresh = try await client.catalog()
        catalog = fresh
        return fresh
    }

    private func save(_ session: NextendoSession?) {
        self.session = session
        store.save(session)
    }

    /// Nextendo's roots for the engine (DM_NEXTENDO_CA). They are public: what matters is that the engine checks redirected names against them alone.
    private static func writeRoots(_ pem: String) throws -> URL {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let file = folder.appendingPathComponent("nextendo-roots.pem")
        try Data(pem.utf8).write(to: file, options: .atomic)
        return file
    }

    /// nil when the person closed the sign-in sheet themselves
    static func message(_ error: Error) -> String? {
        if let error = error as? NextendoError { return error == .cancelled ? nil : error.message }
        if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin { return nil }
        return error.localizedDescription
    }
}

/// The launcher's Online section: online play on or off for this game, its Nextendo sign-in, and whether Nextendo takes this version of the game
struct OnlineBox: View {
    @ObservedObject var online: GameOnline
    let tint: GameTint
    let focused: Bool
    let accountFocused: Bool
    let signIn: () -> Void
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BoxTitle(text: String(localized: "Online"))
            Box {
                HStack(spacing: 12) {
                    RowLabel(icon: "network", changed: online.isOn, changedHelp: String(localized: "Online play on")) {
                        HStack(spacing: 6) {
                            Text("Play Online with Nextendo Network")
                            InfoButton(title: String(localized: "Play Online with Nextendo Network"),
                                       text: String(localized: "Nextendo Network is a free online service run by its community, not by Nintendo. Sign in once in each game. While a game plays online, its mods and cheats are off."))
                        }
                    }
                    Spacer(minLength: 8)
                    Toggle(String(localized: "Play Online with Nextendo Network"), isOn: Binding(get: { online.isOn }, set: { online.setOn($0) })).labelsHidden().toggleStyle(.switch).accented(look)
                }
                .focusRing(focused, tint, radius: 8)
                .task(id: online.isOn) { if online.isOn { await online.refresh() } }
                if online.isOn {
                    HStack(spacing: 12) {
                        RowLabel(icon: "person.crop.circle") {
                            if let session = online.session {
                                Text("Nextendo Account")
                                Text(session.profile?.name ?? "").font(.footnote).foregroundStyle(.dim)
                                if let status = online.status { Text(status.message).font(.footnote).foregroundStyle(.dim).fixedSize(horizontal: false, vertical: true) }
                            } else {
                                Text("Nextendo Account")
                                Text("Not signed in").font(.footnote).foregroundStyle(.dim)
                            }
                        }
                        Spacer(minLength: 8)
                        if online.busy { ProgressView().controlSize(.small) }
                        if online.session != nil {
                            Button("Sign Out", role: .destructive) { Task { await online.signOut() } }.disabled(online.busy)
                        } else {
                            Button("Sign In with Nextendo…", action: signIn).disabled(online.busy)
                        }
                    }
                    .focusRing(accountFocused, tint, radius: 8)
                    if let availability = online.availability {
                        HStack(spacing: 12) {
                            RowLabel(icon: "gamecontroller") { Text("This Game") }
                            Spacer(minLength: 8)
                            Text(availability.summary).foregroundStyle(.dim).multilineTextAlignment(.trailing)
                        }
                    }
                    if let problem = online.problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(look.warning).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .id(LauncherFocus.online.scrollID)
        }
    }
}

extension NextendoError {
    var message: String {
        switch self {
        case .notConfigured: String(localized: "This app is not registered with Nextendo, so it cannot sign in.")
        case .cancelled: String(localized: "The sign-in was closed.")
        case .declined: String(localized: "Nextendo did not sign you in: the access was not allowed.")
        case .refused(let why): String(localized: "Nextendo did not sign you in (\(why)).")
        case .stateMismatch: String(localized: "The answer from Nextendo was for another sign-in. Sign in again.")
        case .signedOut: String(localized: "Nextendo ended this sign-in. Sign in again.")
        case .missingScope: String(localized: "This sign-in does not allow online play. Sign in again and allow it.")
        case .appRefused(let why): String(localized: "Nextendo does not accept AetherNX right now (\(why)).")
        case .rateLimited: String(localized: "Nextendo asks to wait a little before trying again.")
        case .unavailable: String(localized: "Nextendo Network is not answering right now. Try again later.")
        case .badResponse: String(localized: "Nextendo sent an answer this app does not understand.")
        case .untrustedCatalog: String(localized: "Nextendo's list of games did not pass its signature check, so it is not used.")
        case .network(let why): why
        }
    }
}

extension NextendoOnlineStatus {
    var message: String {
        if allow { return String(localized: "This account can play online.") }
        switch reason {
        case "unverified": return String(localized: "Confirm your e-mail address on nextendo.network to play online.")
        case "discord_unlinked": return String(localized: "Link a Discord account on nextendo.network to play online.")
        case "elsewhere": return String(localized: "This account is online on another device right now.")
        case "suspended": return String(localized: "This Nextendo account is suspended.")
        case "disabled": return String(localized: "Online play is turned off for this account.")
        default: return String(localized: "Nextendo does not allow online play for this account right now.")
        }
    }
}

extension NextendoAvailability {
    var summary: String {
        switch self {
        case .ready: String(localized: "Nextendo takes this version")
        case .needsVersion(let version): String(localized: "Nextendo takes version \(version) only")
        case .paused: String(localized: "Paused on Nextendo")
        case .unsupported: String(localized: "Needs a newer version of this app")
        case .notListed: String(localized: "Not on Nextendo")
        }
    }
}
