import AppKit
import SwiftUI

/// The colours and shapes the stage takes: a neutral "Aether" skin for a first run until a theme is chosen, then the theme's own
/// (animated setup spec §4, the setup in each theme's skin). A walk again takes the theme's from the start.
struct SetupSkin: Equatable {
    enum Kind: Equatable { case aether, theme(StudioTheme) }

    var kind: Kind
    var palette: SetupPalette
    var text: Color
    var accent: Color
    var accentLabel: Color
    var card: Color
    var line: Color
    /// The brand glyph's colour: the theme's BrandMark's, so the hand-off lands on the same colour.
    var brand: Color
    var dark: Bool
    var buttonRadius: CGFloat
    /// A switch's colour when on: the accent, except where the accent is white (Next-Gen Console) and the knob would vanish.
    var control: Color { kind == .theme(.nextGenConsole) ? ConsoleStyle.accent : accent }

    static let aether = SetupSkin(kind: .aether,
                                  palette: SetupPalette(base: Color(hex: 0x08151D),
                                                        lights: [Color(hex: 0x1F7A8C, opacity: 0.55), Color(hex: 0x2C4FA0, opacity: 0.45), Color(hex: 0x5D4AA8, opacity: 0.35)],
                                                        specks: Color(hex: 0xBFE8F0, opacity: 0.75)),
                                  text: .white, accent: Color(hex: 0x5CC8DA), accentLabel: Color(hex: 0x04121A), card: .white.opacity(0.07),
                                  line: .white.opacity(0.16), brand: Color(hex: 0x5CC8DA), dark: true, buttonRadius: 10)

    static func theme(_ theme: StudioTheme) -> SetupSkin {
        switch theme {
        case .applePremium:
            SetupSkin(kind: .theme(theme),
                      palette: SetupPalette(base: Color(hex: 0xF4F6F9),
                                            lights: [Color(hex: 0x3C7A8C, opacity: 0.30), Color(hex: 0xB9C99A, opacity: 0.38), Color(hex: 0x0B2233, opacity: 0.14)],
                                            specks: nil),
                      text: ApplePremium.ink, accent: Color(hex: 0x0876EE), accentLabel: .white, card: .white.opacity(0.72),
                      line: .black.opacity(0.10), brand: ApplePremium.blue, dark: false, buttonRadius: 999)
        case .nextGenConsole:
            SetupSkin(kind: .theme(theme),
                      palette: SetupPalette(base: Color(hex: 0x06131D),
                                            lights: [Color(hex: 0x0F3B4C, opacity: 0.85), Color(hex: 0x2E7C86, opacity: 0.55), Color(hex: 0x7FC6D9, opacity: 0.22)],
                                            specks: .white.opacity(0.7)),
                      text: .white, accent: .white, accentLabel: Color(hex: 0x06131D), card: .white.opacity(0.08),
                      line: .white.opacity(0.22), brand: .white, dark: true, buttonRadius: 999)
        case .luxuryGaming:
            SetupSkin(kind: .theme(theme),
                      palette: SetupPalette(base: Color(hex: 0x141415),
                                            lights: [Luxury.gold.opacity(0.16), Color(hex: 0x3C7A8C, opacity: 0.22), Color(hex: 0x6B5A3E, opacity: 0.25)],
                                            specks: Luxury.gold.opacity(0.6)),
                      text: Luxury.ivory, accent: Luxury.gold, accentLabel: Color(hex: 0x141415), card: .white.opacity(0.045),
                      line: Luxury.gold.opacity(0.35), brand: Luxury.gold, dark: true, buttonRadius: 9)
        case .neoJapanese:
            SetupSkin(kind: .theme(theme),
                      palette: SetupPalette(base: NeoPalette.paper,
                                            lights: [NeoPalette.vermilion.opacity(0.10), Color(hex: 0xE8DCC4, opacity: 0.7), NeoPalette.ink.opacity(0.05)],
                                            specks: nil),
                      text: NeoPalette.ink, accent: NeoPalette.vermilion, accentLabel: .white, card: .white.opacity(0.5),
                      line: NeoPalette.ink.opacity(0.25), brand: NeoPalette.vermilion, dark: false, buttonRadius: 4)
        }
    }

