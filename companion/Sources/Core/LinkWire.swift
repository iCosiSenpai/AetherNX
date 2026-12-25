import CryptoKit
import Foundation

// The live link between AetherNX Studio on the Mac and the companion (docs/companion.md, How it talks to the Mac): the lines that go over it and
// the keys that protect it. Studio compiles this file too (studio/build.sh takes it from here), so both ends read one format. Nothing here opens
// a connection: LinkTransport.swift does, for MacLink.swift on the phone and studio/Sources/CompanionServer.swift on the Mac.

enum LinkWire {
    /// The Bonjour service Studio advertises and the companion looks for.
    static let serviceType = "_aethernx._tcp"
    /// The format this build speaks. The phone names its own in `hello` and `pair`; the Mac refuses one it does not speak (`refused`, `why: format`).
    /// Format 2: a code of 16 symbols, a key of its own for each phone, and TLS with an ephemeral key exchange (docs/companion.md).
    static let format = 2
    /// No line is longer: one that is ends the connection.
    static let maxLine = 64 * 1024
    /// How long the code the Mac shows stays good, and how many failed tries it survives.
    static let codeLifetime: TimeInterval = 120
    static let codeTries = 5
    /// The service's TXT record: the format, the Mac's tag of the day (`macTag`: a renamed Mac is still the paired one), and `1` while it shows
    /// a code. A Mac with no paired phone gives no tag.
    static let txtFormat = "v"
    static let txtMac = "id"
    static let txtPairing = "pair"

    /// What the service says of the Mac's own ID: 16 hex digits of an HMAC of the day (UTC) keyed by the ID, so the service shows another value
    /// each day and the same Mac is not followed from one network or day to the next by anyone who never paired with it. A phone that paired
    /// knows the ID (the `paired` and `hello` lines carry it, inside the link) and finds its Mac by it (`macTagMatches`). The ID itself is never
    /// on the network: a Studio older than this showed it as it is, and `macTagMatches` still takes that.
    static func macTag(id: String, day: Int) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: Data("AetherNX Companion mac tag \(day)".utf8), using: SymmetricKey(data: Data(id.utf8)))
        return Data(code).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The day `macTag` takes: whole days since 1970 in UTC, the same on every device whatever its time zone.
    static func day(of date: Date) -> Int { Int((date.timeIntervalSince1970 / 86_400).rounded(.down)) }

    /// Whether a service's tag is the Mac of this ID: the tag of the day before, of the day, or of the day after, for clocks a little apart and a
    /// service made just before midnight; or the ID itself, as an older Studio gave it.
    static func macTagMatches(_ tag: String, id: String, at date: Date) -> Bool {
        guard !tag.isEmpty, !id.isEmpty else { return false }
        if LinkKeys.same(tag, id) { return true }
        let today = day(of: date)
        return (today - 1...today + 1).contains { LinkKeys.same(macTag(id: id, day: $0), tag) }
    }
}

/// The QR code the Mac shows beside its pairing code (docs/companion.md, Pairing by QR). It carries what the typed code gives, and the Mac's
/// name as its service shows it, so a phone looks for that Mac and no other. It does not carry the Mac's ID: a photo of the code must not
/// give the day tags the service is followed by. The URL opens AetherNX Companion from the system Camera too; the phone asks before it pairs.
enum LinkPairingLink {
    static let scheme = "aethernx-companion"
    static let host = "pair"
    /// The version in the URL: a phone reads only the version it speaks, and says so for another.
    static let version = "2"

    /// What a scanned or opened code says: the code and the Mac's name, until when it is good (the Mac's clock).
    struct Offer: Equatable {
        var code: String
        var mac: String
        var until: Date
    }

    enum Reading: Equatable {
        case offer(Offer)
        /// The code's two minutes have passed: a new one is shown on the Mac.
        case expired(Offer)
        /// An AetherNX code of another version of the link.
        case otherVersion
        /// Not an AetherNX pairing code at all.
        case foreign

