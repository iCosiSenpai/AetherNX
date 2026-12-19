import SwiftUI

/// Step 2, the first-run disclosure (D-6): what AetherNX sends over the network, each with its own place in Settings, and the two
/// choices to make now, artwork and the update check. A diagram draws a line from this Mac to each service only while it is on, so turning artwork on or off
/// shows what it changes. At a first run the choice is written at Done; at a walk again it is written at once, as Settings does.
struct SetupNetworkStep: View {
    @Bindable var flow: SetupFlow
    @Environment(\.setupSkin) private var skin
    @AppStorage(Pref.checkUpdatesAtLaunch) private var checksUpdates = true
    @AppStorage(Pref.onlinePlay) private var onlinePlay = false
    @AppStorage(Pref.companionLink) private var companion = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SetupHeading(title: Text("What goes over the network"),
                         text: Text("Your games and their builds stay on this Mac. Apart from what you start yourself, such as downloading the engine or installing a tool, this is what AetherNX sends over the network."))
            NetworkDiagram(services: [
                .init(name: "nlib.cc", symbol: "photo.on.rectangle", on: flow.downloadsArtwork),
                .init(name: "Wikipedia", symbol: "book.closed", on: flow.downloadsArtwork),
                .init(name: "GitHub", symbol: "arrow.down.circle", on: checksUpdates),
                .init(name: "Nextendo", symbol: "gamecontroller", on: onlinePlay),
                .init(name: String(localized: "Local network"), symbol: "wifi", on: companion),
            ])
            .frame(height: 168)
            .allowsHitTesting(false)   // a picture: nothing in it takes a click
            .entrance(2)
            SetupCard {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $flow.downloadsArtwork) {
                        Text("Download artwork").font(.system(size: 14, weight: .semibold))
                    }
                    .toggleStyle(SetupSwitchStyle())
                    Text("Box art and publisher details for your games. Each game's title ID goes to nlib.cc; for a game nlib.cc does not list, the game's name goes to Wikipedia. The pictures are kept on this Mac.")
                        .font(.system(size: 12))
                        .foregroundStyle(skin.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if flow.mode == .firstRun {
                        Text("Off unless you turn it on. You can change it later in Settings › General.")
                            .font(.system(size: 11))
                            .foregroundStyle(skin.secondaryText)
                    }
                }
            }
            .entrance(3)
            // The update check can be turned off here, before its first contact: it runs at the end of the setup (D-6), not before
            SetupCard {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $checksUpdates) {
                        Text("Check for updates at launch").font(.system(size: 14, weight: .semibold))
                    }
                    .toggleStyle(SetupSwitchStyle())
                    Text("At launch, AetherNX asks GitHub for its latest release, and the engine folder asks its Git remote on GitHub for new changes. You can turn this off in Settings › Updates.")
                        .font(.system(size: 12))
                        .foregroundStyle(skin.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .entrance(3)
            VStack(alignment: .leading, spacing: 10) {
                Text("Also on the network")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(skin.secondaryText)
                serviceRow(Text("Online play"), on: onlinePlay,
                           Text("Off until you turn it on in Settings › Online. Then AetherNX signs you in to Nextendo, and the games you play online connect to it."))
                serviceRow(Text("AetherNX Companion"), on: companion,
                           Text("Off until you turn it on in Settings › Companion. Then this Mac can be found on your local network by the iPhone or iPad you pair."))
            }
            .entrance(4)
        }
    }

    private func serviceRow(_ title: Text, on: Bool, _ detail: Text) -> some View {
        SetupCard(padding: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    title.font(.system(size: 13, weight: .semibold))
                    detail.font(.system(size: 12)).foregroundStyle(skin.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(on ? "Turned on" : "Turned off")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(on ? skin.accentLabel : skin.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(on ? skin.accent : skin.text.opacity(0.08), in: Capsule())
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// This Mac on the left, the services on the right, a line drawn to each one that is on. Motion that explains: a line draws or erases
/// itself when its service turns on or off, and the service's symbol bounces once.
private struct NetworkDiagram: View {
    struct Service: Identifiable {
        var name: String
        var symbol: String
        var on: Bool
        var id: String { name }
    }

    let services: [Service]
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let mac = CGPoint(x: 48, y: size.height / 2)
            let chipX = max(220, size.width - 170)
            ZStack(alignment: .topLeading) {
                ForEach(Array(services.enumerated()), id: \.element.id) { index, service in
                    let end = CGPoint(x: chipX, y: y(index, in: size.height))
                    Connector(from: CGPoint(x: mac.x + 34, y: mac.y), to: end)
                        .stroke(skin.line, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    Connector(from: CGPoint(x: mac.x + 34, y: mac.y), to: end)
                        .trim(from: 0, to: service.on ? 1 : 0)
                        .stroke(skin.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .animation(gate.animation(.easeInOut(duration: 0.35)), value: service.on)
                    chip(service)
                        .position(x: chipX + 72, y: end.y)
                }
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(skin.text)
                    .position(mac)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Services AetherNX contacts now: \(services.filter(\.on).map(\.name).formatted(.list(type: .and)))"))
    }

    private func y(_ index: Int, in height: CGFloat) -> CGFloat {
        let step = height / CGFloat(services.count)
        return step * (CGFloat(index) + 0.5)
    }

    private func chip(_ service: Service) -> some View {
        HStack(spacing: 6) {
            Image(systemName: service.symbol)
                .font(.system(size: 11, weight: .semibold))
                .symbolEffect(.bounce, options: .nonRepeating, value: service.on && gate.level == .full)
            Text(verbatim: service.name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(service.on ? skin.text : skin.secondaryText)
        .padding(.horizontal, 10)
        .frame(width: 144, height: 26, alignment: .leading)
        .background(service.on ? skin.accent.opacity(skin.dark ? 0.22 : 0.14) : skin.text.opacity(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(service.on ? skin.accent.opacity(0.6) : skin.line, lineWidth: 1))
        .opacity(service.on ? 1 : 0.6)
        .animation(gate.animation(.easeOut(duration: 0.25)), value: service.on)
    }
}

/// A curve from this Mac to a service.
private struct Connector: Shape {
    let from: CGPoint
    let to: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        let bend = (to.x - from.x) * 0.5
        path.addCurve(to: to, control1: CGPoint(x: from.x + bend, y: from.y), control2: CGPoint(x: to.x - bend, y: to.y))
        return path
    }
}
