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

    var body: some View {
        let host = model.companion
        Form {
            Section {
                Toggle("Live link with AetherNX Companion", isOn: Binding(get: { isOn }, set: { on in
                    isOn = on
                    host.setOn(on)
                }))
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
            }
        }
        .sheet(isPresented: $pairing) {
            CompanionPairingSheet()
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
                .help("An install this device asks for starts without your OK on this Mac, but only on the iPhone or iPad you allowed (the one in the alert you answered).")
            Button("Forget…", action: forget)
                .help("Deletes this device's key on this Mac: it has to pair again before it connects")
        }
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
                Text("In AetherNX Companion on the device, open Mac, choose \(host.name) and type this code. The device and this Mac must be on the same network.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .failed(let why) = host.state {
                PreferenceNote(.warning, text: Text("Not on the network now: \(why)"))
            }
            if let code = host.pairingCode {
                Text(verbatim: LinkKeys.grouped(code))
                    .font(.system(size: 30, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius, style: .continuous))
                    .accessibilityLabel(Text("Pairing code \(code.map(String.init).joined(separator: " "))"))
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
