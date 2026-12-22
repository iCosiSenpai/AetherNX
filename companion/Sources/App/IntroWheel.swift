import SwiftUI

// The introduction's wheel, the sibling of Studio's setup wheel (studio/Sources/UI/Setup/SetupOrbit.swift): one object from the first page to the
// last. A dot per page on its ring, which turns to bring the page on screen to the top, under the finger or with Next and Back; the page's symbol in
// the middle, which becomes the next one's; and four chips that change seat (IntroLayout.seat): the three things the app does, the four looks,
// the Mac and the phone, what goes into the folder. Everything it plays has an end: at rest nothing runs. Decoration only: the pages say it all
// in words, and VoiceOver has the dots of the footer.

/// Where the pages' scroll is. Read by the ring alone, and only under the finger, so a scroll redraws nothing else.
@MainActor
@Observable
final class IntroScroll {
    var progress: CGFloat = 0
    var byFinger = false
}

struct IntroWheel: View {
    let page: Int
    /// The introduction is on screen: the chips come out of the middle.
    let arrived: Bool
    let isPaired: Bool
    let side: CGFloat
    let scroll: IntroScroll
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion
    @Environment(LookStore.self) private var look
    /// Counts of the two short scenes, each played once per count.
    @State private var beats = 0
    @State private var sweeps = 0

    private var isFull: Bool { motion.level == .full }
    private var isDark: Bool { palette.colorScheme == .dark }
    /// In full motion the chosen look comes to the top; else the looks keep their seats.
    private var chosen: Int { isFull ? CompanionTheme.allCases.firstIndex(of: look.chosen) ?? 0 : 0 }

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [palette.accent.opacity(isDark ? 0.3 : 0.16), palette.accent.opacity(0)], center: .center, startRadius: 0, endRadius: side / 2))
            Circle()
                .stroke(palette.ink.opacity(0.22), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 7]))
                .frame(width: side * 0.63, height: side * 0.63)
            WheelRing(page: page, side: side, scroll: scroll)
            chips
            plate
        }
        .frame(width: side, height: side)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: page) { play() }
        .onChange(of: arrived) { play() }
        .onChange(of: isPaired) { play() }
    }

    private func play() {
        guard isFull, arrived else { return }
        beats += 1
        if page == 2, !isPaired { sweeps += 1 }
    }

    // MARK: The middle

    private var plate: some View {
        ZStack {
            Circle().fill(palette.window)
            Circle().fill(palette.ink.opacity(isDark ? 0.07 : 0.04))
            Circle().strokeBorder(palette.ink.opacity(0.16), lineWidth: 1)
            symbol
                .keyframeAnimator(initialValue: CGFloat(1), trigger: beats) { view, scale in
                    view.scaleEffect(scale)
                } keyframes: { _ in
                    KeyframeTrack {
                        CubicKeyframe(0.9, duration: 0.16)
                        CubicKeyframe(1.08, duration: 0.22)
                        CubicKeyframe(1, duration: 0.24)
                    }
                }
            sweep
        }
        .frame(width: side * 0.45, height: side * 0.45)
    }

    @ViewBuilder
    private var symbol: some View {
        if page == 0 {
            AppMark()
                .frame(width: AppMark.drawn, height: AppMark.drawn)
                .scaleEffect(side * 0.29 / AppMark.drawn)
                .frame(width: side * 0.29, height: side * 0.29)
                .transition(isFull ? .scale(scale: 0.7).combined(with: .opacity) : .opacity)
        } else {
            Image(systemName: symbolName)
                .font(.system(size: side * 0.17, weight: .medium))
                .foregroundStyle(palette.accent)
                .contentTransition(isFull ? .symbolEffect(.replace.downUp) : .opacity)
                .transition(.opacity)
        }
    }

    private var symbolName: String {
        switch page {
        case 1: "paintpalette"
        case 2: isPaired ? "checkmark" : "qrcode.viewfinder"
        default: "folder"
        }
    }

    /// The scanner's line across the code: down and up once when the pairing page comes, then gone.
    private var sweep: some View {
        Capsule()
            .fill(palette.accent)
            .frame(width: side * 0.25, height: 2.5)
            .keyframeAnimator(initialValue: Sweep(), trigger: sweeps) { view, at in
                view.offset(y: at.height * side * 0.11).opacity(at.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.height) {
                    LinearKeyframe(-1, duration: 0.35)
                    CubicKeyframe(1, duration: 0.6)
                    CubicKeyframe(-1, duration: 0.6)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0, duration: 0.35)
                    LinearKeyframe(0.9, duration: 0.1)
                    LinearKeyframe(0.9, duration: 1)
                    LinearKeyframe(0, duration: 0.1)
                }
            }
    }

    private struct Sweep {
        var height: CGFloat = -1
        var opacity: Double = 0
    }

    // MARK: The chips

    /// In full motion the chips are the same four on every page and travel to their seats; else each page has its own, which fade.
    private var chips: some View {
        ZStack {
            ForEach(0..<4, id: \.self) { slot in chip(slot) }
        }
        .id(isFull ? -1 : page)
        .transition(.opacity)
    }

    private func chip(_ slot: Int) -> some View {
        let seat = IntroLayout.seat(slot, page: page, chosen: chosen)
        let isOut = seat.isOut && arrived
        let step = Step(page: page, chosen: chosen, arrived: arrived)
        return ChipFace(symbol: Self.symbols[page][slot], look: page == 1 ? CompanionTheme.allCases[slot] : nil,
                        isChosen: page == 1 && CompanionTheme.allCases[slot] == look.chosen, side: side * 0.17)
            .rotationEffect(.degrees(-seat.angle))   // upright, wherever the seat is
            .scaleEffect(isOut || !isFull ? 1 : 0.3)
            .offset(x: isOut || !isFull ? side * 0.315 : 0)
            .rotationEffect(.degrees(seat.angle))
            .opacity(isOut ? 1 : 0)
            .animation(isFull ? motion.animation(.arrive)?.delay(Double(slot) * 0.06) : motion.animation(.arrive), value: step)
    }

    private struct Step: Equatable {
        let page: Int, chosen: Int, arrived: Bool
    }

    /// A slot that is in on a page keeps a symbol: it is seen for the moment it takes to go in.
    private static let symbols = [
        ["square.stack.3d.up", "icloud", "macbook.and.iphone", "gamecontroller"],
        ["macbook", "iphone", "icloud", "gamecontroller"],
        ["macbook", "iphone", "icloud", "gamecontroller"],
        ["gamecontroller", "icloud", "puzzlepiece.extension", "folder"],
    ]
}

