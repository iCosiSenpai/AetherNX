import CryptoKit
import Foundation
import Security

// Nextendo Network, the community online service AetherNX signs in to (docs/online.md). Every route, field and rule here comes from Nextendo's
// public integration guide; none of its code is used. This file shows nothing and opens no window: each game app on the iPhone and iPad signs in
// with it (GameOnline.swift), and Studio compiles it too for the Mac (studio/build.sh, NextendoAccount.swift). It is the engine's, under the MIT
// license, since the maintainer moved it out of the apps on 2026-11-29 so that every game can sign in by itself. Nothing here talks to Nintendo,
// and nothing calls it before the person turns online play on.

enum Nextendo {
    static let site = URL(string: "https://nextendo.network")!
    /// The redirect AetherNX registers on Nextendo's developer portal. One custom scheme serves the Mac and the iPhone with one registration:
    /// once an app registers a loopback redirect, Nextendo refuses every other kind for it.
    static let callbackScheme = "aethernx"
    static let redirectURI = "aethernx://oauth/callback"
    /// What a sign-in asks for: the game token (game.matchmaking), who the player is, their friends, and the presence AetherNX will publish.
    static let scopes = "game.matchmaking identity friends presence"
    /// The key that signs Nextendo's game catalog (Ed25519, raw, base64), and its name in the catalog's envelope.
    static let catalogKeyID = "catalog-key-1"
    static let catalogKey = "xI+atR6VesrCH89ZDZD4t3WQLcYOFEhk5F0HLMzgWk4="
    /// What this build can do of what a catalog entry may require; an entry that needs anything else is `unsupported`.
    static let capabilities: Set<String> = ["versions.exact.v1"]

    /// A client ID as the developer portal gives it: nxc_, then letters, digits, - or _. It is public: a sign-in with PKCE needs no secret.
    static func isClientID(_ id: String) -> Bool {
        id.hasPrefix("nxc_") && id.count > 4 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// Random bytes from the system's secure generator, base64url: 32 bytes give the 43 characters PKCE asks of a verifier.
    static func randomString(bytes: Int = 32) -> String {
        base64url(SymmetricKey(size: SymmetricKeySize(bitCount: bytes * 8)).withUnsafeBytes { Data($0) })
    }

    /// The same version when their numbers match: 1.8 and 1.8.0 are one version. Text that is not numbers is compared as written.
    static func sameVersion(_ a: String, _ b: String) -> Bool {
        func numbers(_ version: String) -> [Int]? {
            let parts = version.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
            var out = parts.compactMap { $0 }
            while out.count > 1, out.last == 0 { out.removeLast() }
            return out
        }
        if let x = numbers(a), let y = numbers(b) { return x == y }
        return a.trimmingCharacters(in: .whitespaces) == b.trimmingCharacters(in: .whitespaces)
    }

    /// A host name as a network configuration may give it: lower-case letters, digits, hyphens and dots, in labels of 63 at most.
    static func isHostName(_ name: String) -> Bool {
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        return name.count <= 253 && labels.count >= 2 && labels.allSatisfy { label in
            (1...63).contains(label.count) && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
        }
    }

    /// What a game needs in its environment to play online (docs/frontends.md, Online play): the engine reads these at its start. The game
    /// token is secret: it goes into the environment of the game's process and nowhere else, never into a file, a log or a command line.
    static func gameEnvironment(token: NextendoGameToken, network: NextendoNetworkConfig, rootsFile: String, version: String?) -> [String: String] {
        var environment = ["DM_ONLINE": "nextendo", "DM_NEXTENDO_TOKEN": token.token, "DM_NEXTENDO_PID": String(token.pid),
                           "DM_NEXTENDO_SERVER": network.serverHost, "DM_NEXTENDO_CA": rootsFile]
        if let name = token.username, !name.isEmpty { environment["DM_NEXTENDO_NAME"] = name }
        if let nat = network.natHost { environment["DM_NEXTENDO_NAT"] = nat }
        if let version, !version.isEmpty { environment["DM_NEXTENDO_VERSION"] = version }
        return environment
    }

    /// An ISO 8601 time as Nextendo writes it, with or without fractions of a second (2026-11-29T06:29:20.381129Z).
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        return ISO8601DateFormatter().date(from: text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression))
    }
}