        var isExpired: Bool {
            if case .expired = self { return true }
            return false
        }
    }

    /// The URL the Mac draws as its QR code: `aethernx-companion://pair?v=2&code=…&mac=…&until=…` (seconds since 1970).
    static func url(code: String, mac: String, until: Date) -> String {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = host
        parts.queryItems = [URLQueryItem(name: "v", value: version), URLQueryItem(name: "code", value: code),
                            URLQueryItem(name: "mac", value: mac), URLQueryItem(name: "until", value: String(Int(until.timeIntervalSince1970)))]
        return parts.url?.absoluteString ?? ""
    }

    /// Reads a scanned or opened URL. The code must be 16 symbols of the code's alphabet in canonical form, and the Mac's name 1 to 64
    /// characters without control characters.
    static func read(_ text: String, at now: Date = Date()) -> Reading {
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == scheme, parts.host == host else { return .foreign }
        let query = Dictionary(parts.queryItems?.compactMap { item in item.value.map { (item.name, $0) } } ?? [], uniquingKeysWith: { first, _ in first })
        guard let v = query["v"] else { return .foreign }
        guard v == version else { return .otherVersion }
        guard let code = query["code"], code.count == LinkKeys.codeLength, LinkKeys.code(typed: code) == code,
              let mac = query["mac"], !mac.isEmpty, mac.count <= 64,
              !mac.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let seconds = query["until"].flatMap({ Int($0) }) else { return .foreign }
        let offer = Offer(code: code, mac: mac, until: Date(timeIntervalSince1970: TimeInterval(seconds)))
        return now > offer.until ? .expired(offer) : .offer(offer)
    }
}

/// A game the Companion holds, as the phone tells its Mac (`games`).
struct LinkGame: Codable, Equatable, Identifiable, Sendable {
    var titleId: String
    var name: String
    var version: String?
    /// The bytes it takes on the device: its code and files, without what the player made.
    var size: Int64?
    /// It came inside the app (an IPA with games in it): it goes only with the app.
    var fixed: Bool?

    var id: String { titleId }

    /// At most this many in a line, which is 64 KB at most.
    static let limit = 200

    /// What a Mac keeps of a list a phone sent: titles that are titles, each once, names of one line.
    static func checked(_ games: [LinkGame], clean: (String) -> String) -> [LinkGame] {
        var seen: Set<String> = []
        return games.prefix(limit).compactMap { game in
            let title = game.titleId.uppercased()
            guard title.utf8.count == 16, title.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }), seen.insert(title).inserted else { return nil }
            let name = clean(game.name)
            return LinkGame(titleId: title, name: name.isEmpty ? title : name, version: game.version.map(clean), size: game.size.map { max(0, $0) }, fixed: game.fixed)
        }
    }
}

