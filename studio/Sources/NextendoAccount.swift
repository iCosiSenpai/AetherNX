import AppKit
import AuthenticationServices
import Foundation
import Observation

/// The person's Nextendo Network account in Studio (Settings › Online, docs/online.md), over the routes of dm/ios/Sources/Nextendo.swift (the engine's, which the game apps on iPhone and iPad sign in with too).
/// Off until the person turns online play on: until then nothing here reads the Keychain or contacts Nextendo. The sign-in happens on Nextendo's
/// own page, in the system's sign-in window; Studio keeps the tokens it gets back in this Mac's Keychain, and the game token in memory only.
/// A game Nextendo takes at its version starts with what it needs to play online in its environment (`onlineStart`, docs/online.md).
@MainActor
@Observable
final class NextendoAccount {
    /// The client ID AetherNX registered on Nextendo's developer portal (Info.plist, AetherNXNextendoClientID): public by design, since a sign-in
    /// with PKCE needs no secret. A `nextendoClientID` default takes its place, to try a registration before a build carries it. nil: not registered.
    let clientID: String?
    private(set) var isOn: Bool
    private(set) var session: NextendoSession?
    /// A sign-in, a check or a sign-out is under way.
    private(set) var isBusy = false
    /// Why the last sign-in or check failed; nil once one succeeds, and after a sign-in the person cancelled.
    private(set) var problem: NextendoError?
    /// The account's last check: whether it can play online now.
    private(set) var status: NextendoOnlineStatus?
    private(set) var catalog: NextendoCatalog?
    private(set) var catalogProblem: NextendoError?

    @ObservationIgnored private let store: NextendoSessionStore
    @ObservationIgnored private let defaults: UserDefaults
    /// A snapshot run (Library.isReadOnly): no Keychain, no network.
    @ObservationIgnored private let readOnly: Bool
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var gameToken: NextendoGameToken?
    @ObservationIgnored private var network: (config: NextendoNetworkConfig, read: Date)?
    /// The one loop that tells Nextendo what the player is playing, while any game started online runs (`follow`).
    @ObservationIgnored private var presence: Task<Void, Never>?
    /// The games started online that the loop follows, by the library's game ID.
    @ObservationIgnored private var followed: [String: Followed] = [:]
    /// How long the loop waits before its first report, then between two (Nextendo shows a player offline 90 seconds after the last); a
    /// check's are shorter.
    @ObservationIgnored var presenceDelays: (first: Duration, next: Duration) = (.seconds(10), .seconds(60))
    /// A game that has not shown up as running this long after its start is no longer waited for.
    @ObservationIgnored var presenceStartWindow: TimeInterval = 190
    @ObservationIgnored private var renewal: Task<NextendoTokens, Error>?
    @ObservationIgnored private var gameTokenRequest: Task<NextendoGameToken, Error>?
    /// The Keychain did not keep the last sign-in: said with every check, until a save works.
    @ObservationIgnored private var unsavedProblem: NextendoError?
    /// Nextendo's routes: the network, or a test's answers.
    @ObservationIgnored private let send: NextendoClient.Send
    /// How long Play waits for Nextendo before the game starts offline (with a notice that says so).
    @ObservationIgnored var onlineStartDeadline: Duration = .seconds(15)
    @ObservationIgnored private var lastCheck: Date?
    @ObservationIgnored private var catalogLoad: Task<Void, Never>?
    @ObservationIgnored private var catalogTried: Date?
    @ObservationIgnored private var webSession: ASWebAuthenticationSession?
    @ObservationIgnored private let presenter = SignInPresenter()

    init(defaults: UserDefaults = .standard, bundle: Bundle = .main, store: NextendoSessionStore? = nil,
         send: @escaping NextendoClient.Send = { try await NextendoClient.network($0) }) {
        readOnly = Library.isReadOnly
        self.defaults = defaults
        self.send = send
        // A program with no bundle ID (a check, a tool) keeps the sign-in in memory, never in the app's Keychain item
        if let store {
            self.store = store
        } else if !readOnly, let bundleID = bundle.bundleIdentifier {
            self.store = KeychainNextendoSessionStore(bundleID: bundleID)
        } else {
            self.store = MemoryNextendoSessionStore()
        }
        let id = defaults.string(forKey: Pref.nextendoClientID) ?? (bundle.object(forInfoDictionaryKey: "AetherNXNextendoClientID") as? String) ?? ""
        clientID = Nextendo.isClientID(id) ? id : nil
        isOn = !readOnly && defaults.bool(forKey: Pref.onlinePlay)
        if isOn { load() }
    }

