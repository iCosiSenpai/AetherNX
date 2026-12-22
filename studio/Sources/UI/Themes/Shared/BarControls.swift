import SwiftUI

// How the controls of the themes' bars answer: search, the destination, Settings and the person. Each theme gives its colours once
// (`barLook`); the ground under the pointer, the press and the open state are the same everywhere, so what can be clicked looks it.

/// A bar's colours for its controls.
struct BarLook {
    /// Behind a control under the pointer, and stronger behind one whose panel is open.
    var ground = Color.primary.opacity(0.08)
    var openGround = Color.primary.opacity(0.14)
    /// The ring around the person's picture, its running job's progress, and the chevron beside it.
    var ring = Color.accentColor
    var ink = Color.primary
    /// The colour behind the bar: the ring of the dot that says a device is connected.
    var bar = Color.clear
    var radius: CGFloat = 999
}

/// What the pointer does to a control now, for the parts of its label that move with it (the chevron, the ring).
struct BarControlState: Equatable {
    var hovering = false
    var pressed = false
    var open = false
}

extension EnvironmentValues {
    @Entry var barLook = BarLook()
    @Entry var barControl = BarControlState()
}

/// A control of a bar: a ground comes up under the pointer and stays while its panel is open, and a press sinks a little. The ground is
/// drawn outside the label's box, so nothing in the bar moves.
struct BarButtonStyle: ButtonStyle {
    var open = false

    func makeBody(configuration: Configuration) -> some View { BarControlBody(label: configuration.label, pressed: configuration.isPressed, open: open) }
}

extension View {
    /// The same answer to the pointer for a control that keeps the button style of its theme (search, Settings). `enabled`: whether the
    /// control can be used now, when it is switched off inside itself (search, with an empty library).
    func barHover(enabled: Bool = true) -> some View { BarControlBody(label: self, pressed: false, open: false, answers: enabled) }
}

private struct BarControlBody<Label: View>: View {
    let label: Label
    let pressed: Bool
    let open: Bool
    var answers = true
    @Environment(\.barLook) private var look
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.themeMotion) private var motion
    @Environment(MotionGate.self) private var gate
    @State private var hovering = false

    var body: some View {
        let under = hovering && isEnabled && answers
        let lit = under || open
        label
            .environment(\.barControl, BarControlState(hovering: under, pressed: pressed, open: open))
            .background {
                RoundedRectangle(cornerRadius: look.radius, style: .continuous)
                    .fill(open ? look.openGround : look.ground)
                    .padding(.horizontal, -10)
                    .padding(.vertical, -8)
                    .opacity(lit ? 1 : 0)
                    .scaleEffect(lit || gate.level != .full ? 1 : 0.86)
            }
            .contentShape(Rectangle().inset(by: -8))
            .scaleEffect(pressed && gate.level == .full ? 0.95 : 1)
            .opacity(isEnabled ? (pressed ? 0.8 : 1) : 0.4)
            .animation(motion.quick, value: pressed)
            .animation(motion.quick, value: open)
            .onHover { inside in withAnimation(motion.quick) { hovering = inside } }
    }
}

/// The person in a bar: their picture in a ring and a chevron, as the destination beside it has, so it reads as a menu before the pointer
/// gets there. The ring draws itself once as the bar appears; while a job runs it is the job's progress; a dot says that a paired iPhone or
/// iPad is connected now. `name` is drawn between the picture and the chevron where the bar has room (Apple Premium's sidebar).
struct ProfileChip: View {
    let avatar: ProfileAvatar
    var name: Text?
    /// The symbol after it, turned over while the panel is open; nil where the bar is too narrow for one.
    var chevron: String? = "chevron.down"
    @Environment(AppModel.self) private var model
    @Environment(\.barLook) private var look
    @Environment(\.barControl) private var control
    @Environment(\.themeMotion) private var motion
    @Environment(MotionGate.self) private var gate
    @State private var drawn = false

    var body: some View {
        let signal = ProfileSignal(model)
        let live = control.hovering || control.open
        HStack(spacing: 9) {
            avatar
                .scaleEffect(live && gate.level == .full ? 1.06 : 1)
                .padding(3.5)
                .overlay { ring(signal, live: live) }
                .overlay(alignment: .bottomTrailing) {
                    if signal.connected {
                        Circle().fill(.green)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().strokeBorder(look.bar, lineWidth: 1.5).padding(-1.5))
                            .offset(x: 0.5, y: 0.5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(motion.standard, value: signal)
            if let name { name }
            if let chevron {
                Image(systemName: chevron)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(look.ink.opacity(live ? 1 : 0.7))
                    .rotationEffect(.degrees(control.open ? -180 : 0))
                    .offset(y: control.hovering && !control.open && gate.level == .full ? 1.5 : 0)
                    .accessibilityHidden(true)
            }
        }
        .animation(motion.quick, value: control)
        .contentShape(Rectangle())
        .onAppear {
            guard !drawn else { return }
            if gate.level == .full { withAnimation(.easeOut(duration: 0.9).delay(0.35)) { drawn = true } } else { drawn = true }
        }
    }

    /// The ring at rest, brighter under the pointer; a running job's progress over a fainter one.
    private func ring(_ signal: ProfileSignal, live: Bool) -> some View {
        ZStack {
            Circle().trim(from: 0, to: drawn ? 1 : 0)
                .stroke(look.ring.opacity(signal.running ? 0.28 : live ? 1 : 0.75), style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
            if signal.running {
                Circle().trim(from: 0, to: max(0.04, signal.progress))
                    .stroke(look.ring, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .transition(.opacity)
            }
        }
        .rotationEffect(.degrees(-90))
        .padding(0.875)
        .shadow(color: look.ring.opacity(live ? 0.55 : 0), radius: 6)
        .accessibilityHidden(true)
    }
}

/// What the person's picture says about now: only things that are so.
struct ProfileSignal: Equatable {
    var running = false
    var progress = 0.0
    var connected = false

    @MainActor init(_ model: AppModel) {
        running = model.job?.isRunning == true
        progress = running ? min(1, max(0, model.job?.fraction ?? 0)) : 0
        connected = !model.companion.connected.isEmpty
    }
}
