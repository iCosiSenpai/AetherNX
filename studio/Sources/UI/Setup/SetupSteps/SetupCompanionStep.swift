import SwiftUI

/// Step 8: AetherNX Companion and the devices on this Mac. The link is off until the person turns it on here (as in Settings →
/// Companion); then a code pairs a device, good for one device and two minutes. The signal symbol moves only while a code is good, and
/// stops when it ends, pairs, or the window is not seen. The iPhones and iPads this Mac sees are listed only: nothing is signed or installed.
struct SetupCompanionStep: View {
    @Environment(AppModel.self) private var model
    @Environment(\.setupSkin) private var skin
    @Environment(\.studioPalette) private var palette
    @Environment(MotionGate.self) private var gate
    @AppStorage(Pref.companionLink) private var isOn = false
    @State private var codeEnds: Date?
    @State private var pairing = false
    @State private var guiding = false

    var body: some View {
        let host = model.companion
        VStack(alignment: .leading, spacing: 22) {
            SetupHeading(title: Text("Your iPhone and iPad"),
                         text: Text("AetherNX Companion follows your builds from an iPhone or iPad, and asks this Mac for an install. It stays off until you turn it on; then this Mac can be found on your local network by the devices you pair."))
            SetupCard {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(isOn: Binding(get: { isOn }, set: { on in
                        isOn = on
                        host.setOn(on)
                        if !on { stopPairing() }
                    })) {
                        Text("Live link with AetherNX Companion").font(.system(size: 14, weight: .semibold))
                    }
                    .toggleStyle(SetupSwitchStyle())
                    if isOn { linkState(host) }
                }
            }
            .entrance(2)
            if isOn, host.state == .listening {
                pairingCard(host)
                    .entrance(3)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            devices
                .entrance(4)
        }
        .animation(gate.animation(.smooth(duration: 0.35)), value: isOn)
        .animation(gate.animation(.smooth(duration: 0.35)), value: host.state == .listening)
        .task { model.devices.refresh(engine: model.engine) }
        .onDisappear { stopPairing() }
        .sheet(isPresented: $guiding) {
            CompanionInstallSheet()
                .studioCompanionRequests()
                .environment(model)
                .environment(gate)
                .studioSheet(palette)
        }
        .onChange(of: host.pairingCode) { _, code in
            codeEnds = code == nil ? nil : Date().addingTimeInterval(LinkWire.codeLifetime)
        }
    }

    @ViewBuilder
    private func linkState(_ host: CompanionHost) -> some View {
        switch host.state {
        case .off: SetupRow(state: .off, title: Text("The live link is off")) { EmptyView() }
        case .starting: SetupRow(state: .working, title: Text("Starting…")) { EmptyView() }
        case .listening: SetupRow(state: .ok, title: Text("On the local network as \(host.name)")) { EmptyView() }
        case .failed(let why): SetupRow(state: .attention, title: Text("Not on the network now: \(why)")) { EmptyView() }
        }
        if let problem = host.problem {
            SetupRow(state: .attention, title: Text(verbatim: problem)) { EmptyView() }
        }
    }

    private func pairingCard(_ host: CompanionHost) -> some View {
        let code = host.pairingCode
        let paired = host.justPaired
        // The signal moves only while a code is good and the window is seen: at most two minutes
        let signalling = code != nil && gate.ambientRuns
        return SetupCard {
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: paired != nil && code == nil ? "checkmark.circle.fill" : "iphone.radiowaves.left.and.right")
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(paired != nil && code == nil ? .green : skin.accent)
                    .symbolEffect(.variableColor.iterative, isActive: signalling)
                    .contentTransition(gate.level == .full ? .symbolEffect(.replace) : .opacity)
                    .frame(width: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    if let code {
                        Text("Point the camera of the iPhone or iPad at this code. Or open Mac in AetherNX Companion, choose \(host.name) and type it. The device and this Mac must be on the same network.")
                            .font(.system(size: 12))
                            .foregroundStyle(skin.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        CompanionPairingCode(code: code, link: host.pairingLink, framed: false)
                        if let codeEnds {
                            // A clock a person reads: it ticks once a second, only while the window is seen
                            TimelineView(.animation(minimumInterval: 1, paused: !gate.windowShows)) { context in
                                let left = max(0, codeEnds.timeIntervalSince(context.date))
                                Text("Time left: \(Duration.seconds(left.rounded(.up)).formatted(.time(pattern: .minuteSecond)))")
                                    .font(.system(size: 12))
                                    .monospacedDigit()
                                    .foregroundStyle(skin.secondaryText)
                            }
                        }
                        Button("Show a New Code") { host.beginPairing() }
                            .buttonStyle(SetupSmallButtonStyle())
                    } else if let paired {
                        Text("\(paired.name) is paired.")
                            .font(.system(size: 15, weight: .semibold))
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        Text("An install it asks for waits for your OK on this Mac, until you choose Always Allow for it.")
                            .font(.system(size: 12))
                            .foregroundStyle(skin.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if pairing {
                        Text("This code is no longer good: its two minutes passed, or it met too many wrong tries.")
                            .font(.system(size: 12))
                            .foregroundStyle(skin.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Show a New Code") { host.beginPairing() }
                            .buttonStyle(SetupSmallButtonStyle())
                    } else {
                        Text("Pair an iPhone or iPad")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Install AetherNX Companion on the device first: the guide shows how. Then show a code here and type it there.")
                            .font(.system(size: 12))
                            .foregroundStyle(skin.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Show a Code") {
                            pairing = true
                            host.beginPairing()
                        }
                        .buttonStyle(SetupSmallButtonStyle(prominent: true))
                        Button("Install AetherNX Companion…") { guiding = true }
                            .buttonStyle(SetupSmallButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(gate.animation(.smooth(duration: 0.35)), value: code)
        .animation(gate.animation(.smooth(duration: 0.35)), value: paired?.id)
    }

    private var devices: some View {
        let reachable = model.devices.devices.filter(\.isReachable)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Devices connected to this Mac").font(.system(size: 13, weight: .semibold)).foregroundStyle(skin.secondaryText)
                if model.devices.isLoading { ProgressView().controlSize(.mini) }
            }
            if reachable.isEmpty, model.devices.hasLoaded {
                Text("No iPhone or iPad is connected now. Connect one with a cable when you want to install a game on it.")
                    .font(.system(size: 12))
                    .foregroundStyle(skin.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(reachable.enumerated()), id: \.element.id) { index, device in
                SetupCard(padding: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: device.systemImage)
                            .font(.system(size: 20))
                            .frame(width: 26)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: device.name).font(.system(size: 13, weight: .semibold))
                            Text(verbatim: device.summary).font(.system(size: 12)).foregroundStyle(skin.secondaryText)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .transition(.opacity.combined(with: .move(edge: .trailing)).animation(gate.animation(.smooth(duration: 0.35))?.delay(Double(index) * 0.06)))
            }
        }
        .animation(gate.animation(.smooth(duration: 0.35)), value: reachable.map(\.id))
    }

    private func stopPairing() {
        guard pairing || model.companion.pairingCode != nil else { return }
        pairing = false
        model.companion.endPairing()
    }
}