    /// How strongly secondary text shows: stronger with Increase Contrast.
    var secondaryOpacity = 0.68
    var secondaryText: Color { text.opacity(secondaryOpacity) }

    /// The skin as the person's display settings want it. Increase Contrast: secondary text, hairlines and card edges stronger.
    /// Reduce Transparency: cards are solid, nothing in them is a tint of what lies under. The stage itself is always opaque.
    func adjusted(contrast: ColorSchemeContrast, reduceTransparency: Bool) -> SetupSkin {
        var skin = self
        if contrast == .increased {
            skin.secondaryOpacity = 0.9
            skin.line = text.opacity(0.55)
        }
        if reduceTransparency || contrast == .increased {
            skin.card = palette.base.mix(with: text, by: dark ? 0.12 : 0.06)
        }
        return skin
    }
}

extension EnvironmentValues {
    @Entry var setupSkin = SetupSkin.aether
    /// The step is seen for the first time in this walk (`SetupFlow.isFirstVisit`): its one-time flourishes play.
    @Entry var setupFirstVisit = true
}

/// The setup, over the whole window: the step rail on top, one step's content in a column, Back and Continue below, over a backdrop
/// that moves while the window is seen. It replaces the first-run sheet; Help › Setup Assistant… brings it back (`AppModel.runSetupAgain`).
/// Every step does its job through `AppModel`, as Settings does.
struct SetupStage: View {
    @Environment(AppModel.self) private var model
    @Environment(MotionGate.self) private var gate
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(StudioTheme.key) private var storedTheme: String?
    let flow: SetupFlow
    @Namespace private var space
    @FocusState private var focused: Bool
    /// Raised once a step has waited a while: Continue gets one shimmer.
    @State private var hint = 0
    /// Raised by the Done step: one burst of light.
    @State private var burst = 0
    @State private var confirmsClose = false
    @State private var appeared = false
    /// The preview that grows into the stage when a theme is chosen.
    @State private var growing: StudioTheme?
    @State private var grown = false
    /// The step on its way out, drawn under the new one until it has faded (`leavingGone`), then removed.
    @State private var leaving: SetupStep?
    @State private var leavingGone = false

    private var theme: StudioTheme { StudioTheme.effective(storedTheme) }
    private var skin: SetupSkin {
        let base: SetupSkin = flow.mode != .firstRun || flow.step > .theme || flow.themeChosen ? .theme(theme) : .aether
        return base.adjusted(contrast: contrast, reduceTransparency: reduceTransparency)
    }
    /// How much of the stage's backdrop covers the theme under it: all of it until the hand-off. A see-through veil showed the theme's
    /// headings, buttons and brand ghosting behind the step's own; the stage takes the chosen theme's colours instead.
    private var veil: Double { Self.veil(handingOff: flow.isHandingOff) }
    nonisolated static func veil(handingOff: Bool) -> Double { handingOff ? 0 : 1 }
    /// The widest the stage's column and its footer get: on an ultrawide window they stay together in the middle.
    nonisolated static let columnWidth: CGFloat = 1100
    private var full: Bool { gate.level == .full }

