import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Companion: the live link with AetherNX Companion on the local network (CompanionLink.swift), its state, the devices paired
/// with this Mac, and pairing a new one. Off, nothing of the link runs: no listener and no service on the network.
struct PreferencesCompanionPane: View {
    @Environment(AppModel.self) private var model
    @Environment(MotionGate.self) private var gate
    @Environment(\.studioPalette) private var palette
    @AppStorage(Pref.companionLink) private var isOn = false
    @State private var pairing = false
    @State private var forgetting: PairedPhone?
    @State private var removing: CompanionGameRemoval?
    @State private var guiding = false

    /// The app's one install of the Companion: it goes on when this page is left.
    private var installs: CompanionInstallRun { model.companionInstall }

    var body: some View {
        let host = model.companion
        Form {
            companionSection
            Section {
                CompanionLinkSwitch()
                state(host)
                if let problem = host.problem {
                    PreferenceNote(.warning, text: Text(verbatim: problem))
                }
            } footer: {
                Text("Turn it on to let AetherNX Companion on your iPhone or iPad find this Mac on the local network, follow its builds and installs as they run, and ask for an install. A device pairs once, with a code shown here.")
            }
            if isOn {
                Section {
                    if host.phones.isEmpty {
                        Text("No iPhone or iPad paired yet. Install AetherNX Companion on the device, then pair it here.")
                            .foregroundStyle(.secondary)
                        Button("Install AetherNX Companion…") { guiding = true }
                    }
                    ForEach(host.phones) { phone in
                        PreferencesPhoneRow(phone: phone, isConnected: host.connected.contains(phone.id),
                                 setInstallsWithoutAsking: { host.setInstallsWithoutAsking($0, for: phone) },
                                 forget: { forgetting = phone })
                    }
                    Button("Pair an iPhone or iPad…") { pairing = true }
                        .disabled(host.state != .listening)
                } header: {
                    Text("Paired Devices")
                } footer: {
                    Text("An install a paired device asks for waits for your OK on this Mac, unless Installs without asking is on for that device.")
                }
                ForEach(host.phones.filter { $0.games != nil }) { phone in
                    CompanionGamesSection(phone: phone, isConnected: host.connected.contains(phone.id), remove: { removing = CompanionGameRemoval(game: $0, phone: phone) },
                                          keep: { host.keepGame($0.titleId, on: phone) })
                }
            }
        }
        .companionGameRemoval($removing, host: host)
        .task {
            if !model.devices.hasLoaded { model.devices.refresh(engine: model.engine) }   // the team that signs a renewal
            await installs.check(engine: model.engine)
        }
        .onChange(of: guiding) { _, now in
            if !now { Task { await installs.check(engine: model.engine) } }
        }
        .sheet(isPresented: $guiding) {
            CompanionInstallSheet()
                .studioCompanionRequests()   // a phone just paired may ask for an install: its question shows here, not behind this sheet
                .environment(model)
                .environment(gate)
                .studioSheet(palette)
        }
        .sheet(isPresented: $pairing) {
            CompanionPairingSheet()
                .studioCompanionRequests()
                .environment(model)
                .environment(gate)
                .studioSheet(palette)
        }
        .confirmationDialog(Text("Forget \(forgetting?.name ?? "")?"), isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                            titleVisibility: .visible, presenting: forgetting) { phone in
            Button("Forget", role: .destructive) { host.remove(phone) }
            Button("Cancel", role: .cancel) {}
        } message: { phone in
            Text("This Mac deletes the key it made for \(phone.name), so that key no longer opens a connection here, even if the device keeps it. The other devices keep their own keys and stay paired. \(phone.name) connects again only after it pairs with a new code. An install it asked for that waits for your OK is declined.")
        }
    }

