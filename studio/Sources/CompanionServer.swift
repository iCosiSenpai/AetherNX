import CryptoKit
import Foundation
import Network

// The Mac's end of the live link with AetherNX Companion (docs/companion.md, How it talks to the Mac). It listens on the local network, pairs a
// phone that types the code it shows, and sends every connected phone the job Studio runs and the script's events. It knows nothing of the
// app's windows or its library: CompanionLink.swift joins it to them, and companion/tests runs it against the phone's own client. The format and
// the keys are the companion's (companion/Sources/Core/LinkWire.swift, LinkTransport.swift), compiled into Studio as well.

/// An iPhone or iPad paired with this Mac's Studio.
struct PairedPhone: Codable, Equatable, Identifiable, Sendable {
    /// The phone's own ID, random, made once by its companion.
    var id: String
    var name: String
    /// What the phone says in its `hello`, so that removing one phone here ends that phone's access alone.
    var token: String
    var paired: Date
    /// An install it asks for starts without the Mac's own confirmation: the person chose Always Allow for it.
    var installsWithoutAsking: Bool
    /// The key this phone's connections are protected by, made for it alone when it paired, and the identity the handshake names it by. Forget
    /// deletes it with the phone, and the listener no longer takes it: the phone keeps a key that opens nothing.
    var key: Data
    var keyID: String
    /// The device (its UDID) the person allowed this phone's installs on without asking: the one in the alert they answered. Its name says
    /// nothing (iOS gives an app "iPhone" for a name, and two devices can be called "iPhone"), so an install starts without asking only there.
    var installDevice: String? = nil
    /// The games its Companion holds and the bytes free there, as it last said, and when; nil for a Companion that never said (before 2.5.0).
    var games: [LinkGame]? = nil
    var free: Int64? = nil
    var gamesSeen: Date? = nil
    /// The games to take out of its Companion, asked here and not yet done there: sent as soon as it is connected.
    var removals: [Removal]? = nil

    struct Removal: Codable, Equatable, Sendable {
        var id: String
        var titleId: String
        var name: String
        var asked: Date
    }

    func isRemoving(_ title: String) -> Bool { removals?.contains { $0.titleId == title } ?? false }

    /// Whether an install this phone asks for, on `udid`, starts without the Mac's alert.
    func autoInstalls(on udid: String) -> Bool { installsWithoutAsking && installDevice == udid }
}

/// What this Mac keeps of the link: its own ID and the phones, each with its own key. One file, readable by its owner alone.
struct LinkIdentity: Codable, Equatable, Sendable {
    /// 2: a key for each phone. 1 had one key that every phone shared, so a phone removed here still held it.
    static let currentFormat = 2

    var format: Int
    var id: String
    var phones: [PairedPhone]

    static func new() -> LinkIdentity {
        LinkIdentity(format: currentFormat, id: LinkKeys.newID(), phones: [])
    }

    enum Loaded: Equatable {
        case identity(LinkIdentity)
        /// No file: a new identity takes its place.
        case none
        /// A file of a later format, which a newer AetherNX wrote: it is kept aside, never written over.
        case later(Int)
        /// A file that is there but cannot be read as this format's: it is kept aside for a look, and a new identity takes its place.
        case damaged
        /// A file that is there and cannot be read now (no permission, a disk error): it is left as it is, and the link does not start, since a
        /// new identity in its place would unpair every phone.
        case unreadable
        /// A file of format 1. The Mac keeps its ID, so the phones still know it; the phones it names shared one key, and pair again.
        case upgraded(LinkIdentity, unpaired: [String])
    }

    static func load(_ url: URL) -> Loaded {
        guard FileManager.default.fileExists(atPath: url.path) else { return .none }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { return .unreadable }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let format = object["format"] as? Int else { return .damaged }
        if format > currentFormat { return .later(format) }
        if format == 1, let id = object["id"] as? String, !id.isEmpty {
            let names = ((object["phones"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
            return .upgraded(LinkIdentity(format: currentFormat, id: id, phones: []), unpaired: names)
        }
        guard format == currentFormat, let identity = try? JSONDecoder().decode(LinkIdentity.self, from: data), !identity.id.isEmpty,
              identity.phones.allSatisfy({ $0.key.count == 32 && !$0.keyID.isEmpty }) else { return .damaged }
        return .identity(identity)
    }

    /// Writes the file whole, readable by its owner alone from the start (a temporary file made with that mode, then renamed over the old one).
    @discardableResult
    func save(_ url: URL) -> Bool {
        let fm = FileManager.default
        let folder = url.deletingLastPathComponent()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self), (try? fm.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return false }
        let temporary = folder.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString)")
        guard fm.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
        if rename(temporary.path, url.path) != 0 {
            try? fm.removeItem(at: temporary)
            return false
        }
        return true
    }
}

@MainActor
final class CompanionServer {
    enum State: Equatable {
        case off, starting, listening
        case failed(String)
    }