    var body: some View {
        let skin = skin
        ZStack {
            if !flow.showsTheme {
                Color.black.ignoresSafeArea()   // the first run opens from black
            }
            backdrop(skin)
            Color.clear.matchedGeometryEffect(id: "stageFrame", in: space, isSource: true)
            GeometryReader { proxy in
                if let wheel = SetupOrbit.place(in: proxy.size) {
                    SetupOrbit(step: flow.step, skin: skin, side: wheel.side)
                        .position(wheel.center)
                }
            }
            .opacity(flow.isHandingOff ? 0 : appeared ? 1 : 0)
            VStack(spacing: 0) {
                SetupHeader(flow: flow, skin: skin, space: space, jump: go, close: requestClose)
                content(skin)
                footer(skin)
            }
            .opacity(flow.isHandingOff ? 0 : appeared ? 1 : 0)
            growingPreview
        }
        .environment(\.setupSkin, skin)
        .environment(\.colorScheme, skin.dark ? .dark : .light)
        .foregroundStyle(skin.text)
        .tint(skin.accent)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onMoveCommand { move($0) }
        .onExitCommand { escape() }
        .onAppear {
            focused = true
            flow.input = { event in handle(event) }
            withAnimation(gate.animation(.easeOut(duration: 0.4))) { appeared = true }
        }
        .onDisappear { flow.input = nil }
        .task(id: flow.step) {
            // One hint per step, after a while on it: never a loop
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, full, gate.windowShows, !flow.isHandingOff else { return }
            hint += 1
        }
        .alert(Text("Close the setup?"), isPresented: $confirmsClose) {
            Button("Close") { close() }
            Button("Keep Going", role: .cancel) {}
        } message: {
            Text("What you changed so far stays as it is.")
        }
    }

    // MARK: Backdrop

    private func backdrop(_ skin: SetupSkin) -> some View {
        SetupAmbient(palette: skin.palette, running: gate.ambientRuns, level: gate.level, camera: full ? Self.camera(flow.step) : nil, burst: burst,
                     burstColors: [skin.accent, skin.brand, skin.text, skin.palette.lights.first ?? skin.accent])
            .opacity(veil * (appeared ? 1 : 0))
            .animation(full ? .easeOut(duration: 1.2) : nil, value: appeared)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }

    /// Where the backdrop's camera looks at each step: a transform the window server eases as the content changes, for depth.
    private static func camera(_ step: SetupStep) -> CGSize {
        let moves: [CGSize] = [CGSize(width: 0, height: 0), CGSize(width: -24, height: 10), CGSize(width: 26, height: -8), CGSize(width: -16, height: -14),
                               CGSize(width: 18, height: 12), CGSize(width: -26, height: 6), CGSize(width: 0, height: -16), CGSize(width: 22, height: 10),
                               CGSize(width: 0, height: 0)]
        return moves[step.rawValue]
    }

    // MARK: Content

    private func content(_ skin: SetupSkin) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                SetupHero(step: flow.step, skin: skin, firstVisit: flow.isFirstVisit)
                // The step that leaves stays in the stack, the same view, until it has faded; the new one comes in with its parts'
                // entrance. Both are opacity and transforms only, so a frame of a change redraws them and lays out nothing.
                ZStack(alignment: .topLeading) {
                    ForEach(shownSteps) { step in
                        let isLeaving = step != flow.step
                        stepView(step)
                            .modifier(SetupLeave(gone: isLeaving && leavingGone))
                            .allowsHitTesting(!isLeaving)
                            .accessibilityHidden(isLeaving)
                            .zIndex(isLeaving ? 0 : 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: Self.columnWidth - 144, alignment: .leading)
            .padding(.horizontal, 72)
            .padding(.top, 20)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.automatic)
        .scrollContentBackground(.hidden)
        .environment(\.motionEntrance, entrance(skin))
        .environment(\.setupFirstVisit, flow.isFirstVisit && full)
    }

    /// The step on screen, and under it the one leaving.
    private var shownSteps: [SetupStep] {
        if let leaving, leaving != flow.step { [leaving, flow.step] } else { [flow.step] }
    }

    /// How a step's parts come in, in the stage's skin: forward from the right, back from the left; enter slower than leave. Every part
    /// arrives together, inside one short window shared with the rail, the hero and the old step's fade: each frame of a change costs the
    /// same however many things move in it, so a stagger or a longer curve that outlasts the others is frames paid for one part.
    private func entrance(_ skin: SetupSkin) -> MotionEntrance? {
        guard full else { return nil }
        return Self.entrance(skin.kind, direction: flow.direction)
    }

