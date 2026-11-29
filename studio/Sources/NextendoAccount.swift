import AppKit
import AuthenticationServices
import Foundation
import Observation

/// The person's Nextendo Network account in Studio (Settings → Online, docs/online.md), over the routes of companion/Sources/Core/Nextendo.swift.
/// Off until the person turns online play on: until then nothing here reads the Keychain or contacts Nextendo. The sign-in happens on Nextendo's
/// own page, in the system's sign-in window; Studio keeps the tokens it gets back in this Mac's Keychain, and the game token in memory only.
/// Games do not connect yet: the engine's network comes in a later phase (docs/online.md, Plan).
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
    @ObservationIgnored private var renewal: Task<NextendoTokens, Error>?
    @ObservationIgnored private var lastCheck: Date?
    @ObservationIgnored private var catalogLoad: Task<Void, Never>?
    @ObservationIgnored private var catalogTried: Date?
    @ObservationIgnored private var webSession: ASWebAuthenticationSession?
    @ObservationIgnored private let presenter = SignInPresenter()

    init(defaults: UserDefaults = .standard, bundle: Bundle = .main) {
        readOnly = Library.isReadOnly
        self.defaults = defaults
        // A program with no bundle ID (a check, a tool) keeps the sign-in in memory, never in the app's Keychain item
        if !readOnly, let bundleID = bundle.bundleIdentifier {
            store = KeychainNextendoSessionStore(bundleID: bundleID)
        } else {
            store = MemoryNextendoSessionStore()
        }
        let id = defaults.string(forKey: Pref.nextendoClientID) ?? (bundle.object(forInfoDictionaryKey: "AetherNXNextendoClientID") as? String) ?? ""
        clientID = Nextendo.isClientID(id) ? id : nil
        isOn = !readOnly && defaults.bool(forKey: Pref.onlinePlay)
        if isOn { load() }
    }

    var isSignedIn: Bool { session != nil }
    var profile: NextendoProfile? { session?.profile }
    private var client: NextendoClient? { clientID.map { NextendoClient(clientID: $0) } }

    func setOn(_ on: Bool) {
        guard on != isOn, !(on && readOnly) else { return }
        isOn = on
        defaults.set(on, forKey: Pref.onlinePlay)
        if on {
            load()
        } else {
            webSession?.cancel()
            gameToken = nil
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
            save(NextendoSession(tokens: tokens, profile: profile))
            gameToken = nil
            try await check(client)
        } catch {
            problem = Self.problem(error)
        }
    }

    /// Forgets the sign-in on this Mac at once, then asks Nextendo to end it, so its tokens stop working everywhere.
    func signOut() async {
        guard let tokens = session?.tokens else { return }
        save(nil)
        gameToken = nil
        status = nil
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
            problem = Self.problem(error)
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
        let game = try await currentGameToken(client, access: tokens.access)
        status = try await client.onlineStatus(gameToken: game.token)
        problem = nil
    }

    /// The saved tokens, renewed when their hour is over: one renewal at a time, since each one replaces the refresh token. A refused renewal
    /// signs this Mac out.
    private func freshTokens(_ client: NextendoClient) async throws -> NextendoTokens {
        guard let current = session?.tokens else { throw NextendoError.signedOut }
        if current.isFresh(at: Date()) { return current }
        if let renewal { return try await renewal.value }
        let task = Task { try await client.refreshed(current) }
        renewal = task
        defer { renewal = nil }
        do {
            let tokens = try await task.value
            if var session {
                session.tokens = tokens
                save(session)
            }
            return tokens
        } catch NextendoError.signedOut {
            save(nil)
            gameToken = nil
            status = nil
            throw NextendoError.signedOut
        }
    }

    private func currentGameToken(_ client: NextendoClient, access: String) async throws -> NextendoGameToken {
        if let gameToken, gameToken.expires.timeIntervalSinceNow > 300 { return gameToken }
        let token = try await client.gameToken(access: access)
        gameToken = token
        return token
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

    /// Reads Nextendo's signed game catalog while online play is on: once, again when it expires, and at most every five minutes after a failure.
    func loadCatalog() async {
        guard isOn, !readOnly else { return }
        if let catalog, catalog.expires > Date() { return }
        if let catalogLoad {
            await catalogLoad.value
            return
        }
        if catalogProblem != nil, let catalogTried, Date().timeIntervalSince(catalogTried) < 300 { return }
        let client = NextendoClient(clientID: clientID ?? "")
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
        return catalog.availability(titleID: titleID, version: game.displayVersion)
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