    var isSignedIn: Bool { session != nil }
    var profile: NextendoProfile? { session?.profile }
    private var client: NextendoClient? { clientID.map { NextendoClient(clientID: $0, send: send) } }

    func setOn(_ on: Bool) {
        guard on != isOn, !(on && readOnly) else { return }
        isOn = on
        defaults.set(on, forKey: Pref.onlinePlay)
        if on {
            load()
        } else {
            // Off is not a sign-out: the sign-in stays in the Keychain for when online play is on again (Sign Out ends it, with Nextendo too).
            // Nothing of it stays in memory, and nothing reads or renews it, while online play is off. A renewal already asked for is not cut
            // off: Nextendo has replaced the refresh token by then, and the sign-in in the Keychain would open nothing (freshTokens keeps it)
            webSession?.cancel()
            stopPresence()
            gameTokenRequest?.cancel()
            session = nil
            loaded = false
            gameToken = nil
            network = nil
            status = nil
            problem = nil
            lastCheck = nil
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        session = store.load()
    }

    private func save(_ session: NextendoSession?) {
        self.session = session
        store.save(session)
        unsavedProblem = store.saveFailed
            ? .network(String(localized: "The Keychain did not keep the Nextendo sign-in: it lasts until AetherNX quits. Sign in again after the next start, or check Keychain Access."))
            : nil
        if let unsavedProblem { problem = unsavedProblem }
    }

    /// Forgets the sign-in on this Mac: Nextendo no longer takes it.
    private func forgetSignIn() {
        save(nil)
        gameToken = nil
        status = nil
    }

    // MARK: Signing in and out

    func signIn() async {
        guard isOn, !isBusy else { return }
        guard let client else {
            problem = .notConfigured
            return
        }
        isBusy = true
        problem = nil
        defer { isBusy = false }
        let request = NextendoAuthorization()
        do {
            let callback = try await authenticate(request.url(clientID: client.clientID, site: client.site))
            let code = try request.code(from: callback)
            let tokens = try await client.exchange(code: code, verifier: request.verifier)
            let profile = try? await client.profile(access: tokens.access)
            let signedIn = NextendoSession(tokens: tokens, profile: profile)
            guard isOn else {   // turned off while Nextendo answered: kept for when it is on again, not in memory, and nothing more is asked
                store.save(signedIn)
                return
            }
            save(signedIn)
            gameToken = nil
            try await check(client)
        } catch {
            if isOn { problem = Self.problem(error) }   // turned off meanwhile: nothing went wrong
        }
    }

    /// Forgets the sign-in on this Mac at once, then asks Nextendo to end it, so its tokens stop working everywhere.
    func signOut() async {
        guard let tokens = session?.tokens else { return }
        stopPresence()
        forgetSignIn()
        problem = nil
        lastCheck = nil
        guard let client else { return }
        isBusy = true
        defer { isBusy = false }
        await client.revoke(tokens)
    }

    /// Checks the account again: on the Online pane's opening (at most once a minute) and with Check Again (`force`).
    func refresh(force: Bool = false) async {
        guard isOn, !isBusy, session != nil, let client else { return }
        if !force, let lastCheck, Date().timeIntervalSince(lastCheck) < 60 { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await check(client)
        } catch {
            if isOn { problem = Self.problem(error) }   // turned off meanwhile: nothing went wrong
        }
    }

    /// Who signed in, and whether their account can play online now: a game token, kept for its 24 hours, then the account's status with it.
    private func check(_ client: NextendoClient) async throws {
        lastCheck = Date()
        let tokens = try await freshTokens(client)
        if let profile = try? await client.profile(access: tokens.access), var current = session, current.profile != profile {
            current.profile = profile
            save(current)
        }
        status = try await gameStatus(client).status
        problem = unsavedProblem
    }

    /// The saved tokens, renewed when their hour is over (or at once with `force`, after Nextendo refused the access token before its hour):
    /// one renewal at a time, since each one replaces the refresh token. A refused renewal signs this Mac out. A renewal that answers after the
    /// sign-in changed (signed out, or in again) changes nothing.
    private func freshTokens(_ client: NextendoClient, force: Bool = false) async throws -> NextendoTokens {
        guard let current = session?.tokens else { throw NextendoError.signedOut }
        if !force, current.isFresh(at: Date()) { return current }
        if let renewal { return try await renewal.value }
        let task = Task { try await client.refreshed(current) }
        renewal = task
        defer { renewal = nil }
        do {
            let tokens = try await task.value
            if !isOn, var kept = store.load(), kept.tokens == current {   // online play was turned off meanwhile, which is no sign-out
                kept.tokens = tokens
                store.save(kept)
            }
            guard var session, session.tokens == current else { throw NextendoError.signedOut }
            session.tokens = tokens
            save(session)
            return tokens
        } catch NextendoError.signedOut {
            if session?.tokens == current { forgetSignIn() }
            throw NextendoError.signedOut
        }
    }

    /// `body` with the access token. Nextendo answering 401 before the token's hour is over (revoked, or another clock) renews it once and runs
    /// `body` again; a refused renewal, or a second 401 with a new token, signs this Mac out: the sign-in no longer works.
    private func withAccess<T: Sendable>(_ client: NextendoClient, _ body: (String) async throws -> T) async throws -> T {
        let tokens = try await freshTokens(client)
        do {
            return try await body(tokens.access)
        } catch NextendoError.signedOut {
            let renewed = try await freshTokens(client, force: true)
            do {
                return try await body(renewed.access)
            } catch NextendoError.signedOut {
                if session?.tokens == renewed { forgetSignIn() }
                throw NextendoError.signedOut
            }
        }
    }

    /// The game token in memory while it has `lasting` seconds left, else a new one: one request at a time, so a check and a Play at once
    /// ask Nextendo once (it takes 20 a minute).
    private func currentGameToken(_ client: NextendoClient, lasting: TimeInterval = 300) async throws -> NextendoGameToken {
        if let gameToken, gameToken.expires.timeIntervalSinceNow > lasting { return gameToken }
        if let gameTokenRequest, let token = try? await gameTokenRequest.value, token.expires.timeIntervalSinceNow > lasting { return token }
        let task = Task { try await self.withAccess(client) { try await client.gameToken(access: $0) } }
        gameTokenRequest = task
        defer { if gameTokenRequest == task { gameTokenRequest = nil } }
        let token = try await task.value
        gameToken = token
        return token
    }

    /// The game token and the account's status with it. A game token Nextendo answers 401 for (it ended before its 24 hours) is dropped,
    /// and a new one is asked for once; the sign-in stays.
    private func gameStatus(_ client: NextendoClient, lasting: TimeInterval = 300) async throws -> (token: NextendoGameToken, status: NextendoOnlineStatus) {
        let token = try await currentGameToken(client, lasting: lasting)
        do {
            return (token, try await client.onlineStatus(gameToken: token.token))
        } catch NextendoError.signedOut {
            if gameToken?.token == token.token { gameToken = nil }
            let fresh = try await currentGameToken(client, lasting: lasting)
            return (fresh, try await client.onlineStatus(gameToken: fresh.token))
        }
    }

    // MARK: Starting a game online

    /// A game to start: its environment when it plays online, and a line for the person when they would expect it to and it does not.
    struct OnlineStart {
        var environment: [String: String]?
        var notice: String?
    }

    /// What `game` needs in its environment to play online, asked of Nextendo just before it starts: a game token with at least four hours
    /// left (a session cannot renew it), the account's status, where the game's connections go and the roots they are checked against. nil
    /// while online play is off or Nextendo does not list the game; with a notice when something keeps a game Nextendo lists offline.
    func onlineStart(for game: Game) async -> OnlineStart {
        guard isOn, !readOnly, game.titleId != nil else { return OnlineStart() }
        // At most `onlineStartDeadline`: Play shows nothing while it waits, so a Nextendo that does not answer starts the game offline, and says so
        let deadline = onlineStartDeadline
        let answered = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<OnlineStart, Never>) in
            let work = Task { @MainActor in
                let start = await self.startOnline(game)
                if answered.claim() { continuation.resume(returning: start) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: deadline)
                guard answered.claim() else { return }
                work.cancel()
                continuation.resume(returning: OnlineStart(notice: String(localized: "\(game.name) starts offline: Nextendo did not answer in time.")))
            }
        }
    }

    private func startOnline(_ game: Game) async -> OnlineStart {
        await loadCatalog()
        guard let availability = availability(of: game) else {
            return OnlineStart(notice: catalogProblem.map { String(localized: "\(game.name) starts offline: \($0.message)") })
        }
        switch availability {
        case .notListed: return OnlineStart()
        case .ready: break
        default: return OnlineStart(notice: String(localized: "\(game.name) starts offline: \(availability.summary)."))
        }
        guard session != nil, let client else {
            return OnlineStart(notice: String(localized: "\(game.name) starts offline: sign in with Nextendo in Settings › Online to play it online."))
        }
        do {
            let (token, status) = try await gameStatus(client, lasting: 4 * 3600)
            self.status = status
            lastCheck = Date()
            guard status.allow else { return OnlineStart(notice: String(localized: "\(game.name) starts offline: \(status.message)")) }
            let config = try await networkConfig(client)
            try Task.checkCancellation()
            let roots = try Self.writeRoots(config.caPEM)
            problem = unsavedProblem
            // The person may have turned online play off or signed out while Nextendo answered: setOn and signOut forget the game token, so it starts offline
            guard isOn, session != nil, gameToken?.token == token.token else { return OnlineStart() }
            return OnlineStart(environment: Nextendo.gameEnvironment(token: token, network: config, rootsFile: roots.path, version: game.displayVersion))
        } catch {
            problem = Self.problem(error)
            return OnlineStart(notice: String(localized: "\(game.name) starts offline: \(problem?.message ?? error.localizedDescription)"))
        }
    }

    /// A game started online, as the presence loop follows it.
    private struct Followed {
        var titleID: String
        var isRunning: @MainActor () -> Bool
        var started: Date
        var seen = false
    }

    /// While a game started online runs: what friends see, every minute (Nextendo shows a player offline 90 seconds after the last), and this
    /// device's session on the account page. One loop follows every game started online: with two running it shows the one started last, and
    /// offline only once none runs, never while another still plays. Nothing more once online play is off or the player signed out. A failure
    /// here changes nothing for the game.
    func follow(_ game: Game, isRunning: @escaping @MainActor () -> Bool) {
        guard client != nil, let titleID = game.titleId else { return }
        followed[game.id] = Followed(titleID: titleID, isRunning: isRunning, started: Date())
        guard presence == nil else { return }   // the loop that runs takes this game at its next report
        presence = Task { [weak self] in await self?.reportPresence() }
    }

    private func stopPresence() {
        presence?.cancel()
        presence = nil
        followed = [:]
    }

    private func reportPresence() async {
        var first = true
        while !Task.isCancelled {
            try? await Task.sleep(for: first ? presenceDelays.first : presenceDelays.next)
            first = false
            guard !Task.isCancelled else { return }
            guard isOn, session != nil, let client else {
                followed = [:]
                presence = nil
                return
            }
            let now = Date()
            for (id, game) in followed {
                if game.isRunning() {
                    followed[id]?.seen = true
                } else if game.seen || now.timeIntervalSince(game.started) > presenceStartWindow {
                    followed[id] = nil   // it ended, or never showed up
                }
            }
            if followed.isEmpty { break }
            guard let playing = followed.values.filter({ $0.seen }).max(by: { $0.started < $1.started }) else { continue }   // still starting
            guard let tokens = try? await freshTokens(client) else { continue }
            try? await client.publishPresence(access: tokens.access, status: 2, titleID: playing.titleID)
            if let token = gameToken?.token { try? await client.markSession(gameToken: token) }
        }
        guard !Task.isCancelled else { return }
        presence = nil   // a game started online from here on starts a loop of its own
        guard isOn, let client, let tokens = try? await freshTokens(client), followed.isEmpty else { return }
        try? await client.publishPresence(access: tokens.access, status: 0, titleID: nil)
    }

    /// The network configuration, read again after an hour: the servers can move.
    private func networkConfig(_ client: NextendoClient) async throws -> NextendoNetworkConfig {
        if let network, Date().timeIntervalSince(network.read) < 3600 { return network.config }
        let config = try await withAccess(client) { try await client.networkConfig(access: $0) }
        network = (config, Date())
        return config
    }

    /// Nextendo's roots for the engine (DM_NEXTENDO_CA), in the app's own folder of Application Support. They are public: what matters is that
    /// they came from nextendo.network over HTTPS checked with the system's roots, and that no one else wrote the file.
    static func writeRoots(_ pem: String) throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: Bundle.main.bundleIdentifier ?? "io.github.icosisenpai.aethernx")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appending(path: "nextendo-roots.pem")
        let data = Data(pem.utf8)
        if (try? Data(contentsOf: file)) != data {
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        }
        return file
    }

    /// Nextendo's page in the system's sign-in window, until it sends the browser back to aethernx://oauth/callback. The window shares the
    /// browser's sign-in to nextendo.network, so a player signed in there only approves.
    private func authenticate(_ url: URL) async throws -> URL {
        defer { webSession = nil }
        let answered = Once()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let session = ASWebAuthenticationSession(url: url, callback: .customScheme(Nextendo.callbackScheme)) { @Sendable callback, error in
                guard answered.claim() else { return }
                if let callback {
                    continuation.resume(returning: callback)
                } else {
                    continuation.resume(throwing: error ?? NextendoError.badResponse)
                }
            }
            session.presentationContextProvider = presenter
            session.prefersEphemeralWebBrowserSession = false
            webSession = session
            if !session.start(), answered.claim() { continuation.resume(throwing: NextendoError.cancelled) }
        }
    }

    private static func problem(_ error: Error) -> NextendoError? {
        if let error = error as? NextendoError { return error == .cancelled ? nil : error }
        if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin { return nil }
        return .network(error.localizedDescription)
    }

    // MARK: The game catalog

    /// Reads Nextendo's signed game catalog while online play is on: once, again when it expires, and at most every five minutes after a failure
    /// unless the person asks (`force`, Try Again).
    func loadCatalog(force: Bool = false) async {
        guard isOn, !readOnly else { return }
        if let catalog, catalog.expires > Date() { return }
        if let catalogLoad {
            await catalogLoad.value
            return
        }
        if !force, catalogProblem != nil, let catalogTried, Date().timeIntervalSince(catalogTried) < 300 { return }
        let client = NextendoClient(clientID: clientID ?? "", send: send)
        let task = Task {
            do {
                catalog = try await client.catalog()
                catalogProblem = nil
            } catch {
                catalogProblem = Self.problem(error)
            }
        }
        catalogLoad = task
        catalogTried = Date()
        await task.value
        catalogLoad = nil
    }

    /// Whether Nextendo takes this game at the version this Mac has; nil while online play is off or the catalog is not read.
    func availability(of game: Game) -> NextendoAvailability? {
        guard isOn, let catalog, let titleID = game.titleId else { return nil }
        return catalog.availability(titleID: titleID, version: game.displayVersion, guideVersion: game.nextendoVersion)
    }
}

