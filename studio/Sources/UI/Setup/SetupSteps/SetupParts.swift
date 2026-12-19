import SwiftUI

// The pieces every step is made of, in the stage's skin: a heading, cards, a state icon that changes with a symbol effect, and the rule
// Luxury Gaming and Neo Japanese draw when a step arrives.

/// A step's title and paragraph, arriving with the step's entrance. `rises`: the title's lines rise one after another (VoiceOver reads
/// the text as it is). Only the Welcome step's does: a text renderer draws the title again on the CPU at every frame of it.
struct SetupHeading: View {
    let title: Text
    let text: Text
    var rises = false
    @Environment(\.setupSkin) private var skin
    @Environment(\.motionEntrance) private var entrance
    @Environment(\.setupFirstVisit) private var firstVisit
    @State private var risen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SetupRule()
            Group {
                if rises && firstVisit { title.textRenderer(RisingLines(progress: risen ? 1 : 0)) } else { title }
            }
                .font(titleFont)
                .tracking(skin.kind == .aether || skin.kind == .theme(.applePremium) ? -0.6 : 0)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .entrance(0)
            text
                .font(.system(size: 15))
                .foregroundStyle(skin.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .entrance(1)
        }
        .onAppear {
            if rises, firstVisit, let entrance { withAnimation(.settling(entrance.duration)) { risen = true } } else { risen = true }
        }
    }

    private var titleFont: Font {
        switch skin.kind {
        case .aether, .theme(.applePremium): .system(size: 32, weight: .bold)
        case .theme(.nextGenConsole): .system(size: 34, weight: .semibold)
        case .theme(.luxuryGaming): ThemeFont.georgia(34)
        case .theme(.neoJapanese): ThemeFont.mincho(32)
        }
    }
}

/// A hairline drawn from the left as the step arrives: gold in Luxury Gaming, ink in Neo Japanese; nothing in the other skins.
private struct SetupRule: View {
    @Environment(\.setupSkin) private var skin
    @Environment(\.motionEntrance) private var entrance
    @State private var drawn = false

    var body: some View {
        if skin.kind == .theme(.luxuryGaming) || skin.kind == .theme(.neoJapanese) {
            Rectangle()
                .fill(skin.kind == .theme(.luxuryGaming) ? skin.accent : skin.text)
                .frame(width: skin.kind == .theme(.luxuryGaming) ? 76 : nil, height: skin.kind == .theme(.luxuryGaming) ? 2 : 1.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .scaleEffect(x: drawn ? 1 : 0, anchor: .leading)
                .onAppear {
                    if entrance != nil { withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: SetupStage.changeWindow)) { drawn = true } } else { drawn = true }
                }
                .accessibilityHidden(true)
        }
    }
}

/// A rounded card in the skin's colours.
struct SetupCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: () -> Content
    @Environment(\.setupSkin) private var skin

    var body: some View {
        let radius = min(skin.buttonRadius, 14)
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(skin.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(skin.line, lineWidth: 1))
    }
}

/// Whether something is in place: a check that draws itself in, a mark that wiggles once, or a spinner while it is being found out. The
/// check draws and the mark wiggles when the state changes while it is on screen; a row that appears is drawn at rest (a step seen again
/// does not play every check again).
struct SetupStateIcon: View {
    enum State: Equatable { case ok, attention, working, off }

    let state: State
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate
    @SwiftUI.State private var nudge = 0

    var body: some View {
        ZStack {
            switch state {
            case .working:
                ProgressView().controlSize(.small)
            case .ok:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .transition(.drawOn(gate.level == .full))
            case .attention:
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                    .symbolEffect(.wiggle, options: .nonRepeating, value: nudge)
            case .off:
                Image(systemName: "circle.dashed")
                    .foregroundStyle(skin.secondaryText)
            }
        }
        .font(.system(size: 17, weight: .semibold))
        .frame(width: 22, height: 22)
        .animation(gate.animation(.default), value: state)
        .onChange(of: state) { _, state in if state == .attention, gate.level == .full { nudge += 1 } }
        .accessibilityHidden(true)
    }
}

/// A row of a card: a state, a title, a line under it, and what can be done about it.
struct SetupRow<Actions: View>: View {
    let state: SetupStateIcon.State
    let title: Text
    var detail: Text?
    @ViewBuilder var actions: () -> Actions
    @Environment(\.setupSkin) private var skin

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SetupStateIcon(state: state)
            VStack(alignment: .leading, spacing: 2) {
                title.font(.system(size: 14, weight: .semibold))
                if let detail {
                    detail.font(.system(size: 12)).foregroundStyle(skin.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            actions()
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == .ok ? Text("Ready") : state == .working ? Text("Checking") : Text("Needs attention"))
    }
}

/// A switch drawn by SwiftUI in the skin's colours. The system switch is an AppKit view: moved by a step's entrance, it made the window
/// work out its drag regions again at every frame, which was half of a step change's CPU.
struct SetupSwitchStyle: ToggleStyle {
    @Environment(\.setupSkin) private var skin
    @Environment(\.isEnabled) private var isEnabled
    @Environment(MotionGate.self) private var gate

    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(gate.animation(.snappy(duration: 0.2))) { configuration.isOn.toggle() } } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 8)
                Capsule()
                    .fill(configuration.isOn ? skin.control : skin.text.opacity(0.18))
                    .frame(width: 38, height: 22)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(.white)
                            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                            .padding(2)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// A small button in the skin, for actions inside a card.
struct SetupSmallButtonStyle: ButtonStyle {
    @Environment(\.setupSkin) private var skin
    @Environment(\.isEnabled) private var isEnabled
    @Environment(MotionGate.self) private var gate
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        let radius = min(skin.buttonRadius, 8)
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(prominent ? skin.accentLabel : skin.text)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .background(prominent ? skin.accent : skin.text.opacity(0.09), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(gate.animation(.easeOut(duration: 0.12), reduced: .easeOut(duration: 0.12)), value: configuration.isPressed)
    }
}

/// A place a file or a folder can be dropped: a dashed outline whose dashes march, and a light that breathes, only while something is
/// held over it.
struct SetupDropZone<Label: View>: View {
    let isTargeted: Bool
    @ViewBuilder var label: () -> Label
    @Environment(\.setupSkin) private var skin
    @Environment(MotionGate.self) private var gate

    var body: some View {
        let radius = min(skin.buttonRadius, 14)
        label()
            .frame(maxWidth: .infinity, minHeight: 92)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(skin.accent.opacity(isTargeted ? 0.14 : 0.04))
                if isTargeted, gate.level == .full {
                    // Endless only while a drag is held over the zone: removed, not hidden, when it leaves
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(skin.accent.opacity(0.12))
                        .phaseAnimator([0.3, 1.0]) { glow, phase in glow.opacity(phase) } animation: { _ in .easeInOut(duration: 0.9) }
                }
            }
            .overlay {
                if isTargeted, gate.level == .full {
                    // The dashes run around the outline: a phase of one dash and gap looks like none, so the jump back is unseen
                    Color.clear.phaseAnimator([0.0, 12.0]) { _, phase in
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(skin.accent, style: StrokeStyle(lineWidth: 1.5, dash: [7, 5], dashPhase: -phase))
                    } animation: { phase in phase > 0 ? .linear(duration: 0.5) : nil }
                } else {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(isTargeted ? skin.accent : skin.line, style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                }
            }
            .animation(gate.animation(.easeOut(duration: 0.2)), value: isTargeted)
    }
}