/// What can go wrong, in no one's words: the app that shows it says it in the person's language.
enum NextendoError: Error, Equatable, Sendable {
    /// This build carries no client ID: AetherNX is not registered with Nextendo yet.
    case notConfigured
    /// The person closed the sign-in window.
    case cancelled
    /// The person said no on Nextendo's consent screen.
    case declined
    /// Nextendo's sign-in or token route answered with another OAuth error (`invalid_client`, `invalid_request`, …).
    case refused(String)
    /// A redirect that answers another sign-in than the one in progress.
    case stateMismatch
    /// The sign-in is no longer good (expired, revoked by the player, the account closed): sign in again.
    case signedOut
    /// The sign-in did not give game.matchmaking, so there is no game token.
    case missingScope
    /// Nextendo refuses the app itself (`app_suspended`, `app_blocked`, or a client ID it does not know).
    case appRefused(String)
    /// Too many requests: wait the seconds Nextendo gives, when it gives them.
    case rateLimited(TimeInterval?)
    /// Nextendo's servers do not answer as they should right now (5xx).
    case unavailable
    case badResponse
    /// The game catalog's key, signature or document does not check out, or its time is over: it is not used.
    case untrustedCatalog
    /// No connection, in the system's own words.
    case network(String)
}

// MARK: - Signing in

/// One sign-in: the PKCE pair (RFC 7636, S256) and the state that ties Nextendo's answer to this request. Both stay in memory for that sign-in only.
struct NextendoAuthorization: Sendable {
    let verifier: String
    let state: String

    init(verifier: String = Nextendo.randomString(), state: String = Nextendo.randomString(bytes: 16)) {
        self.verifier = verifier
        self.state = state
    }

    var challenge: String { Nextendo.base64url(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    /// Nextendo's own sign-in and consent page, for the system's sign-in window: the password goes to Nextendo, never through AetherNX.
    func url(clientID: String, site: URL = Nextendo.site) -> URL {
        var components = URLComponents(url: site.appending(path: "api/oauth/authorize"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Nextendo.redirectURI),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "scope", value: Nextendo.scopes),
            URLQueryItem(name: "state", value: state),
        ]
        return components.url!
    }

    /// The authorization code in the redirect Nextendo sent back, once it answers this request.
    func code(from callback: URL) throws -> String {
        guard callback.scheme == Nextendo.callbackScheme, let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems else {
            throw NextendoError.badResponse
        }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") { throw error == "access_denied" ? NextendoError.declined : NextendoError.refused(error) }
        guard value("state") == state else { throw NextendoError.stateMismatch }
        guard let code = value("code"), !code.isEmpty else { throw NextendoError.badResponse }
        return code
    }
}

/// The tokens a sign-in gives: the access token lasts an hour, the refresh token 30 days and is replaced at each renewal.
struct NextendoTokens: Codable, Equatable, Sendable {
    var access: String
    var refresh: String
    var expires: Date
    var scope: String

    /// Good for at least another minute.
    func isFresh(at now: Date) -> Bool { expires.timeIntervalSince(now) > 60 }

    var allowsOnlinePlay: Bool { scope.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "+" }).contains("game.matchmaking") }
}

/// Who signed in (GET /api/oauth/userinfo with identity).
struct NextendoProfile: Codable, Equatable, Sendable {
    var pid: Int64?
    var username: String?
    var displayName: String?
    var friendCode: String?

    init(pid: Int64? = nil, username: String? = nil, displayName: String? = nil, friendCode: String? = nil) {
        self.pid = pid
        self.username = username
        self.displayName = displayName
        self.friendCode = friendCode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pid = (try? c.decodeIfPresent(Int64.self, forKey: .pid)) ?? (try? c.decodeIfPresent(String.self, forKey: .pid)).flatMap { Int64($0) }
        username = try? c.decodeIfPresent(String.self, forKey: .username)
        displayName = try? c.decodeIfPresent(String.self, forKey: .displayName)
        friendCode = try? c.decodeIfPresent(String.self, forKey: .friendCode)
    }

    private enum CodingKeys: String, CodingKey { case pid, username, displayName, friendCode }

