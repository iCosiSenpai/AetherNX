import SwiftUI

// The guide's pictures: each step as a small scene on the theme's own light (AmbientStage), drawn with shapes. An iPhone or a window of Xcode
// shows what the step asks for, and acts it out: the switch that turns, the button that is pressed, the cable that connects. No Apple picture is
// copied. A scene goes round only while the window is seen and motion is full (MotionGate.ambientRuns); otherwise it rests on its last moment,
// which is the one that says what to do.

/// The scene of a step.
struct CompanionScene: View {
    let step: CompanionStep
    /// The install's progress, while it runs.
    var progress: Double?
    var installing = false
    var finished = false
    @Environment(\.studioPalette) private var palette
    @Environment(MotionGate.self) private var gate

    var body: some View {
        ZStack {
            AmbientStage(theme: palette.theme, gain: gate.level == .full ? 0.8 : 0, running: gate.ambientRuns)
            Group {
                switch step {
                case .xcode: Acts(count: 3, seconds: 1.5) { XcodeScene(act: $0, account: false) }
                case .account: Acts(count: 4, seconds: 1.5) { XcodeScene(act: $0, account: true) }
                case .connect: Acts(count: 4, seconds: 1.3) { ConnectScene(act: $0) }
                case .developerMode: Acts(count: 4, seconds: 1.4) { DeveloperModeScene(act: $0) }
                case .install: InstallScene(progress: progress, installing: installing)
                case .trust: Acts(count: 4, seconds: 1.6) { TrustScene(act: $0) }
                case .pair: Acts(count: 3, seconds: 1.6) { PairScene(act: $0) }
                case .done: DoneScene()
                }
            }
        }
        .frame(height: 232)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// The moments of a scene, one after another, over and over while motion runs; at rest, the last one. Between two moments nothing is animated: a
/// phase animator kept the window updating through its waits too, for as long as the guide was open.
private struct Acts<Scene: View>: View {
    let count: Int
    let seconds: Double
    @ViewBuilder var scene: (Int) -> Scene
    @Environment(MotionGate.self) private var gate
    @State private var act = 0

    var body: some View {
        scene(gate.ambientRuns ? act : count - 1)
            .task(id: gate.ambientRuns) {
                act = 0
                guard gate.ambientRuns else { return }
                while !Task.isCancelled {
                    // The last moment stays longer; back to the start is a cut, not the scene played backwards
                    try? await Task.sleep(for: .seconds(act == count - 1 ? seconds * 1.4 : seconds))
                    guard !Task.isCancelled else { return }
                    let next = (act + 1) % count
                    withAnimation(next == 0 ? .easeInOut(duration: 0.25) : .settling(0.55)) { act = next }
                }
            }
    }
}

// MARK: The devices

/// The colours of a system screen, as the Mac's appearance has them: a picture of iOS looks like iOS in every theme.
private struct ScreenInk {
    let dark: Bool
    var ground: Color { dark ? Color(white: 0.07) : Color(red: 0.95, green: 0.95, blue: 0.97) }
    var card: Color { dark ? Color(white: 0.16) : .white }
    var text: Color { dark ? .white : Color(white: 0.1) }
    var faint: Color { text.opacity(0.22) }
    var blue: Color { Color(red: 0.04, green: 0.52, blue: 1) }
    var green: Color { Color(red: 0.2, green: 0.78, blue: 0.35) }
}

/// An iPhone standing on the scene's lower edge, larger than the scene: its screen is what matters.
private struct Phone<Screen: View>: View {
    var width: CGFloat = 172
    @ViewBuilder var screen: (ScreenInk) -> Screen
    @Environment(\.studioPalette) private var palette

    var body: some View {
        let ink = ScreenInk(dark: palette.colorScheme == .dark)
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: width * 0.17, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.62), Color(white: 0.3), Color(white: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: width * 0.155, style: .continuous).fill(.black).padding(2.5)
            RoundedRectangle(cornerRadius: width * 0.13, style: .continuous).fill(ink.ground).padding(6.5)
            screen(ink)
                .padding(.horizontal, 15)
                .padding(.top, 36)
            Capsule().fill(.black).frame(width: width * 0.3, height: 14).padding(.top, 13)
        }
        .frame(width: width, height: width * 2.05)
        .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
        .offset(y: width * 2.05 / 2 - 232 / 2 + 22)
    }
}

