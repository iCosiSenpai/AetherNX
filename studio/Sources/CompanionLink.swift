import AppKit
import Observation
import SwiftUI
import SystemConfiguration

// The live link with AetherNX Companion, as the app has it (docs/companion.md, How it talks to the Mac): CompanionServer.swift listens and pairs;
// this file joins it to the app. The job Studio runs and the script's events go to the paired phones, an install a phone asks for is shown to the
// person at the Mac, and the Devices page has the link's card.

/// An install a paired phone asked for, waiting for the person at the Mac.
struct InstallRequest: Identifiable {
    let id = UUID()
    let phone: PairedPhone
    /// The request's own ID, which its answers carry back.
    let requestID: String?
    let game: Game
    let device: AppleDevice

    var title: String { String(localized: "Install \(game.name) on \(device.name)?") }
    var message: String {
        String(localized: "\(phone.name) asked for it through AetherNX Companion. It is the same install as the Install button's.") + "\n\n"
            + String(localized: "Always Allow is for every game of your library on \(device.name), until you turn it off in Settings › Companion.")
    }
}

@MainActor
@Observable
final class CompanionHost {
    private(set) var state: CompanionServer.State = .off
    /// This Mac's name, as the phones list it.
    private(set) var name = ""
    private(set) var phones: [PairedPhone] = []
    /// The phones connected now, by ID.
    private(set) var connected: Set<String> = []
    private(set) var pairingCode: String?
    /// When the code on show stops being good (its two minutes), for the clock the pairing sheet shows and the QR code's `until`.
    private(set) var pairingEnds: Date?
    /// The phone the code on show just paired, for the pairing sheet to say so.
    private(set) var justPaired: PairedPhone?
    /// The install a phone asked for, while its alert shows.
    private(set) var request: InstallRequest?
    /// Why the link cannot start, or cannot keep what it pairs (the link's file cannot be read or written): shown on the Companion pane.
    private(set) var problem: String?

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var server: CompanionServer?
    /// A link of its own in place of the app's, for studio/tools/snapshots.swift to draw the card with: nil is the app's own link.
    @ObservationIgnored var stand: Stand?
    @ObservationIgnored private var resolved: Set<UUID> = []
    /// The phones whose request waits for the device list (read the first time a request needs it, which can take a while): one each.
    @ObservationIgnored private var considering: Set<String> = []
    /// How long an install request's alert waits for an answer at the Mac. Until then every other request is answered `busy`, so one left
    /// unanswered (no one at the Mac) is answered `refused`, `why: expired`, and the next can be asked.
    @ObservationIgnored var requestLifetime: Duration = .seconds(180)