/// A chip: a symbol of the app, or a look as its own two colours, ringed when it is the chosen one.
private struct ChipFace: View {
    let symbol: String
    let look: CompanionTheme?
    let isChosen: Bool
    let side: CGFloat
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion

    var body: some View {
        ZStack {
            Circle().fill(palette.window)
            if let look {
                let colours = Palette.of(look)
                Circle().fill(colours.window)
                Circle().trim(from: 0.25, to: 0.75).fill(colours.accent).rotationEffect(.degrees(-45)).padding(side * 0.2)
                Circle().strokeBorder(isChosen ? palette.accent : palette.ink.opacity(0.3), lineWidth: isChosen ? 2 : 1)
            } else {
                Circle().fill(palette.surface)
                Circle().strokeBorder(palette.ink.opacity(0.2), lineWidth: 1)
                Image(systemName: symbol)
                    .font(.system(size: side * 0.42, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .contentTransition(motion.level == .full ? .symbolEffect(.replace) : .opacity)
            }
        }
        .frame(width: side, height: side)
    }
}

/// The ring: a dot per page and the arc of those done. Under the finger it turns with the scroll; else it goes to the page with some weight. With
/// a motion in which nothing travels it stands still, and the dots alone say the page.
private struct WheelRing: View {
    let page: Int
    let side: CGFloat
    let scroll: IntroScroll
    @Environment(\.palette) private var palette
    @Environment(\.motion) private var motion

    var body: some View {
        let isFull = motion.level == .full
        let turned = isFull && scroll.byFinger ? min(max(scroll.progress, 0), CGFloat(IntroLayout.pages - 1)) : CGFloat(page)
        let count = CGFloat(IntroLayout.pages)
        ZStack {
            Circle()
                .stroke(palette.ink.opacity(0.18), lineWidth: 1.5)
            if isFull {
                Circle()
                    .trim(from: 0, to: turned / count)
                    .stroke(palette.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .opacity(turned > 0.01 ? 1 : 0)   // a round cap would draw a dot of its own at the start
            }
            ForEach(0..<IntroLayout.pages, id: \.self) { index in
                Circle()
                    .fill(index <= page ? palette.accent : palette.window)
                    .overlay(Circle().strokeBorder(index <= page ? palette.accent : palette.ink.opacity(0.4), lineWidth: 1))
                    .frame(width: side * 0.036, height: side * 0.036)
                    .scaleEffect(index == page ? 1.9 : 1)
                    .offset(y: -side * 0.44)
                    .rotationEffect(.degrees(360 / Double(count) * Double(index)))
            }
        }
        .frame(width: side * 0.88, height: side * 0.88)
        .rotationEffect(.degrees(isFull ? -360 / Double(count) * Double(turned) : 0))
        .animation(scroll.byFinger ? nil : motion.animation(.arrive), value: page)
    }
}
