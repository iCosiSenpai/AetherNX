import Foundation
import Network
@testable import LinkLoopback

// The live link end to end on one Mac (docs/companion.md, How it talks to the Mac): Studio's own server (studio/Sources/CompanionServer.swift)
// and the companion's own client (companion/Sources/Core/MacLink.swift), compiled together by test_companion.py and joined over the loopback
// interface. No Bonjour, no local network, no device: the client is given the server's port by hand. The handshakes, the pairing and the lines
// are the real ones.

var failures = 0
func expect(_ ok: Bool, _ what: String) {
    print(ok ? "ok    \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}

/// Waits until `done` is true, for `seconds` at most. The main queue runs meanwhile, and the connections' callbacks with it.
@MainActor
func wait(_ seconds: Double = 10, until done: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !done() {
        if Date() > end { return false }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}

let folder = URL(filePath: CommandLine.arguments[1])
let title = "0100A1B2C3D40000"

// MARK: The Mac's identity file

let identityFile = folder.appending(path: "link/companion-link.json")
let identity = LinkIdentity.new()
expect(identity.save(identityFile) && LinkIdentity.load(identityFile) == .identity(identity), "the Mac's identity written, its folder made, and read back")
let attributes = try? FileManager.default.attributesOfItem(atPath: identityFile.path)
expect((attributes?[.posixPermissions] as? NSNumber)?.intValue == 0o600, "readable by its owner alone")
let laterFile = folder.appending(path: "link/later.json")
try? Data("{\"format\": \(LinkIdentity.currentFormat + 1), \"id\": \"x\", \"something\": \"new\"}".utf8).write(to: laterFile)
expect(LinkIdentity.load(laterFile) == .later(LinkIdentity.currentFormat + 1) && LinkIdentity.load(folder.appending(path: "link/none.json")) == LinkIdentity.Loaded.none,
       "a file of a later format is told apart from no file")
let damagedFile = folder.appending(path: "link/damaged.json")
try? Data("{not json".utf8).write(to: damagedFile)
expect(LinkIdentity.load(damagedFile) == .damaged, "a file that is there and cannot be read is told apart from no file: it is kept aside, not written over")
// A file that cannot be read now (no permission, a disk that went away) is not a damaged one: setting it aside and making a new identity would unpair every phone
let lockedFile = folder.appending(path: "link/locked.json")
_ = identity.save(lockedFile)
_ = chmod(lockedFile.path, 0)
expect(LinkIdentity.load(lockedFile) != .damaged, "a file this Mac cannot read now is not taken for a damaged one")
expect(LinkIdentity.load(lockedFile) == .unreadable, "it is unreadable: kept as it is, and the link does not start")   // new API
_ = chmod(lockedFile.path, 0o600)
// A file of format 1: one key for every phone. Those phones pair again; the Mac keeps its ID, so they still know it   // new API
let formatOne = folder.appending(path: "link/format1.json")   // new API
try? Data(#"{"format": 1, "id": "MAC-OLD", "key": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=", "phones": [{"id": "P1", "name": "Old iPhone", "token": "t", "paired": 700000000, "installsWithoutAsking": true}]}"#.utf8).write(to: formatOne)   // new API
expect(LinkIdentity.load(formatOne) == .upgraded(LinkIdentity(format: LinkIdentity.currentFormat, id: "MAC-OLD", phones: []), unpaired: ["Old iPhone"]),   // new API
       "a file of format 1 is upgraded: the Mac keeps its ID, and the phones that shared its one key pair again")   // new API

// MARK: Listening

let server = CompanionServer(identity: identity, name: "Test Mac", appVersion: "9.9", advertises: false, loopbackOnly: true)
var saved: [LinkIdentity] = []
var pairedPhones: [PairedPhone] = []
var requests: [(phone: PairedPhone, line: LinkLine)] = []
server.onSave = { saved.append($0) }
server.onPaired = { pairedPhones.append($0) }
server.onRequest = { requests.append((phone: $0, line: $1)) }
server.start()
expect(await wait { server.state == .listening && server.port != nil }, "the Mac listens (loopback only, no Bonjour): \(server.state)")

/// The Mac as the phone would find it, at the port its listener has now.
@MainActor
func mac(pairing: Bool) -> FoundMac {
    FoundMac(id: identity.id, name: "Test Mac", isPairing: pairing, endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: server.port ?? 1)!))
}

/// A code on show, and the listener that takes its key ready.
@MainActor
func showCode() async -> String {
    let code = server.beginPairing() ?? ""
    _ = await wait { server.state == .listening && server.port != nil }
    return code
}

@MainActor
func isPaired(_ link: MacLink) -> Bool {
    if case .done = link.pairing { return true }
    return false
}

let store = MemoryPairingStore()
let phone = MacLink(store: store, phoneID: "PHONE-1", deviceName: "Test iPhone", deviceKind: "iPhone")

// MARK: Pairing

phone.pair(with: mac(pairing: false), typed: "7KQ2M9XAB3CDEF0H")
expect(await wait { phone.pairing != .working } && phone.pairing == .failed(.macNotPairing), "the Mac shows no code: no pairing \(phone.pairing)")

/// A code of the right shape that is not `code`.
func other(_ code: String) -> String { String(code.dropLast()) + (code.hasSuffix("0") ? "1" : "0") }

var code = await showCode()
expect(code.count == 16 && LinkKeys.code(typed: code) == code && server.pairingCode == code, "the Mac shows a code of 16 symbols (80 bits)")
let wrong = other(code)
phone.pair(with: mac(pairing: true), typed: wrong)
expect(await wait { phone.pairing != .working } && phone.pairing == .failed(.wrongCode), "a wrong code: the handshake fails \(phone.pairing)")
expect(phone.pairings.isEmpty && server.identity.phones.isEmpty && server.pairingCode == code, "nothing is paired, and the code is still good")
for _ in 1..<LinkWire.codeTries {
    phone.pair(with: mac(pairing: true), typed: wrong)
    _ = await wait { phone.pairing != .working }
}
expect(await wait { server.pairingCode == nil }, "\(LinkWire.codeTries) wrong tries end the code")
expect(await wait { server.state == .listening && server.port != nil }, "the Mac listens with the link's key again")

code = await showCode()
phone.pair(with: mac(pairing: true), typed: code.lowercased())
expect(await wait { isPaired(phone) }, "the right code, typed in lower case, pairs \(phone.pairing)")
expect(phone.pairings.count == 1 && phone.pairings.first?.mac == identity.id && phone.pairings.first?.name == "Test Mac", "the phone holds the Mac's ID and name")
expect(phone.pairings.first?.keyID != nil && phone.pairings.first?.key == server.identity.phones.first?.key && phone.pairings.first?.keyID == server.identity.phones.first?.keyID,   // new API
       "and the key the Mac made for this phone alone, with its identity")   // new API
expect(server.identity.phones.map(\.id) == ["PHONE-1"] && server.identity.phones.first?.name == "Test iPhone" && server.identity.phones.first?.installsWithoutAsking == false,
       "the Mac holds the phone, which installs nothing without asking")
expect(server.identity.phones.first?.token == phone.pairings.first?.token && pairedPhones.count == 1 && saved.last?.phones.count == 1 && store.load() == phone.pairings,
       "one token for this phone at both ends, and both ends kept what they hold")
expect(await wait { server.pairingCode == nil && server.state == .listening && server.port != nil }, "the code served once: the Mac listens with the link's key again")

// MARK: Connecting, and following a job

phone.look(at: [mac(pairing: false)])
expect(await wait { phone.isConnected }, "the paired phone connects with the link's key and is greeted \(phone.status) \(String(describing: phone.problem))")
expect(phone.status == .connected("Test Mac") && phone.connectedMac == identity.id && server.connectedPhones == ["PHONE-1"], "each end knows the other")

// The look the Mac shows, in its hello (`theme`, format 2, optional): read by the phone on each hello, and an older Mac sends none
var hellos: [CompanionTheme?] = []
phone.onMacTheme = { hellos.append($0) }
server.theme = { "neoJapanese" }
phone.stop()
phone.look(at: [mac(pairing: false)])
expect(await wait { hellos.count == 1 } && hellos == [.neoJapanese], "the Mac's hello carries its look, which the phone reads \(hellos)")
server.theme = { nil }   // an older Studio: its hello has no theme key
phone.stop()
phone.look(at: [mac(pairing: false)])
expect(await wait { hellos.count == 2 } && hellos.last == .some(nil), "an older Mac's hello has no look: the phone keeps its own choice \(hellos)")
server.theme = { "studioSomething" }   // a look this phone does not know
phone.stop()
phone.look(at: [mac(pairing: false)])
expect(await wait { hellos.count == 3 } && hellos.last == .some(nil), "a look the phone does not know is taken for none")
server.theme = { "luxuryGaming" }
phone.stop()
phone.look(at: [mac(pairing: false)])
expect(await wait { hellos.count == 4 } && hellos.last == .some(.luxuryGaming), "the Mac's look is read again at each connection")
phone.onMacTheme = nil
var helloLine = LinkLine.mac("hello")
helloLine.format = LinkWire.format
helloLine.name = "Test Mac"
helloLine.theme = "nextGenConsole"
let themed = LinkMessage.parse(helloLine.encoded())
if case .line(let back)? = themed {
    expect(back.theme == "nextGenConsole" && back.link == "hello" && back.format == LinkWire.format && back.name == "Test Mac", "the hello line round-trips with its theme key")
} else {
    expect(false, "a hello with a theme parses as a line")
}
let oldHello = LinkMessage.parse("{\"format\":2,\"link\":\"hello\",\"mac\":\"MAC\",\"name\":\"Old Mac\"}")
if case .line(let old)? = oldHello {
    expect(old.theme == nil && old.link == "hello" && old.name == "Old Mac", "an older Mac's hello, with no theme key, reads with none")
} else {
    expect(false, "an older Mac's hello parses")
}
expect(helloLine.encoded().contains("\"theme\":\"nextGenConsole\"") && !LinkLine.mac("hello").encoded().contains("theme"),
       "a line with no look leaves the key out, so the format's other lines are the same bytes")

var job = LinkLine.mac("job")
job.id = "JOB-1"
job.state = "running"
job.kind = "install"
job.target = "device"
job.titleId = title
job.game = "Starfall Tactics"
job.title = "Installing on Test iPhone"
server.jobStarted(job)
server.forward(event: #"{"ev": "stage", "k": 1, "n": 7, "name": "rewrite", "step": "", "t": 0.1}"#)
server.forward(event: "[12:00:01] plain text the script printed")
server.forward(event: #"{"link": "hello", "name": "not an event"}"#)
server.forward(event: #"{"ev": "stage_end", "k": 1, "name": "rewrite", "ok": true, "summary": "9 modules", "elapsed": 14.2}"#)
server.forward(event: #"{"ev": "stage_end", "k": 2, "name": "iOS shaders", "ok": true, "summary": "cached", "elapsed": 3.1}"#)
server.forward(event: #"{"ev": "stage", "k": 3, "n": 7, "name": "sign for the device", "step": "", "t": 20.0}"#)
server.forward(event: #"{"ev": "progress", "k": 3, "name": "sign for the device", "step": "", "done": 1, "total": 2, "frac": 0.5, "eta": 40}"#)
expect(await wait { phone.job?.stageIndex == 3 && phone.job?.stageFraction == 0.5 }, "the script's events reach the phone: Step 3 of 7, half done")
expect(phone.job?.id == "JOB-1" && phone.job?.game == "Starfall Tactics" && phone.job?.stageName == "sign for the device" && phone.job?.finished.map(\.index) == [1, 2]
       && phone.status == .connected("Test Mac"), "the job, its stages, and nothing that was not an event")

phone.stop()
expect(await wait { server.connectedPhones.isEmpty }, "the Mac sees the phone leave")
let again = MacLink(store: store, phoneID: "PHONE-1", deviceName: "Test iPhone", deviceKind: "iPhone")
again.look(at: [mac(pairing: false)])
expect(await wait { again.job?.stageIndex == 3 && again.job?.stageFraction == 0.5 }, "a phone that connects during the job is told where it is")
expect(again.job?.finished.map(\.index) == [1, 2] && again.job?.isRunning == true, "with the stages that ended before it came")

// MARK: The games the phone's Companion holds

do {
    let held = LinkGame(titleId: title, name: "Invented Game", version: "1.0.1", size: 7_900_000_000, fixed: nil), packed = LinkGame(titleId: "0100F00DCAFE0000", name: "Packed", version: nil, size: 5, fixed: true)
    var asked: [(String, Date)] = [], ended: [String] = []
    again.onRemove = { title, when, tell in asked.append((title, when)); tell("done") }
    server.onRemoved = { _, removal, state in ended.append(removal.titleId + " " + state) }
    expect(server.identity.phones.first?.games == nil, "a phone that said nothing of its games has no list")
    again.share([held, packed], free: 12)
    _ = await wait { server.identity.phones.first?.games?.count == 2 }
    expect(server.identity.phones.first?.games == [held, packed] && server.identity.phones.first?.free == 12, "the Mac hears the games the phone holds")
    server.removeGame(packed, phone: "PHONE-1")
    expect(server.identity.phones.first?.removals ?? [] == [], "one that came inside the app is not asked for")
    server.removeGame(held, phone: "PHONE-1")
    _ = await wait { !ended.isEmpty }
    expect(asked.first?.0 == title && ended == [title + " done"] && server.identity.phones.first?.games == [packed] && server.identity.phones.first?.removals == [],
           "a game removed on the Mac goes from the phone at once \(asked) \(ended)")

    // While the phone is away: the order waits on disk, can be taken back, and is done when it comes back
    again.share([held], free: 12)
    _ = await wait { server.identity.phones.first?.games == [held] }
    asked = []; ended = []
    server.identity.phones.first.map { phone in
        var stored = LinkIdentity(format: 2, id: "M", phones: [phone])
        stored.phones[0].removals = [.init(id: "R", titleId: title, name: "Invented Game", asked: Date(timeIntervalSince1970: 1000))]
        let file = folder.appending(path: "removals.json"); stored.save(file)
        expect(LinkIdentity.load(file) == .identity(stored), "a removal that waits is kept with the phone")
    }
    let checked = LinkGame.checked([held, held, LinkGame(titleId: "../../x", name: "Bad", version: nil, size: 1, fixed: nil), LinkGame(titleId: "0100f00dcafe0000", name: " \n", version: nil, size: -4, fixed: nil)],
                                   clean: CompanionServer.clean)
    expect(checked == [held, LinkGame(titleId: "0100F00DCAFE0000", name: "0100F00DCAFE0000", version: nil, size: 0, fixed: nil)], "a list is taken with its titles checked and each once \(checked)")
}

// MARK: An install the phone asks for

expect(again.requestInstall(titleId: title.lowercased()) && again.answers[title]?.state == "sent", "the phone asks for an install")
expect(await wait { requests.count == 1 }, "the request reaches the Mac")
expect(requests.first?.phone.id == "PHONE-1" && requests.first?.line.titleId == title && requests.first?.line.device == "Test iPhone" && requests.first?.line.deviceKind == "iPhone",
       "from the paired phone, with the game and the device it is for")
var answer = LinkLine.mac("answer")
answer.to = "install"
answer.id = requests.first?.line.id
answer.state = "asked"
server.send(answer, toPhone: "PHONE-1")
expect(await wait { again.answers[title]?.state == "asked" }, "the Mac's answer reaches the phone")

var endedJobs: [BuildProgress] = []
again.onJobEnded = { endedJobs.append($0) }
var ended = job
ended.state = "succeeded"
server.jobEnded(ended)
expect(await wait { again.job?.state == .succeeded } && endedJobs.map(\.id) == ["JOB-1"], "the job's end reaches the phone, which announces it once")

// MARK: Each phone has its own key, and Forget revokes it

let second = MacLink(store: MemoryPairingStore(), phoneID: "PHONE-5", deviceName: "Second iPhone", deviceKind: "iPhone")
code = await showCode()
second.pair(with: mac(pairing: true), typed: code)
expect(await wait { isPaired(second) } && server.identity.phones.map(\.id) == ["PHONE-1", "PHONE-5"], "a second phone pairs \(second.pairing)")
expect(await wait { server.pairingCode == nil && server.state == .listening && server.port != nil }, "the Mac listens with the phones' keys again")
expect(second.pairings.first?.key != nil && second.pairings.first?.key != store.load().first?.key, "the second phone's key is not the first one's")
second.look(at: [mac(pairing: false)])
expect(await wait { second.isConnected } && server.connectedPhones == ["PHONE-1", "PHONE-5"], "both are connected, each with its own key \(second.status)")
do {   // a game removed while the phone is away: the order waits, can be taken back, and is done when the Companion opens again
    let one = LinkGame(titleId: "0100AAAA00000000", name: "One", version: nil, size: 1, fixed: nil), two = LinkGame(titleId: "0100BBBB00000000", name: "Two", version: nil, size: 1, fixed: nil)
    var gone: [String] = []
    second.onRemove = { title, _, tell in gone.append(title); tell("done") }
    second.share([one, two], free: nil)
    func phone() -> PairedPhone? { server.identity.phones.first { $0.id == "PHONE-5" } }
    _ = await wait { phone()?.games?.count == 2 }
    second.stop()
    _ = await wait { server.connectedPhones == ["PHONE-1"] }
    server.removeGame(one, phone: "PHONE-5"); server.removeGame(two, phone: "PHONE-5"); server.removeGame(two, phone: "PHONE-5")
    expect(phone()?.removals?.map(\.titleId) == [one.titleId, two.titleId] && phone()?.games?.count == 2 && gone.isEmpty, "removals asked while the phone is away wait, each once")
    server.keepGame(two.titleId, phone: nil)
    second.look(at: [mac(pairing: false)])
    expect(await wait { phone()?.games == [two] } && gone == [one.titleId] && phone()?.removals == [], "the phone takes out what it was asked when it is back, and keeps what was taken back \(gone)")
}
let secondPairing = second.pairings[0]
second.stop()
expect(await wait { server.connectedPhones == ["PHONE-1"] }, "the second phone leaves")
server.remove(phone: "PHONE-5")
expect(await wait { server.state == .listening && server.port != nil } && server.identity.phones.map(\.id) == ["PHONE-1"], "the Mac forgets it, and listens without its key")
let revoked = MacLink(store: MemoryPairingStore([secondPairing]), phoneID: "PHONE-5", deviceName: "Second iPhone", deviceKind: "iPhone")
revoked.look(at: [mac(pairing: false)])
expect(await wait(15) { revoked.problem != nil } && revoked.problem == .keyRefused,
       "a forgotten phone's key no longer completes a handshake: Forget revokes the key, not only the token \(String(describing: revoked.problem))")
revoked.stop()
expect(again.isConnected && server.connectedPhones == ["PHONE-1"], "the other phone stays connected and paired")

// MARK: A pairing connection pairs with the code it was made under

code = await showCode()
let early = LinkChannel(NWConnection(to: mac(pairing: true).endpoint, using: LinkTransport.parameters(key: LinkKeys.pairingKey(code: code), identity: LinkTransport.pairingIdentity)))
var earlyLines: [String] = []
var earlyReady = false
early.onReady = { earlyReady = true }
early.onLine = { earlyLines.append($0) }
early.start(timeout: 10)
expect(await wait { earlyReady }, "a connection made while a code shows")
let newer = await showCode()   // Show a New Code: the connection made under the first one stays
expect(newer != code, "a new code")
var latePair = LinkLine.phone("pair")
latePair.format = LinkWire.format
latePair.phone = "PHONE-LATE"
latePair.name = "Late"
latePair.pub = LinkPairing.newKey().publicKey.rawRepresentation.base64EncodedString()
early.send(latePair)
_ = await wait(3) { !earlyLines.isEmpty }
let earlyAnswer: LinkLine? = earlyLines.first.flatMap { if case .line(let line)? = LinkMessage.parse($0) { return line } else { return nil } }
expect(earlyAnswer?.link != "paired" && !server.identity.phones.contains { $0.id == "PHONE-LATE" },
       "a connection made under a code that is no longer on show cannot pair (\(earlyAnswer?.link ?? "no answer")), and the Mac lists no phone for it")
early.close()
server.endPairing()
expect(await wait { server.pairingCode == nil && server.state == .listening && server.port != nil }, "the code ended: the Mac listens with the phones' keys")

// MARK: Connections that never say who they are

// Plain TCP connections that never send a byte: the Mac keeps a few of them from one address while their handshake may still come, and closes the rest at once
let idlePort = NWEndpoint.Port(rawValue: server.port ?? 1)!
var idleClosed = 0
var idle: [NWConnection] = []
for _ in 0..<30 {
    let connection = NWConnection(host: "127.0.0.1", port: idlePort, using: .tcp)
    connection.stateUpdateHandler = { state in
        switch state {
        case .ready:
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, isComplete, error in
                if isComplete || error != nil { idleClosed += 1 }
            }
        case .failed:
            idleClosed += 1
        default:
            break
        }
    }
    connection.start(queue: .main)
    idle.append(connection)
}
expect(await wait(5) { idleClosed >= 26 }, "30 idle connections from one address: all but 4 are closed at once (\(idleClosed) closed)")
expect(again.isConnected && server.connectedPhones == ["PHONE-1"], "a connected phone is not affected")
for connection in idle { connection.cancel() }

// MARK: Who is let in

var borrowed = store.load()[0]
borrowed.token = "not a token of the Mac's"
let stranger = MacLink(store: MemoryPairingStore([borrowed]), phoneID: "PHONE-2", deviceName: "Stranger", deviceKind: "iPhone")
stranger.look(at: [mac(pairing: false)])
expect(await wait { stranger.problem == .unpaired }, "a device with another phone's key and no token of its own is refused \(String(describing: stranger.problem))")
expect(stranger.pairings.isEmpty && !stranger.isConnected && server.connectedPhones == ["PHONE-1"], "it forgets the Mac, and the Mac never counted it")
stranger.stop()

var forged = store.load()[0]
forged.key = LinkKeys.newKey()
forged.token = "x"
let outsider = MacLink(store: MemoryPairingStore([forged]), phoneID: "PHONE-3", deviceName: "Outsider", deviceKind: "iPhone")
outsider.look(at: [mac(pairing: false)])
expect(await wait { outsider.problem == .keyRefused }, "without the phone's key the handshake fails \(String(describing: outsider.problem))")
outsider.stop()

let forgetful = MacLink(store: MemoryPairingStore(phone.pairings), phoneID: "PHONE-1", deviceName: "Test iPhone", deviceKind: "iPhone")
forgetful.look(at: [mac(pairing: false)])
forgetful.forget(identity.id)   // while its connection is still being made
try? await Task.sleep(for: .seconds(2))
expect(!forgetful.isConnected && forgetful.status == .looking && forgetful.pairings.isEmpty,
       "a Mac forgotten while the phone connects to it: the connection stops, and no hello makes it connected \(forgetful.status)")
forgetful.stop()

server.remove(phone: "PHONE-1")
_ = await wait { server.state == .listening && server.port != nil }   // the listener made again without its key, at a port of its own
again.look(at: [mac(pairing: false)])
expect(await wait(15) { again.problem == .keyRefused }, "a phone removed on the Mac: its key no longer opens a connection \(String(describing: again.problem))")
expect(server.identity.phones.isEmpty && saved.last?.phones.isEmpty == true, "and the Mac forgets it; the phone keeps its pairing until the person forgets it there")

// MARK: A Mac found by Bonjour

// The Mac as NWBrowser gives it: a service, with no host and no port. The phone asks Bonjour where the service is before it connects, because a
// connection made to the service itself never says that its handshake failed, and a wrong code then looks like a Mac that does not answer (seen
// with the companion in the Simulator and Studio's server on the same Mac). Here the answer is scripted, so no Bonjour is involved.
let service = NWEndpoint.service(name: "Test Mac", type: LinkWire.serviceType, domain: "local.", interface: nil)
@MainActor
func foundMac(pairing: Bool) -> FoundMac {
    FoundMac(id: identity.id, name: "Test Mac", isPairing: pairing, endpoint: service)
}
var askedFor: [NWEndpoint] = []
var isPlaced = false
let visitor = MacLink(store: MemoryPairingStore(), phoneID: "PHONE-4", deviceName: "Visitor", deviceKind: "iPad")
visitor.resolve = { endpoint, done in
    askedFor.append(endpoint)
    let answer = isPlaced ? mac(pairing: true).endpoint : nil   // the listener's port of the moment
    DispatchQueue.main.async { done(answer) }
    return {}
}
code = await showCode()
visitor.pair(with: foundMac(pairing: true), typed: code)
expect(await wait { visitor.pairing != .working } && visitor.pairing == .failed(.network("")) && askedFor == [service],
       "a service Bonjour cannot place: the Mac did not answer, and no connection was tried \(visitor.pairing)")
isPlaced = true
visitor.pair(with: foundMac(pairing: true), typed: other(code))
expect(await wait { visitor.pairing != .working } && visitor.pairing == .failed(.wrongCode), "a wrong code for a Mac found as a service is told as a wrong code \(visitor.pairing)")
visitor.pair(with: foundMac(pairing: true), typed: code)
expect(await wait { isPaired(visitor) } && server.identity.phones.map(\.id) == ["PHONE-4"], "the right code pairs with it \(visitor.pairing)")
expect(await wait { server.pairingCode == nil && server.state == .listening && server.port != nil }, "the Mac listens with the link's key again")
visitor.look(at: [foundMac(pairing: false)])
expect(await wait { visitor.isConnected } && server.connectedPhones == ["PHONE-4"], "the phone then connects to the service's host and port \(visitor.status) \(String(describing: visitor.problem))")
visitor.stop()
expect(await wait { server.connectedPhones.isEmpty }, "and leaves")
var heldAnswer: ((NWEndpoint?) -> Void)?
visitor.resolve = { _, done in
    heldAnswer = done
    return {}
}
visitor.look(at: [foundMac(pairing: false)])
expect(heldAnswer != nil && visitor.status == .connecting("Test Mac"), "while Bonjour is asked, the phone says it is connecting")
visitor.stop()
heldAnswer?(mac(pairing: false).endpoint)
_ = await wait(0.5) { false }
expect(visitor.status == .off && server.connectedPhones.isEmpty, "an answer that comes after the phone stopped looking opens no connection")

again.stop()
server.stop()
expect(server.state == .off && server.port == nil, "the link turned off: no listener")

// MARK: What the service tells the network (N6 of the 2026-12-17 audit): never the Mac's own ID

let tagged = LinkIdentity(format: LinkIdentity.currentFormat, id: "MAC-ID-1", phones: [PairedPhone(id: "P1", name: "iPhone", token: "t", paired: Date(),
                          installsWithoutAsking: false, key: Data(repeating: 7, count: 32), keyID: "aethernx-link-2.00")])
let noon = Date(timeIntervalSince1970: 1_900_000_000)
let record = CompanionServer.txtRecord(identity: tagged, pairing: false, at: noon)
expect(record[LinkWire.txtMac] == LinkWire.macTag(id: "MAC-ID-1", day: LinkWire.day(of: noon)) && !record.values.contains("MAC-ID-1"),
       "the service gives the Mac's tag of the day, never its ID \(record)")
expect(CompanionServer.txtRecord(identity: tagged, pairing: false, at: noon.addingTimeInterval(86_400))[LinkWire.txtMac] != record[LinkWire.txtMac],
       "the tag changes from one day to the next")
expect(CompanionServer.txtRecord(identity: LinkIdentity.new(), pairing: true, at: noon)[LinkWire.txtMac] == nil
       && CompanionServer.txtRecord(identity: LinkIdentity.new(), pairing: true, at: noon)[LinkWire.txtPairing] == "1", "a Mac with no paired phone gives no tag at all")
let pairedHere = [MacPairing(mac: "MAC-ID-1", name: "Mac", key: Data(repeating: 1, count: 32), keyID: "k", token: "t", paired: Date())]
for (shift, found) in [(-86_400.0, true), (0, true), (86_400, true), (2 * 86_400, false)] {
    let tag = LinkWire.macTag(id: "MAC-ID-1", day: LinkWire.day(of: noon.addingTimeInterval(shift)))
    expect((MacLink.macID(tag: tag, pairings: pairedHere, at: noon) == "MAC-ID-1") == found, "a paired phone \(found ? "finds" : "does not find") its Mac by the tag of \(Int(shift / 86_400)) day(s) away")
}
expect(MacLink.macID(tag: "MAC-ID-1", pairings: pairedHere, at: noon) == "MAC-ID-1", "and by its ID, as an older Studio gave it")
let strangerTag = LinkWire.macTag(id: "MAC-ID-2", day: LinkWire.day(of: noon))
expect(MacLink.macID(tag: strangerTag, pairings: pairedHere, at: noon) == strangerTag, "another Mac is known by its tag only")

// MARK: Requests left waiting when the link goes (M6 of the apps audit of 2026-12-19), and looking again after Settings (M8)

let waiting = MacLink(store: MemoryPairingStore(), phoneID: "PHONE-W", deviceName: "iPhone", deviceKind: "iPhone")
waiting.play([#"{"link": "hello", "format": 1, "mac": "demo", "name": "Demo Mac", "app": "1.1.0"}"#], from: "Demo Mac")
expect(waiting.requestInstall(titleId: "0100A1B2C3D40000") && waiting.answers["0100A1B2C3D40000"]?.state == "asked", "a request the Mac shows")
waiting.stop()
expect(waiting.answers["0100A1B2C3D40000"] == nil, "the link stopped: Install from the Mac is not held by a request whose answer can no longer come")
expect(MacLink.isPending(MacLink.Answer(state: "sent")) && MacLink.isPending(MacLink.Answer(state: "asked"))
       && !MacLink.isPending(MacLink.Answer(state: "declined")) && !MacLink.isPending(MacLink.Answer(state: "refused", why: "expired")),
       "only an answer still to come is dropped; a final one stays to be read")
expect(MacLink.looksWhenActive(paired: false, pageOpen: true) && MacLink.looksWhenActive(paired: true, pageOpen: false)
       && !MacLink.looksWhenActive(paired: false, pageOpen: false),
       "back from Settings with the Mac page open, a device that never paired looks again; with the page closed it does not ask for the network")

// An install a phone may start without asking: only on the device the person allowed for it, by its UDID (M3)
var allowed = PairedPhone(id: "P", name: "iPhone", token: "t", paired: Date(), installsWithoutAsking: true, key: Data(repeating: 1, count: 32), keyID: "k")
expect(!allowed.autoInstalls(on: "U1"), "Installs without asking with no device allowed yet: asked at the Mac")
allowed.installDevice = "U1"
expect(allowed.autoInstalls(on: "U1") && !allowed.autoInstalls(on: "U2"), "with a device allowed: that one only, whatever the others are called")
allowed.installsWithoutAsking = false
expect(!allowed.autoInstalls(on: "U1"), "and none once it is turned off")
let older = #"{"id": "P", "name": "iPhone", "token": "t", "paired": 0, "installsWithoutAsking": true, "key": "AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=", "keyID": "k"}"#
let decoded = try? JSONDecoder().decode(PairedPhone.self, from: Data(older.utf8))
expect(decoded != nil && decoded?.installDevice == nil && decoded?.autoInstalls(on: "U1") == false,
       "a pairing saved by an earlier version reads, and asks once before it installs without asking again")
let identityServer = CompanionServer(identity: LinkIdentity(format: LinkIdentity.currentFormat, id: "MAC-X", phones: [allowed]), name: "Mac", appVersion: "1", advertises: false, loopbackOnly: true)
identityServer.setInstallsWithoutAsking(true, phone: "P", device: "U9")
expect(identityServer.identity.phones.first?.installDevice == "U9" && identityServer.identity.phones.first?.installsWithoutAsking == true, "Always Allow records the device of its alert")
identityServer.setInstallsWithoutAsking(false, phone: "P")
expect(identityServer.identity.phones.first?.installDevice == nil, "turned off, the device is forgotten too")

// MARK: Pairing by QR (LinkPairingLink): the URL the Mac draws, read as the phone reads it

let qrNow = Date()
let qrCode = "7KQ2M9XAB3CDEF0H"
let qrURL = LinkPairingLink.url(code: qrCode, mac: "Someone's MacBook Air", until: qrNow.addingTimeInterval(120))
expect(qrURL.hasPrefix("aethernx-companion://pair?") && qrURL.contains("v=2") && qrURL.contains("code=7KQ2M9XAB3CDEF0H"), "the QR link names the code and its version: \(qrURL)")
let qrEnd = Date(timeIntervalSince1970: TimeInterval(Int(qrNow.addingTimeInterval(120).timeIntervalSince1970)))
expect(LinkPairingLink.read(qrURL, at: qrNow) == .offer(.init(code: qrCode, mac: "Someone's MacBook Air", until: qrEnd)),
       "a QR link reads back as the code, the Mac's name, and its end (whole seconds)")
expect(LinkPairingLink.read(qrURL, at: qrNow.addingTimeInterval(121)).isExpired, "a QR link read after its two minutes is expired, and says so")
expect(LinkPairingLink.read("https://example.com/pair?code=\(qrCode)&v=2", at: qrNow) == .foreign, "a web link is not a pairing code")
expect(LinkPairingLink.read("aethernx-companion://pair?code=\(qrCode)&mac=Mac&until=1", at: qrNow) == .foreign, "a link without a version is foreign")
expect(LinkPairingLink.read(qrURL.replacingOccurrences(of: "v=2", with: "v=1"), at: qrNow) == .otherVersion, "another version of the link says so")
expect(LinkPairingLink.read(qrURL.replacingOccurrences(of: qrCode, with: qrCode.lowercased()), at: qrNow) == .foreign, "a code not in canonical form is foreign")
expect(LinkPairingLink.read(qrURL.replacingOccurrences(of: qrCode, with: "7KQ2M9XAB3CDEF0"), at: qrNow) == .foreign, "a code of 15 symbols is foreign")
expect(LinkPairingLink.read("aethernx-companion://pair?v=2&code=\(qrCode)&mac=%01x&until=1", at: qrNow) == .foreign, "a Mac name with a control character is foreign")
expect(LinkPairingLink.read("aethernx-companion://pair?v=2&code=\(qrCode)&mac=&until=\(Int(qrNow.timeIntervalSince1970))", at: qrNow) == .foreign, "a QR link with no Mac name is foreign")
expect(LinkPairingLink.read("aethernx-companion://pair?v=2&code=\(qrCode)&mac=Mac", at: qrNow) == .foreign, "a QR link with no end time is foreign")
expect(LinkPairingLink.read("aethernx-companion://play?v=2", at: qrNow) == .foreign, "another action of this scheme is foreign")

// the phone looks for the Mac its QR code names, and pairs with it when it is in sight
MacLink.scanWaitSeconds = 1
let scanPhone = MacLink(store: MemoryPairingStore(), phoneID: "PHONE-7", deviceName: "Scanned iPhone", deviceKind: "iPhone")
server.start()   // the listing above stopped it
expect(await wait { server.state == .listening && server.port != nil }, "the Mac listens again for the QR section")
let scannedCode = await showCode()
expect(scannedCode.count == 16, "the Mac shows a code for the QR link")
let scannedURL = LinkPairingLink.url(code: scannedCode, mac: "Test Mac", until: server.pairingEnds ?? Date())
expect(!scannedURL.contains(identity.id), "the QR link does not carry the Mac's ID")
if case .offer(let offer) = LinkPairingLink.read(scannedURL) {
    scanPhone.pairScanned(offer)
} else {
    expect(false, "the Mac's own QR link reads as an offer")
}
expect(scanPhone.scanning != nil, "the phone waits for the Mac the code names")
scanPhone.look(at: [mac(pairing: true)])
expect(await wait { isPaired(scanPhone) } && server.identity.phones.contains { $0.id == "PHONE-7" }, "a scanned code pairs the phone with the Mac it names \(scanPhone.pairing)")
expect(scanPhone.scanning == nil && scanPhone.pairings.first?.mac == identity.id, "the wait ends with the pairing, and the phone holds the Mac's ID")
scanPhone.stop()

let wrongScan = MacLink(store: MemoryPairingStore(), phoneID: "PHONE-8", deviceName: "Wrong iPhone", deviceKind: "iPhone")
let liveCode = await showCode()
expect(liveCode.count == 16, "a code again for the wrong scan")
wrongScan.pairScanned(LinkPairingLink.Offer(code: other(liveCode), mac: "Test Mac", until: Date().addingTimeInterval(120)))
wrongScan.look(at: [mac(pairing: true)])
expect(await wait { wrongScan.pairing != .working } && wrongScan.pairing == .failed(.codeRefused), "a scanned code the Mac does not take says so: it may have expired \(wrongScan.pairing)")
expect(server.pairingCode == liveCode && server.identity.phones.allSatisfy { $0.id != "PHONE-8" }, "the wrong scan pairs nothing, and the code still shows")
wrongScan.stop()

let absent = MacLink(store: MemoryPairingStore(), phoneID: "PHONE-9", deviceName: "Lost iPhone", deviceKind: "iPhone")
absent.pairScanned(LinkPairingLink.Offer(code: liveCode, mac: "Another Mac", until: Date().addingTimeInterval(120)))
expect(await wait(5) { absent.pairing == .failed(.notFound) } && absent.scanning == nil, "a Mac of another name is not tried, and the wait says it is not on the network")
absent.stop()
MacLink.scanWaitSeconds = 20

print("link check: \(failures) failed")
exit(failures == 0 ? 0 : 1)