    private(set) var state: State = .off
    private(set) var identity: LinkIdentity
    /// The six digits on show, and when they stop being good; nil when the listener takes the link's key.
    private(set) var pairingCode: String?
    private(set) var pairingEnds: Date?
    /// The port the listener got, once it listens.
    private(set) var port: UInt16?

    /// Something a view shows changed: the state, the phones, who is connected, the code.
    var onChange: (() -> Void)?
    /// The identity changed and is to be kept.
    var onSave: ((LinkIdentity) -> Void)?
    var onPaired: ((PairedPhone) -> Void)?
    /// A paired, connected phone asked for something (`do`: `install`).
    var onRequest: ((PairedPhone, LinkLine) -> Void)?
    /// A phone said what became of a game it was asked to take out (`state`: LinkLine.state of `removed`).
    var onRemoved: ((PairedPhone, PairedPhone.Removal, String) -> Void)?
    /// The look this Mac shows, named as StudioTheme names it, for a phone's hello (`theme`). Read at each hello: the Mac's own preference, the
    /// one Studio's Appearance keeps (`StudioTheme.key`, "studioTheme"), and the proposed look while no choice is made (`StudioTheme.proposed`).
    var theme: () -> String? = { UserDefaults.standard.string(forKey: "studioTheme") ?? "applePremium" }

    private final class Session {
        let channel: LinkChannel
        /// The code of the listener that accepted it: it may pair with that code, while that code shows, and nothing else. nil: a listener that
        /// took the phones' keys.
        let code: String?
        /// Where it comes from, to keep any one address from holding many connections that never say who they are.
        let host: String
        /// The paired phone's ID, once its `hello` was accepted.
        var phone: String?

        var pairing: Bool { code != nil }

        init(channel: LinkChannel, code: String?, host: String) {
            self.channel = channel
            self.code = code
            self.host = host
        }
    }

    /// Connections that have not said who they are yet (a handshake under way, or a `hello` to come): at most this many, and this many from one
    /// address. Each holds a socket until its deadline, and an app has a limited number of those.
    static let maxWaiting = 16
    static let maxWaitingPerHost = 4

    private let name: String
    private let appVersion: String
    private let advertises: Bool
    private let loopbackOnly: Bool
    private var wantsOn = false
    private var listener: NWListener?
    /// The listener the last change of key put away, until it is gone: the next one starts then.
    private var closing: NWListener?
    private var sessions: [Session] = []
    private var pairingTries = 0
    private var pairingTimer: Task<Void, Never>?
    private var restart: Task<Void, Never>?
    /// Makes the listener again when the day (UTC) changes, so its service shows the new day's tag of the Mac (LinkWire.macTag).
    private var dayTimer: Task<Void, Never>?
    /// The job running, or the last one that ended, with what a phone that connects later needs to show it.
    private var job: LinkLine?
    private var endedAt: Date?
    private var finishedStages: [String] = []
    private var lastStage: String?
    private var lastProgress: String?

    /// How long a job that ended is still told to a phone that connects.
    private static let endedJobLifetime: TimeInterval = 600

    /// `advertises` false and `loopbackOnly` true are the tests': no Bonjour, this Mac alone.
    init(identity: LinkIdentity, name: String, appVersion: String, advertises: Bool = true, loopbackOnly: Bool = false) {
        self.identity = identity
        self.name = name
        self.appVersion = appVersion
        self.advertises = advertises
        self.loopbackOnly = loopbackOnly
    }

    /// The phones connected now, by ID.
    var connectedPhones: Set<String> { Set(sessions.compactMap(\.phone)) }

    // MARK: Listening

    func start() {
        guard !wantsOn else { return }
        wantsOn = true
        listen()
        onChange?()
    }