/// A row of a settings list: a line for its words, or the words themselves when the step names them.
private struct ListRow: View {
    let ink: ScreenInk
    var title: LocalizedStringKey?
    var marked = false
    var isOn: Bool?
    var width: CGFloat = 62

    var body: some View {
        HStack(spacing: 6) {
            if let title {
                Text(title).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(ink.text).lineLimit(1).minimumScaleFactor(0.6)
            } else {
                Capsule().fill(ink.faint).frame(width: width, height: 6)
            }
            Spacer(minLength: 0)
            if let isOn {
                Capsule().fill(isOn ? ink.green : ink.faint)
                    .frame(width: 25, height: 15)
                    .overlay(alignment: isOn ? .trailing : .leading) { Circle().fill(.white).padding(1.5).shadow(radius: 0.5) }
            } else {
                Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold)).foregroundStyle(ink.faint)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 27)
        .background(ink.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ink.blue, lineWidth: marked ? 2 : 0))
        .scaleEffect(marked ? 1.05 : 1)
    }
}

/// A system alert with two buttons; the one to press is filled.
private struct Alert: View {
    let ink: ScreenInk
    var symbol: String?
    var title: LocalizedStringKey?
    let action: LocalizedStringKey
    var pressed = false

    var body: some View {
        VStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(ink.blue) }
            if let title {
                Text(title).font(.system(size: 9.5, weight: .bold)).foregroundStyle(ink.text).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
            }
            VStack(spacing: 4) {
                Capsule().fill(ink.faint).frame(width: 96, height: 5)
                Capsule().fill(ink.faint).frame(width: 74, height: 5)
            }
            HStack(spacing: 6) {
                Capsule().fill(ink.faint).frame(height: 21)
                Text(action).font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 5)
                    .frame(maxWidth: .infinity).frame(height: 21)
                    .background(ink.blue.opacity(pressed ? 0.65 : 1), in: Capsule())
                    .scaleEffect(pressed ? 0.93 : 1)
            }
        }
        .padding(11)
        .background(ink.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}

/// The Companion's icon as the device shows it, drawn small: the brushed mark on midnight blue.
private struct CompanionIcon: View {
    var size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.03, green: 0.06, blue: 0.24), Color(red: 0.0, green: 0.0, blue: 0.09)], startPoint: .top, endPoint: .bottom))
            .overlay { BrandGlyph().fill(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.58)], startPoint: .topLeading, endPoint: .bottomTrailing)).padding(size * 0.2) }
            .overlay { RoundedRectangle(cornerRadius: size * 0.23, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 0.75) }
            .frame(width: size, height: size)
    }
}

// MARK: The scenes

/// Xcode's Settings: the iOS platform coming down (Components), or an Apple Account added and its Personal Team listed (Accounts).
private struct XcodeScene: View {
    let act: Int
    let account: Bool
    @Environment(\.studioPalette) private var palette