    /// The name the player chose to show, else their user name.
    var name: String { [displayName, username].compactMap { $0 }.first { !$0.isEmpty } ?? "" }
}

/// The game token (nx2): what a game sends to Nextendo's game servers, inside the id token the system builds. It lasts 24 hours, opens nothing
/// of the account but its status, and is kept in memory only. `pid` is the account the game sees (its network service account), `username`
/// the nickname other players see.
struct NextendoGameToken: Equatable, Sendable {
    var token: String
    var expires: Date
    var pid: Int64
    var username: String?
}

/// Where a game's own connections go, and what they are checked against (GET /api/developers/network-config): `serverHost` takes the
/// redirected Nintendo names, `natHost` the NAT test's second address and the hosts Nextendo names for it, and `caPEM` holds the roots that TLS
/// to a redirected name is verified against, in the engine's own store and never the system's.
struct NextendoNetworkConfig: Equatable, Sendable {
    var serverHost: String
    var natHost: String?
    var caPEM: String
}

/// Whether the account can play online now (GET /api/online-status with the game token). `reason` when it cannot: unknown, disabled, suspended,
/// unverified (the e-mail address), discord_unlinked, elsewhere (online on another device).
struct NextendoOnlineStatus: Decodable, Equatable, Sendable {
    var allow: Bool
    var reason: String?
}

/// What a sign-in leaves on this device: the tokens, and who they belong to.
struct NextendoSession: Codable, Equatable, Sendable {
    var tokens: NextendoTokens
    var profile: NextendoProfile?
}

protocol NextendoSessionStore: AnyObject {
    func load() -> NextendoSession?
    /// nil forgets it.
    func save(_ session: NextendoSession?)
    /// The last save did not reach the store (the Keychain refused it): the session lasts until the app quits, and the app says so.
    var saveFailed: Bool { get }
}

extension NextendoSessionStore {
    var saveFailed: Bool { false }
}

final class MemoryNextendoSessionStore: NextendoSessionStore {
    private var session: NextendoSession?
    init(_ session: NextendoSession? = nil) { self.session = session }
    func load() -> NextendoSession? { session }
    func save(_ session: NextendoSession?) { self.session = session }
}

/// The Security calls the Keychain store makes: the system's, or a check's own.
struct KeychainCalls: Sendable {
    var copy: @Sendable (_ query: [String: Any]) -> (OSStatus, Data?)
    var add: @Sendable (_ attributes: [String: Any]) -> OSStatus
    var update: @Sendable (_ query: [String: Any], _ changes: [String: Any]) -> OSStatus
    var delete: @Sendable (_ query: [String: Any]) -> OSStatus

    static let system = KeychainCalls(
        copy: { query in
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            return (status, item as? Data)
        },
        add: { SecItemAdd($0 as CFDictionary, nil) },
        update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
        delete: { SecItemDelete($0 as CFDictionary) })
}

/// The session in the Keychain of this device only: never in iCloud Keychain, preferences or logs. Its service name carries the app's bundle ID,
/// so a test copy of the app with an ID of its own never reads or replaces the real app's; a program with no bundle ID uses no Keychain item.
/// It goes to the data protection keychain (the iOS kind, with a protection class), and on a Mac to the file keychain only while the app may not
/// use that one: a Mac app needs an application identifier from a provisioning profile for it, which a Developer ID or an ad-hoc build does not
/// have (errSecMissingEntitlement). An item the file keychain kept is moved over once the other one takes it.
final class KeychainNextendoSessionStore: NextendoSessionStore {
    private let service: String
    private let keychain: KeychainCalls
    /// What the Keychain would not take (a build with no signature may get none): kept while the app runs, so the sign-in still works until then.
    private var unsaved: MemoryNextendoSessionStore?
    private(set) var saveFailed = false
    /// Whether the data protection keychain takes this app's items: nil until it was asked.
    private(set) var usesDataProtection: Bool?

    init(bundleID: String, keychain: KeychainCalls = .system) {
        service = bundleID + ".nextendo"
        self.keychain = keychain
    }

    private func query(dataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "session"]
        if dataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    /// The data protection keychain answered: false when it refused this app (no entitlement), and from then on the file keychain is used.
    private func dataProtection(_ status: OSStatus) -> Bool {
        if usesDataProtection == nil { usesDataProtection = status != errSecMissingEntitlement }
        return usesDataProtection == true
    }