    /// The Companion on the iPhone or iPad: whether it is there, until when its signature works, and the install again (Renew) with no steps.
    private var companionSection: some View {
        Section {
            companionState
            HStack(spacing: 10) {
                Button("Install AetherNX Companion…") { guiding = true }
                if installs.report?.companion != nil {
                    Button("Renew") { renew() }
                        .disabled(installs.isRunning || installs.isChecking)
                        .help(Text("Installs AetherNX Companion again on the device, as the guide does. A free account's install works for 7 days."))
                }
                if installs.isRunning { Button("Stop", role: .destructive) { installs.stop() } }
                if installs.isRunning || installs.isChecking { ProgressView().controlSize(.small) }
            }
            if installs.isRunning, !installs.stage.isEmpty {
                Text(verbatim: installs.stage).foregroundStyle(.secondary)
            }
            // Renew needs the device here: what is missing, and how to put it right, as the status says it
            if installs.report?.companion != nil, installs.report?.device == nil, !installs.isRunning, let device = installs.report?.check("device") {
                PreferenceNote(.info, verbatim: [device.reasonLine.text, device.fixLine?.text].compactMap { $0 }.joined(separator: "\n"))
            }
            if case .failed(let kind) = installs.phase {
                PreferenceNote(.warning, text: Text(verbatim: kind.why))
                if kind == .other, let last = installs.said.last { Text(verbatim: Redaction.redact(last.text)).font(.callout).foregroundStyle(.secondary) }
            }
        } header: {
            Text("AetherNX Companion on your iPhone or iPad")
        } footer: {
            Text("The guide walks you through the first install with a free Apple Account, one step at a time. Renew installs the same app again, with no steps.")
        }
    }

    /// The device may have been connected since the status was read: it is read again before Renew is refused for want of it.
    private func renew() {
        Task {
            if installs.report?.device == nil { await installs.check(engine: model.engine) }
            guard let device = installs.report?.device else { return }
            installs.install(engine: model.engine, device: device.udid, team: nil, otherwise: model.devices.selectedTeam)
        }
    }

    @ViewBuilder
    private var companionState: some View {
        if let installed = installs.report?.companion {
            Text(verbatim: String(localized: "Installed on \(installed.deviceName), version \(installed.version)."))
            if installed.hasEnded, installed.teamKind != "paid" {
                PreferenceNote(.warning, text: Text("AetherNX Companion on \(installed.deviceName) no longer opens: its free signature has ended. Renew it."))
            } else if let until = installed.expires, let date = ISO8601DateFormatter().date(from: until) {
                Text(verbatim: String(localized: "Works until \(date.formatted(date: .long, time: .omitted))."))
                    .foregroundStyle(.secondary)
            }
            if installed.warn, !installed.hasEnded {
                PreferenceNote(.warning, text: Text("Its signature ends within two days: renew it, or the app stops opening."))
            }
        } else if installs.report != nil {
            Text("AetherNX Companion is not on an iPhone or iPad yet.").foregroundStyle(.secondary)
        } else if let problem = installs.statusProblem {
            PreferenceNote(.warning, text: Text(verbatim: problem))
        }
    }

    @ViewBuilder
    private func state(_ host: CompanionHost) -> some View {
        switch host.state {
        case .off:
            PreferenceNote(.info, "The live link is off")
        case .starting:
            PreferenceNote(.working, "Starting…")
        case .listening:
            PreferenceNote(.ok, text: Text("On the local network as \(host.name)"))
        case .failed(let why):
            PreferenceNote(.warning, text: Text("Not on the network now: \(why)"))
        }
    }
}

/// A paired device: connected now or when it paired, whether its installs need an OK here, and Forget.
private struct PreferencesPhoneRow: View {
    let phone: PairedPhone
    let isConnected: Bool
    let setInstallsWithoutAsking: (Bool) -> Void
    let forget: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "iphone")
                    .font(.title2)
                    .foregroundStyle(isConnected ? .primary : .secondary)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: phone.name)
                        .lineLimit(1)
                    Text(isConnected ? "Connected now" : "Paired \(phone.paired.formatted(date: .abbreviated, time: .omitted))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Toggle("Installs without asking", isOn: Binding(get: { phone.installsWithoutAsking }, set: setInstallsWithoutAsking))
                .toggleStyle(.checkbox)
                .help("An install this device asks for, of any game of your library, starts without your OK on this Mac, but only on the iPhone or iPad you allowed. The first one still asks, to know which.")
            Button("Forget…", role: .destructive, action: forget)
                .help("Deletes this device's key on this Mac: it has to pair again before it connects")
        }
    }
}