    /// The window every animation of a step change fits in (spec §3.1: ≤ 5 % CPU averaged over a change every 1.2 s, ≤ 15 % at its peak).
    nonisolated static let changeWindow = 0.3

    nonisolated static func entrance(_ kind: SetupSkin.Kind, direction: Int) -> MotionEntrance {
        let side = CGFloat(direction)
        let duration = direction > 0 ? changeWindow : changeWindow - 0.05
        switch kind {
        case .aether: return MotionEntrance(offset: CGSize(width: 36 * side, height: 0), duration: duration, stagger: 0)
        case .theme(.applePremium): return MotionEntrance(offset: CGSize(width: 0, height: 8), scale: 0.98, duration: duration * 0.85, stagger: 0)
        case .theme(.nextGenConsole): return MotionEntrance(offset: CGSize(width: 56 * side, height: 0), duration: duration, stagger: 0, bounce: 0.12)
        case .theme(.luxuryGaming): return MotionEntrance(offset: CGSize(width: 0, height: 6), duration: duration, stagger: 0, expoOut: true)
        case .theme(.neoJapanese): return MotionEntrance(offset: CGSize(width: 24 * side, height: 0), duration: duration * 0.8, stagger: 0, easeOut: true)
        }
    }

    @ViewBuilder
    private func stepView(_ step: SetupStep) -> some View {
        switch step {
        case .welcome: SetupWelcomeStep(flow: flow)
        case .network: SetupNetworkStep(flow: flow)
        case .engine: SetupEngineStep()
        case .keys: SetupKeysStep()
        case .library: SetupLibraryStep()
        case .builds: SetupBuildsStep()
        case .theme: SetupThemeStep(space: space, choose: choose)
        case .companion: SetupCompanionStep()
        case .done: SetupDoneStep(flow: flow, go: go, celebrate: { if full { burst += 1 } })
        }
    }

    // MARK: Footer

    private func footer(_ skin: SetupSkin) -> some View {
        HStack(spacing: 12) {
            if !flow.isFirst {
                Button("Back") { back() }
                    .buttonStyle(SetupButtonStyle(skin: skin, prominent: false))
                    .keyboardShortcut(.cancelAction)
            }
            Spacer(minLength: 12)
            Button { primary() } label: {
                Text(primaryTitle)
                    .contentTransition(.opacity)
            }
            .buttonStyle(SetupButtonStyle(skin: skin, prominent: true))
            .shimmerOnce(trigger: hint, cornerRadius: min(skin.buttonRadius, 20))
            .keyboardShortcut(.defaultAction)
            .disabled(flow.isHandingOff)
        }
        .frame(maxWidth: Self.columnWidth - 144)
        .padding(.horizontal, 72)
        .frame(maxWidth: .infinity)
        .padding(.top, 14)
        .padding(.bottom, 22)
    }

    private var primaryTitle: LocalizedStringKey {
        switch flow.step {
        case .welcome: "Get Started"
        case .engine: model.engine == nil ? "Continue Without an Engine" : "Continue"
        case .keys: model.keys.isUsable ? "Continue" : "Skip"
        case .companion: UserDefaults.standard.bool(forKey: Pref.companionLink) || model.companion.state != .off ? "Continue" : "Skip"
        case .done: "Start"
        default: "Continue"
        }
    }

    // MARK: Growing preview (Theme step)

