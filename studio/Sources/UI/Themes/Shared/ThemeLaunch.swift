import AppKit
import SwiftUI

// A game's start in each theme's language (animated setup spec §4, game launch). Apple Premium: the game's cover swells once. Next-Gen
// Console: a boot — a short white flash, then the window goes to black while the game opens. Luxury Gaming: curtains — the edges close
// in and a gold hairline draws across. Neo Japanese: the vermilion disc grows over the window, then paper. The window opens again when
// AetherNX is back in front (or at once if the game never took the screen). None of it delays the start: Play starts the game first.
// Reduced motion: a short fade to the theme's ground and back; no motion: nothing.

extension View {
    /// The cover of a game that starts swells once and settles (Apple Premium); with less motion it stays still.
    func launchSwell(_ game: Game, peak: CGFloat = 1.08) -> some View {
        modifier(LaunchSwell(gameID: game.id, peak: peak))
    }
}

private struct LaunchSwell: ViewModifier {
    let gameID: Game.ID
    let peak: CGFloat
    @Environment(StudioPresentation.self) private var presentation
    @Environment(MotionGate.self) private var gate
    /// How many times this game started from here: each start plays the swell once.
    @State private var starts = 0

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: 1.0, trigger: starts) { view, scale in
                view.scaleEffect(scale)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(1, duration: 0.01)
                    CubicKeyframe(peak, duration: 0.18)
                    CubicKeyframe(1, duration: 0.32)
                }
            }
            .onChange(of: presentation.launch) { _, launch in
                if launch?.gameID == gameID, gate.level == .full { starts += 1 }
            }
    }
}

/// Over the theme's window: its launch curtain while a game starts. Takes no click and is hidden from VoiceOver.
struct LaunchCurtain: View {
    let theme: StudioTheme
    @Environment(StudioPresentation.self) private var presentation
    @Environment(MotionGate.self) private var gate
    /// The curtain is drawn: the window has given way to the game.
    @State private var closed = false
    /// Console's flash, Luxury's hairline: the first beat of the close.
    @State private var beat = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                // In place at rest, unseen (nothing in it changes then): the curtain's first frame must exist before it moves
                if theme != .applePremium {
                    curtain(size: size, full: gate.level == .full)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: presentation.launch) { _, launch in if launch != nil { close() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in open() }
        .task(id: presentation.launch?.serial) {
            // The game did not take the screen (it failed, or opened behind): the window comes back after a moment
            guard presentation.launch != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled, NSApp.isActive { open() }
        }
    }

    @ViewBuilder
    private func curtain(size: CGSize, full: Bool) -> some View {
        let diagonal = (size.width * size.width + size.height * size.height).squareRoot()
        switch theme {
        case .applePremium:
            EmptyView()
        case .nextGenConsole:
            ZStack {
                Color.black.opacity(closed ? 1 : 0)
                if full {
                    RadialGradient(colors: [.white.opacity(0.55), .white.opacity(0)], center: .center, startRadius: 0, endRadius: diagonal * 0.55)
                        .opacity(beat ? 1 : 0)
                }
            }
        case .luxuryGaming:
            ZStack {
                // The edges close in: a vignette that darkens to black
                RadialGradient(colors: [.black.opacity(0), .black.opacity(0.92)], center: .center, startRadius: diagonal * 0.12, endRadius: diagonal * 0.5)
                    .opacity(closed ? 1 : 0)
                Color.black.opacity(closed ? 0.8 : 0)
                if full {
                    Rectangle()
                        .fill(Luxury.gold)
                        .frame(width: size.width * 0.5, height: 1)
                        .scaleEffect(x: beat ? 1 : 0, anchor: .leading)
                        .opacity(closed && !beat ? 0 : 1)
                }
            }
        case .neoJapanese:
            ZStack(alignment: .topLeading) {
                if full {
                    // The disc grows from where Home draws it until it covers the window
                    Circle()
                        .fill(NeoPalette.vermilion)
                        .frame(width: 100, height: 100)
                        .scaleEffect(beat || closed ? diagonal * 2.2 / 100 : 0.01)
                        .position(x: size.width * 0.66, y: size.height * 0.38)
                        .opacity(closed && !beat ? 0 : 1)
                }
                NeoPalette.paper.opacity(closed ? 1 : 0)
            }
        }
    }

    private func close() {
        guard theme != .applePremium, gate.level != .off else { return }
        guard gate.level == .full else {
            withAnimation(.easeInOut(duration: 0.15)) { closed = true }
            return
        }
        switch theme {
        case .applePremium:
            break
        case .nextGenConsole:
            // A 120 ms flash, then the window fades to black in 0.3 s
            withAnimation(.easeOut(duration: 0.12)) { beat = true } completion: {
                withAnimation(.easeIn(duration: 0.3)) {
                    beat = false
                    closed = true
                }
            }
        case .luxuryGaming:
            withAnimation(.easeOut(duration: 0.3)) { beat = true }
            withAnimation(.easeIn(duration: 0.5)) { closed = true } completion: {
                withAnimation(.easeOut(duration: 0.2)) { beat = false }
            }
        case .neoJapanese:
            withAnimation(.easeIn(duration: 0.5)) { beat = true } completion: {
                withAnimation(.easeOut(duration: 0.3)) {
                    closed = true
                    beat = false
                }
            }
        }
    }

    /// AetherNX is in front again: the window opens (Console: the boot in reverse, 0.35 s).
    private func open() {
        guard closed || beat else { return }
        withAnimation(gate.animation(.easeOut(duration: theme == .nextGenConsole ? 0.35 : 0.5), reduced: .easeInOut(duration: 0.15))) {
            closed = false
            beat = false
        }
    }
}