/// The code a device types, beside the QR code that carries it (LinkPairingLink): the code in two lines, the QR on white, which a scanner
/// reads whatever the theme. The QR is drawn only for a code that is good, so a code that ended shows none.
struct CompanionPairingCode: View {
    let code: String
    let link: String?
    /// The box behind the code: the sheet has none of its own, a setup card has.
    var framed = true
    @Environment(\.studioPalette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            if let link {
                CompanionQRCode(link: link)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(lines, id: \.self) { line in
                    Text(verbatim: line)
                        .font(.system(size: 26, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .textSelection(.enabled)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Pairing code \(code.map(String.init).joined(separator: " "))"))
        }
        .padding(framed ? 16 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(framed ? palette.surface : Color.clear, in: RoundedRectangle(cornerRadius: palette.radius, style: .continuous))
    }

    /// The code in two lines of two groups: 7KQ2-M9XA and B3CD-EF0H.
    private var lines: [String] {
        let groups = LinkKeys.grouped(code).split(separator: "-").map(String.init)
        return [groups.prefix(2).joined(separator: "-"), groups.dropFirst(2).joined(separator: "-")]
    }
}

/// The QR code of the pairing link, drawn in black on white with a quiet zone: a scanner reads it in any theme and in dark mode.
struct CompanionQRCode: View {
    let link: String

    var body: some View {
        if let image = CompanionQRCode.render(link) {
            Image(image, scale: 1, label: Text("QR code for pairing. A device's camera reads it; the code beside it works too."))
                .resizable()
                .interpolation(.none)
                .frame(width: 132, height: 132)
                .padding(10)
                .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private static let context = CIContext()

    /// The QR code as an image, 10 pixels a module, with medium error correction. nil only when the system cannot make one.
    static func render(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        return context.createCGImage(scaled, from: scaled.extent)
    }
}

/// The code a device types to pair: shown while the sheet is open, good for one device and for a limited time, with the time left
/// and a new code on request. The code ends when the sheet closes.
struct CompanionPairingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(MotionGate.self) private var gate
    @Environment(\.studioPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var codeEnds: Date?

    var body: some View {
        let host = model.companion
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Pair an iPhone or iPad")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Point the camera of the iPhone or iPad at this code. Or open Mac in AetherNX Companion, choose \(host.name) and type it. The device and this Mac must be on the same network.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .failed(let why) = host.state {
                PreferenceNote(.warning, text: Text("Not on the network now: \(why)"))
            }
            if let code = host.pairingCode {
                CompanionPairingCode(code: code, link: host.pairingLink)
                if let codeEnds {
                    // A clock a person reads: it ticks once a second, only while the window is seen (as the setup's copy)
                    TimelineView(.animation(minimumInterval: 1, paused: !gate.windowShows)) { context in
                        let left = max(0, codeEnds.timeIntervalSince(context.date))
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: left, total: LinkWire.codeLifetime)
                                .accessibilityHidden(true)
                            Text("Time left: \(Duration.seconds(left.rounded(.up)).formatted(.time(pattern: .minuteSecond)))")
                                .font(.callout)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Text("The code is good for one device and for two minutes. Paired devices that are not connected yet wait while it shows.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let phone = host.justPaired {
                PreferenceNote(.ok, text: Text("\(phone.name) is paired."))
                Text("An install it asks for waits for your OK on this Mac, until you choose Always Allow for it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                PreferenceNote(.warning, "This code is no longer good: its two minutes passed, or it met too many wrong tries.")
            }
            HStack {
                if host.justPaired == nil {
                    Button("Show a New Code") { showCode(host) }
                        .disabled(host.state != .listening)
                }
                Spacer()
                if host.pairingCode == nil, host.justPaired != nil {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .buttonStyle(StudioControlButtonStyle())
        .padding(24)
        .frame(width: 460)
        .onAppear { showCode(host) }
        .onDisappear { host.endPairing() }
        .onChange(of: host.pairingCode) { _, code in
            codeEnds = code == nil ? nil : Date().addingTimeInterval(LinkWire.codeLifetime)
        }
    }

    private func showCode(_ host: CompanionHost) {
        host.beginPairing()
        codeEnds = host.pairingCode == nil ? nil : Date().addingTimeInterval(LinkWire.codeLifetime)
    }
}