    private func read(dataProtection: Bool) -> (OSStatus, NextendoSession?) {
        var query = query(dataProtection: dataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = keychain.copy(query)
        return (status, data.flatMap { try? JSONDecoder().decode(NextendoSession.self, from: $0) })
    }

    func load() -> NextendoSession? {
        if let unsaved { return unsaved.load() }
        if usesDataProtection != false {
            let (status, session) = read(dataProtection: true)
            if dataProtection(status) {
                if let session { return session }
                #if os(macOS)
                // A sign-in an earlier version kept in the file keychain: moved into this one, then removed there
                let (_, kept) = read(dataProtection: false)
                if let kept {
                    save(kept)
                    if !saveFailed { _ = keychain.delete(query(dataProtection: false)) }
                }
                return kept
                #else
                return nil
                #endif
            }
        }
        return read(dataProtection: false).1
    }

    /// Replaces the item in place (SecItemUpdate), or adds it when there is none: the saved sign-in is never deleted before its successor is
    /// kept, so a refused write leaves the last good one, and `saveFailed` says so. nil deletes it, in both keychains.
    func save(_ session: NextendoSession?) {
        unsaved = nil
        saveFailed = false
        guard let session, let data = try? JSONEncoder().encode(session) else {
            if usesDataProtection != false { _ = dataProtection(keychain.delete(query(dataProtection: true))) }
            #if os(macOS)
            _ = keychain.delete(query(dataProtection: false))
            #endif
            return
        }
        var status = write(data, dataProtection: usesDataProtection != false)
        if usesDataProtection == nil || status == errSecMissingEntitlement, !dataProtection(status) {
            status = write(data, dataProtection: false)
        }
        if status != errSecSuccess {
            unsaved = MemoryNextendoSessionStore(session)
            saveFailed = true
        }
    }

    private func write(_ data: Data, dataProtection: Bool) -> OSStatus {
        let query = query(dataProtection: dataProtection)
        var status = keychain.update(query, [kSecValueData as String: data])
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "AetherNX: Nextendo Network sign-in"
            if dataProtection { item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly }
            status = keychain.add(item)
        }
        return status
    }
}

// MARK: - The routes

/// Nextendo's routes as AetherNX uses them. Each request names the app (X-Nextendo-Client-Id) and goes through an ephemeral session: no
/// cookie, no cache on disk. A token is sent only in the Authorization header, never in a URL. `send` is the network, or a test's answers.
struct NextendoClient: Sendable {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    let clientID: String
    let site: URL
    let send: Send
    let now: @Sendable () -> Date

    init(clientID: String, site: URL = Nextendo.site, send: @escaping Send = { try await NextendoClient.network($0) },
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.clientID = clientID
        self.site = site
        self.send = send
        self.now = now
    }