    func stop() {
        wantsOn = false
        pairingCode = nil
        pairingEnds = nil
        pairingTimer?.cancel()
        pairingTimer = nil
        dayTimer?.cancel()
        dayTimer = nil
        listen()
        for session in sessions { session.channel.close() }
        sessions = []
        state = .off
        onChange?()
    }

    /// A new listener in place of the old one, with the key of the moment: a listener takes one key, so showing a code and ending it both come here.
    /// Connections already accepted stay. The new one starts once the old one is gone, so its service has left the network first and the Mac's name
    /// is free for the new one (two services of one name at once, and Bonjour calls the second "name (2)").
    private func listen() {
        restart?.cancel()
        restart = nil
        port = nil
        if let old = listener {
            listener = nil
            closing = old
            old.newConnectionHandler = nil
            old.stateUpdateHandler = { [weak self, weak old] state in
                guard case .cancelled = state else { return }
                MainActor.assumeIsolated {
                    guard let self, let old, self.closing === old else { return }
                    self.closing = nil
                    self.open()
                    self.onChange?()
                }
            }
            old.cancel()
            Task { [weak self, weak old] in
                try? await Task.sleep(for: .seconds(3))
                guard let self, let old, self.closing === old else { return }
                self.closing = nil   // it never said it was gone: the next one does not wait for ever
                self.open()
                self.onChange?()
            }
        }
        if closing == nil { open() } else if wantsOn { state = .starting }
    }