    /// Where the Mac keeps its link key and its paired phones (LinkIdentity): the app's own folder in Application Support.
    nonisolated static var identityFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: Bundle.main.bundleIdentifier ?? "io.github.icosisenpai.aethernx").appending(path: "companion-link.json")
    }

    /// A link that is not the app's: its own identity file and name, on the loopback interface only and with no Bonjour, so the app's link key and
    /// phones are neither read nor shown on the network.
    struct Stand {
        var identityFile: URL
        var name: String
    }

    /// The computer's name from System Settings › General › Sharing.
    nonisolated static var macName: String {
        if let name = SCDynamicStoreCopyComputerName(nil, nil) as String?, !name.isEmpty { return name }
        return ProcessInfo.processInfo.hostName
    }

    func attach(_ model: AppModel) {
        self.model = model
        if UserDefaults.standard.bool(forKey: Pref.companionLink) { setOn(true) }
    }

    /// Starts or stops listening. Off, nothing of the link runs: no listener, no service on the network.
    func setOn(_ on: Bool) {
        guard on != (server != nil) else { return }
        guard on else {
            server?.stop()
            server = nil
            request = nil
            problem = nil
            refresh()
            return
        }
        let file = stand?.identityFile ?? Self.identityFile
        let identity: LinkIdentity
        switch Self.prepareIdentity(at: file) {
        case .unavailable(let why):
            problem = why
            model?.log(why, kind: .error)
            refresh()
            return
        case .ready(let ready, let note):
            identity = ready
            problem = nil
            if let note { model?.log(note, kind: .error) }
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let shown = stand?.name ?? Self.macName
        let server = CompanionServer(identity: identity, name: shown, appVersion: version, advertises: stand == nil, loopbackOnly: stand != nil)
        server.onSave = { [weak self] identity in
            // A pairing or a removal that is not on disk would be undone at the next start: said at once, and written again with the next change
            guard let self else { return }
            if identity.save(file) {
                if self.problem != nil { self.problem = nil }
            } else {
                let why = String(localized: "AetherNX Companion: the link's file could not be written (\(file.path)). A device paired now has to pair again after AetherNX restarts.")
                if self.problem != why { self.model?.log(why, kind: .error) }
                self.problem = why
            }
        }
        server.onChange = { [weak self] in self?.refresh() }
        server.onPaired = { [weak self] phone in self?.paired(phone) }
        server.onRequest = { [weak self] phone, line in self?.received(line, from: phone) }
        server.onRemoved = { [weak self] phone, removal, state in self?.removed(removal, by: phone, state) }
        self.server = server
        name = shown
        server.start()
        if let job = model?.job, job.isRunning { jobStarted(job) }   // turned on during a build: the phones hear of it from here on
        refresh()
    }

    /// What `setOn` starts the link with.
    enum IdentityStart: Equatable {
        /// The identity, and a line for the activity log when something was set aside or phones have to pair again.
        case ready(LinkIdentity, note: String?)
        /// The file cannot be read now, or a new one cannot be written: the link stays off, and the file stays as it is.
        case unavailable(String)
    }

    /// Reads the link's file, or makes a new identity and writes it. A file set aside gets a name of its own (a date and a number), so a later
    /// one never replaces it. A file that cannot be read now is not set aside: a new identity in its place would unpair every phone for good.
    nonisolated static func prepareIdentity(at file: URL, now: Date = Date()) -> IdentityStart {
        let fm = FileManager.default
        func aside(_ kind: String) -> URL? {
            let stamp = SaveBackups.stamp.string(from: now)
            var k = 1
            var target: URL
            repeat {
                target = file.deletingPathExtension().appendingPathExtension("\(kind) \(stamp)\(k == 1 ? "" : " \(k)").json")
                k += 1
            } while fm.fileExists(atPath: target.path)
            return (try? fm.moveItem(at: file, to: target)) != nil ? target : nil
        }
        func written(_ identity: LinkIdentity, note: String?) -> IdentityStart {
            identity.save(file) ? .ready(identity, note: note)
                : .unavailable(String(localized: "AetherNX Companion is off: its file could not be written (\(file.path)). Check that the folder can be written, then turn it on again."))
        }
        switch LinkIdentity.load(file) {
        case .identity(let kept):
            return .ready(kept, note: nil)
        case .none:
            return written(LinkIdentity.new(), note: nil)
        case .unreadable:
            return .unavailable(String(localized: "AetherNX Companion is off: its file cannot be read now (\(file.path)). It is left as it is; turn the link on again once it can be read."))
        case .later(let format):
            // A newer AetherNX wrote it: it is kept beside the new one, for that AetherNX to find again
            guard aside("format\(format)") != nil else {
                return .unavailable(String(localized: "AetherNX Companion is off: a newer AetherNX's file could not be set aside (\(file.path))."))
            }
            return written(LinkIdentity.new(), note: nil)
        case .damaged:
            guard let kept = aside("damaged") else {
                return .unavailable(String(localized: "AetherNX Companion is off: its file is damaged and could not be set aside (\(file.path))."))
            }
            return written(LinkIdentity.new(), note: String(localized: "AetherNX Companion: the link's file could not be read. It is kept as \(kept.lastPathComponent), and each device has to pair again."))
        case .upgraded(let upgraded, let unpaired):
            let note = unpaired.isEmpty ? nil : String(localized: "AetherNX Companion now gives each device a key of its own: \(unpaired.formatted(.list(type: .and))) must pair again.")
            return written(upgraded, note: note)
        }
    }

    private func refresh() {
        state = server?.state ?? .off
        phones = server?.identity.phones ?? []
        connected = server?.connectedPhones ?? []
        pairingCode = server?.pairingCode
        pairingEnds = server?.pairingEnds
    }

    /// What the QR code of the code on show says (LinkPairingLink): the code, this Mac's name as its service shows it, and when it ends.
    /// nil while no code shows.
    var pairingLink: String? {
        guard let code = pairingCode, let ends = pairingEnds else { return nil }
        return LinkPairingLink.url(code: code, mac: name, until: ends)
    }

    // MARK: Pairing and the phones

    /// Shows a code (the pairing sheet opened, or asked for another).
    func beginPairing() {
        justPaired = nil
        server?.beginPairing()
        refresh()
    }

    func endPairing() {
        server?.endPairing()
        refresh()
    }

    private func paired(_ phone: PairedPhone) {
        justPaired = phone
        model?.log(String(localized: "AetherNX Companion: \(phone.name) is paired with this Mac."), kind: .info)
    }

    func remove(_ phone: PairedPhone) {
        if let asked = request, asked.phone.id == phone.id { decline(asked) }   // its alert goes too: a phone that is no longer paired installs nothing
        server?.remove(phone: phone.id)
    }

    /// Settings › Companion's checkbox: turned on there, the device is learned at the next request's OK (`approve`).
    func setInstallsWithoutAsking(_ on: Bool, for phone: PairedPhone) {
        server?.setInstallsWithoutAsking(on, phone: phone.id)
    }

    // MARK: The games in a phone's Companion

    /// Takes a game out of a phone's Companion: at once when it is connected, else as soon as the Companion opens there. The game's saves stay on the phone.
    func removeGame(_ game: LinkGame, from phone: PairedPhone) {
        server?.removeGame(game, phone: phone.id)
        if !connected.contains(phone.id) {
            model?.log(String(localized: "AetherNX Companion: \(game.name) leaves \(phone.name) the next time the Companion opens there."), kind: .info)
        }
    }

    /// The person changed their mind, while the removal waits.
    func keepGame(_ title: String, on phone: PairedPhone) { server?.keepGame(title, phone: phone.id) }

    /// A game was just installed: a removal asked before must not take the new copy.
    func installed(_ titleId: String?) {
        if let titleId { server?.keepGame(titleId.uppercased(), phone: nil) }
    }

    private func removed(_ removal: PairedPhone.Removal, by phone: PairedPhone, _ state: String) {
        switch state {
        case "done", "absent": model?.log(String(localized: "AetherNX Companion: \(removal.name) is no longer on \(phone.name). Its saves stay there."), kind: .info)
        case "newer": break   // installed again since it was asked: it stays, as the person last wanted
        default: model?.log(String(localized: "AetherNX Companion: \(removal.name) could not be removed from \(phone.name). Remove it there, on the game's page."), kind: .error)
        }
    }

    // MARK: Jobs

    /// A job started. The phones hear of builds and installs, not of the app's other commands (an unpack, a setup step).
    func jobStarted(_ job: Job) {
        guard let server, job.target != nil else { return }
        server.jobStarted(line(for: job))
    }

    /// One line of the job's standard output: the server sends on the events among them, as the script wrote them.
    func forward(_ text: String, of job: Job) {
        guard let server, job.target != nil else { return }
        server.forward(event: text)
    }

    func jobEnded(_ job: Job) {
        guard let server, job.target != nil else { return }
        server.jobEnded(line(for: job))
    }

    private func line(for job: Job) -> LinkLine {
        var line = LinkLine.mac("job")
        line.id = job.id.uuidString
        switch job.state {
        case .running: line.state = "running"
        case .succeeded: line.state = "succeeded"
        case .failed: line.state = "failed"
        case .cancelled: line.state = "cancelled"
        }
        line.kind = job.target == .device ? "install" : "build"
        line.target = job.target?.rawValue
        line.title = job.title
        if let id = job.gameID, let game = model?.games.first(where: { $0.id == id }) {
            line.titleId = game.titleId?.uppercased()
            line.game = game.name
        }
        if job.state == .failed {
            line.message = job.failureMessage
            line.messageI18n = job.failure?.message   // the phone shows it in its own language
        }
        return line
    }

    // MARK: Requests

    /// The device a phone's request means, among those this Mac installs on: the device the person allowed for this phone (`approved`, its UDID)
    /// when it is reachable and of the phone's kind; else the reachable one with the phone's name; else the only reachable one of its kind; else
    /// the device chosen in Settings › iPhone & iPad, when it is of that kind (an iPad's request never goes to the chosen iPhone).
    /// iOS gives an app the device's own name only with an entitlement, and "iPhone" without it, so the name alone often decides nothing.
    nonisolated static func device(named name: String?, kind: String?, approved: String? = nil, chosen: AppleDevice?, among devices: [AppleDevice]) -> AppleDevice? {
        let reachable = devices.filter(\.isReachable)
        if let approved, let device = reachable.first(where: { $0.udid == approved }), kind.map({ $0.isEmpty || $0 == device.kind }) ?? true {
            return device
        }
        if let name, !name.isEmpty {
            let named = reachable.filter { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
            if named.count == 1 { return named[0] }
        }
        if let kind, !kind.isEmpty {
            let ofKind = reachable.filter { $0.kind == kind }
            if ofKind.count == 1 { return ofKind[0] }
            if let chosen, chosen.kind != kind { return nil }
        }
        return chosen
    }

    private func answer(_ line: LinkLine, to phone: PairedPhone, _ state: String, why: String? = nil) {
        var reply = LinkLine.mac("answer")
        reply.to = line.`do`
        reply.id = line.id
        reply.state = state
        reply.why = why
        server?.send(reply, toPhone: phone.id)
    }

    private func received(_ line: LinkLine, from phone: PairedPhone) {
        guard let model, line.`do` == "install" else { return }
        guard let title = line.titleId?.uppercased(), let game = model.games.first(where: { $0.titleId?.uppercased() == title && $0.isBuildable }) else {
            answer(line, to: phone, "refused", why: "no-game")
            return
        }
        guard let engine = model.engine else {
            answer(line, to: phone, "refused", why: "no-engine")
            return
        }
        // One request at a time: the one on show, and for each phone the one waiting for the device list. A phone that asks again meanwhile
        // is answered at once, and holds nothing on the Mac
        guard request == nil, !considering.contains(phone.id) else {
            answer(line, to: phone, "refused", why: "busy")
            return
        }
        // The devices are read when first needed (a request that comes before the Devices page was ever opened); a list read earlier that
        // does not have the device the phone means is read again once: it may have been read while the phone was away
        let resolves = model.devices.hasLoaded && resolve(line, for: phone) != nil
        if resolves {
            consider(line, from: phone, game: game)
        } else {
            considering.insert(phone.id)
            model.devices.refresh(engine: engine) { [weak self] in
                guard let self else { return }
                self.considering.remove(phone.id)
                // Forgotten while the list was read: a phone that is no longer paired installs nothing
                guard let current = self.phones.first(where: { $0.id == phone.id }) else { return }
                self.consider(line, from: current, game: game)
            }
        }
    }

    private func resolve(_ line: LinkLine, for phone: PairedPhone) -> AppleDevice? {
        guard let model else { return nil }
        return Self.device(named: line.device, kind: line.deviceKind, approved: phone.installDevice, chosen: model.devices.selectedDevice, among: model.devices.devices)
    }

    private func consider(_ line: LinkLine, from phone: PairedPhone, game: Game) {
        guard let model, request == nil else {
            answer(line, to: phone, "refused", why: "busy")
            return
        }
        guard let device = resolve(line, for: phone) else {
            answer(line, to: phone, "refused", why: "no-device")
            return
        }
        let asked = InstallRequest(phone: phone, requestID: line.id, game: game, device: device)
        model.log(String(localized: "AetherNX Companion: \(phone.name) asks to install \(game.name) on \(device.name)."), kind: .info)
        if phone.installsWithoutAsking {
            if phone.autoInstalls(on: device.udid) {
                start(asked, line: line)
                return
            }
            model.log(String(localized: "AetherNX Companion: \(phone.name) installs without asking only on the device you allowed it for, not on \(device.name): it is asked here."), kind: .info)
        }
        request = asked
        answer(line, to: phone, "asked")
        let lifetime = requestLifetime
        Task { [weak self] in
            try? await Task.sleep(for: lifetime)
            guard let self, self.request?.id == asked.id else { return }
            self.expire(asked)
        }
        if !NSApp.isActive {
            NSApp.requestUserAttention(.informationalRequest)
            if UserDefaults.standard.bool(forKey: Pref.notifyBuilds) {
                Notifier.post(title: asked.title, body: String(localized: "\(phone.name) asked for it. Open AetherNX to answer."))
            }
        }
    }

    /// Starts the install as the Install button does, and tells the phone what became of it: started, queued behind the running job, or not started
    /// (`refused`, `why: mac`: Studio says why on the Mac, as it would for the button).
    private func start(_ asked: InstallRequest, line: LinkLine) {
        guard let model, let game = model.games.first(where: { $0.id == asked.game.id }) else {
            answer(line, to: asked.phone, "refused", why: "no-game")
            return
        }
        let before = model.job
        model.build(game, target: .device, onDevice: asked.device.udid, engine: model.deviceEngine?(game))
        if let job = model.job, job !== before, job.isRunning, job.gameID == game.id {
            answer(line, to: asked.phone, "started")
        } else if model.buildQueue.contains(where: { $0.gameID == game.id && $0.target == .device }) {
            answer(line, to: asked.phone, "queued")
        } else {
            answer(line, to: asked.phone, "refused", why: "mac")
        }
    }

    private func requestLine(_ asked: InstallRequest) -> LinkLine {
        var line = LinkLine.phone("install")
        line.id = asked.requestID
        return line
    }

    /// Install, or Always Allow: the install starts, and with Always Allow this phone's later requests to this same device (the one in the alert,
    /// by its UDID) start without the alert. A phone set to install without asking in Settings, with no device yet, learns it from this OK.
    func approve(_ asked: InstallRequest, always: Bool) {
        guard resolved.insert(asked.id).inserted else { return }
        if request?.id == asked.id { request = nil }
        guard let phone = phones.first(where: { $0.id == asked.phone.id }) else { return }   // removed while its alert was open
        if always || (phone.installsWithoutAsking && phone.installDevice == nil) {
            server?.setInstallsWithoutAsking(true, phone: asked.phone.id, device: asked.device.udid)
        }
        start(asked, line: requestLine(asked))
    }

    func decline(_ asked: InstallRequest) {
        guard resolved.insert(asked.id).inserted else { return }
        if request?.id == asked.id { request = nil }
        answer(requestLine(asked), to: asked.phone, "declined")
    }

    /// No one answered the alert in time: it goes, nothing is installed, and the phone may ask again.
    private func expire(_ asked: InstallRequest) {
        guard resolved.insert(asked.id).inserted else { return }
        if request?.id == asked.id { request = nil }
        model?.log(String(localized: "AetherNX Companion: no one answered \(asked.phone.name)'s request to install \(asked.game.name) in time; nothing was installed."), kind: .info)
        answer(requestLine(asked), to: asked.phone, "refused", why: "expired")
    }

}