    @ViewBuilder
    private var growingPreview: some View {
        if let growing {
            ThemePreview(theme: growing)
                .clipShape(RoundedRectangle(cornerRadius: grown ? 0 : 8, style: .continuous))
                .matchedGeometryEffect(id: grown ? "stageFrame" : "preview-\(growing.rawValue)", in: space, properties: .frame, isSource: false)
                .opacity(grown ? 0 : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onAppear {
                    withAnimation(gate.animation(.smooth(duration: 0.5))) { grown = true } completion: {
                        self.growing = nil
                        grown = false
                    }
                }
        }
    }

    // MARK: Moving through the steps

    /// A step change is laid out once, at once: under an animation every frame of it laid out the whole stage again (the scroll view's
    /// content, the rail, the footer), most of a change's CPU. What moves then is drawn only: the new step's parts arrive with their
    /// entrance, the old step fades out where it is, the hero and the rail follow with their own short animations.
    private func go(_ target: SetupStep) {
        guard target != flow.step, !flow.isHandingOff else { return }
        let forward = target > flow.step
        let old = flow.step
        let fades = gate.level != .off
        Self.withoutAnimation {
            leaving = fades ? old : nil
            leavingGone = false
            flow.go(to: target)
        }
        announce(target)
        guard fades else { return }
        // Enter slower than leave: the old step is gone before the new one has fully arrived
        withAnimation(gate.animation(.easeOut(duration: forward ? 0.15 : 0.13), reduced: .easeInOut(duration: 0.15))) {
            leavingGone = true
        } completion: {
            guard leaving == old else { return }
            Self.withoutAnimation { leaving = nil }
        }
    }

    /// VoiceOver says where the walk is now: the new step's place and name (Continue keeps the focus, so nothing else would).
    private func announce(_ step: SetupStep) {
        AccessibilityNotification.Announcement(Self.announcement(step)).post()
    }

    nonisolated static func announcement(_ step: SetupStep) -> String {
        let number = step.rawValue + 1, total = SetupStep.allCases.count
        return String(localized: "Step \(number) of \(total): \(step.spokenTitle)")
    }

    static func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    private func primary() {
        guard !flow.isHandingOff else { return }
        if let next = flow.step.next { go(next) } else { start() }
    }

    private func back() {
        if let previous = flow.step.previous { go(previous) }
    }

    /// Esc: back a step; on the first step of a walk again, close.
    private func escape() {
        if flow.isFirst { if flow.canClose { requestClose() } } else { back() }
    }

    private func requestClose() {
        guard flow.canClose else { return }
        if flow.visited.count > 1 { confirmsClose = true } else { close() }
    }

    private func close() {
        withAnimation(gate.animation(.smooth(duration: 0.3))) { model.closeSetup() }
    }

    /// Start: the settings are written now (D-6), then the brand flies into the theme and the stage gives way.
    private func start() {
        model.finishSetup(flow)
        guard gate.level != .off else {
            flow.beginHandoff()
            model.closeSetup()
            return
        }
        withAnimation(full ? .smooth(duration: 0.6) : .easeInOut(duration: 0.2)) { flow.beginHandoff() } completion: {
            model.closeSetup()
        }
    }

    private func choose(_ chosen: StudioTheme) {
        let changes = storedTheme != chosen.rawValue
        withAnimation(gate.animation(.smooth(duration: 0.35))) {
            if changes { storedTheme = chosen.rawValue }
            flow.themeChosen = true
        }
        if changes, full, growing == nil { growing = chosen }
    }

    // MARK: Keyboard and controller

    private func move(_ direction: MoveCommandDirection) {
        guard flow.step == .theme else { return }
        let columns = 2, all = StudioTheme.allCases
        guard let index = all.firstIndex(of: theme) else { return }
        let target: Int
        switch direction {
        case .left: target = index % columns == 0 ? index : index - 1
        case .right: target = index % columns == columns - 1 ? index : min(all.count - 1, index + 1)
        case .up: target = index - columns >= 0 ? index - columns : index
        case .down: target = index + columns < all.count ? index + columns : index
        @unknown default: return
        }
        if target != index { choose(all[target]) }
    }

    private func handle(_ event: Gamepad.Event) {
        switch event {
        case .primary: primary()
        case .back: escape()
        case .left: move(.left)
        case .right: move(.right)
        case .up: move(.up)
        case .down: move(.down)
        case .secondary, .favorite, .menu, .previousPlace, .nextPlace, .search, .destinationPanel, .profilePanel: break
        }
    }
}

/// How a step's content leaves: it fades where it is (the new step's parts are the ones that travel). A moving step made SwiftUI hit-test
/// the pointer's hover again at every frame, on top of the new step's own movement.
private struct SetupLeave: ViewModifier {
    let gone: Bool