    static let urlSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30   // the default is a week: a server that trickles must not hold a Play or a sign-in for long
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    static func network(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await urlSession.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw NextendoError.badResponse }
            return (data, http)
        } catch let error as URLError {
            throw NextendoError.network(error.localizedDescription)
        }
    }

    /// The tokens for the code of a sign-in (POST /api/oauth/token, authorization_code, with the PKCE verifier).
    func exchange(code: String, verifier: String) async throws -> NextendoTokens {
        let data = try await call(request("api/oauth/token", form: [("grant_type", "authorization_code"), ("client_id", clientID), ("code", code),
                                                                    ("code_verifier", verifier), ("redirect_uri", Nextendo.redirectURI)]))
        return try tokens(from: data, previous: nil)
    }

    /// New tokens for ones whose hour is over. The refresh token they carry replaces the old one, which no longer works.
    func refreshed(_ tokens: NextendoTokens) async throws -> NextendoTokens {
        let data = try await call(request("api/oauth/token", form: [("grant_type", "refresh_token"), ("client_id", clientID), ("refresh_token", tokens.refresh)]))
        return try self.tokens(from: data, previous: tokens)
    }

    /// Signs the player out of AetherNX at Nextendo: every token of this app for them stops working. Nextendo always answers 200; no answer is
    /// needed for the sign-out to stand on this device.
    func revoke(_ tokens: NextendoTokens) async {
        _ = try? await call(request("api/oauth/revoke", form: [("token", tokens.refresh), ("client_id", clientID)]))
    }

    func profile(access: String) async throws -> NextendoProfile {
        let data = try await call(request("api/oauth/userinfo", bearer: access))
        return try decode(NextendoProfile.self, data)
    }

    /// A game token (GET /api/nex-token), with the account it belongs to. Nextendo takes 20 a minute at most: ask once and keep it for its 24 hours.
    func gameToken(access: String) async throws -> NextendoGameToken {
        struct Answer: Decodable {
            var nexToken: String
            var expiresIn: Double?
            var pid: Int64?
            var username: String?

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                nexToken = try c.decode(String.self, forKey: .nexToken)
                expiresIn = try? c.decodeIfPresent(Double.self, forKey: .expiresIn)
                pid = (try? c.decodeIfPresent(Int64.self, forKey: .pid)) ?? (try? c.decodeIfPresent(String.self, forKey: .pid)).flatMap { Int64($0) }
                username = try? c.decodeIfPresent(String.self, forKey: .username)
            }

            private enum CodingKeys: String, CodingKey { case nexToken, expiresIn, pid, username }
        }
        let data = try await call(request("api/nex-token", bearer: access), forbidden: .missingScope)
        let answer = try decode(Answer.self, data)
        // Opaque, but one word of printable ASCII that starts nx2., as the engine takes it (an environment variable it places in the id token)
        guard answer.nexToken.hasPrefix("nx2."), answer.nexToken.utf8.allSatisfy({ (0x21..<0x7f).contains($0) }), let pid = answer.pid, pid > 0 else {
            throw NextendoError.badResponse
        }
        return NextendoGameToken(token: answer.nexToken, expires: now().addingTimeInterval(answer.expiresIn ?? 86_400), pid: pid, username: answer.username)
    }

    /// What the player's friends see (POST /api/presence, scope presence): status 0 offline, 1 online, 2 in a game, with the game's title ID.
    /// Nextendo shows a player offline 90 seconds after the last one.
    func publishPresence(access: String, status: Int, titleID: String?) async throws {
        struct Body: Encodable {
            var status: Int
            var appID: String?
            var platform = "emulator"
            private enum CodingKeys: String, CodingKey { case status, appID = "app_id", platform }
        }
        let body = try JSONEncoder().encode(Body(status: status, appID: titleID?.lowercased()))
        _ = try await call(request("api/presence", bearer: access, json: body))
    }

    /// Marks this device as connected on the player's account page while a game plays online (POST /api/nex-session, with the game token).
    func markSession(gameToken: String) async throws {
        _ = try await call(request("api/nex-session", bearer: gameToken, json: Data("{}".utf8)))
    }

    /// Where the game's connections go and the roots they are checked against, asked with the access token.
    func networkConfig(access: String) async throws -> NextendoNetworkConfig {
        struct Answer: Decodable { var serverHost: String?; var natHost: String?; var caPem: String? }
        let data = try await call(request("api/developers/network-config", bearer: access))
        let answer = try decode(Answer.self, data)
        guard let server = answer.serverHost, Nextendo.isHostName(server), answer.natHost.map(Nextendo.isHostName) ?? true,
              let roots = answer.caPem, roots.contains("-----BEGIN CERTIFICATE-----") else { throw NextendoError.badResponse }
        return NextendoNetworkConfig(serverHost: server, natHost: answer.natHost, caPEM: roots)
    }

    func onlineStatus(gameToken: String) async throws -> NextendoOnlineStatus {
        let data = try await call(request("api/online-status", bearer: gameToken))
        return try decode(NextendoOnlineStatus.self, data)
    }

    /// The signed game catalog, checked (NextendoCatalog.init(verifying:)).
    func catalog() async throws -> NextendoCatalog {
        let data = try await call(request("service-catalog/v1/game-catalog"))
        return try NextendoCatalog(verifying: data, now: now())
    }

    // MARK: Requests and answers

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    func request(_ path: String, bearer: String? = nil, form: [(String, String)]? = nil, json: Data? = nil) -> URLRequest {
        var request = URLRequest(url: site.appending(path: path))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !clientID.isEmpty { request.setValue(clientID, forHTTPHeaderField: "X-Nextendo-Client-Id") }
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if let form {
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(Self.formEncoded(form).utf8)
        } else if let json {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = json
        }
        return request
    }

    static func formEncoded(_ fields: [(String, String)]) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encoded(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "" }
        return fields.map { "\(encoded($0.0))=\(encoded($0.1))" }.joined(separator: "&")
    }

    /// The body of a 2xx answer; any other status as the error it means. `forbidden` is what a 403 with no `code` means on this route.
    func call(_ request: URLRequest, forbidden: NextendoError = .appRefused("forbidden")) async throws -> Data {
        struct Refusal: Decodable { var error: String?; var code: String? }
        let (data, http) = try await send(request)
        let refusal = { try? Self.decoder.decode(Refusal.self, from: data) }
        switch http.statusCode {
        case 200..<300:
            return data
        case 400:
            let error = refusal()?.error ?? "invalid_request"
            throw error == "invalid_grant" ? NextendoError.signedOut : NextendoError.refused(error)
        case 401:
            // RFC 6749 §5.2: a token route answers a client it does not take with 401 invalid_client. That is the app refused, not the
            // person's sign-in ended, and it must not sign them out
            if refusal()?.error == "invalid_client" { throw NextendoError.appRefused("invalid_client") }
            throw NextendoError.signedOut
        case 403:
            if let code = refusal()?.code, !code.isEmpty { throw NextendoError.appRefused(code) }
            throw forbidden
        case 429:
            throw NextendoError.rateLimited(http.value(forHTTPHeaderField: "Retry-After").flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) })
        case 500...:
            throw NextendoError.unavailable
        default:
            throw NextendoError.badResponse
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try Self.decoder.decode(type, from: data) } catch { throw NextendoError.badResponse }
    }

    private func tokens(from data: Data, previous: NextendoTokens?) throws -> NextendoTokens {
        struct Answer: Decodable { var accessToken: String; var refreshToken: String?; var expiresIn: Double?; var scope: String? }
        let answer = try decode(Answer.self, data)
        guard !answer.accessToken.isEmpty, let refresh = answer.refreshToken ?? previous?.refresh, !refresh.isEmpty else { throw NextendoError.badResponse }
        return NextendoTokens(access: answer.accessToken, refresh: refresh, expires: now().addingTimeInterval(answer.expiresIn ?? 3600),
                              scope: answer.scope ?? previous?.scope ?? Nextendo.scopes)
    }
}

