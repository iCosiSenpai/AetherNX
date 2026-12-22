import SwiftUI

// The guide's pictures, drawn with shapes in the theme's palette: what a person sees in Xcode and on the iPhone, in the places the steps name.
// No Apple screenshot is copied; each picture is a sketch, with no words that a system language would change (the steps say the words).

/// A Mac window of Xcode, sketched: the traffic lights, a sidebar, and one row highlighted where the step points.
struct XcodeWindowArt: View {
    enum Highlight { case none, accounts, plus }
    let highlight: Highlight
    @Environment(\.studioPalette) private var palette
    @Environment(MotionGate.self) private var gate

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(palette.surface)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.surfaceStroke, lineWidth: 1))
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(palette.separator).frame(width: 9, height: 9) }
                }
                .padding(12)
            }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(0..<4, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 3).fill(index == 1 ? palette.selection : palette.separator)
                            .frame(width: index == 1 ? 118 : 96, height: 9)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 40).padding(.leading, 14).padding(.bottom, 16)
            }
            .overlay(alignment: .topTrailing) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Circle().fill(palette.accent.opacity(0.85)).frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 5) {
                            RoundedRectangle(cornerRadius: 3).fill(palette.ink.opacity(0.7)).frame(width: 96, height: 8)
                            RoundedRectangle(cornerRadius: 3).fill(palette.secondary.opacity(0.5)).frame(width: 64, height: 7)
                        }
                        Spacer(minLength: 0)
                        ZStack {
                            Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                                .foregroundStyle(highlight == .plus ? palette.onAccent : palette.ink)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(highlight == .plus ? palette.accent : palette.control))
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(highlight == .accounts ? palette.selection : palette.control.opacity(0.6)))
                    RoundedRectangle(cornerRadius: 7).fill(palette.control.opacity(0.7)).frame(height: 28)
                    RoundedRectangle(cornerRadius: 7).fill(palette.control.opacity(0.5)).frame(height: 28)
                }
                .padding(.top, 40).padding(.trailing, 16).padding(.leading, 150)
            }
            .overlay(alignment: .bottomTrailing) {
                Pointer(palette: palette, pulses: gate.ambientRuns && highlight != .none)
                    .padding(.trailing, 74).padding(.bottom, 26)
            }
    }
}

/// An arrow pointing at what the step names. It breathes only while motion runs (MotionGate.ambientRuns); otherwise it is still.
private struct Pointer: View {
    let palette: StudioPalette
    let pulses: Bool
    @State private var lifted = false

    var body: some View {
        Image(systemName: "arrow.up.left")
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(palette.accent)
            .offset(x: lifted ? -4 : 0, y: lifted ? -4 : 0)
            .animation(pulses ? .easeInOut(duration: 1.1).repeatForever(autoreverses: true) : .default, value: lifted)
            .onAppear { lifted = pulses }
            .onChange(of: pulses) { _, now in lifted = now }
            .accessibilityHidden(true)
    }
}

/// The screen a phone shows in the picture.
enum PhoneScreen: Sendable {
    case cable, developerMode, trustAlert, untrusted, vpnDevice, localNetwork
}