/// One line of the link that is not a build event: a JSON object on a line of its own. From the Mac it has `link` (`hello`, `paired`, `refused`,
/// `job`, `answer`, `remove`); from the phone, `do` (`hello`, `pair`, `install`, `games`, `removed`). A reader ignores the keys it does not know, and a line whose `link` or `do`
/// it does not know, so format 1 can grow by keys and by lines.
struct LinkLine: Codable, Equatable, Sendable {
    /// What the Mac says.
    var link: String?
    /// What the phone asks for.
    var `do`: String?
    var format: Int?
    /// The Mac's own ID, and the phone's: random, made once by each.
    var mac: String?
    var phone: String?
    /// The sender's name, as its owner sees it ("Someone's MacBook Air", "iPhone").
    var name: String?
    /// The Mac app's version.
    var app: String?
    /// `hello`: the token the Mac gave this phone when it paired.
    var token: String?
    /// `pair` and `paired`: each end's X25519 public key, and the link's key and the token sealed for the phone (LinkPairing), all base64.
    var pub: String?
    var box: String?
    /// `job`: the job's ID. `install` and its `answer`: the request's.
    var id: String?
    /// `answer`: the request it answers (`install`).
    var to: String?
    /// `job`: running, succeeded, failed, cancelled. `answer`: asked, started, queued, declined, refused. `removed`: done, absent (it was not there),
    /// newer (installed again since), fixed (it came inside the app), failed.
    var state: String?
    /// `refused`, and an `answer` that is `refused`: unpaired, format, no-game, no-device, no-engine, busy, mac, expired (no one answered on the
    /// Mac in time).
    var why: String?
    /// `job`: install or build, and the build's target (device, mac, ios, ios-slim, xcode).
    var kind: String?
    var target: String?
    var titleId: String?
    /// `job`: the game's name, and the job's title in the Mac's own words and language ("Installing on Someone's iPhone").
    var game: String?
    var title: String?
    /// `job`, once it failed: why, as Studio shows it, and the tools' message by code when they gave one (ToolText.swift), for the phone to show in
    /// its own language.
    var message: String?
    var messageI18n: ToolMessage?
    /// `install`: the asking device's name and kind (iPhone or iPad), for the Mac to find it among the devices it installs on.
    var device: String?
    var deviceKind: String?
    /// `hello` from the Mac: the look it shows, as Studio's theme names it (`applePremium`, `nextGenConsole`, `luxuryGaming`, `neoJapanese`). Optional:
    /// a Mac that sends none is one whose look the phone does not follow (Appearance.swift).
    var theme: String?
    /// `games`: the games the Companion holds, and the bytes free on the device.
    var games: [LinkGame]?
    var free: Int64?
    /// `remove`: when the person asked for it on the Mac, in seconds since 1970. A game installed after that is not the one they meant.
    var time: Double?

    static func mac(_ link: String) -> LinkLine {
        var line = LinkLine()
        line.link = link
        return line
    }

    static func phone(_ action: String) -> LinkLine {
        var line = LinkLine()
        line.`do` = action
        return line
    }

    /// The line's text, without its newline: sorted keys, so the same line is the same bytes.
    func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(self)) ?? Data("{}".utf8), as: UTF8.self)
    }
}

/// What a line is: an event of the build or install script, forwarded as the script wrote it (docs/frontends.md: `stage`, `step`, `progress`,
/// `stage_end`, `say`, …), or one of the link's own lines.
enum LinkMessage {
    case event([String: Any])
    case line(LinkLine)

    /// nil for a line that is not a JSON object, or has none of `ev`, `link` and `do`: a reader skips it.
    static func parse(_ text: String) -> LinkMessage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if object["ev"] is String { return .event(object) }
        guard object["link"] is String || object["do"] is String, let line = try? JSONDecoder().decode(LinkLine.self, from: data) else { return nil }
        return .line(line)
    }
}

/// Cuts what arrives into lines.
struct LineBuffer {
    private var pending = Data()

    /// Adds what arrived and returns the lines it completed, without their newlines and without empty ones. nil once a line is longer than
    /// `LinkWire.maxLine`: the connection is then closed. What is left is copied once per call, not once per line, so many short lines cost
    /// time in proportion to their bytes.
    mutating func append(_ chunk: Data) -> [String]? {
        pending.append(chunk)
        var lines: [String] = []
        var start = pending.startIndex
        while let newline = pending[start...].firstIndex(of: 0x0A) {
            if newline - start > LinkWire.maxLine { return nil }
            if newline > start { lines.append(String(decoding: pending[start..<newline], as: UTF8.self)) }
            start = pending.index(after: newline)
        }
        pending = Data(pending[start...])
        return pending.count > LinkWire.maxLine ? nil : lines
    }
}