// MARK: - The game catalog

/// Which games Nextendo's servers take, and at which version: each takes one version only, the one its servers speak. The catalog comes in an
/// envelope, {key_id, payload, signature}: the payload is base64 JSON, signed with Ed25519 by `Nextendo.catalogKey`, and it says until when it is
/// good. One whose key, signature, kind of document or time does not check out is not used.
struct NextendoCatalog: Equatable, Sendable {
    struct Game: Decodable, Equatable, Sendable {
        var titleIds: [String]
        var name: String?
        var enabled: Bool?
        /// nex, npln, demonware, ubisoft; nil for a game with no online service of its own.
        var service: String?
        var requiredCapabilities: [String]?
        var versions: Versions?
        var dlc: DLC?
        var notes: String?

        private enum CodingKeys: String, CodingKey {
            case titleIds, name, enabled, service = "protocol", requiredCapabilities, versions, dlc, notes
        }
    }

    struct Versions: Decodable, Equatable, Sendable {
        var policy: String?
        var accepted: [String]?
        var recommended: String?
    }

    /// Add-ons a game needs online, as Nextendo has them so far (a count; the add-ons themselves are not named yet).
    struct DLC: Decodable, Equatable, Sendable {
        var reportedRequiredCount: Int?
        var verification: String?
    }

    var revision: String?
    var issued: Date?
    var expires: Date
    var games: [Game]

    init(revision: String? = nil, issued: Date? = nil, expires: Date, games: [Game]) {
        self.revision = revision
        self.issued = issued
        self.expires = expires
        self.games = games
    }