/// An iPhone, sketched, with the screen the step means: a list with the row that matters marked, or an alert.
struct PhoneArt: View {
    let screen: PhoneScreen
    @Environment(\.studioPalette) private var palette
    @Environment(MotionGate.self) private var gate

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color.black.opacity(palette.colorScheme == .dark ? 0.55 : 0.85))
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(palette.window)
                .padding(6)
                .overlay(alignment: .top) {
                    Capsule().fill(Color.black).frame(width: 56, height: 16).padding(.top, 11)
                }
                .overlay { content.padding(.horizontal, 14).padding(.top, 36).padding(.bottom, 14) }
        }
        .aspectRatio(0.5, contentMode: .fit)
        .frame(height: 230)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var content: some View {
        switch screen {
        case .cable:
            VStack(spacing: 14) {
                Spacer(minLength: 0)
                Image(systemName: "cable.connector.horizontal").font(.system(size: 30)).foregroundStyle(palette.accent)
                RoundedRectangle(cornerRadius: 8).fill(palette.control).frame(height: 22)
                RoundedRectangle(cornerRadius: 3).fill(palette.ink.opacity(0.7)).frame(width: 70, height: 8)
                Capsule().fill(palette.accent).frame(height: 24)
                Spacer(minLength: 0)
            }
        case .developerMode:
            VStack(spacing: 9) {
                ForEach(0..<3, id: \.self) { _ in row(width: nil) }
                row(width: nil, marked: true, toggle: true)
                Spacer(minLength: 0)
            }
        case .trustAlert, .untrusted:
            VStack(spacing: 12) {
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).fill(palette.ink.opacity(0.7)).frame(width: 90, height: 8)
                    RoundedRectangle(cornerRadius: 3).fill(palette.secondary.opacity(0.5)).frame(width: 130, height: 6)
                    HStack(spacing: 8) {
                        Capsule().fill(palette.control).frame(height: 22)
                        Capsule().fill(screen == .untrusted ? palette.accent : palette.control).frame(height: 22)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14).fill(palette.surface))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                Spacer(minLength: 0)
            }
        case .vpnDevice:
            VStack(spacing: 9) {
                ForEach(0..<2, id: \.self) { _ in row(width: nil) }
                row(width: nil, marked: true)
                Spacer(minLength: 0)
            }
        case .localNetwork:
            VStack(spacing: 12) {
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    Image(systemName: "network").font(.system(size: 18)).foregroundStyle(palette.accent)
                    RoundedRectangle(cornerRadius: 3).fill(palette.ink.opacity(0.7)).frame(width: 96, height: 8)
                    HStack(spacing: 8) {
                        Capsule().fill(palette.control).frame(height: 22)
                        Capsule().fill(palette.accent).frame(height: 22)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14).fill(palette.surface))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                Spacer(minLength: 0)
            }
        }
    }

    private func row(width: CGFloat?, marked: Bool = false, toggle: Bool = false) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3).fill(palette.ink.opacity(0.55)).frame(width: width ?? 84, height: 7)
            Spacer(minLength: 0)
            if toggle {
                Capsule().fill(palette.accent).frame(width: 30, height: 16)
            } else {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(palette.secondary)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(marked ? palette.selection : palette.surface))
        .overlay(alignment: .trailing) {
            if marked, gate.ambientRuns {
                Circle().stroke(palette.accent, lineWidth: 2).frame(width: 18, height: 18).padding(.trailing, 8)
                    .phaseAnimator([0.0, 1.0]) { view, phase in view.opacity(0.35 + 0.65 * phase) } animation: { _ in .easeInOut(duration: 1.2) }
            }
        }
    }
}

/// The iPhone and the Mac joined by a cable: the connection step's picture. The cable's dot runs only while motion runs.
struct CableArt: View {
    @Environment(\.studioPalette) private var palette
    @Environment(MotionGate.self) private var gate
    @State private var along = false

    var body: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.surface)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.surfaceStroke, lineWidth: 1))
                .overlay { Image(systemName: "laptopcomputer").font(.system(size: 34)).foregroundStyle(palette.ink.opacity(0.75)) }
                .frame(width: 130, height: 96)
            ZStack {
                Capsule().fill(palette.separator).frame(height: 4)
                Circle().fill(palette.accent).frame(width: 9, height: 9)
                    .offset(x: along ? 40 : -40)
                    .opacity(gate.ambientRuns ? 1 : 0)
                    .animation(gate.ambientRuns ? .easeInOut(duration: 1.6).repeatForever(autoreverses: true) : .default, value: along)
            }
            .frame(maxWidth: .infinity)
            PhoneArt(screen: .cable)
                .frame(width: 96, height: 170)
        }
        .onAppear { along = gate.ambientRuns }
        .onChange(of: gate.ambientRuns) { _, now in along = now }
        .accessibilityHidden(true)
    }
}