/// The link's keys. A pairing connection is protected by a key made from the code the Mac shows; every later connection by a key the Mac made
/// for that phone alone, 32 random bytes it hands over while pairing (LinkPairing), under an identity of its own. Forgetting a phone on the Mac
/// deletes its key there: no other phone holds it, so it opens nothing any more.
enum LinkKeys {
    /// The symbols of a code: Crockford's base32, digits and capitals without I, L, O and U, which read like 1, 1, 0 and V.
    static let codeAlphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    /// 16 symbols of 5 bits: 80 bits. A handshake with a pre-shared key made from a short code can be tried against every code once recorded
    /// or answered by someone in the middle (RFC 4279 §7); 2^80 tries is out of reach, where the million six-digit codes of format 1 were not.
    static let codeLength = 16

    /// The pre-shared key of a pairing connection.
    static func pairingKey(code: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data("AetherNX Companion pairing 2".utf8), using: SymmetricKey(data: Data(code.utf8))))
    }

    /// 16 symbols, each drawn from the system's secure generator (SystemRandomNumberGenerator).
    static func newCode() -> String {
        String((0..<codeLength).map { _ in codeAlphabet[Int.random(in: 0..<codeAlphabet.count)] })
    }

    /// The code in what the person typed: any case, spaces and dashes left out, O read as 0 and I or L as 1; nil when it is not 16 symbols of the code's.
    static func code(typed text: String) -> String? {
        var symbols: [Character] = []
        for character in text.uppercased() where character != " " && character != "-" {
            guard character.isASCII else { return nil }
            let symbol: Character = character == "O" ? "0" : (character == "I" || character == "L") ? "1" : character
            guard codeAlphabet.contains(symbol) else { return nil }
            symbols.append(symbol)
        }
        return symbols.count == codeLength ? String(symbols) : nil
    }

    /// The code as it is shown, in groups of four: 7KQ2-M9XA-B3CD-EF0H.
    static func grouped(_ code: String) -> String {
        stride(from: 0, to: code.count, by: 4).map { start in
            String(code.dropFirst(start).prefix(4))
        }.joined(separator: "-")
    }

    static func randomBytes(_ count: Int) -> Data {
        SymmetricKey(size: SymmetricKeySize(bitCount: count * 8)).withUnsafeBytes { Data($0) }
    }

    static func newKey() -> Data { randomBytes(32) }
    /// The identity a phone's key is named by in the handshake: random, so it says nothing of the phone.
    static func newKeyID() -> String { "aethernx-link-2." + randomBytes(12).map { String(format: "%02x", $0) }.joined() }
    static func newToken() -> String { randomBytes(18).base64EncodedString() }
    static func newID() -> String { UUID().uuidString }

    /// Compares two tokens without stopping at the first byte that differs.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// How the Mac hands a phone that typed its code the phone's own key. Each end makes an X25519 key for this pairing alone, and the key travels
/// sealed under what the two agree on and the code: reading the connection later gives the two public keys and nothing to open the seal with.
enum LinkPairing {
    /// What the phone keeps of a Mac: its own key, the identity the key is named by, and the token that says which phone it is.
    struct Secret: Codable, Equatable, Sendable {
        var key: Data
        var token: String
        var identity: String?
    }

    static func newKey() -> Curve25519.KeyAgreement.PrivateKey { Curve25519.KeyAgreement.PrivateKey() }

    static func seal(_ secret: Secret, mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data, code: String) throws -> Data {
        try ChaChaPoly.seal(JSONEncoder().encode(secret), using: sealingKey(mine: mine, theirs: theirs, code: code)).combined
    }

    static func open(_ box: Data, mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data, code: String) throws -> Secret {
        let plain = try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: box), using: sealingKey(mine: mine, theirs: theirs, code: code))
        return try JSONDecoder().decode(Secret.self, from: plain)
    }

    private static func sealingKey(mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data, code: String) throws -> SymmetricKey {
        let shared = try mine.sharedSecretFromKeyAgreement(with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs))
        return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(code.utf8), sharedInfo: Data("AetherNX Companion link key 2".utf8), outputByteCount: 32)
    }
}