    init(verifying envelope: Data, key: String = Nextendo.catalogKey, keyID: String = Nextendo.catalogKeyID, now: Date) throws {
        struct Envelope: Decodable { var keyId: String; var payload: String; var signature: String }
        struct Payload: Decodable {
            var revision: String?
            var games: [NextendoLenient<Game>]
            var documentType: String?
            var schemaVersion: Int?
            var issuedAt: String?
            var expiresAt: String?

            private enum CodingKeys: String, CodingKey { case revision, games, documentType, schemaVersion, issuedAt, expiresAt }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                revision = (try? c.decodeIfPresent(String.self, forKey: .revision)) ?? (try? c.decodeIfPresent(Int.self, forKey: .revision)).map { String($0) }
                games = try c.decode([NextendoLenient<Game>].self, forKey: .games)
                documentType = try c.decodeIfPresent(String.self, forKey: .documentType)
                schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion)
                issuedAt = try c.decodeIfPresent(String.self, forKey: .issuedAt)
                expiresAt = try c.decodeIfPresent(String.self, forKey: .expiresAt)
            }
        }
        guard let outer = try? NextendoClient.decoder.decode(Envelope.self, from: envelope), outer.keyId == keyID,
              let keyData = Data(base64Encoded: key), let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let payload = Data(base64Encoded: outer.payload, options: .ignoreUnknownCharacters),
              let signature = Data(base64Encoded: outer.signature, options: .ignoreUnknownCharacters),
              publicKey.isValidSignature(signature, for: payload) else { throw NextendoError.untrustedCatalog }
        guard let document = try? NextendoClient.decoder.decode(Payload.self, from: payload), document.documentType == "game_catalog",
              document.schemaVersion == 1, let expires = Nextendo.date(document.expiresAt), expires > now else { throw NextendoError.untrustedCatalog }
        self.init(revision: document.revision, issued: Nextendo.date(document.issuedAt), expires: expires, games: document.games.compactMap(\.value))
    }

    /// The catalog's entry for a game, by base title ID in any case; else, for a game the integration guide opens at one version (`guideVersion`: its
    /// profile's nextendo_version, dm/games/README.md), the entry the guide describes. The guide's games are Switch 2 games, on NPLN.
    func entry(for titleID: String, guideVersion: String? = nil) -> Game? {
        let id = titleID.lowercased()
        if let game = games.first(where: { $0.titleIds.contains { $0.lowercased() == id } }) { return game }
        guard let version = guideVersion?.trimmingCharacters(in: .whitespaces), !version.isEmpty else { return nil }
        return Game(titleIds: [id], name: nil, enabled: true, service: "npln", requiredCapabilities: ["versions.exact.v1"],
                    versions: Versions(policy: "exact", accepted: [version], recommended: version), dlc: nil, notes: nil)
    }

    /// Whether Nextendo takes this game at this version. `version` is the game's own (its newest update's), nil while AetherNX has not read it;
    /// `guideVersion` is the profile's nextendo_version, for a game the catalog does not list.
    func availability(titleID: String, version: String?, guideVersion: String? = nil) -> NextendoAvailability {
        guard let game = entry(for: titleID, guideVersion: guideVersion) else { return .notListed }
        guard game.enabled != false else { return .paused }
        guard Set(game.requiredCapabilities ?? []).isSubset(of: Nextendo.capabilities) else { return .unsupported }
        guard let versions = game.versions, let policy = versions.policy else { return .ready }
        guard policy == "exact" else { return .unsupported }
        let accepted = versions.accepted ?? []
        guard let wanted = versions.recommended ?? accepted.last else { return .ready }
        if let version, (accepted.isEmpty ? [wanted] : accepted).contains(where: { Nextendo.sameVersion($0, version) }) { return .ready }
        return .needsVersion(wanted)
    }
}

enum NextendoAvailability: Equatable, Sendable {
    /// Nextendo takes this game at this version.
    case ready
    /// Nextendo takes this version of the game only; the game's is another, or not known yet.
    case needsVersion(String)
    /// In the catalog, but not open now.
    case paused
    /// Needs something of a client this build cannot do yet.
    case unsupported
    case notListed
}

/// A value that decodes as nil instead of failing the list around it: one catalog entry of an unknown shape costs that entry only.
struct NextendoLenient<Value: Decodable>: Decodable {
    var value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