    func body(content: Content) -> some View {
        content.opacity(gone ? 0 : 1)
    }
}

// MARK: The hero

/// The step's symbol at the head of the column, the new one coming in as the old one goes; at Welcome, the brand mark (drawing itself
/// the first time). The step changes at once; the symbol follows in its own short animation, in a fixed frame. Two pictures cross-fading
/// and scaling are composited as layers: a symbol content transition was drawn again by the CPU at every frame of it.
private struct SetupHero: View {
    let step: SetupStep
    let skin: SetupSkin
    let firstVisit: Bool
    @Environment(MotionGate.self) private var gate
    @State private var shown: SetupStep?

    var body: some View {
        let shown = shown ?? step
        let full = gate.level == .full
        ZStack(alignment: .leading) {
            if shown == .welcome {
                DrawnBrandGlyph(color: skin.brand, traces: firstVisit)
                    .frame(width: 66, height: 64)
                    .transition(.opacity.combined(with: .scale(scale: full ? 0.8 : 1)))
            } else {
                Image(systemName: shown.symbol)
                    .font(.system(size: 30, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(skin.accent)
                    .frame(width: 64, height: 64)
                    .id(shown)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: full ? 0.6 : 1)),
                                            removal: .opacity.combined(with: .scale(scale: full ? 1.25 : 1))))
            }
        }
        .frame(width: 66, height: 66, alignment: .leading)
        .background(alignment: .leading) {
            if shown != .welcome {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(skin.accent.opacity(skin.dark ? 0.16 : 0.12))
                    .frame(width: 64, height: 64)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: step) { _, step in
            withAnimation(gate.animation(.settling(SetupStage.changeWindow - 0.05), reduced: .easeInOut(duration: 0.15))) { self.shown = step }
        }
        .accessibilityHidden(true)
    }
}

/// The brand glyph tracing its two strokes, then filling (`traces`), or there at rest.
struct DrawnBrandGlyph: View {
    let color: Color
    var traces = true
    @Environment(MotionGate.self) private var gate
    @State private var traced = false
    @State private var filled = false

    var body: some View {
        ZStack {
            BrandGlyph().fill(color).opacity(filled ? 1 : 0)
            BrandGlyph().trim(from: 0, to: traced ? 1 : 0)
                .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                .opacity(filled ? 0 : 1)
        }
        .onAppear {
            guard traces, gate.level == .full else { traced = true; filled = true; return }
            withAnimation(gate.animation(.easeInOut(duration: 0.9))) { traced = true }
            withAnimation(gate.animation(.easeOut(duration: 0.4).delay(0.7))) { filled = true }
        }
    }
}

// MARK: The header and its rail