    /// Starts the listener, unless the link is off or one is there already. While a code shows it takes the code's key alone; else every paired
    /// phone's own key (a random key no one holds when there is no phone).
    private func open() {
        guard wantsOn, listener == nil else { return }
        let code = pairingCode
        let pairing = code != nil
        let keys: [(key: Data, identity: String)] = code.map { [(key: LinkKeys.pairingKey(code: $0), identity: LinkTransport.pairingIdentity)] }
            ?? (identity.phones.isEmpty ? [(key: LinkKeys.newKey(), identity: LinkKeys.newKeyID())] : identity.phones.map { (key: $0.key, identity: $0.keyID) })
        let parameters = LinkTransport.parameters(keys: keys, loopbackOnly: loopbackOnly)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            state = .failed(error.localizedDescription)
            return
        }
        if advertises {
            listener.service = NWListener.Service(name: name, type: LinkWire.serviceType,
                                                  txtRecord: NWTXTRecord(Self.txtRecord(identity: identity, pairing: pairing, at: Date())))
            scheduleNewDay()
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.accept(connection, code: code)
            }
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            MainActor.assumeIsolated {
                guard let self, let listener, self.listener === listener else { return }
                self.listenerChanged(state, of: listener)
            }
        }
        self.listener = listener
        state = .starting
        listener.start(queue: .main)
    }

    /// What the service tells every device on the network: the format, whether a code shows, and the Mac's tag of the day, only when a phone
    /// is paired to look for it. Never the Mac's own ID: that would follow the Mac from one network to the next (LinkWire.macTag).
    nonisolated static func txtRecord(identity: LinkIdentity, pairing: Bool, at date: Date) -> [String: String] {
        var entries = [LinkWire.txtFormat: String(LinkWire.format)]
        if !identity.phones.isEmpty { entries[LinkWire.txtMac] = LinkWire.macTag(id: identity.id, day: LinkWire.day(of: date)) }
        if pairing { entries[LinkWire.txtPairing] = "1" }
        return entries
    }

    /// The listener made again a few seconds into the next day (UTC), with that day's tag; the connections stay.
    private func scheduleNewDay() {
        dayTimer?.cancel()
        let next = Double(LinkWire.day(of: Date()) + 1) * 86_400 + 5
        let wait = max(1, next - Date().timeIntervalSince1970)
        dayTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self, self.wantsOn else { return }
            self.listen()
            self.onChange?()
        }
    }

    private func listenerChanged(_ newState: NWListener.State, of listener: NWListener) {
        switch newState {
        case .ready:
            port = listener.port?.rawValue
            state = .listening
        case .waiting(let error):
            state = .failed(error.localizedDescription)   // no network now: the listener goes on by itself once there is one
        case .failed(let error):
            state = .failed(error.localizedDescription)
            restart = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self, self.wantsOn else { return }
                self.listen()
                self.onChange?()
            }
        default:
            return
        }
        onChange?()
    }

    private func accept(_ connection: NWConnection, code: String?) {
        let host = Self.host(of: connection.endpoint)
        let waiting = sessions.filter { $0.phone == nil }
        guard waiting.count < Self.maxWaiting, waiting.filter({ $0.host == host }).count < Self.maxWaitingPerHost else {
            connection.cancel()   // too many that have not said who they are: closed before anything is read from it
            return
        }
        let session = Session(channel: LinkChannel(connection), code: code, host: host)
        sessions.append(session)
        session.channel.onLine = { [weak self, weak session] text in
            guard let self, let session else { return }
            self.received(text, from: session)
        }
        session.channel.onClose = { [weak self, weak session] error, wasReady in
            guard let self, let session else { return }
            self.closed(session, error: error, wasReady: wasReady)
        }
        session.channel.start(timeout: 15)
        Task { [weak self, weak session] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, let session, session.phone == nil, self.sessions.contains(where: { $0 === session }) else { return }
            session.channel.close()   // connected and never said who it is (a pairing takes a moment, and is over by now)
        }
    }

    /// The address a connection comes from, without its port.
    nonisolated static func host(of endpoint: NWEndpoint) -> String {
        if case .hostPort(let host, _) = endpoint { return "\(host)" }
        return "\(endpoint)"
    }

    /// A connection that ended before it was ready because its TLS handshake failed: a pre-shared key (a code) that did not match. A timeout, a
    /// connection closed here or a network that went away is no try of a code.
    nonisolated static func isFailedHandshake(_ error: NWError?) -> Bool {
        switch error {
        case .tls?: return true
        case .posix(let code)?: return code == .ECONNRESET || code == .EPIPE || code == .ENOTCONN || code == .ECONNABORTED
        default: return false
        }
    }

    private func closed(_ session: Session, error: NWError?, wasReady: Bool) {
        sessions.removeAll { $0 === session }
        if let code = session.code, code == pairingCode, !wasReady, Self.isFailedHandshake(error) {
            // a handshake that failed while a code shows: someone typed another code, or tried one (not a connection that timed out or was closed here)
            pairingTries += 1
            if pairingTries >= LinkWire.codeTries {
                endPairing()
                return
            }
        }
        if session.phone != nil { onChange?() }
    }

    // MARK: What a phone says

    private func received(_ text: String, from session: Session) {
        // The Mac takes requests and nothing else: no line makes it run or forward anything by itself
        guard case .line(let line)? = LinkMessage.parse(text), let action = line.`do` else { return }
        if session.pairing {
            if action == "pair" { pair(line, session) }
            return
        }
        guard let id = session.phone else {
            if action == "hello" { hello(line, session) }
            return
        }
        guard let phone = identity.phones.first(where: { $0.id == id }) else {
            session.channel.close()   // removed since it connected
            return
        }
        switch action {
        case "install": onRequest?(phone, line)
        case "games": games(line, of: phone, session)
        case "removed": removed(line, by: phone)
        default: break
        }
    }

    // MARK: The games a phone holds

    /// The phone's list: kept, so it shows while the phone is away too. Only then are the removals that waited sent: a Companion that tells its games knows the word.
    private func games(_ line: LinkLine, of phone: PairedPhone, _ session: Session) {
        guard let told = line.games, let index = identity.phones.firstIndex(where: { $0.id == phone.id }) else { return }
        identity.phones[index].games = LinkGame.checked(told, clean: Self.clean)
        identity.phones[index].free = line.free.map { max(0, $0) }
        identity.phones[index].gamesSeen = Date()
        onSave?(identity)
        onChange?()
        for removal in identity.phones[index].removals ?? [] { send(removal, to: session) }
    }

    private func send(_ removal: PairedPhone.Removal, to session: Session) {
        var line = LinkLine.mac("remove")
        line.id = removal.id
        line.titleId = removal.titleId
        line.game = removal.name
        line.time = removal.asked.timeIntervalSince1970
        session.channel.send(line)
    }

    private func removed(_ line: LinkLine, by phone: PairedPhone) {
        guard let index = identity.phones.firstIndex(where: { $0.id == phone.id }), let removal = identity.phones[index].removals?.first(where: { $0.id == line.id }) else { return }
        identity.phones[index].removals?.removeAll { $0.id == removal.id }
        if line.state == "done" || line.state == "absent" { identity.phones[index].games?.removeAll { $0.titleId == removal.titleId } }
        onSave?(identity)
        onChange?()
        onRemoved?(identity.phones[index], removal, line.state ?? "failed")
    }

    /// Takes a game out of a phone's Companion: now when it is connected, else the next time it is.
    func removeGame(_ game: LinkGame, phone id: String, at now: Date = Date()) {
        guard let index = identity.phones.firstIndex(where: { $0.id == id }), game.fixed != true, !identity.phones[index].isRemoving(game.titleId) else { return }
        let removal = PairedPhone.Removal(id: LinkKeys.newID(), titleId: game.titleId, name: game.name, asked: now)
        identity.phones[index].removals = (identity.phones[index].removals ?? []) + [removal]
        onSave?(identity)
        onChange?()
        if identity.phones[index].games != nil, let session = sessions.first(where: { $0.phone == id }) { send(removal, to: session) }
    }

    /// A removal that waits is taken back: by the person, or since the game was just installed again (`phone` nil: on whichever device).
    func keepGame(_ title: String, phone id: String?) {
        var changed = false
        for index in identity.phones.indices where (id == nil || identity.phones[index].id == id) && identity.phones[index].isRemoving(title) {
            identity.phones[index].removals?.removeAll { $0.titleId == title }
            changed = true
        }
        guard changed else { return }
        onSave?(identity)
        onChange?()
    }

    private func hello(_ line: LinkLine, _ session: Session) {
        guard line.format == LinkWire.format else {
            refuse(session, "format")
            return
        }
        guard let id = line.phone, let token = line.token, let index = identity.phones.firstIndex(where: { $0.id == id }),
              LinkKeys.same(identity.phones[index].token, token) else {
            refuse(session, "unpaired")
            return
        }
        for other in sessions where other !== session && other.phone == id {   // a phone connects once: its older connection gives way
            other.phone = nil
            other.channel.close()
        }
        session.phone = id
        let phoneName = Self.clean(line.name ?? "")
        if !phoneName.isEmpty, phoneName != identity.phones[index].name {
            identity.phones[index].name = phoneName
            onSave?(identity)
        }
        var reply = LinkLine.mac("hello")
        reply.format = LinkWire.format
        reply.mac = identity.id
        reply.name = name
        reply.app = appVersion
        reply.theme = theme()
        session.channel.send(reply)
        sendJob(to: session)
        onChange?()
    }

    private func pair(_ line: LinkLine, _ session: Session) {
        // The code the connection was made with, and only while it shows: after Show a New Code, a connection made under the old one pairs nothing
        guard let code = session.code, code == pairingCode else {
            refuse(session, "unpaired")
            return
        }
        guard line.format == LinkWire.format else {
            refuse(session, "format")
            return
        }
        guard let id = line.phone, !id.isEmpty, id.count <= 64, let theirs = line.pub.flatMap({ Data(base64Encoded: $0) }) else {
            refuse(session, "format")
            return
        }
        let mine = LinkPairing.newKey()
        let token = LinkKeys.newToken(), key = LinkKeys.newKey(), keyID = LinkKeys.newKeyID()
        guard let box = try? LinkPairing.seal(LinkPairing.Secret(key: key, token: token, identity: keyID), mine: mine, theirs: theirs, code: code) else {
            refuse(session, "format")
            return
        }
        let phoneName = Self.clean(line.name ?? "")
        var phone = PairedPhone(id: id, name: phoneName.isEmpty ? "iPhone" : phoneName, token: token, paired: Date(), installsWithoutAsking: false, key: key, keyID: keyID)
        phone.removals = identity.phones.first { $0.id == id }?.removals   // paired again: what it was asked to take out still waits
        for other in sessions where other.phone == id {   // paired again: the token its older connection gave is gone
            other.phone = nil
            other.channel.close()
        }
        identity.phones.removeAll { $0.id == id }
        identity.phones.append(phone)
        onSave?(identity)
        var reply = LinkLine.mac("paired")
        reply.mac = identity.id
        reply.name = name
        reply.pub = mine.publicKey.rawRepresentation.base64EncodedString()
        reply.box = box.base64EncodedString()
        session.channel.send(reply)
        onPaired?(phone)
        endPairing()   // the code served once; the phone connects again with the link's key
    }

    private func refuse(_ session: Session, _ why: String) {
        var line = LinkLine.mac("refused")
        line.why = why
        let channel = session.channel
        channel.send(line) { channel.close() }
    }

    /// A name as a list shows it: one line, no control characters, 64 characters at most.
    nonisolated static func clean(_ name: String) -> String {
        let kept = name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) }
        return String(String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces).prefix(64))
    }

    // MARK: Pairing

    /// Shows a code: until it is used, runs out or meets too many failed tries, the listener takes the code's key in place of the phones', so a
    /// paired phone that is not connected yet waits. Returns the code, or nil while the server is off.
    @discardableResult
    func beginPairing() -> String? {
        guard wantsOn else { return nil }
        let code = LinkKeys.newCode()
        pairingCode = code
        pairingTries = 0
        pairingEnds = Date().addingTimeInterval(LinkWire.codeLifetime)
        pairingTimer?.cancel()
        pairingTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(LinkWire.codeLifetime))
            guard !Task.isCancelled, let self, self.pairingCode == code else { return }
            self.endPairing()
        }
        listen()
        onChange?()
        return code
    }

    func endPairing() {
        guard pairingCode != nil else { return }
        pairingCode = nil
        pairingEnds = nil
        pairingTimer?.cancel()
        pairingTimer = nil
        listen()
        onChange?()
    }

    // MARK: The phones

    /// Forgets a phone: its key and token go, its connection closes, and the listener is made again without its key, so the key the phone still
    /// holds opens nothing. The other phones' keys and connections stay.
    func remove(phone id: String) {
        guard identity.phones.contains(where: { $0.id == id }) else { return }
        identity.phones.removeAll { $0.id == id }
        onSave?(identity)
        for session in sessions where session.phone == id {
            session.phone = nil
            session.channel.close()
        }
        if pairingCode == nil { listen() }   // while a code shows the listener holds no phone's key; the next one is made without this one
        onChange?()
    }

    /// `device`: the device the person allowed (Always Allow in its alert), recorded with the choice; turned off, the device is forgotten too.
    func setInstallsWithoutAsking(_ on: Bool, phone id: String, device: String? = nil) {
        guard let index = identity.phones.firstIndex(where: { $0.id == id }) else { return }
        var phone = identity.phones[index]
        phone.installsWithoutAsking = on
        if !on { phone.installDevice = nil } else if let device { phone.installDevice = device }
        guard phone != identity.phones[index] else { return }
        identity.phones[index] = phone
        onSave?(identity)
        onChange?()
    }

    /// No phones: every key is deleted, and every phone pairs again.
    func reset() {
        identity.phones = []
        onSave?(identity)
        for session in sessions { session.channel.close() }
        sessions = []
        listen()
        onChange?()
    }

    // MARK: What the Mac says

    /// A build or an install started (`link`: `job`, `state`: `running`).
    func jobStarted(_ line: LinkLine) {
        job = line
        endedAt = nil
        finishedStages = []
        lastStage = nil
        lastProgress = nil
        broadcast(line.encoded())
    }

    /// One line the script wrote on its standard output. An event goes to the phones as it is; anything else stays on the Mac.
    func forward(event text: String) {
        guard job != nil, endedAt == nil else { return }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.utf8.count < LinkWire.maxLine, case .event(let event)? = LinkMessage.parse(line) else { return }
        switch event["ev"] as? String {
        case "stage":
            lastStage = line
            lastProgress = nil
        case "step", "progress":
            lastProgress = line
        case "stage_end":
            finishedStages.append(line)
            lastStage = nil   // a phone that connects before the next stage starts must not see this one start again
            lastProgress = nil
        default:
            break
        }
        broadcast(line)
    }

    /// The job ended (`state`: `succeeded`, `failed` or `cancelled`).
    func jobEnded(_ line: LinkLine) {
        guard job?.id == line.id else { return }
        job = line
        endedAt = Date()
        lastProgress = nil
        broadcast(line.encoded())
    }

    /// The answer to a phone's request.
    func send(_ line: LinkLine, toPhone id: String) {
        for session in sessions where session.phone == id { session.channel.send(line) }
    }

    private func broadcast(_ line: String) {
        for session in sessions where session.phone != nil { session.channel.send(line) }
    }

    /// What a phone that connects during a job, or soon after one, needs to show it: the job, the stages that ended, and where it is now.
    private func sendJob(to session: Session) {
        guard let job else { return }
        if let endedAt, Date().timeIntervalSince(endedAt) > Self.endedJobLifetime { return }
        session.channel.send(job)
        for line in finishedStages { session.channel.send(line) }
        guard endedAt == nil else { return }
        if let lastStage { session.channel.send(lastStage) }
        if let lastProgress { session.channel.send(lastProgress) }
    }
}