    var body: some View {
        let ink = ScreenInk(dark: palette.colorScheme == .dark)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 5) {
                    ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) { Circle().fill($0).frame(width: 9, height: 9) }
                }
                .padding(.bottom, 6)
                ForEach(0..<5, id: \.self) { index in
                    let chosen = index == (account ? 1 : 3)
                    HStack(spacing: 6) {
                        Image(systemName: ["gearshape", "at", "hammer", "square.stack.3d.down.right", "keyboard"][index]).font(.system(size: 9, weight: .semibold)).frame(width: 13)
                        Capsule().fill(chosen ? .white.opacity(0.95) : ink.faint).frame(width: [38, 52, 44, 58, 40][index], height: 6)
                    }
                    .foregroundStyle(chosen ? .white : ink.text.opacity(0.55))
                    .padding(.horizontal, 7)
                    .frame(width: 104, height: 22, alignment: .leading)
                    .background(chosen ? ink.blue : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                Spacer(minLength: 0)
            }
            .padding(13)
            .background(ink.ground)
            VStack(spacing: 10) {
                if account { accounts(ink) } else { platforms(ink) }
                Spacer(minLength: 0)
            }
            .padding(16)
            .padding(.top, 16)
            .frame(maxWidth: .infinity)
            .background(ink.card)
        }
        .frame(width: 430, height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
        .offset(y: 24)
    }

    private func platforms(_ ink: ScreenInk) -> some View {
        ForEach(0..<2, id: \.self) { index in
            HStack(spacing: 10) {
                Image(systemName: index == 0 ? "iphone" : "desktopcomputer").font(.system(size: 17)).foregroundStyle(ink.blue).frame(width: 26)
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: index == 0 ? "iOS 27" : "macOS 27").font(.system(size: 11, weight: .semibold)).foregroundStyle(ink.text)
                    Capsule().fill(ink.faint).frame(width: 150, height: 5)
                        .overlay(alignment: .leading) { if index == 0 { Capsule().fill(ink.blue).frame(width: [4, 90, 150][min(act, 2)], height: 5) } }
                        .opacity(index == 0 ? 1 : 0.4)
                }
                Spacer(minLength: 0)
                Image(systemName: index == 1 || act >= 2 ? "checkmark.circle.fill" : "arrow.down.circle").font(.system(size: 17)).foregroundStyle(index == 1 || act >= 2 ? ink.green : ink.blue)
            }
            .padding(10)
            .background(ink.ground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func accounts(_ ink: ScreenInk) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 26)).foregroundStyle(ink.blue)
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(ink.text.opacity(0.6)).frame(width: 96, height: 7)
                    Capsule().fill(ink.faint).frame(width: 130, height: 5)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(ink.ground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(act >= 2 ? 1 : 0)
            .offset(y: act >= 2 ? 0 : -8)
            HStack(spacing: 8) {
                Image(systemName: "person.2.fill").font(.system(size: 11)).foregroundStyle(ink.green)
                Text(verbatim: "Personal Team").font(.system(size: 11, weight: .semibold)).foregroundStyle(ink.text)
                Spacer(minLength: 0)
                Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(ink.green)
            }
            .padding(10)
            .background(ink.ground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(act >= 3 ? 1 : 0)
            .offset(y: act >= 3 ? 0 : -8)
            HStack {
                Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(ink.blue, in: Circle())
                    .scaleEffect(act == 1 ? 0.82 : 1)
                    .overlay(Circle().stroke(ink.blue, lineWidth: 2).scaleEffect(act == 1 ? 1.6 : 1).opacity(act == 0 ? 0.9 : 0))
                Spacer()
            }
        }
    }
}

/// The cable from the Mac to the device, then the question to trust this Mac.
private struct ConnectScene: View {
    let act: Int
    @Environment(\.studioPalette) private var palette

    var body: some View {
        let ink = ScreenInk(dark: palette.colorScheme == .dark), stage = AmbientStage.ink(palette.theme)
        ZStack {
            HStack(spacing: 0) {
                Image(systemName: "macbook").font(.system(size: 112, weight: .ultraLight)).foregroundStyle(stage.opacity(0.95))
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
                ZStack(alignment: .leading) {
                    Capsule().fill(stage.opacity(0.18)).frame(height: 5)
                    Capsule().fill(ink.blue).frame(width: act >= 1 ? 118 : 0, height: 5)
                }
                .frame(width: 118)
                Spacer(minLength: 0)
            }
            .frame(width: 470)
            .offset(y: 26)
            Phone(width: 160) { ink in
                VStack {
                    Spacer().frame(height: 26)
                    Alert(ink: ink, symbol: "laptopcomputer.and.iphone", action: "Trust", pressed: act == 3)
                        .opacity(act >= 2 ? 1 : 0)
                        .scaleEffect(act >= 2 ? 1 : 0.85)
                }
            }
            .offset(x: 150)
        }
    }
}

/// Privacy & Security, scrolled to its end: the row is there, and its switch turns.
private struct DeveloperModeScene: View {
    let act: Int