/// The first of the sign-in window's answer and a start that failed: a continuation is resumed once.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return false }
        done = true
        return true
    }
}

/// The window the sign-in sheet attaches to: Studio's own.
private final class SignInPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first ?? ASPresentationAnchor() }
    }
}

// MARK: - In the person's words

extension NextendoError {
    var message: String {
        switch self {
        case .notConfigured: String(localized: "This version of AetherNX is not registered with Nextendo yet, so it cannot sign in.")
        case .cancelled: String(localized: "The sign-in was closed.")
        case .declined: String(localized: "Nextendo did not sign you in: the access was not allowed.")
        case .refused(let why): String(localized: "Nextendo did not sign you in (\(why)).")
        case .stateMismatch: String(localized: "The answer from Nextendo was for another sign-in. Sign in again.")
        case .signedOut: String(localized: "Nextendo ended this sign-in. Sign in again.")
        case .missingScope: String(localized: "This sign-in does not allow online play. Sign in again and allow it.")
        case .appRefused(let why): String(localized: "Nextendo does not accept AetherNX right now (\(why)).")
        case .rateLimited: String(localized: "Nextendo asks to wait a little before trying again.")
        case .unavailable: String(localized: "Nextendo Network is not answering right now. Try again later.")
        case .badResponse: String(localized: "Nextendo sent an answer AetherNX does not understand.")
        case .untrustedCatalog: String(localized: "Nextendo's list of games did not pass its signature check, so AetherNX does not use it.")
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
    /// One short line, for the game's Online fact and the Online pane's list of games.
    var summary: String {
        switch self {
        case .ready: String(localized: "Nextendo takes this version")
        case .needsVersion(let version): String(localized: "Nextendo takes version \(version)")
        case .paused: String(localized: "Paused on Nextendo")
        case .unsupported: String(localized: "Needs a newer AetherNX")
        case .notListed: String(localized: "Not on Nextendo")
        }
    }
}