private struct SetupHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(MotionGate.self) private var gate
    let flow: SetupFlow
    let skin: SetupSkin
    let space: Namespace.ID
    let jump: (SetupStep) -> Void
    let close: () -> Void
    /// Where the rail's capsule is: it follows the step in a short animation of its own (the rest of the rail and the counter change at
    /// once with the step).
    @State private var railStep: SetupStep?

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                BrandGlyph().fill(skin.brand)
                    .frame(width: 20, height: 19)
                    .brandAnchor(.stage)
                Text(verbatim: "AetherNX")
                    .font(ThemeFont.system(14, weight: 680))
                    .tracking(-0.3)
                    .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "AetherNX"))
            .padding(.leading, 96)   // the window's own buttons, wherever the theme puts them
            .frame(width: 250, alignment: .leading)
            ViewThatFits(in: .horizontal) {
                rail(labels: .all)
                rail(labels: .current)
                rail(labels: .none)
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 12) {
                SetupActivityBadge()
                counter
                if flow.canClose {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(skin.text.opacity(0.1), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(Text("Close Setup"))
                    .accessibilityLabel(Text("Close Setup"))
                }
            }
            .frame(width: 250, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .frame(height: 68)
        .background(Color.clear.contentShape(Rectangle()).windowDragArea())
        .onChange(of: flow.step) { _, step in
            withAnimation(gate.animation(.settling(SetupStage.changeWindow), reduced: .easeInOut(duration: 0.15))) { railStep = step }
        }
    }

    private var counter: some View {
        // The step's own number, at once: a text changed under an animation is cross-faded by drawing both texts on the CPU at every frame
        let number = flow.step.rawValue + 1, total = SetupStep.allCases.count
        let neo = skin.kind == .theme(.neoJapanese)
        let text = neo ? String(format: "%02d / %02d", number, total) : "\(number) / \(total)"
        return Text(verbatim: text)
            .font(neo ? ThemeFont.mincho(15) : .system(size: 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(skin.secondaryText)
            .accessibilityLabel(Text("Step \(number) of \(total)"))
    }

    private enum Labels { case all, current, none }

    private func rail(labels: Labels) -> some View {
        HStack(spacing: 2) {
            ForEach(SetupStep.allCases) { step in
                let current = step == flow.step
                Button { jump(step) } label: {
                    HStack(spacing: 5) {
                        // No symbol transition: each frame of one is drawn by the CPU, and two of them changed at every step
                        Image(systemName: current ? "circle.inset.filled" : flow.visited.contains(step) ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 11, weight: .semibold))
                        if labels == .all || (labels == .current && current) {
                            Text(step.title)
                                .font(.system(size: 12, weight: current ? .semibold : .regular))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .foregroundStyle(current ? skin.text : skin.secondaryText)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background {
                        if step == (railStep ?? flow.step) {
                            Capsule().fill(skin.accent.opacity(skin.dark ? 0.24 : 0.16))
                                .matchedGeometryEffect(id: "railCurrent", in: space)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!flow.canJump(to: step) || current || flow.isHandingOff)
                .opacity(flow.canJump(to: step) || current ? 1 : 0.55)
                .accessibilityLabel(Text(step.title))
                .accessibilityValue(current ? Text("Current step") : flow.visited.contains(step) ? Text("Visited") : Text(""))
            }
        }
        .fixedSize()
    }
}

/// What runs on while the setup goes on (a download, a scan): Continue never waits for it.
private struct SetupActivityBadge: View {
    @Environment(AppModel.self) private var model
    @Environment(\.setupSkin) private var skin

    var body: some View {
        let job = model.job.flatMap { $0.isRunning ? $0 : nil }
        if job != nil || model.isScanning {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Group {
                    if let job { Text(verbatim: job.title) } else { Text("Reading your library…") }
                }
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(skin.text.opacity(0.08), in: Capsule())
            .transition(.opacity)
        }
    }
}

// MARK: Buttons

struct SetupButtonStyle: ButtonStyle {
    let skin: SetupSkin
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(MotionGate.self) private var gate

    func makeBody(configuration: Configuration) -> some View {
        let radius = min(skin.buttonRadius, 20)
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(prominent ? skin.accentLabel : skin.text)
            .padding(.horizontal, 20)
            .frame(minHeight: 38)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(prominent ? skin.accent : skin.text.opacity(0.08))
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(prominent ? Color.clear : skin.line, lineWidth: 1)
            }
            .contentShape(Rectangle())   // rectangles: the window unions every control's shape into its drag regions at each frame of a change
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(gate.animation(.easeOut(duration: 0.12), reduced: .easeOut(duration: 0.12)), value: configuration.isPressed)
    }
}