    var body: some View {
        Phone(width: 190) { ink in
            VStack(spacing: 6) {
                ForEach(0..<6, id: \.self) { index in ListRow(ink: ink, width: [70, 54, 80, 62, 76, 58][index]) }
                ListRow(ink: ink, title: "Developer Mode", marked: act >= 2, isOn: act >= 3)
                    .padding(.top, 6)
            }
            .offset(y: act >= 1 ? -112 : 0)
            .frame(height: 170, alignment: .top)
            .clipped()
        }
    }
}

/// The app's icon coming down on the device, its ring the install's progress.
private struct InstallScene: View {
    let progress: Double?
    let installing: Bool
    @Environment(MotionGate.self) private var gate
    @State private var landed = false

    var body: some View {
        Phone(width: 190) { ink in
            VStack(spacing: 12) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 9), count: 4), spacing: 10) {
                    ForEach(0..<7, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill([Color.orange, .green, .blue, .pink, .purple, .teal, .indigo][index].opacity(0.55))
                            .frame(width: 30, height: 30)
                    }
                    CompanionIcon(size: 30)
                        .overlay {
                            if installing {
                                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.black.opacity(0.45))
                                Circle().trim(from: 0, to: max(0.05, progress ?? 0.12)).stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                    .rotationEffect(.degrees(-90)).padding(7)
                                    .animation(gate.animation(.smooth(duration: 0.4)), value: progress)
                            }
                        }
                        .scaleEffect(landed ? 1 : 2.2)
                        .opacity(landed ? 1 : 0)
                        .offset(y: landed ? 0 : -30)
                }
            }
            .padding(.top, 8)
        }
        .onAppear { withAnimation(gate.animation(.spring(duration: 0.6, bounce: 0.35).delay(0.3))) { landed = true } }
    }
}

/// "Untrusted Developer", then the place where the developer is trusted, then Trust.
private struct TrustScene: View {
    let act: Int

    var body: some View {
        Phone(width: 190) { ink in
            ZStack(alignment: .top) {
                VStack(spacing: 6) {
                    ListRow(ink: ink, width: 72)
                    ListRow(ink: ink, title: "VPN & Device Management", marked: act == 1)
                    ListRow(ink: ink, width: 56)
                    ListRow(ink: ink, width: 84)
                }
                .opacity(act == 1 ? 1 : 0.25)
                Alert(ink: ink, symbol: "exclamationmark.shield", title: "Untrusted Developer", action: "Cancel")
                    .padding(.top, 10)
                    .opacity(act == 0 ? 1 : 0)
                Alert(ink: ink, symbol: "checkmark.shield", action: "Trust", pressed: act == 3)
                    .padding(.top, 14)
                    .opacity(act >= 2 ? 1 : 0)
                    .scaleEffect(act >= 2 ? 1 : 0.88)
            }
        }
    }
}

/// The device's camera on the Mac's code: the frame closes on it, and it is read.
private struct PairScene: View {
    let act: Int

    var body: some View {
        Phone(width: 190) { ink in
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.85))
                Image(systemName: "qrcode").font(.system(size: 74)).foregroundStyle(.white)
                Image(systemName: "viewfinder").font(.system(size: act >= 1 ? 116 : 138, weight: .ultraLight)).foregroundStyle(act >= 2 ? ink.green : .yellow)
                Image(systemName: "checkmark.circle.fill").font(.system(size: 38)).foregroundStyle(.white, ink.green)
                    .scaleEffect(act >= 2 ? 1 : 0.4)
                    .opacity(act >= 2 ? 1 : 0)
            }
            .frame(height: 158)
        }
    }
}

/// The Companion on its device, there.
private struct DoneScene: View {
    @Environment(MotionGate.self) private var gate
    @State private var arrived = false

    var body: some View {
        Phone(width: 190) { ink in
            VStack(spacing: 12) {
                CompanionIcon(size: 74)
                    .scaleEffect(arrived ? 1 : 0.6)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 26)).foregroundStyle(.white, ink.green)
                            .offset(x: 9, y: 9)
                            .scaleEffect(arrived ? 1 : 0)
                    }
                Capsule().fill(ink.faint).frame(width: 84, height: 7)
            }
            .padding(.top, 22)
        }
        .onAppear { withAnimation(gate.animation(.spring(duration: 0.7, bounce: 0.4).delay(0.25))) { arrived = true } }
    }
}
